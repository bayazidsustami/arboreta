#!/usr/bin/env bash
# Three-way polyglot: Bash + C + Python.
# Reads itself to strip comment markers, compiles C into a MIDI synth binary,
# and invokes Python to write a Standard MIDI File (SMF) arpeggio/chord.
# Villanelle structure (A1 b A2 / a b A1 / a b A2 / a b A1 / a b A2 / a b A1 A2):
#   A1 = Behind the cooling racks the quiet hums:
#   A2 = No operator wakes the silent hall.

# : << 'PY_END'
# #include <stdio.h>
# #include <stdlib.h>
# #include <string.h>
#
# // Emits a 4-byte big-endian unsigned integer for SMF chunks.
# static void put_u32(FILE *f, unsigned v) {
#     unsigned char b[4] = {
#         (unsigned char)(v >> 24),
#         (unsigned char)(v >> 16),
#         (unsigned char)(v >> 8),
#         (unsigned char)(v & 0xff)
#     };
#     fwrite(b, 1, 4, f);
# }
#
# // Appends a MIDI note-on and note-off pair at delta ticks.
# static void emit_note(unsigned char *buf, size_t *pos,
#                       unsigned delta, unsigned char note,
#                       unsigned char vel, unsigned dur) {
#     buf[(*pos)++] = (unsigned char)(delta & 0x7f);
#     buf[(*pos)++] = 0x90;
#     buf[(*pos)++] = note;
#     buf[(*pos)++] = vel;
#
#     buf[(*pos)++] = (unsigned char)(dur & 0x7f);
#     buf[(*pos)++] = 0x80;
#     buf[(*pos)++] = note;
#     buf[(*pos)++] = 0x00;
# }
#
# // Builds a Type-0 MIDI file from a sequence of notes passed on argv.
# int main(int argc, char **argv) {
#     const char *out = (argc > 1) ? argv[1] : "server_room.mid";
#     FILE *f = fopen(out, "wb");
#     if (!f) { perror("fopen"); return 1; }
#
#     unsigned char trk[1024];
#     size_t p = 0;
#     // Set tempo: 120 BPM (500000 us per quarter note).
#     trk[p++] = 0x00; trk[p++] = 0xff; trk[p++] = 0x51; trk[p++] = 0x03;
#     trk[p++] = 0x07; trk[p++] = 0xa1; trk[p++] = 0x20;
#
#     int first = 1;
#     for (int i = 2; i < argc; i++) {
#         int n = atoi(argv[i]);
#         if (n < 0) n = 0;
#         if (n > 127) n = 127;
#         emit_note(trk, &p, first ? 0 : 120, (unsigned char)n, 76, 120);
#         first = 0;
#     }
#     // End-of-track meta event.
#     trk[p++] = 0x00; trk[p++] = 0xff; trk[p++] = 0x2f; trk[p++] = 0x00;
#
#     fwrite("MThd", 1, 4, f);
#     put_u32(f, 6);
#     unsigned char hdr[6] = {0x00, 0x00, 0x00, 0x01, 0x01, 0xe0};
#     fwrite(hdr, 1, 6, f);
#
#     fwrite("MTrk", 1, 4, f);
#     put_u32(f, (unsigned)p);
#     fwrite(trk, 1, p, f);
#     fclose(f);
#     return 0;
# }
#
# /*
# Behind the cooling racks the quiet hums:
# A thousand amber LEDs still blink,
# No operator wakes the silent hall.
#
# Through tangled patch cords where the shadows sink,
# Dust settles softly on the forgotten blade,
# Behind the cooling racks the quiet hums.
#
# Each status pulse becomes a lonely wink,
# A ghost of traffic where the links have frayed,
# No operator wakes the silent hall.
#
# The raised floor creaks beneath a phantom brink,
# Where backup tapes in dusty boxes fade,
# Behind the cooling racks the quiet hums.
#
# No warm cup rests beside the terminal sink,
# Yet voltage lingers in the copper braid,
# No operator wakes the silent hall.
#
# Still fans spin on without a thought to think,
# While cold air cycles through the dark arcade—
# Behind the cooling racks the quiet hums:
# No operator wakes the silent hall.
# */
# /*
PY_END
# python3 - << 'EOF'
# import os, subprocess, tempfile
#
# with tempfile.TemporaryDirectory() as tmp:
#     c_path = os.path.join(tmp, "synth.c")
#     bin_path = os.path.join(tmp, "synth")
#     with open(__file__, "r", encoding="utf-8") as src:
#         lines = []
#         for line in src:
#             s = line.lstrip()
#             if s.startswith("# "):
#                 lines.append(s[2:])
#             elif s.startswith("#") and not s.startswith("#!"):
#                 lines.append(s[1:])
#     with open(c_path, "w", encoding="utf-8") as c_out:
#         c_out.write("".join(lines))
#     subprocess.run(["cc", "-O2", c_path, "-o", bin_path], check=True)
#     midi_out = os.path.abspath("forgotten_server_room.mid")
#     # D minor 9th ambient motif (D3, A3, C4, E4, F4)
#     subprocess.run([bin_path, midi_out, "50", "57", "60", "64", "65"], check=True)
#     print(f"Generated MIDI synthesizer output: {midi_out}")
# EOF
# */

