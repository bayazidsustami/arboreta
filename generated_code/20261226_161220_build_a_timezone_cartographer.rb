#!/usr/bin/env ruby
# frozen_string_literal: true

# Time-Zone Cartographer: Warps a simplified world polygon map by stretching each
# country's landmass radially around its centroid according to real-time unread
# email volume modulated by local time-of-day (work/awake hours surge inbox load).
# Uses only Ruby's standard library and outputs an interactive-ready SVG file.

require "time"

# Represents a country with its UTC offset, base unread email telemetry (in millions),
# centroid [lon, lat], and simplified polygon rings ([ [lon, lat], ... ]).
Country = Struct.new(:code, :name, :utc_offset, :base_unread_m, :center, :rings, keyword_init: true)

# Circadian inbox factor: peaks during active business/evening hours, dips overnight.
def circadian_multiplier(utc_offset, now_utc = Time.now.utc)
  local_hour = (now_utc.hour + now_utc.min / 60.0 + utc_offset) % 24.0
  # Smooth wave peaking around 14:00 (2 PM) local time, troughing around 03:00 AM
  wave = Math.cos(((local_hour - 14.0) / 24.0) * 2.0 * Math::PI)
  0.75 + 0.45 * ((wave + 1.0) / 2.0) # Range: [0.75, 1.20]
end

# Computes radial stretch factor from unread email volume and baseline landmass scale.
def stretch_factor(country, now_utc = Time.now.utc)
  unread_m = country.base_unread_m * circadian_multiplier(country.utc_offset, now_utc)
  # Cube-root scaling maps area growth (proportional to unread count) to linear radius stretch
  area_ratio = [unread_m / 250.0, 0.25].max
  raw_stretch = Math.cbrt(area_ratio)
  # Clamp to keep cartogram legible without extreme self-intersection
  [ [raw_stretch, 0.55].max, 2.25 ].min.round(3)
end

# Warps a [lon, lat] point radially away from `center` by `factor`, clamping to globe bounds.
def warp_point(pt, center, factor)
  lon, lat = pt
  clon, clat = center
  w_lon = clon + (lon - clon) * factor
  w_lat = clat + (lat - clat) * factor
  [
    [ [w_lon, -180.0].max, 180.0 ].min.round(2),
    [ [w_lat, -85.0].max, 85.0 ].min.round(2)
  ]
end

# Projects [lon, lat] onto an equirectangular SVG canvas.
def project(pt, width: 1200, height: 600)
  lon, lat = pt
  x = ((lon + 180.0) / 360.0) * width
  y = ((85.0 - lat) / 170.0) * height
  [x.round(1), y.round(1)]
end

# Converts a ring of [lon, lat] points into an SVG polygon points string.
def ring_to_svg_points(ring, width: 1200, height: 600)
  ring.map { |pt| project(pt, width: width, height: height).join(",") }.join(" ")
end

# Color ramp from calm slate-teal (low unread load) to urgent coral-amber (heavy backlog).
def heat_color(factor)
  t = [[(factor - 0.55) / (2.25 - 0.55), 0.0].max, 1.0].min
  r = (38 + t * (239 - 38)).round
  g = (128 + t * (71 - 128)).round
  b = (166 + t * (58 - 166)).round
  format("#%02x%02x%02x", r, g, b)
end

# Sample stylized world landmasses (simplified polygons for standalone execution).
def sample_world
  [
    Country.new(
      code: "US", name: "United States", utc_offset: -5.0, base_unread_m: 1420.0,
      center: [-98.0, 39.0],
      rings: [[[-124.0, 48.0], [-71.0, 44.0], [-81.0, 25.0], [-105.0, 29.0], [-118.0, 33.0]]]
    ),
    Country.new(
      code: "BR", name: "Brazil", utc_offset: -3.0, base_unread_m: 610.0,
      center: [-52.0, -11.0],
      rings: [[[-72.0, 3.0], [-35.0, -6.0], [-48.0, -32.0], [-65.0, -18.0]]]
    ),
    Country.new(
      code: "GB", name: "United Kingdom", utc_offset: 0.0, base_unread_m: 390.0,
      center: [-2.0, 54.0],
      rings: [[[-6.0, 58.0], [1.5, 57.0], [1.5, 50.5], [-5.5, 50.0]]]
    ),
    Country.new(
      code: "DE", name: "Germany", utc_offset: 1.0, base_unread_m: 440.0,
      center: [10.0, 51.0],
      rings: [[[6.0, 54.5], [14.5, 54.0], [13.5, 47.5], [6.5, 48.0]]]
    ),
    Country.new(
      code: "NG", name: "Nigeria", utc_offset: 1.0, base_unread_m: 310.0,
      center: [8.0, 9.0],
      rings: [[[3.0, 13.0], [14.0, 12.5], [13.0, 4.5], [3.5, 5.5]]]
    ),
    Country.new(
      code: "IN", name: "India", utc_offset: 5.5, base_unread_m: 1890.0,
      center: [79.0, 21.0],
      rings: [[[69.0, 24.0], [89.0, 27.0], [95.0, 22.0], [77.0, 8.0], [72.0, 19.0]]]
    ),
    Country.new(
      code: "JP", name: "Japan", utc_offset: 9.0, base_unread_m: 780.0,
      center: [138.0, 36.0],
      rings: [[[130.5, 32.0], [141.5, 43.0], [144.0, 41.0], [136.0, 34.0]]]
    ),
    Country.new(
      code: "AU", name: "Australia", utc_offset: 10.0, base_unread_m: 260.0,
      center: [134.0, -25.0],
      rings: [[[114.0, -21.0], [136.0, -12.0], [153.0, -27.0], [146.0, -38.5], [115.0, -34.0]]]
    )
  ]
