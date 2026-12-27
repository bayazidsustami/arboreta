#!/usr/bin/env bash
# Generative Tapestry Engine: weaves barometric pressure & tide harmonics into a
# reversible labyrinth whose walls dissolve/re-knit with live edits to this script.

set -u

COLS="${COLUMNS:-72}"
ROWS="${LINES:-24}"
(( W = (COLS - 2) / 2 ))
(( H = ROWS - 5 ))
(( W < 12 )) && W=12
(( H < 6 )) && H=6

REV=0
LAST_BYTES=0
LAST_MTIME=0

trap 'printf "\033[?25h\033[0m\n"; exit 0' INT TERM EXIT
trap 'REV=$((1 - REV))' USR1
printf "\033[?25l"

# Fetch live barometric pressure (hPa) near Charleston, SC; fall back to harmonic wave.
sample_baro_hpa() {
  local now="$1" raw=""
  if command -v curl >/dev/null 2>&1; then
    raw=$(curl -fsS --max-time 2 \
      "[https://api.open-meteo.com/v1/forecast?latitude=32.7765&longitude=-79.9311&current=surface_pressure](https://api.open-meteo.com/v1/forecast?latitude=32.7765&longitude=-79.9311&current=surface_pressure)" \
      2>/dev/null | awk -F'"surface_pressure":' 'NF>1{split($2,a,","); gsub(/[^0-9.]/,"",a[1]); print a[1]; exit}')
  fi
  if [[ "$raw" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    printf "%s\n" "$raw"
  else
    awk -v t="$now" 'BEGIN{ printf "%.2f\n", 1016.0 + 14.5*sin(t/14400.0) + 4.2*cos(t/3700.0) }'
  fi
}

# Compute semidiurnal (M2 ~12.42h) and diurnal (K1 ~23.93h) ocean tide phase/level.
sample_tide() {
  local now="$1"
  awk -v t="$now" 'BEGIN{
    m2 = sin(2.0 * 3.14159265359 * t / 44714.0);
    k1 = 0.42 * cos(2.0 * 3.14159265359 * t / 86164.0 + 0.7);
    lvl = (m2 + k1) / 1.42;
    printf "%.4f %.4f\n", lvl, (m2 - k1) * 0.5
  }'
}

# Read current byte size and mtime of this source file ($0).
source_stat() {
  local src="${BASH_SOURCE[0]:-$0}"
  if stat -c '%s %Y' "$src" 2>/dev/null; then
    return
  fi
  stat -f '%z %m' "$src" 2>/dev/null || wc -c < "$src" | awk '{print $1 " 0"}'
}

# Render one tapestry frame: baro + tide set harmonic field; byte length sets
# wall permeability (dissolve vs. re-knit); REV flips warp/weft reversal.
render_tapestry() {
  local now="$1" hpa="$2" tide_lvl="$3" tide_shear="$4" bytes="$5" rev="$6"
  awk -v W="$W" -v H="$H" -v t="$now" -v hpa="$hpa" \
      -v tl="$tide_lvl" -v ts="$tide_shear" -v b="$bytes" -v rev="$rev" '
  function fract(x) { return x - int(x) }
  function hash2(x, y, s) {
    v = sin(x * 127.1 + y * 311.7 + s * 74.7) * 43758.5453123
    return fract(v)
  }
  BEGIN {
    pi = 3.14159265359
    # Normalize barometric pressure around 1013.25 hPa into [-1, 1]
    p_norm = (hpa - 1013.25) / 28.0
    if (p_norm > 1.0) p_norm = 1.0
    if (p_norm < -1.0) p_norm = -1.0

    # Source code byte length drives breathing weave phase and wall dissolution threshold
    byte_phase = (b % 997) / 997.0
    byte_mod = ((b * 131) % 360) * pi / 180.0
    # Lower/higher byte-length residuals shift between dissolving openings and re-knitting walls
    knit_tension = 0.50 + 0.32 * sin(b * 0.037 + t * 0.18) + 0.12 * p_norm

    out = "\033[H"
    out = out sprintf("\033[1;38;5;110mTAPESTRY LOOM\033[0m  bytes:\033[1;38;5;222m%d\033[0m  baro:\033[1;38;5;151m%.1fhPa\033[0m  tide:\033[1;38;5;117m%+.2f\033[0m  weave:%s\n",
                  b, hpa, tl, (rev ? "REVERSED(USR1)" : "FORWARD"))

    # Top woven selvedge border
    out = out "\033[38;5;60m+"
    for (x = 0; x < W; x++) out = out "--"
    out = out "+\033[0m\n"

    for (y = 0; y < H; y++) {
      out = out "\033[38;5;60m|\033[0m"
      for (x = 0; x < W; x++) {
        u = x / (W > 1 ? W - 1 : 1)
        v = y / (H > 1 ? H - 1 : 1)
        if (rev) { u = 1.0 - u; v = 1.0 - v }

        # Harmonic standing & traveling waves coupling barometric pressure and ocean tides
        w_tide = sin(u * pi * (3.0 + 2.0 * tl) + t * 0.55 + ts * 4.0)
        w_baro = cos(v * pi * (2.5 + 2.0 * p_norm) - t * 0.35 + byte_mod)
        w_cross = sin((u * 2.1 + v * 1.7) * pi * (1.5 + tl) + byte_phase * 6.28318)

        field = 0.45 * w_tide + 0.35 * w_baro + 0.20 * w_cross
        # Labyrinth wall lattice modulated by source byte length and tide shear
        cell_h = sin(v * pi * H * 0.5 + w_tide * 1.35 + byte_mod * 0.5)
        cell_v = cos(u * pi * W * 0.5 + w_baro * 1.35 - ts * 2.2)
        wall_score = (abs(cell_h) < abs(cell_v)) ? abs(cell_h) : abs(cell_v)
        # Re-knit threshold: smaller score = stronger wall; dissolves when field pushes past tension
        dissolve = 0.24 + 0.22 * (field * 0.5 + 0.5) - 0.14 * (knit_tension - 0.5)
        jitter = (hash2(x, y, int(b / 17)) - 0.5) * 0.08

        if (wall_score + jitter < dissolve * 0.48) {
          # Wall segment: transitions from re-knitting stitches to solid labyrinth walls
          if (wall_score + jitter > dissolve * 0.31) {
            glyph = (rev ? "░" : "▒")
            col = (tl >= 0 ? 74 : 139)
          } else {
            glyph = (rev ? "▓" : "█")
            col = (p_norm >= 0 ? 67 : 103)
          }
        } else {
          # Open labyrinth corridor / woven weft thread
          if ((x + y + (rev ? 1 : 0)) % 2 == 0) {
            glyph = (tl >= 0 ? "·" : "∙")
            col = 242
          } else {
            glyph = (field >= 0 ? " weaving_a" : " weaving_b")
            # Compact single-char directional weft glyph
            if (abs(w_tide) > abs(w_baro)) glyph = (w_tide >= 0 ? "─" : "═")
            else glyph = (w_baro >= 0 ? "│" : "║")
            col = (field >= 0 ? 180 : 146)
          }
        }
        out = out sprintf("\033[38;5;%dm%s \033[0m", col, glyph)
      }
      out = out "\033[38;5;60m|\033[0m\n"
    }

    out = out "\033[38;5;60m+"
    for (x = 0; x < W; x++) out = out "--"
    out = out "+\033[0m\n"
    out = out sprintf("\033[38;5;245mEdit this script to shift byte length (%dB) & re-knit walls · kill -USR1 $$ to reverse · Ctrl-C exit\033[0m\033[K\n", b)
    printf "%s", out
  }'
}

printf "\033[2J"
while true; do
  now=$(date +%s)
  read -r cur_bytes cur_mtime < <(source_stat)
  cur_bytes="${cur_bytes:-0}"
  if [[ "$cur_bytes" != "$LAST_BYTES" || "${cur_mtime:-0}" != "$LAST_MTIME" ]]; then
    LAST_BYTES="$cur_bytes"
    LAST_MTIME="${cur_mtime:-0}"
  fi

  hpa=$(sample_baro_hpa "$now")
  read -r tide_lvl tide_shear < <(sample_tide "$now")
  render_tapestry "$now" "$hpa" "$tide_lvl" "$tide_shear" "$cur_bytes" "$REV"
  sleep 1
done