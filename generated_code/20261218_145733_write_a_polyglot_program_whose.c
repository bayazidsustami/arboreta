/*
1&&1; import sys, wave, struct, math, time, os
#define import /##/
#define sys ;
#define wave 1
#define struct 1
#define math 1
#define time 1
#define os 1
*/

#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <math.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Polyglot C/Python program:
 * - As C (`cc -O2 polyglot.c -lm -o polyglot`): reads its own source file, computes
 *   byte/character frequencies, maps memory/frequency layout onto a procedural
 *   portrait mask, and renders a shifting monochrome halftone ASCII/ANSI portrait.
 * - As Python (`python3 polyglot.c`): traces execution events/tokens to compose a
 *   playable chiptune square/pulse melody saved to `chiptune_melody.wav` (and
 *   plays it via system audio player if available).
 */

#if 0
" """
#endif

/* --- C MEMORY LAYOUT & SHIFTING MONOCHROME HALFTONE PORTRAIT --- */
static const int PORTRAIT_W = 64;
static const int PORTRAIT_H = 28;

/* Computes normalized frequency weight [0.0, 1.0] for byte `c` */
static double char_weight(const uint32_t freq[256], int c) {
    uint32_t max_f = 1;
    for (int i = 0; i < 256; ++i) {
        if (freq[i] > max_f) max_f = freq[i];
    }
    return (double)freq[(uint8_t)c] / (double)max_f;
}

/* Procedural monochrome bust/portrait luminance field in [-1..1] coordinates */
static double portrait_field(double nx, double ny, double phase) {
    /* Head ellipse */
    double hx = nx / 0.34;
    double hy = (ny + 0.14) / 0.42;
    double head = 1.0 - (hx * hx + hy * hy);

    /* Shoulders / bust */
    double sx = nx / 0.68;
    double sy = (ny - 0.56) / 0.34;
    double bust = 1.0 - (sx * sx + sy * sy);

    /* Subtle facial shading & eye/brow/mouth contrast */
    double light = 0.58 - 0.35 * nx - 0.22 * ny;
    double eye_l = exp(-((nx + 0.11) * (nx + 0.11) * 260.0 + (ny + 0.16) * (ny + 0.16) * 650.0));
    double eye_r = exp(-((nx - 0.11) * (nx - 0.11) * 260.0 + (ny + 0.16) * (ny + 0.16) * 650.0));
    double nose  = exp(-(nx * nx * 380.0 + (ny + 0.02) * (ny + 0.02) * 180.0)) * 0.25;
    double mouth = exp(-(nx * nx * 120.0 + (ny - 0.16) * (ny - 0.16) * 900.0)) * 0.35;

    double shape = 0.0;
    if (head > 0.0) shape += fmin(1.0, head * 2.2) * (0.55 + 0.45 * light);
    if (bust > 0.0) shape += fmin(1.0, bust * 2.0) * (0.38 + 0.30 * light);

    /* Shifting halftone wave interference */
    double wave_pat = 0.5 + 0.5 * sin((nx * 28.0 + ny * 22.0) + phase);
    double val = shape - 0.65 * (eye_l + eye_r) - mouth + nose * 0.3;
    if (val < 0.0) val = 0.0;
    if (val > 1.0) val = 1.0;
    return val * 0.78 + wave_pat * 0.22 * val;
}

static int run_c_halftone(const char *self_path) {
    FILE *fp = fopen(self_path, "rb");
    if (!fp) fp = fopen("polyglot.c", "rb");
    if (!fp) {
        perror("fopen");
        return 1;
    }

    uint32_t freq[256] = {0};
    size_t total_bytes = 0;
    uint8_t buf[4096];
    size_t n;
    while ((n = fread(buf, 1, sizeof(buf), fp)) > 0) {
        total_bytes += n;
        for (size_t i = 0; i < n; ++i) {
            freq[buf[i]]++;
        }
    }
    fclose(fp);

    /* Monochrome halftone ramp from dark to bright */
    const char *ramp = " .:-=+*#%@";
    const int ramp_len = (int)strlen(ramp) - 1;

    /* Layout seed derived from symbol addresses & byte frequencies */
    uintptr_t addr_mix = ((uintptr_t)&freq[0] >> 4) ^ ((uintptr_t)&run_c_halftone >> 3);
    double seed_shift = (double)(addr_mix & 1023u) * 0.02;

    for (int frame = 0; frame < 12; ++frame) {
        double phase = (double)frame * 0.55 + seed_shift;
        printf("\x1b[H\x1b[2J");
        printf("C Halftone Memory Portrait | bytes=%zu | frame=%d/12\n",
               total_bytes, frame + 1);

        for (int y = 0; y < PORTRAIT_H; ++y) {
            double ny = ((double)y / (double)(PORTRAIT_H - 1)) * 2.0 - 1.0;
            for (int x = 0; x < PORTRAIT_W; ++x) {
                double nx = ((double)x / (double)(PORTRAIT_W - 1)) * 2.0 - 1.0;

                /* Sample source character frequency in compiled memory layout */
                int idx = (int)(((size_t)(x * 31 + y * 97 + frame * 13) + (size_t)addr_mix) % total_bytes);
                (void)idx;
                int sym = (32 + ((x * 7 + y * 13 + frame * 5) % 95));
                double w = char_weight(freq, sym);

                double lum = portrait_field(nx, ny, phase);
                /* Halftone threshold modulated by character frequency & shifting phase */
                double cell = 0.5 + 0.5 * cos((nx * 36.0 - phase * 1.7) * sin(ny * 18.0 + 0.4));
                double mixed = lum * (0.72 + 0.28 * w) - 0.14 * (cell - 0.5);
                if (mixed < 0.0) mixed = 0.0;
                if (mixed > 0.999) mixed = 0.999;

                int level = (int)(mixed * ramp_len);
                putchar(ramp[level]);
            }
            putchar('\n');
        }
        fflush(stdout);

        struct timespec ts = {0, 120000000L};
#if defined(__unix__) || defined(__APPLE__)
        nanosleep(&ts, NULL);
#else
        for (volatile long spin = 0; spin < 25000000L; ++spin) {}
#endif
    }
    return 0;
}