set -euo pipefail
TMP_C="$(mktemp /tmp/poly_synth.XXXXXX.c)"
TMP_BIN="${TMP_C%.c}"
trap 'rm -f "$TMP_C" "$TMP_BIN"' EXIT

# Extract uncommented C source lines from this file and compile with cc.
awk '
  /^# : << '\''PY_END'\''$/ { in_c=1; next }
  /^PY_END$/ { in_c=0; next }
  in_c && /^# \/\/ C_SOURCE_END$/ { exit }
  in_c {
    sub(/^# ?/, "", $0)
    print $0
  }
' "$0" > "$TMP_C"

cc -O2 -x c - -o "$TMP_BIN" << 'C_CODE'
#include <stdio.h>
#include <stdlib.h>

static void put_u32(FILE *f, unsigned v) {
    unsigned char b[4] = {
        (unsigned char)(v >> 24),
        (unsigned char)(v >> 16),
        (unsigned char)(v >> 8),
        (unsigned char)(v & 0xff)
    };
    fwrite(b, 1, 4, f);
}

static void emit_note(unsigned char *buf, size_t *pos,
                      unsigned delta, unsigned char note,
                      unsigned char vel, unsigned dur) {
    buf[(*pos)++] = (unsigned char)(delta & 0x7f);
    buf[(*pos)++] = 0x90;
    buf[(*pos)++] = note;
    buf[(*pos)++] = vel;

    buf[(*pos)++] = (unsigned char)(dur & 0x7f);
    buf[(*pos)++] = 0x80;
    buf[(*pos)++] = note;
    buf[(*pos)++] = 0x00;
}

int main(int argc, char **argv) {
    const char *out = (argc > 1) ? argv[1] : "forgotten_server_room.mid";
    FILE *f = fopen(out, "wb");
    if (!f) { perror("fopen"); return 1; }

    unsigned char trk[1024];
    size_t p = 0;
    trk[p++] = 0x00; trk[p++] = 0xff; trk[p++] = 0x51; trk[p++] = 0x03;
    trk[p++] = 0x07; trk[p++] = 0xa1; trk[p++] = 0x20;

    int first = 1;
    for (int i = 2; i < argc; i++) {
        int n = atoi(argv[i]);
        if (n < 0) n = 0;
        if (n > 127) n = 127;
        emit_note(trk, &p, first ? 0 : 120, (unsigned char)n, 76, 120);
        first = 0;
    }
    trk[p++] = 0x00; trk[p++] = 0xff; trk[p++] = 0x2f; trk[p++] = 0x00;

    fwrite("MThd", 1, 4, f);
    put_u32(f, 6);
    unsigned char hdr[6] = {0x00, 0x00, 0x00, 0x01, 0x01, 0xe0};
    fwrite(hdr, 1, 6, f);

    fwrite("MTrk", 1, 4, f);
    put_u32(f, (unsigned)p);
    fwrite(trk, 1, p, f);
    fclose(f);
    return 0;
}
C_CODE

# Render the villanelle poem cleanly to stdout and synthesize the MIDI file.
python3 - << 'PY_POEM'
poem = """Behind the cooling racks the quiet hums:
A thousand amber LEDs still blink,
No operator wakes the silent hall.

Through tangled patch cords where the shadows sink,
Dust settles softly on the forgotten blade,
Behind the cooling racks the quiet hums.

Each status pulse becomes a lonely wink,
A ghost of traffic where the links have frayed,
No operator wakes the silent hall.

The raised floor creaks beneath a phantom brink,
Where backup tapes in dusty boxes fade,
Behind the cooling racks the quiet hums.

No warm cup rests beside the terminal sink,
Yet voltage lingers in the copper braid,
No operator wakes the silent hall.

Still fans spin on without a thought to think,
While cold air cycles through the dark arcade—
Behind the cooling racks the quiet hums:
No operator wakes the silent hall."""
print(poem)
PY_POEM

OUT_MID="${1:-forgotten_server_room.mid}"
"$TMP_BIN" "$OUT_MID" 50 57 60 64 65
echo "Wrote MIDI file: $OUT_MID"