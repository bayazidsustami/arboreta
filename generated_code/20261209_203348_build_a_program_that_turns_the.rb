#!/usr/bin/env ruby
# frozen_string_literal: true

# Harmonic Calligraphy Canvas:
# Maps CPU fan RPMs and disk I/O wait times to harmonic vector brush strokes,
# writing live SVG calligraphy to ./calligraphy.svg and slowly erasing it whenever
# a watched Ruby source file compiles cleanly with zero warnings (`ruby -cw`).

require "open3"

class TelemetrySensor
  def sample
    {
      fan_rpm: read_fan_rpm,
      io_wait_ms: read_io_wait_ms,
      load_1m: read_load_1m
    }
  end

  private

  # Reads first available fan RPM sensor on Linux, macOS (via ioreg/powermetrics fallback), or simulates smoothly.
  def read_fan_rpm
    hwmon_fans = Dir.glob("/sys/class/hwmon/hwmon*/fan*_input")
    hwmon_fans.each do |path|
      val = File.read(path).strip.to_f rescue 0.0
      return val if val > 0
    end

    if RUBY_PLATFORM.include?("darwin")
      out, status = Open3.capture2("ioreg", "-r", "-c", "AppleSMCClient")
      if status.success? && (m = out.match(/"F0Ac"=\s*<[^>]+>|"fan0"=\s*(\d+)/i))
        return m[1].to_f if m[1]
      end
    end

    # Fallback harmonic telemetry wave when hardware sensors are restricted or virtualized
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    1450.0 + 380.0 * Math.sin(t * 0.45) + 110.0 * Math.cos(t * 1.17)
  end

  # Reads aggregate disk I/O wait time from /proc/stat (iowait jiffies delta) or falls back to synthetic wave.
  def read_io_wait_ms
    if File.readable?("/proc/stat")
      line = File.open("/proc/stat", &:readline)
      parts = line.split[1..].map(&:to_f)
      iowait = parts[4] || 0.0
      @prev_iowait ||= iowait
      delta = [iowait - @prev_iowait, 0.0].max
      @prev_iowait = iowait
      return (delta * 10.0).clamp(0.5, 250.0)
    end

    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    18.0 + 14.0 * Math.sin(t * 0.83 + 0.7) + 6.0 * Math.sin(t * 2.31)
  end

  def read_load_1m
    if File.readable?("/proc/loadavg")
      File.read("/proc/loadavg").split.first.to_f
    else
      1.2 + 0.6 * Math.cos(Process.clock_gettime(Process::CLOCK_MONOTONIC) * 0.27)
    end
  end
end

class CompilerWatch
  def initialize(target_path)
    @target_path = target_path
    @last_mtime = nil
  end

  # Returns true only when the watched Ruby file has changed and `ruby -cw` exits 0 with empty stderr.
  def clean_compile_triggered?
    return false unless @target_path && File.exist?(@target_path)

    mtime = File.mtime(@target_path)
    return false if @last_mtime == mtime

    @last_mtime = mtime
    _stdout, stderr, status = Open3.capture3("ruby", "-cw", @target_path)
    status.success? && stderr.strip.empty?
  end
end

