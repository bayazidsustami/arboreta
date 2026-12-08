#!/usr/bin/env bash
# Barometric Mural Compiler: translates pressure shifts (hPa) into self-modifying
# geometric glyphs that mutate on pressure deltas and drift off-canvas as weather clears.

set -u

# Configurable canvas and barometric parameters via environment or defaults.
COLS="${COLS:-${COLUMNS:-72}}"
ROWS="${ROWS:-22}"
FPS_DELAY="${FPS_DELAY:-0.14}"
STEPS="${STEPS:-90}"
BASE_HPA="${BASE_HPA:-1013.25}"

(( COLS < 28 )) && COLS=28
(( ROWS < 10 )) && ROWS=10

# Hide cursor and restore terminal cleanly on exit or interrupt.
cleanup() {
  printf '\033[?25h\033[0m\n'
}
trap cleanup EXIT INT TERM
printf '\033[?25l'

# Compile a barometric pressure reading and delta into a geometric mural program
# (self-modifying glyph tuples: x|y|dx|dy|glyph|color|age|max_age) and advance state.
awk -v cols="$COLS" -v rows="$ROWS" -v delay="$FPS_DELAY" \
    -v steps="$STEPS" -v base_hpa="$BASE_HPA" '
function clamp(v, lo, hi) {
  return (v < lo) ? lo : ((v > hi) ? hi : v)
}

# Pick geometric glyph based on pressure regime and mutation phase.
function pick_glyph(hpa, delta, phase,    idx, g) {
  split("◆ ◇ ▲ ▼ ◈ ❖ ⬟ ⬢ ⬡ ✦ ✧ ✚ ⛨ ▣ ▤ ▥ ▦ ▧ ▨ ▩", g, " ")
  if (hpa < 1002) {
    # Low pressure / storm: dense angular & hatched geometry.
    idx = 12 + ((phase + int(hpa)) % 9)
  } else if (hpa < 1016) {
    # Transitional pressure: diamonds, triangles, and stars.
    idx = 1 + ((phase + (delta >= 0 ? 2 : 5)) % 11)
  } else {
    # High pressure / clearing sky: open frames, hexagons, and light stars.
    idx = 1 + ((phase + int(hpa - base_hpa)) % 10)
  }
  return g[clamp(idx, 1, 20)]
}

# Map pressure and clearing state to 256-color ANSI codes.
function pick_color(hpa, clearing, age, max_age) {
  if (clearing > 0.25) {
    # Clearing weather shifts toward pale cyan, silver-blue, and warm gold.
    if (age > max_age * 0.65) return 246
    return (hpa > 1018) ? 222 : 117
  }
  if (hpa < 1002) {
    # Deep storm fronts: indigo, violet, and electric magenta.
    return (age % 2 == 0) ? 99 : 135
  }
  # Moderate shifting pressure: teal, turquoise, and amber.
  return (age % 2 == 0) ? 44 : 178
}

