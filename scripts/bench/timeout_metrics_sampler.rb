#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "net/http"
require "optparse"
require "fileutils"

options = {
  url: "http://127.0.0.1:3000/bench/timeout_metrics",
  interval: 1.0,
  duration: 60.0,
  out: "timeout_metrics.csv",
  retries: 3
}

OptionParser.new do |opts|
  opts.banner = "Usage: ruby scripts/bench/timeout_metrics_sampler.rb [options]"

  opts.on("--url URL", "Metrics endpoint URL") { |v| options[:url] = v }
  opts.on("--interval SECONDS", Float, "Polling interval (default: 1.0)") { |v| options[:interval] = v }
  opts.on("--duration SECONDS", Float, "Total sampling duration (default: 60)") { |v| options[:duration] = v }
  opts.on("--out PATH", "Output CSV path (default: timeout_metrics.csv)") { |v| options[:out] = v }
  opts.on("--retries N", Integer, "Retries per sample on transient errors (default: 3)") { |v| options[:retries] = v }
end.parse!

uri = URI(options[:url])
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + options[:duration]
errors = Hash.new(0)

FileUtils.mkdir_p(File.dirname(options[:out]))

File.open(options[:out], "w") do |file|
  file.puts("sample_time,pid,scheduler_impl,pending_timeouts,pending_timeouts_peak,rss_kb,gc_count,minor_gc_count,major_gc_count,heap_live_slots,heap_free_slots,old_objects,total_allocated_objects,total_freed_objects")

  while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
    attempt = 0

    begin
      response = Net::HTTP.start(uri.host, uri.port, open_timeout: 1, read_timeout: 1) do |http|
        http.get(uri.request_uri)
      end

      raise "metrics endpoint returned HTTP #{response.code}" unless response.code == "200"

      payload = JSON.parse(response.body)
      gc = payload.fetch("gc")
      scheduler = payload.fetch("scheduler", {})

      file.puts([
        Time.now.to_f,
        payload["pid"],
        scheduler["implementation"],
        scheduler["pending_timeouts"],
        scheduler["pending_timeouts_peak"],
        payload["rss_kb"],
        gc["count"],
        gc["minor_gc_count"],
        gc["major_gc_count"],
        gc["heap_live_slots"],
        gc["heap_free_slots"],
        gc["old_objects"],
        gc["total_allocated_objects"],
        gc["total_freed_objects"]
      ].join(","))
      file.flush
    rescue Errno::ECONNRESET, Errno::ECONNREFUSED, EOFError, Net::ReadTimeout, Net::OpenTimeout, JSON::ParserError => e
      attempt += 1
      errors[e.class] += 1

      if attempt <= options[:retries]
        sleep(0.05)
        retry
      end
    rescue => e
      errors[e.class] += 1
      warn("sample_error=#{e.class}: #{e.message}")
    end

    sleep(options[:interval])
  end
end

puts("Metrics written to #{options[:out]}")
unless errors.empty?
  puts("Transient sampler errors summary:")
  errors.each { |klass, count| puts("  #{klass}: #{count}") }
end
