/*
 * Self-contained C audio synthesizer where every tracked variable in source code
 * maps to a musical note; each mutation updates its pitch and duration and
 * streams 16-bit mono PCM audio (44.1 kHz) to stdout (pipe to aplay/paplay/sox).
 * Compile: cc -O2 -Wall -Wextra -std=c11 synth_vars.c -lm -o synth_vars
 * Run:     ./synth_vars | aplay -f S16_LE -r 44100 -c 1
 */
#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define SAMPLE_RATE 44100
#define MAX_VARS 32
#define TWO_PI 6.28318530717958647692

typedef struct {
    const char *name;
    int base_midi;
    uint32_t mutations;
    double phase;
    double freq;
    double dur_sec;
} NoteVar;

static NoteVar g_vars[MAX_VARS];
static int g_var_count = 0;

/* Pentatonic scale intervals (C major pentatonic: C, D, E, G, A) */
static const int k_pentatonic[] = {0, 2, 4, 7, 9};

static double midi_to_hz(int midi) {
    return 440.0 * pow(2.0, ((double)midi - 69.0) / 12.0);
}

static int evolve_midi(int base_midi, uint32_t mutations) {
    /* Shift up the pentatonic scale as mutation count rises, wrapping cleanly */
    int deg = (int)(mutations % 5u);
    int octave = (int)((mutations / 5u) % 3u) * 12;
    return base_midi + k_pentatonic[deg] + octave;
}

static double evolve_duration(uint32_t mutations) {
    /* Shorten slightly with rapid mutations, bounded between 0.06s and 0.45s */
    double base = 0.36 * exp(-0.045 * (double)mutations);
    return base < 0.06 ? 0.06 : base;
}

static int register_var(const char *name, int base_midi) {
    if (g_var_count >= MAX_VARS) return -1;
    int id = g_var_count++;
    g_vars[id].name = name;
    g_vars[id].base_midi = base_midi;
    g_vars[id].mutations = 0;
    g_vars[id].phase = 0.0;
    g_vars[id].freq = midi_to_hz(base_midi);
    g_vars[id].dur_sec = evolve_duration(0);
    return id;
}

/* Render a note segment with smooth attack/release envelope to stdout */
static void emit_note_audio(NoteVar *v, double amplitude) {
    int n_samples = (int)(v->dur_sec * SAMPLE_RATE);
    if (n_samples < 1) n_samples = 1;
    int attack = n_samples / 8 + 1;
    int release = n_samples / 4 + 1;

    int16_t *buf = (int16_t *)malloc((size_t)n_samples * sizeof(int16_t));
    if (!buf) return;

    double step = (TWO_PI * v->freq) / SAMPLE_RATE;
    for (int i = 0; i < n_samples; i++) {
        double env = 1.0;
        if (i < attack) env = (double)i / (double)attack;
        else if (i > n_samples - release) env = (double)(n_samples - i) / (double)release;

        /* Warm additive tone: fundamental + soft octave overtone */
        double s = sin(v->phase) + 0.25 * sin(2.0 * v->phase);
        v->phase += step;
        if (v->phase >= TWO_PI) v->phase -= TWO_PI;

        double sample = s * env * amplitude * 14000.0;
        if (sample > 32767.0) sample = 32767.0;
        if (sample < -32768.0) sample = -32768.0;
        buf[i] = (int16_t)sample;
    }

    (void)write(STDOUT_FILENO, buf, (size_t)n_samples * sizeof(int16_t));
    free(buf);
}

/* Mutate a tracked variable, recalculate pitch & duration, and play its voice */
static void mutate_note(int id, double amp) {
    if (id < 0 || id >= g_var_count) return;
    NoteVar *v = &g_vars[id];
    v->mutations++;
    v->freq = midi_to_hz(evolve_midi(v->base_midi, v->mutations));
    v->dur_sec = evolve_duration(v->mutations);
    emit_note_audio(v, amp);
}

/* Macro binding a C variable to a musical voice and mutating it on assignment */
#define NOTE_VAR(sym, init_val, base_midi) \
    int sym = (init_val);                  \
    const int sym##_note_id = register_var(#sym, (base_midi))

#define SET_VAR(sym, expr, amp) do { \
    (sym) = (expr);                   \
    mutate_note(sym##_note_id, (amp));\
} while (0)

int main(void) {
    /* Warn on stderr if stdout is a terminal so binary PCM does not corrupt tty */
    if (isatty(STDOUT_FILENO)) {
        fprintf(stderr, "Pipe stdout to a raw PCM player, e.g.: ./synth_vars | aplay -f S16_LE -r 44100 -c 1\n");
    }

    /* Program state variables, each anchored to a base MIDI pitch */
    NOTE_VAR(tempo_tick, 0, 48);    /* C3 bass pulse */
    NOTE_VAR(fib_prev,   0, 60);    /* C4 lower voice */
    NOTE_VAR(fib_curr,   1, 67);    /* G4 upper voice */
    NOTE_VAR(entropy,    7, 72);    /* C5 lead voice */

    /* Play initial state once */
    emit_note_audio(&g_vars[tempo_tick_note_id], 0.65);

    /* Evolve runtime state through a deterministic sequence of mutations */
    for (int step = 1; step <= 24; step++) {
        SET_VAR(tempo_tick, tempo_tick + 1, 0.55);

        int next_fib = (fib_prev + fib_curr) % 97;
        SET_VAR(fib_prev, fib_curr, 0.65);
        SET_VAR(fib_curr, next_fib, 0.70);

        if (step % 2 == 0 || (entropy & 1)) {
            int next_e = (entropy * 5 + 3) % 31;
            SET_VAR(entropy, next_e, 0.80);
        }

        if (step % 6 == 0) {
            /* Cadence reset on entropy to keep composition dynamic */
            SET_VAR(entropy, 7 + (step % 5), 0.75);
        }
    }

    return 0;
}