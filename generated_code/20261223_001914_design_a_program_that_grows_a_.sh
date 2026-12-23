#!/usr/bin/env bash
set -u

# Procedural botanical tapestry driven by live local barometric pressure shifts
# and wind gust harmonic ratios (using curl + awk/bc with graceful synthetic fallback).

LAT="${LAT:-41.5868}"
LON="${LON:-93.6250}"
POLL_INTERVAL="${POLL_INTERVAL:-4}"
MAX_LEAVES="${MAX_LEAVES:-140}"

# ANSI truecolor helpers for lush botanical tones and cursor placement
move_to() { printf "\033[%d;%dH" "$1" "$2"; }
fg_rgb()   { printf "\033[38;2;%d;%d;%dm" "$1" "$2" "$3"; }
reset_sgr(){ printf "\033[0m"; }

# Fetch live surface pressure (hPa) and wind gusts (km/h) from Open-Meteo;
# fall back to smooth deterministic waves if offline so the tapestry still grows.
fetch_atmosphere() {
  local tick="$1"
  local raw="" pressure="" gust=""
  if command -v curl >/dev/null 2>&1; then
    raw=$(curl -fsS --max-time 3 \
      "[https://api.open-meteo.com/v1/forecast?latitude=$](https://api.open-meteo.com/v1/forecast?latitude=$){LAT}&longitude=${LON}&current=surface_pressure,wind_gusts_10m" 2>/dev/null || true)
  fi
  if [[ -n "$raw" ]]; then
    pressure=$(printf '%s' "$raw" | awk -F'"surface_pressure":' 'NF>1{split($2,a,/[,}]/); print a[1]+0}')
    gust=$(printf '%s' "$raw" | awk -F'"wind_gusts_10m":' 'NF>1{split($2,a,/[,}]/); print a[1]+0}')
  fi
  if [[ -z "$pressure" || "$pressure" == "0" ]]; then
    pressure=$(awk -v t="$tick" 'BEGIN{printf "%.2f", 1013.25 + 6.5*sin(t*0.07) + 1.8*cos(t*0.19)}')
  fi
  if [[ -z "$gust" ]]; then
    gust=$(awk -v t="$tick" 'BEGIN{g = 12.0 + 7.5*sin(t*0.13) + 4.2*cos(t*0.29); if (g<1.0) g=1.0; printf "%.2f", g}')
  fi
  printf "%s %s\n" "$pressure" "$gust"
}

# Check whether normalized pressure shift and wind gust form a clean harmonic ratio
# (1:1 unison, 5:4 major third, 4:3 fourth, 3:2 fifth, 5:3 major sixth, 2:1 octave).
harmonic_match() {
  local p="$1" prev_p="$2" g="$3"
  awk -v p="$p" -v pp="$prev_p" -v g="$g" '
    BEGIN {
      dp = p - pp;
      if (dp < 0) dp = -dp;
      # Amplify micro-shifts (in hPa) into a gentle harmonic oscillator scale
      f1 = 1.0 + (dp * 25.0);
      if (f1 > 4.0) f1 = 4.0;
      f2 = g / 10.0;
      if (f2 <= 0.05) f2 = 0.1;

      ratio = f1 / f2;
      if (ratio < 1.0) ratio = 1.0 / ratio;

      split("1.0 1.25 1.333333 1.5 1.666667 2.0", targets, " ");
      split("1:1 5:4 4:3 3:2 5:3 2:1", names, " ");
      best_tol = 0.065;
      best_name = "";
      for (i = 1; i <= 6; i++) {
        diff = ratio - targets[i];
        if (diff < 0) diff = -diff;
        if (diff <= best_tol) {
          best_tol = diff;
          best_name = names[i];
        }
      }
      if (best_name != "") {
        printf "1 %s %.3f\n", best_name, ratio;
      } else {
        printf "0 none %.3f\n", ratio;
      }
    }'
}