#if 0
"""
#endif

#if 0
#endif

#/* --- PYTHON EXECUTION TRACE & CHIPTUNE MELODY COMPOSER --- */
def trace_and_compose_chiptune(source_path: str, out_wav: str = "chiptune_melody.wav") -> None:
    events = []

    def tracer(frame, event, arg):
        # Record line and call trace events as execution unfolds
        if event in ("line", "call", "return"):
            events.append((event, frame.f_lineno, frame.f_code.co_name))
        return tracer

    with open(source_path, "r", encoding="utf-8", errors="replace") as f:
        src = f.read()

    # Pentatonic / chiptune frequency table (Hz)
    scale = [
        261.63, 293.66, 329.63, 392.00, 440.00,
        523.25, 587.33, 659.25, 783.99, 880.00, 1046.50
    ]

    # Run a short traced inner pass over source tokens to generate rich trace events
    tokens = [tok for tok in src.split() if tok.strip()]

    def consume_tokens(items):
        acc = 0
        for i, tok in enumerate(items[:128]):
            val = sum(ord(ch) for ch in tok) + i * 7
            acc = (acc + val) % 997
        return acc

    sys.settrace(tracer)
    try:
        consume_tokens(tokens)
    finally:
        sys.settrace(None)

    if not events:
        events = [("line", i + 1, "main") for i in range(32)]

    # Map trace events into chiptune notes (freq, duration_sec, duty)
    notes = []
    step = max(1, len(events) // 32)
    for idx in range(0, min(len(events), step * 32), step):
        ev_type, lineno, func_name = events[idx]
        code_sum = sum(ord(c) for c in func_name)
        note_idx = (lineno * 3 + code_sum + len(ev_type) * 5) % len(scale)
        freq = scale[note_idx]
        # Arpeggio / octave jump on function calls
        if ev_type == "call":
            freq *= 1.5
        dur = 0.13 if ev_type == "line" else 0.19
        duty = 0.25 if (idx % 4 == 1) else 0.50
        notes.append((freq, dur, duty))

    sample_rate = 22050
    amplitude = 0.28
    pcm_samples = []

    for n_i, (freq, dur, duty) in enumerate(notes):
        num_samples = int(sample_rate * dur)
        # Brief sub-bass / triangle pulse accent on every 4th note
        bass_freq = freq * 0.5 if (n_i % 4 == 0) else 0.0
        for s in range(num_samples):
            t = s / sample_rate
            env = min(1.0, s / 120.0) * max(0.0, 1.0 - (s / max(1, num_samples)) ** 1.6)
            phase = (t * freq) % 1.0
            lead = (1.0 if phase < duty else -1.0) * 0.75
            # Add classic chiptune rapid pitch shimmer on longer notes
            if dur > 0.15 and (s % 440) < 220:
                arp_phase = (t * freq * 1.25) % 1.0
                lead = 0.5 * lead + 0.5 * (1.0 if arp_phase < 0.5 else -1.0)
            bass = 0.0
            if bass_freq > 0.0:
                b_phase = (t * bass_freq) % 1.0
                bass = (4.0 * abs(b_phase - 0.5) - 1.0) * 0.35
            sample = (lead + bass) * env * amplitude
            clamped = max(-1.0, min(1.0, sample))
            pcm_samples.append(int(clamped * 32767.0))

    with wave.open(out_wav, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        frames = struct.pack("<" + "h" * len(pcm_samples), *pcm_samples)
        wf.writeframes(frames)

    print(f"Traced {len(events)} execution events -> composed {len(notes)} notes in '{out_wav}'.")

    # Attempt playback using available system audio tool without blocking indefinitely
    for cmd in (
        ["aplay", "-q", out_wav],
        ["paplay", out_wav],
        ["afplay", out_wav],
        ["ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", out_wav],
    ):
        try:
            if os.path.exists(out_wav):
                rc = os.system(" ".join(cmd))
                if rc == 0:
                    break
        except Exception:
            pass


if __name__ == "__main__":
    trace_and_compose_chiptune(__file__ if "__file__" in globals() else "polyglot.c")
    sys.exit(0)
#*/

int main(int argc, char **argv) {
    const char *path = (argc > 1 && argv[1]) ? argv[1] : __FILE__;
    return run_c_halftone(path);
}
#if 0
#endif