# Compile new geometric instructions whenever barometric pressure shifts significantly.
function compile_mural(hpa, prev_hpa, tick,    delta, abs_d, count, i, x, y, dx, dy, glyph, col, max_age, key) {
  delta = hpa - prev_hpa
  abs_d = (delta < 0) ? -delta : delta

  # Emit a burst of new shapes on notable shifts or periodic atmospheric pulses.
  if (abs_d >= 0.35 || (tick % 7 == 1)) {
    count = int(clamp(2 + abs_d * 5, 2, 9))
    for (i = 0; i < count; i++) {
      # Anchor near lower/left storm zones when pressure drops; drift higher/right as it rises.
      if (delta >= 0) {
        x = int(clamp((cols * 0.20) + ((tick * 13 + i * 19) % int(cols * 0.65 + 1)), 2, cols - 3))
        y = int(clamp(rows - 3 - ((tick * 7 + i * 5) % int(rows * 0.55 + 1)), 2, rows - 2))
        dx = 0.45 + ((i * 17 + tick) % 9) * 0.14
        dy = -0.35 - ((i * 11 + tick) % 7) * 0.11
      } else {
        x = int(clamp((cols * 0.15) + ((tick * 17 + i * 23) % int(cols * 0.70 + 1)), 2, cols - 3))
        y = int(clamp(3 + ((tick * 5 + i * 7) % int(rows * 0.60 + 1)), 2, rows - 2))
        dx = ((i % 3) - 1) * 0.45 + 0.15
        dy = 0.25 + ((i * 7) % 5) * 0.10
      }

      glyph = pick_glyph(hpa, delta, tick + i * 3)
      col = pick_color(hpa, (hpa > base_hpa ? (hpa - base_hpa) / 20.0 : 0), 0, 45)
      max_age = 35 + ((tick * 11 + i * 13) % 30)

      key = ++shape_seq
      sx[key] = x + 0.0
      sy[key] = y + 0.0
      sdx[key] = dx
      sdy[key] = dy
      sglyph[key] = glyph
      scol[key] = col
      sage[key] = 0
      smax[key] = max_age
    }
  }

  # Self-modify existing shapes when a sharp pressure front passes through.
  if (abs_d >= 0.85) {
    for (k in sx) {
      if (((k + tick) % 2) == 0) {
        sglyph[k] = pick_glyph(hpa, delta, tick + k + sage[k])
        if (delta > 0) {
          # Accelerating outward/upward drift as high pressure builds.
          sdx[k] = sdx[k] + 0.22
          sdy[k] = sdy[k] - 0.18
        }
      }
    }
  }
}

# Advance physics and drift shapes off the canvas as weather clears.
function step_mural(hpa, clearing, tick,    k, ix, iy, wind_x, lift_y) {
  # Clearing skies introduce steady easterly/upward drift that sweeps geometry off-edge.
  wind_x = (clearing > 0) ? (0.18 + clearing * 0.65) : 0.04
  lift_y = (clearing > 0) ? (-0.10 - clearing * 0.35) : 0.02

  for (k in sx) {
    sage[k]++
    # Periodically self-mutate glyph form while drifting.
    if ((sage[k] % 9) == 0 && clearing < 0.75) {
      sglyph[k] = pick_glyph(hpa, wind_x, tick + sage[k] + k)
    }

    sx[k] += sdx[k] + wind_x
    sy[k] += sdy[k] + lift_y

    # Slowly dissolve lifespan faster once skies clear.
    if (clearing > 0.3) {
      sage[k] += int(1 + clearing * 2)
    }

    ix = int(sx[k] + 0.5)
    iy = int(sy[k] + 0.5)

    # Drift off-canvas: once outside [1..cols] or [1..rows], retire from active mural.
    if (ix < 1 || ix > cols || iy < 1 || iy > rows || sage[k] >= smax[k]) {
      delete sx[k]
      delete sy[k]
      delete sdx[k]
      delete sdy[k]
      delete sglyph[k]
      delete scol[k]
      delete sage[k]
      delete smax[k]
    }
  }
}