end

# Renders ghosted original outlines alongside stretched inbox cartogram polygons.
def render_svg(countries, now_utc, width: 1200, height: 600)
  ghost_polys = []
  warped_polys = []
  labels = []

  countries.each do |c|
    factor = stretch_factor(c, now_utc)
    live_unread = (c.base_unread_m * circadian_multiplier(c.utc_offset, now_utc)).round(1)
    fill = heat_color(factor)

    c.rings.each do |ring|
      ghost_polys << %(<polygon points="#{ring_to_svg_points(ring, width: width, height: height)}" fill="none" stroke="#94a3b8" stroke-width="1" stroke-dasharray="4,3" opacity="0.65"/>)
      warped_ring = ring.map { |pt| warp_point(pt, c.center, factor) }
      warped_polys << %(<polygon points="#{ring_to_svg_points(warped_ring, width: width, height: height)}" fill="#{fill}" fill-opacity="0.82" stroke="#0f172a" stroke-width="1.5"/>)
    end

    lx, ly = project(warp_point(c.center, c.center, factor), width: width, height: height)
    labels << %(<text x="#{lx}" y="#{ly}" text-anchor="middle" font-family="system-ui, sans-serif" font-size="11" font-weight="700" fill="#0f172a">#{c.code} (#{live_unread}M | #{factor}x)</text>)
  end

  # Subtle graticule lines for time-zone / longitude reference
  graticule = (-180..180).step(30).map do |lon|
    x1, y1 = project([lon, -85], width: width, height: height)
    x2, y2 = project([lon, 85], width: width, height: height)
    %(<line x1="#{x1}" y1="#{y1}" x2="#{x2}" y2="#{y2}" stroke="#e2e8f0" stroke-width="1"/>)
  end.join("\n    ")

  <<~SVG
    <svg xmlns="[http://www.w3.org/2000/svg](http://www.w3.org/2000/svg)" viewBox="0 0 #{width} #{height}" width="#{width}" height="#{height}">
      <rect width="#{width}" height="#{height}" fill="#f8fafc"/>
      <g id="graticule">
        #{graticule}
      </g>
      <g id="original-landmasses">
        #{ghost_polys.join("\n        ")}
      </g>
      <g id="unread-inbox-cartogram">
        #{warped_polys.join("\n        ")}
      </g>
      <g id="labels">
        #{labels.join("\n        ")}
      </g>
      <text x="20" y="28" font-family="system-ui, sans-serif" font-size="15" font-weight="700" fill="#0f172a">Unread Inbox Cartogram (#{now_utc.strftime("%Y-%m-%d %H:%M UTC")})</text>
      <text x="20" y="46" font-family="system-ui, sans-serif" font-size="11" fill="#475569">Dashed: baseline landmass | Solid: stretched by unread email volume &amp; local time-of-day</text>
    </svg>
  SVG
end

if __FILE__ == $PROGRAM_NAME
  now_utc = Time.now.utc
  countries = sample_world
  output_path = ARGV[0] || "inbox_cartogram.svg"

  File.write(output_path, render_svg(countries, now_utc))

  puts "Generated #{output_path} at #{now_utc.iso8601}"
  countries.sort_by { |c| -stretch_factor(c, now_utc) }.each do |c|
    factor = stretch_factor(c, now_utc)
    unread = (c.base_unread_m * circadian_multiplier(c.utc_offset, now_utc)).round(1)
    local_hr = ((now_utc.hour + now_utc.min / 60.0 + c.utc_offset) % 24.0).floor
    puts format("  %-3s (%-14s UTC%+4.1f, ~%02d:00 local): %7.1fM unread -> stretch %.3fx",
                c.code, c.name, c.utc_offset, local_hr, unread, factor)
  end
end