#!/usr/bin/env bash
# Novel-to-Floorplan Generator: turns chapters of a classical novel into
# interlocking SVG floor plans where room dimensions scale with sentence length
# and corridors/hallways trace dialogue turns across the narrative.
set -euo pipefail

usage() {
  echo "Usage: $0 [-o out_dir] [-w max_width] [-c max_chapters] <novel.txt>" >&2
  exit 1
}

OUT_DIR="./floorplans_out"
MAX_W=1200
MAX_CH=0

while getopts ":o:w:c:h" opt; do
  case "$opt" in
    o) OUT_DIR="$OPTARG" ;;
    w) MAX_W="$OPTARG" ;;
    c) MAX_CH="$OPTARG" ;;
    h|*) usage ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -eq 1 && -f "$1" ]] || usage

INPUT="$1"
mkdir -p "$OUT_DIR"

# Split novel into chapters (falls back to one chapter if none detected) and
# emit an SVG floor plan per chapter using awk.
awk -v out_dir="$OUT_DIR" -v max_w="$MAX_W" -v max_ch="$MAX_CH" '
function esc_xml(s) {
  gsub(/&/, "\\&amp;", s)
  gsub(/</, "\\&lt;", s)
  gsub(/>/, "\\&gt;", s)
  gsub(/"/, "\\&quot;", s)
  return s
}

function flush_chapter() {
  if (ch_idx == 0 || seg_count == 0) return
  if (max_ch > 0 && ch_idx > max_ch) return

  pad = 36
  gap_x = 14
  row_h = 260
  row_gap = 44

  # Pack rooms along a snaking grid so adjacent rooms interlock tightly
  cur_x = pad
  cur_y = pad + 44
  cur_row_max_h = 0
  max_used_x = pad + 520
  dir = 1 # 1 = left-to-right, -1 = right-to-left

  for (i = 1; i <= seg_count; i++) {
    words = seg_words[i]
    # Room width & height scale smoothly with word count in the sentence
    rw = 78 + int(sqrt(words) * 24)
    if (rw > 340) rw = 340
    rh = 68 + int((words % 28) * 3.2)
    if (rh > 175) rh = 175

    if (dir == 1) {
      if (i > 1 && (cur_x + rw + pad) > max_w) {
        cur_y += cur_row_max_h + row_gap
        cur_row_max_h = 0
        dir = -1
        cur_x = (max_w - pad) - rw
      }
      rx = cur_x
      ry = cur_y
      cur_x = rx + rw + gap_x
    } else {
      rx = cur_x
      ry = cur_y
      if (i < seg_count) {
        next_words = seg_words[i + 1]
        next_rw = 78 + int(sqrt(next_words) * 24)
        if (next_rw > 340) next_rw = 340
        if ((rx - gap_x - next_rw) < pad) {
          cur_y += cur_row_max_h + row_gap
          cur_row_max_h = 0
          dir = 1
          cur_x = pad
        } else {
          cur_x = rx - gap_x - next_rw
        }
      }
    }

    room_x[i] = rx
    room_y[i] = ry
    room_w[i] = rw
    room_h[i] = rh
    if (rh > cur_row_max_h) cur_row_max_h = rh
    if (rx + rw + pad > max_used_x) max_used_x = rx + rw + pad
  }

  total_h = cur_y + cur_row_max_h + pad + 24
  total_w = max_used_x
  if (total_w > max_w) total_w = max_w

  fname = sprintf("%s/chapter_%03d.svg", out_dir, ch_idx)
  title_clean = ch_title[ch_idx]
  if (title_clean == "") title_clean = sprintf("Chapter %d", ch_idx)

  printf "<svg xmlns=\"[http://www.w3.org/2000/svg](http://www.w3.org/2000/svg)\" viewBox=\"0 0 %d %d\" width=\"%d\" height=\"%d\">\n", total_w, total_h, total_w, total_h > fname
  printf "<rect width=\"100%%\" height=\"100%%\" fill=\"#f7f3eb\"/>\n" > fname
  # Subtle architectural drafting grid
  printf "<defs><pattern id=\"grid\" width=\"24\" height=\"24\" patternUnits=\"userSpaceOnUse\"><path d=\"M 24 0 L 0 0 0 24\" fill=\"none\" stroke=\"#e6dfd1\" stroke-width=\"0.7\"/></pattern></defs>\n" > fname
  printf "<rect width=\"100%%\" height=\"100%%\" fill=\"url(#grid)\"/>\n" > fname
  printf "<text x=\"%d\" y=\"28\" font-family=\"Georgia, serif\" font-size=\"18\" font-weight=\"bold\" fill=\"#231f20\">%s</text>\n", pad, esc_xml(title_clean) > fname
  printf "<text x=\"%d\" y=\"46\" font-family=\"monospace\" font-size=\"11\" fill=\"#6e655f\">Rooms: %d sentences | Amber hallways: dialogue turns</text>\n", pad, seg_count > fname

  # Draw hallways connecting consecutive rooms; highlight dialogue turns in warm amber
  for (i = 1; i < seg_count; i++) {
    x1 = room_x[i] + room_w[i] / 2
    y1 = room_y[i] + room_h[i] / 2
    x2 = room_x[i + 1] + room_w[i + 1] / 2
    y2 = room_y[i + 1] + room_h[i + 1] / 2
    mx = (x1 + x2) / 2
    is_dlg = (seg_dlg[i] || seg_dlg[i + 1])

    if (is_dlg) {
      # Elbow corridor tracing a dialogue turn
      printf "<polyline points=\"%.1f,%.1f %.1f,%.1f %.1f,%.1f\" fill=\"none\" stroke=\"#d97706\" stroke-width=\"8\" stroke-linejoin=\"round\" opacity=\"0.85\"/>\n", x1, y1, mx, y1, mx, y2 > fname
      printf "<polyline points=\"%.1f,%.1f %.1f,%.1f\" fill=\"none\" stroke=\"#d97706\" stroke-width=\"8\" opacity=\"0.85\"/>\n", mx, y2 > fname
      printf "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#d97706\" stroke-width=\"8\" opacity=\"0.85\"/>\n", mx, y2 > fname
      printf "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#b45309\" stroke-width=\"2\" stroke-dasharray=\"4,3\"/>\n", x1, y1, x2, y2 > fname
    } else {
      # Standard threshold connector
      printf "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#8c8279\" stroke-width=\"4\" stroke-dasharray=\"3,3\"/>\n", x1, y1, x2, y2 > fname
    }
  }

  # Draw each room (sentence) with architectural walls and door swing arc
  for (i = 1; i <= seg_count; i++) {
    rx = room_x[i]; ry = room_y[i]; rw = room_w[i]; rh = room_h[i]
    fill_col = seg_dlg[i] ? "#fef3c7" : "#ffffff"
    stroke_col = seg_dlg[i] ? "#b45309" : "#2c2825"
    tag = seg_dlg[i] ? "DLG" : "NAR"

    printf "<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" fill=\"%s\" stroke=\"%s\" stroke-width=\"2.5\"/>\n", rx, ry, rw, rh, fill_col, stroke_col > fname
    # Inner trim line for architectural depth
    if (rw > 24 && rh > 24) {
      printf "<rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" fill=\"none\" stroke=\"%s\" stroke-width=\"0.6\" opacity=\"0.4\"/>\n", rx + 5, ry + 5, rw - 10, rh - 10, stroke_col > fname
    }
    # Doorway opening + swing arc on bottom wall
    door_w = (rw < 44) ? 10 : 16
    dx = rx + int(rw / 2) - int(door_w / 2)
    dy = ry + rh
    printf "<line x1=\"%d\" y1=\"%d\" x2=\"%d\" y2=\"%d\" stroke=\"%s\" stroke-width=\"3.5\"/>\n", dx, dy, dx + door_w, dy, fill_col > fname
    printf "<path d=\"M %d %d A %d %d 0 0 1 %d %d\" fill=\"none\" stroke=\"%s\" stroke-width=\"0.9\" opacity=\"0.75\"/>\n", dx, dy, door_w, door_w, dx + door_w, dy - door_w, stroke_col > fname

    # Room index, word count, and short snippet
    snip = seg_txt[i]
    gsub(/[ \t\r\n]+/, " ", snip)
    max_chars = int(rw / 7)
    if (max_chars < 6) max_chars = 6
    if (length(snip) > max_chars) snip = substr(snip, 1, max_chars - 1) "…"

    printf "<text x=\"%d\" y=\"%d\" font-family=\"monospace\" font-size=\"10\" font-weight=\"bold\" fill=\"%s\">#%d [%s %dw]</text>\n", rx + 9, ry + 17, stroke_col, i, tag, seg_words[i] > fname
    printf "<text x=\"%d\" y=\"%d\" font-family=\"Georgia, serif\" font-size=\"10\" fill=\"#3f3a36\">%s</text>\n", rx + 9, ry + 33, esc_xml(snip) > fname
  }

  printf "</svg>\n" > fname
  close(fname)
}

function reset_chapter() {
  delete seg_txt
  delete seg_words
  delete seg_dlg
  delete room_x
  delete room_y
  delete room_w
  delete room_h
  seg_count = 0
  buf = ""
}

function commit_sentence(s) {
  gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", s)
  if (s == "") return
  n = split(s, warr, /[ \t\r\n]+/)
  wcnt = 0
  for (k = 1; k <= n; k++) {
    if (warr[k] ~ /[A-Za-z0-9]/) wcnt++
  }
  if (wcnt == 0) return
  seg_count++
  seg_txt[seg_count] = s
  seg_words[seg_count] = wcnt
  # Detect dialogue turns via straight or curly quotes or em-dash dialogue starters
  seg_dlg[seg_count] = (s ~ /["\x27\x93\x94\x91\x92]|^[ \t]*—/) ? 1 : 0
}

BEGIN {
  ch_idx = 0
  reset_chapter()
}

{
  line = $0
  gsub(/\r$/, "", line)
  # Detect common classical novel chapter headers
  if (line ~ /^[ \t]*(CHAPTER|Chapter|BOOK|Book|PART|Part|VOLUME|Volume)[ \t]+[0-9IVXLCDMivxlcdm]+/) {
    if (buf != "") { commit_sentence(buf); buf = "" }
    flush_chapter()
    ch_idx++
    reset_chapter()
    gsub(/^[ \t]+|[ \t]+$/, "", line)
    ch_title[ch_idx] = line
    next
  }

  if (ch_idx == 0) {
    ch_idx = 1
    ch_title[1] = "Chapter 1"
  }

  # Split on sentence-ending punctuation while keeping sentences intact
  n = split(line, parts, /([.!?]+["\x27\x93\x94\x91\x92)?\]]*)[ \t]+/)
  if (n <= 1) {
    buf = (buf == "") ? line : (buf " " line)
  } else {
    for (p = 1; p < n; p++) {
      buf = (buf == "") ? parts[p] : (buf " " parts[p])
      commit_sentence(buf)
      buf = ""
    }
    if (parts[n] != "") {
      buf = parts[n]
    }
  }
}

END {
  if (buf != "") commit_sentence(buf)
  flush_chapter()
}
' "$INPUT"

echo "Generated SVG floor plans in: $OUT_DIR"