function render_frame(hpa, delta, clearing, tick,    r, c, out, active_count, k, ix, iy, bar_fill, bar_max, b, trend, status) {
  # Clear grid buffers.
  for (r = 1; r <= rows; r++) {
    for (c = 1; c <= cols; c++) {
      grid_ch[r, c] = " "
      grid_fg[r, c] = 0
    }
  }

  active_count = 0
  for (k in sx) {
    ix = int(sx[k] + 0.5)
    iy = int(sy[k] + 0.5)
    if (ix >= 1 && ix <= cols && iy >= 1 && iy <= rows) {
      grid_ch[iy, ix] = sglyph[k]
      grid_fg[iy, ix] = pick_color(hpa, clearing, sage[k], smax[k])
      active_count++
    }
  }

  # Subtle barometric isobar guide lines across the canvas.
  for (r = 1; r <= rows; r++) {
    if ((r % 5) == 0) {
      for (c = 1; c <= cols; c++) {
        if (grid_ch[r, c] == " " && ((c + tick) % 6) == 0) {
          grid_ch[r, c] = "·"
          grid_fg[r, c] = 238
        }
      }
    }
  }

  if (delta > 0.08) trend = "RISING +" sprintf("%.2f", delta)
  else if (delta < -0.08) trend = "FALLING " sprintf("%.2f", delta)
  else trend = "STEADY  " sprintf("%.2f", delta)

  if (hpa < 1002) status = "STORM FRONT"
  else if (clearing > 0.45) status = "CLEARING (DRIFTING OFF)"
  else if (hpa >= base_hpa) status = "HIGH PRESSURE"
  else status = "UNSETTLED"

  bar_max = 16
  bar_fill = int(clamp(((hpa - 985.0) / 45.0) * bar_max, 0, bar_max))
  bar_str = ""
  for (b = 1; b <= bar_max; b++) {
    bar_str = bar_str (b <= bar_fill ? "█" : "░")
  }

  # Move cursor home and draw telemetry header + framed mural.
  out = "\033[H"
  out = out sprintf("\033[1;38;5;117mBAROMETRIC MURAL COMPILER\033[0m  " \
                    "\033[38;5;222m%.2f hPa\033[0m [%s]  " \
                    "\033[38;5;156m%s\033[0m  " \
                    "\033[38;5;250m%-23s glyphs:%-2d\033[0m\033[K\n",
                    hpa, bar_str, trend, status, active_count)

  out = out "┌"
  for (c = 1; c <= cols; c++) out = out "─"
  out = out "┐\033[K\n"

  for (r = 1; r <= rows; r++) {
    out = out "│"
    for (c = 1; c <= cols; c++) {
      if (grid_fg[r, c] > 0) {
        out = out sprintf("\033[38;5;%dm%s\033[0m", grid_fg[r, c], grid_ch[r, c])
      } else {
        out = out grid_ch[r, c]
      }
    }
    out = out "│\033[K\n"
  }

  out = out "└"
  for (c = 1; c <= cols; c++) out = out "─"
  out = out "┘\033[K\n"
  out = out "\033[2;38;5;244mStep %d/%d  |  Set PRESSURE=<hPa> env var for a static reading, or watch the front pass & clear.\033[0m\033[K\n", tick, steps

  printf "%s", out
  fflush("/dev/stdout")
}

BEGIN {
  srand(1337)
  prev_hpa = base_hpa
  shape_seq = 0
  pi = 3.14159265359

  # Clear screen once initially.
  printf "\033[2J\033[H"

  for (t = 1; t <= steps; t++) {
    # Simulate an approaching low-pressure trough followed by a high-pressure clearing ridge,
    # unless a fixed PRESSURE value is supplied via environment.
    if (ENVIRON["PRESSURE"] != "") {
      hpa = ENVIRON["PRESSURE"] + 0.0 + sin(t * 0.25) * 0.4
    } else {
      # t in [1..35]: pressure drops into storm; t in [36..90]: pressure climbs and clears.
      wave = -18.0 * sin(pi * clamp(t / 42.0, 0.0, 1.0)) + 14.0 * clamp((t - 32.0) / 58.0, 0.0, 1.0)
      ripple = 1.3 * sin(t * 0.65)
      hpa = base_hpa + wave + ripple
    }

    delta = hpa - prev_hpa
    clearing = clamp((hpa - base_hpa) / 14.0, 0.0, 1.0)

    compile_mural(hpa, prev_hpa, t)
    step_mural(hpa, clearing, t)
    render_frame(hpa, delta, clearing, t)

    prev_hpa = hpa

    # Pace animation frames using sleep via system().
    cmd = sprintf("sleep %.3f", delay)
    system(cmd)
  }
}
'