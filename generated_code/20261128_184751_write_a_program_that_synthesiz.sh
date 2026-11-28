#!/usr/bin/env bash
# Network jitter visual tapestry + prime-interval musical silence synthesizer.
# Measures ICMP latency deltas from ping, maps jitter to 24-bit ANSI art & pitch,
# and punctuates notes with silence durations equal to prime numbers (in 25ms ticks).

set -u

TARGET="${1:-1.1.1.1}"
TICK_SEC="0.025" # Base unit (25ms) for prime-numbered silence durations
COLS="${COLUMNS:-80}"

# Clean cursor and restore terminal state on exit
cleanup() {
  printf '\033[?25h\033[0m\n'
}
trap cleanup EXIT INT TERM
printf '\033[?25l'

# Precompute first 64 prime numbers for silence punctuation
PRIMES=(
  2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53
  59 61 67 71 73 79 83 89 97 101 103 107 109 113 127 131
  137 139 149 151 157 163 167 173 179 181 191 193 197 199 211 223
  227 229 233 239 241 251 257 263 269 271 277 281 283 293 307 311
)

# Pentatonic frequencies (Hz) for consonant jitter-driven melodies
NOTES=(261.63 293.66 329.63 392.00 440.00 523.25 587.33 659.25 783.99 880.00)
GLYPHS=(' ' '.' ':' '-' '=' '+' '*' '#' '%' '@')

# Detect an available audio player for raw 8kHz mono 8-bit unsigned PCM
AUDIO_CMD=""
if command -v aplay >/dev/null 2>&1; then
  AUDIO_CMD="aplay -q -f U8 -r 8000 -c 1"
elif command -v paplay >/dev/null 2>&1; then
  AUDIO_CMD="paplay --raw --format=u8 --rate=8000 --channels=1"
elif command -v ffplay >/dev/null 2>&1; then
  AUDIO_CMD="ffplay -nodisp -autoexit -loglevel quiet -f u8 -ar 8000 -ac 1 -"
fi

# Emit a short sine-like tone at `freq` Hz for `dur` seconds if audio output exists
play_note() {
  local freq="$1"
  local dur="$2"
  [[ -z "$AUDIO_CMD" ]] && return 0

  awk -v f="$freq" -v d="$dur" '
    BEGIN {
      sr = 8000
      n = int(sr * d)
      for (i = 0; i < n; i++) {
        # Smooth attack/decay envelope to avoid clicks
        env = sin(3.14159265 * i / n)
        val = int(128 + 90 * env * sin(2 * 3.14159265 * f * i / sr))
        printf "%c", val
      }
    }
  ' | $AUDIO_CMD >/dev/null 2>&1 &
}

# Pause for a prime number of ticks (`prime * TICK_SEC`) as musical punctuation
rest_prime_ticks() {
  local prime_idx="$1"
  local p="${PRIMES[$((prime_idx % ${#PRIMES[@]}))]}"
  local pause_sec
  pause_sec=$(awk -v p="$p" -v t="$TICK_SEC" 'BEGIN { printf "%.4f", p * t }')
  sleep "$pause_sec"
  printf '%s' "$p"
}

prev_rtt=""
step=0

# Stream ping replies and synthesize visual weave + sound + prime silences
while IFS= read -r line; do
  rtt=$(printf '%s\n' "$line" | awk -F'time=' '/time=/{split($2, a, " "); print a[1]}')
  [[ -z "$rtt" ]] && continue

  if [[ -z "$prev_rtt" ]]; then
    prev_rtt="$rtt"
    continue
  fi

  # Compute absolute latency jitter (ms) and derive visual/musical parameters
  read -r jitter note_idx glyph_idx r g b note_dur prime_i < <(
    awk -v cur="$rtt" -v prev="$prev_rtt" -v s="$step" \
        -v n_notes="${#NOTES[@]}" -v n_glyphs="${#GLYPHS[@]}" -v n_primes="${#PRIMES[@]}" '
      BEGIN {
        j = cur - prev
        if (j < 0) j = -j
        # Clamp jitter into an expressive working window (0..40ms)
        norm = j / 40.0
        if (norm > 1.0) norm = 1.0

        note_i = int(norm * (n_notes - 1)) % n_notes
        glyph_i = int(((sin(s * 0.37) + 1) * 0.5 + norm) * 0.5 * (n_glyphs - 1)) % n_glyphs

        # Shifting 24-bit tapestry RGB palette driven by jitter + phase
        r = int(40 + 215 * ((sin(s * 0.13 + norm * 4.0) + 1) * 0.5))
        g = int(40 + 215 * ((sin(s * 0.19 + 2.1 + j * 0.15) + 1) * 0.5))
        b = int(60 + 195 * ((cos(s * 0.11 + norm * 6.0) + 1) * 0.5))

        dur = 0.08 + norm * 0.18
        p_i = int(norm * (n_primes - 1) + s) % n_primes

        printf "%.2f %d %d %d %d %d %.3f %d\n", j, note_i, glyph_i, r, g, b, dur, p_i
      }
    '
  )

  freq="${NOTES[$note_idx]}"
  glyph="${GLYPHS[$glyph_idx]}"
  width=$((COLS > 28 ? COLS - 26 : 40))

  # Render a horizontal row of the shifting visual tapestry
  row=$(
    awk -v w="$width" -v g="$glyph" -v r="$r" -v g_col="$g" -v b="$b" -v s="$step" '
      BEGIN {
        out = ""
        for (x = 0; x < w; x++) {
          wave = sin((x * 0.14) + (s * 0.25)) * cos((x * 0.05) - (s * 0.12))
          cr = int(r * (0.55 + 0.45 * wave))
          cg = int(g_col * (0.55 + 0.45 * sin(x * 0.09 + s * 0.2)))
          cb = int(b * (0.55 + 0.45 * cos(x * 0.07 - s * 0.17)))
          if (cr < 0) cr = 0; if (cr > 255) cr = 255
          if (cg < 0) cg = 0; if (cg > 255) cg = 255
          if (cb < 0) cb = 0; if (cb > 255) cb = 255
          out = out sprintf("\033[38;2;%d;%d;%dm%s", cr, cg, cb, g)
        }
        printf "%s\033[0m", out
      }
    '
  )

  play_note "$freq" "$note_dur"
  printf '\033[38;5;244m[%05.2fms %6.1fHz]\033[0m %s \033[38;5;221m·' "$jitter" "$freq" "$row"
  p_used=$(rest_prime_ticks "$prime_i")
  printf 'p=%s·\033[0m\n' "$p_used"

  prev_rtt="$rtt"
  step=$((step + 1))
done < <(ping -i 0.2 "$TARGET" 2>/dev/null)