# Unfurl a single leaf glyph at (row, col) with hue shifted by harmonic interval
unfurl_leaf() {
  local r="$1" c="$2" ratio_val="$3" phase="$4"
  local glyphs=("." "," "v" "Y" "♣" "❀")
  local g="${glyphs[$phase]}"
  local rgb
  rgb=$(awk -v rv="$ratio_val" -v ph="$phase" '
    BEGIN {
      h = (rv * 120.0 + ph * 18.0) / 60.0;
      c = 0.72;
      x = c * (1.0 - ((h % 2.0) - 1.0 < 0 ? -((h % 2.0) - 1.0) : ((h % 2.0) - 1.0)));
      m = 0.22;
      if      (h < 1) { r1=c; g1=x; b1=0; }
      else if (h < 2) { r1=x; g1=c; b1=0; }
      else if (h < 3) { r1=0; g1=c; b1=x; }
      else if (h < 4) { r1=0; g1=x; b1=c; }
      else if (h < 5) { r1=x; g1=0; b1=c; }
      else            { r1=c; g1=0; b1=x; }
      printf "%d %d %d\n", int((r1+m)*255), int((g1+m)*255), int((b1+m)*255);
    }')
  local cr cg cb
  read -r cr cg cb <<< "$rgb"
  move_to "$r" "$c"
  fg_rgb "$cr" "$cg" "$cb"
  printf "%s" "$g"
  reset_sgr
}

cleanup() {
  reset_sgr
  printf "\033[?25h"
  move_to "${LINES:-24}" 1
  printf "\n"
}
trap cleanup EXIT INT TERM

printf "\033[2J\033[?25l"

rows="${LINES:-24}"
cols="${COLUMNS:-80}"
(( rows < 12 )) && rows=24
(( cols < 30 )) && cols=80

# Seed central woody stem from bottom center upward
stem_col=$(( cols / 2 ))
stem_top=$(( rows / 4 + 2 ))
for (( r = rows - 2; r >= stem_top; r-- )); do
  jitter=$(( (RANDOM % 3) - 1 ))
  stem_col=$(( stem_col + jitter ))
  (( stem_col < 6 )) && stem_col=6
  (( stem_col > cols - 6 )) && stem_col=$(( cols - 6 ))
  move_to "$r" "$stem_col"
  fg_rgb 118 82 54
  printf "|"
done
reset_sgr

# Precompute candidate leaf anchor slots around the stem using golden-angle drift
declare -a slot_r slot_c slot_phase
for (( i = 0; i < MAX_LEAVES; i++ )); do
  t_norm=$(awk -v i="$i" -v n="$MAX_LEAVES" 'BEGIN{printf "%.4f", i/n}')
  sr=$(awk -v r_bot="$((rows - 3))" -v r_top="$((stem_top + 1))" -v t="$t_norm" \
    'BEGIN{printf "%d", r_bot - t*(r_bot - r_top)}')
  side=$(awk -v i="$i" 'BEGIN{print (sin(i*2.39996) >= 0) ? 1 : -1}')
  reach=$(awk -v i="$i" -v maxc="$((cols / 2 - 4))" \
    'BEGIN{w = ((i * 7) % 14) + 2; if (w > maxc) w = maxc; printf "%d", w}')
  sc=$(( stem_col + side * reach ))
  (( sc < 2 )) && sc=2
  (( sc > cols - 1 )) && sc=$(( cols - 1 ))
  slot_r[i]="$sr"
  slot_c[i]="$sc"
  slot_phase[i]=0
done

tick=0
prev_p=""
unfurled_count=0
status_line="Awaiting barometric shift & gust harmonic alignment..."

while (( unfurled_count < MAX_LEAVES )); do
  ((tick++))
  read -r p g < <(fetch_atmosphere "$tick")
  [[ -z "$prev_p" ]] && prev_p="$p"

  read -r aligned ratio_name ratio_val < <(harmonic_match "$p" "$prev_p" "$g")
  prev_p="$p"

  if [[ "$aligned" == "1" ]]; then
    # Advance an existing unfurling leaf or open a new leaf bud
    idx=$(( unfurled_count % MAX_LEAVES ))
    # Pick earliest incomplete leaf slot
    for (( k = 0; k < MAX_LEAVES; k++ )); do
      if (( slot_phase[k] < 5 )); then
        idx="$k"
        break
      fi
    done
    (( slot_phase[idx]++ ))
    unfurl_leaf "${slot_r[idx]}" "${slot_c[idx]}" "$ratio_val" "${slot_phase[idx]}"
    (( slot_phase[idx] == 5 )) && ((unfurled_count++))
    status_line="HARMONIC ${ratio_name} (ratio ${ratio_val}) | P=${p}hPa Gust=${g}km/h | Leaves=${unfurled_count}/${MAX_LEAVES}"
  else
    status_line="Dormant bud (ratio ${ratio_val})    | P=${p}hPa Gust=${g}km/h | Leaves=${unfurled_count}/${MAX_LEAVES}"
  fi

  move_to 1 1
  printf "\033[K"
  fg_rgb 150 185 160
  printf "%.*s" "$((cols - 1))" "$status_line"
  reset_sgr

  sleep "$POLL_INTERVAL"
done