class CalligraphyCanvas
  Stroke = Struct.new(:d, :width, :opacity, :hue, :age, keyword_init: true)

  def initialize(width: 1200, height: 800, output_path: "calligraphy.svg")
    @width = width
    @height = height
    @output_path = output_path
    @strokes = []
    @phase = 0.0
    @anchor_x = width * 0.5
    @anchor_y = height * 0.5
  end

  # Advances harmonic resonance from fan speed and I/O wait time, appending a calligraphy stroke.
  def step(fan_rpm:, io_wait_ms:, load_1m:)
    # Normalize fan RPM (~600..3600) and I/O wait (~0.5..250ms) into harmonic ratios
    f1 = (fan_rpm / 600.0).clamp(0.5, 8.0)
    f2 = (io_wait_ms / 18.0).clamp(0.3, 12.0)
    ratio = (f1 / f2).clamp(0.25, 4.0)

    dt = 0.08 + (io_wait_ms / 400.0).clamp(0.0, 0.25)
    @phase += dt * (0.6 + load_1m * 0.2)

    # Lissajous-inspired calligraphy nib trajectory with variable pressure (stroke width)
    amp_x = (@width * 0.34).clamp(120.0, 460.0)
    amp_y = (@height * 0.34).clamp(120.0, 360.0)

    cx = @width * 0.5 + Math.cos(@phase * 0.37) * 65.0
    cy = @height * 0.5 + Math.sin(@phase * 0.29) * 55.0

    pts = []
    steps = 10
    steps.times do |i|
      u = @phase + (i.to_f / steps) * (Math::PI * 0.65)
      x = cx + amp_x * Math.sin(u * f1 * 0.35 + ratio)
      y = cy + amp_y * Math.sin(u * f2 * 0.35 + Math::PI * 0.33 * ratio)
      pts << [x.round(2), y.round(2)]
    end

    d = build_smooth_path(pts)
    nib_width = (1.5 + (io_wait_ms / 28.0) + 1.8 * Math.sin(@phase * 2.1).abs).clamp(1.2, 12.0).round(2)
    hue = ((fan_rpm * 0.12 + io_wait_ms * 1.4) % 360).round(1)
    opacity = 0.85

    @strokes << Stroke.new(d: d, width: nib_width, opacity: opacity, hue: hue, age: 0.0)
    @strokes.shift if @strokes.size > 240
  end

  # Slowly erases existing strokes when a clean, warning-free compilation occurs.
  def erase_step(amount: 0.14)
    @strokes.each do |s|
      s.opacity = (s.opacity - amount).round(3)
      s.width = (s.width * 0.92).round(2)
    end
    @strokes.reject! { |s| s.opacity <= 0.02 || s.width <= 0.25 }
  end

  def render_svg
    paths_xml = @strokes.map do |s|
      %(    <path d="#{s.d}" fill="none" stroke="hsl(#{s.hue}, 78%, 58%)" stroke-width="#{s.width}" stroke-linecap="round" stroke-linejoin="round" stroke-opacity="#{s.opacity}" />)
    end.join("\n")

    <<~SVG
      <?xml version="1.0" encoding="UTF-8"?>
      <svg xmlns="[http://www.w3.org/2000/svg](http://www.w3.org/2000/svg)" viewBox="0 0 #{@width} #{@height}" width="#{@width}" height="#{@height}">
        <rect width="100%" height="100%" fill="#0d0f14" />
        <g id="harmonic-calligraphy">
      #{paths_xml}
        </g>
      </svg>
    SVG
  end

  def save!
    File.write(@output_path, render_svg)
  end

  private

  # Converts discrete points into quadratic Bezier segments for fluid calligraphy curves.
  def build_smooth_path(pts)
    return "" if pts.empty?
    return "M #{pts[0][0]} #{pts[0][1]}" if pts.size == 1

    cmds = ["M #{pts[0][0]} #{pts[0][1]}"]
    (1...(pts.size - 1)).each do |i|
      x0, y0 = pts[i]
      x1, y1 = pts[i + 1]
      mx = ((x0 + x1) * 0.5).round(2)
      my = ((y0 + y1) * 0.5).round(2)
      cmds << "Q #{x0} #{y0}, #{mx} #{my}"
    end
    last_x, last_y = pts[-1]
    cmds << "L #{last_x} #{last_y}"
    cmds.join(" ")
  end
end

# Entry point: optional ARGV[0] is a Ruby file path to watch for warning-free compilation.
watch_file = ARGV[0] || __FILE__
output_svg = ENV.fetch("CALLIGRAPHY_OUT", "calligraphy.svg")
fps_delay = ENV.fetch("CALLIGRAPHY_FPS", "12").to_f.clamp(1.0, 60.0)
tick_interval = 1.0 / fps_delay

sensor = TelemetrySensor.new
watcher = CompilerWatch.new(watch_file)
canvas = CalligraphyCanvas.new(output_path: output_svg)
erasing_remaining = 0.0

running = true
%w[INT TERM].each { |sig| Signal.trap(sig) { running = false } }

warn "Harmonic Calligraphy writing to #{output_svg} (watching #{watch_file} for clean compiles; Ctrl+C to stop)"

while running
  if watcher.clean_compile_triggered?
    erasing_remaining = 1.0
    warn "[clean compile] Erasing calligraphy canvas..."
  end

  if erasing_remaining > 0.0
    canvas.erase_step(amount: 0.12)
    erasing_remaining = (erasing_remaining - 0.12).clamp(0.0, 1.0)
  else
    telemetry = sensor.sample
    canvas.step(**telemetry)
  end

  canvas.save!
  sleep tick_interval
end