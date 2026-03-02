require "timeout"

class TimeoutBenchController < RageController::API
  def run
    timeout_s = float_param(:timeout, default: 0.05)
    work_s = float_param(:work, default: 0.02)

    Timeout.timeout(timeout_s) do
      sleep(work_s)
    end

    render json: { status: "ok", timeout: timeout_s, work: work_s }
  rescue Timeout::Error
    render json: { status: "timeout", timeout: timeout_s, work: work_s }, status: 408
  end

  def metrics
    gc = GC.stat
    scheduler = Fiber.scheduler
    scheduler_timeout = if scheduler.respond_to?(:timeout_metrics, true)
      scheduler.send(:timeout_metrics)
    else
      {}
    end

    render json: {
      pid: Process.pid,
      time: Time.now.to_f,
      rss_kb: rss_kb,
      scheduler: scheduler_timeout,
      gc: {
        count: gc[:count],
        minor_gc_count: gc[:minor_gc_count],
        major_gc_count: gc[:major_gc_count],
        heap_live_slots: gc[:heap_live_slots],
        heap_free_slots: gc[:heap_free_slots],
        old_objects: gc[:old_objects],
        total_allocated_objects: gc[:total_allocated_objects],
        total_freed_objects: gc[:total_freed_objects]
      }
    }
  end

  private

  def float_param(name, default:)
    raw = params[name]
    return default if raw.nil? || raw.empty?

    Float(raw)
  rescue ArgumentError
    default
  end

  def rss_kb
    Integer(`ps -o rss= -p #{Process.pid}`.strip)
  rescue ArgumentError, TypeError
    nil
  end
end
