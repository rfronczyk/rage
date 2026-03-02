# frozen_string_literal: true

require "resolv"

class Rage::FiberScheduler
  MAX_READ = 65536
  TIMEOUT_MONITOR_INTERVAL_MS = 50

  def initialize
    @root_fiber = Fiber.current
    @dns_cache = {}
    @pending_timeouts = {}
    @timeout_i = 0
    @pending_timeouts_peak = 0

    # Keep a single timer worker instead of allocating one closure per timeout call.
    ::Iodine.run_every(TIMEOUT_MONITOR_INTERVAL_MS) { monitor_timeouts }
  end

  def io_wait(io, events, timeout = nil)
    f = Fiber.current
    ::Iodine::Scheduler.attach(io.fileno, events, timeout&.ceil) do |err|
      f.resume(err) if f.alive?
    rescue FiberError
      # The waiting fiber could terminate before IO callback fires.
    end

    err = Fiber.defer(io.fileno)
    if err == false || (err && err < 0)
      err
    else
      events
    end
  end

  def io_read(io, buffer, length, offset = 0)
    length_to_read = if length == 0
      buffer.size > MAX_READ ? MAX_READ : buffer.size
    else
      length
    end

    while true
      string = ::Iodine::Scheduler.read(io.fileno, length_to_read, offset)

      if string.nil?
        return offset
      end

      if string.empty?
        return -Errno::EAGAIN::Errno
      end

      buffer.set_string(string, offset)

      size = string.bytesize
      offset += size
      return offset if size < length_to_read || size >= buffer.size

      Fiber.pause
    end
  end

  unless ENV["RAGE_DISABLE_IO_WRITE"]
    def io_write(io, buffer, length, offset = 0)
      bytes_to_write = length
      bytes_to_write = buffer.size if length == 0

      ::Iodine::Scheduler.write(io.fileno, buffer.get_string, bytes_to_write, offset)

      bytes_to_write - offset
    end
  end

  def kernel_sleep(duration = nil)
    block(nil, duration || 0)
    Fiber.pause if duration.nil? || duration < 1
  end

  def timeout_after(duration, exception_class = Timeout::Error, *exception_arguments, &block)
    return block.call unless duration && duration > 0

    token = reserve_timeout(
      Fiber.current,
      duration,
      exception_class,
      exception_arguments
    )

    block.call
  ensure
    @pending_timeouts.delete(token) if token
  end

  def address_resolve(hostname)
    @dns_cache[hostname] ||= begin
      ::Iodine.run_after(60_000) do
        @dns_cache[hostname] = nil
      end

      Resolv.getaddresses(hostname)
    end
  end

  def block(_blocker, timeout = nil)
    f, fulfilled, channel = Fiber.current, false, Fiber.current.__block_channel(true)

    resume_fiber_block = proc do
      unless fulfilled
        fulfilled = true
        ::Iodine.defer { ::Iodine.unsubscribe(channel) }
        begin
          f.resume if f.alive?
        rescue FiberError
          # The blocked fiber could terminate before this callback fires.
        end
      end
    end

    ::Iodine.subscribe(channel, &resume_fiber_block)
    if timeout
      ::Iodine.run_after((timeout * 1000).to_i, &resume_fiber_block)
    end

    Fiber.yield
  end

  def unblock(_blocker, fiber)
    ::Iodine.publish(fiber.__block_channel, "", Iodine::PubSub::PROCESS)
  end

  def fiber(&block)
    parent = Fiber.current

    fiber = if parent == @root_fiber
      # the fiber to wrap a request in
      Fiber.new(blocking: false) do
        Fiber.current.__set_id
        Rage::Telemetry.tracer.span_core_fiber_dispatch do
          Fiber.current.__set_result(block.call)
        end
      end
    else
      # the fiber was created in the user code
      Fiber.new(blocking: false) do
        Rage::Telemetry.tracer.span_core_fiber_spawn(parent:) do
          Fiber.current.__set_result(block.call)
        end
        # send a message for `Fiber.await` to work
        Iodine.publish(parent.__await_channel, "", Iodine::PubSub::PROCESS) if parent.alive?
      rescue Exception => e
        Fiber.current.__set_err(e)
        Iodine.publish(parent.__await_channel, Fiber::AWAIT_ERROR_MESSAGE, Iodine::PubSub::PROCESS) if parent.alive?
      end
    end

    fiber.resume

    fiber
  end

  def close
    ::Iodine::Scheduler.close
  end

  private

  def reserve_timeout(fiber, duration, exception_class, exception_arguments)
    @timeout_i += 1
    token = @timeout_i
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + duration
    @pending_timeouts[token] = [fiber, deadline, exception_class, exception_arguments]
    if @pending_timeouts.length > @pending_timeouts_peak
      @pending_timeouts_peak = @pending_timeouts.length
    end
    token
  end

  def timeout_metrics
    {
      implementation: "interval_cleanup",
      pending_timeouts: @pending_timeouts.length,
      pending_timeouts_peak: @pending_timeouts_peak
    }
  end

  def monitor_timeouts
    return if @pending_timeouts.empty?

    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expired = nil

    @pending_timeouts.each do |token, (fiber, deadline, exception_class, exception_arguments)|
      next if deadline > now

      @pending_timeouts.delete(token)
      (expired ||= []) << [fiber, exception_class, exception_arguments] if fiber.alive?
    end

    expired&.each do |fiber, exception_class, exception_arguments|
      fiber.raise(exception_class, *exception_arguments)
    rescue FiberError
      # The fiber can terminate between alive? check and raise.
    end
  end
end
