/*
 * Pendulum Crease Sculpture (PCS)
 * Self-contained C99 generative sound & visual sculpture.
 * Converts rhythmic cadences of oratorical phrases into shifting origami
 * crease patterns projected onto a rotating brass pendulum, synthesizing
 * harmonic resonance and ASCII/ANSI sculpture frames to stdout.
 *
 * Build (POSIX / Linux / macOS):
 *   cc -O3 -std=c99 pendulum_sculpture.c -lm -o pendulum_sculpture
 * Run:
 *   ./pendulum_sculpture | tee sculpture.txt
 * Optional raw PCM audio dump (8kHz mono s16le):
 *   ./pendulum_sculpture --pcm > cadence_synth.pcm
 */

#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#define CANVAS_W 84
#define CANVAS_H 28
#define MAX_CREASES 24
#define AUDIO_RATE 8000

/* Syllable cadence descriptors abstracted from famous oratorical rhythms
 * (stress weight, duration scale, pitch contour delta, caesura pause). */
typedef struct {
    const char *label;
    const char *cadence_pattern; /* 'S' = strong stress, 'w' = weak, '/' = caesura */
    double tempo_bpm;
    double fundamental_hz;
    double brass_Q;
} SpeechCadence;

typedef struct {
    double x0, y0;
    double x1, y1;
    bool mountain; /* true = ridge (+), false = valley (-) */
    double tension;
} CreaseLine;

typedef struct {
    double theta;      /* pendulum swing angle in radians */
    double omega;      /* angular velocity */
    double azimuth;    /* slow rotation of brass disc/bob (radians) */
    double azimuth_vel;
    double crease_phase;
    double energy;
} SculptureState;

/* Original rhythmic cadence profiles inspired by historic public speeches */
static const SpeechCadence CADENCES[] = {
    {
        "Dawn Awakening Cadence",
        "w/S/w/w/S/w/S/w/w/S//S/w/w/S/w/S",
        84.0, 146.83, 0.9965
    },
    {
        "Resolve & Threshold Cadence",
        "S/w/S/w/S/S/w/w/S/w/S/w/w/S/S",
        108.0, 174.61, 0.9950
    },
    {
        "Horizon Commonwealth Cadence",
        "w/S/w/S/w/w/S/w/S/w/S/w/w/S/w/S/w",
        92.0, 130.81, 0.9972
    },
    {
        "Quiet Lantern Cadence",
        "w/w/S/w/w/w/S/w/w/S/w/w/w/S",
        68.0, 196.00, 0.9980
    }
};

static const int NUM_CADENCES = (int)(sizeof(CADENCES) / sizeof(CADENCES[0]));

/* Procedural PRNG (xorshift64*) for deterministic yet organic crease shifts */
static uint64_t rng_state = 0x9E3779B97F4A7C15ULL;
static uint64_t next_u64(void) {
    uint64_t x = rng_state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    rng_state = x;
    return x * 0x2545F4914F6CDD1DULL;
}

static double next_unit(void) {
    return (double)(next_u64() >> 11) / (double)(1ULL << 53);
}

static double clamp_d(double v, double lo, double hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

/* Sleep in milliseconds using nanosleep */
static void sleep_ms(long ms) {
    if (ms <= 0) return;
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

/* Generate radial & tessellated origami crease lines modulated by speech stress */
static int build_creases(CreaseLine *out, int max_out, double stress,
                         double azimuth, double fold_spread) {
    int count = 0;
    int sectors = 4 + (int)(stress * 8.0);
    if (sectors > 10) sectors = 10;

    for (int i = 0; i < sectors && count + 2 <= max_out; ++i) {
        double a0 = azimuth + (2.0 * M_PI * i) / (double)sectors;
        double a1 = azimuth + (2.0 * M_PI * (i + 1)) / (double)sectors;
        double mid_a = 0.5 * (a0 + a1);
        double r_inner = 0.14 + 0.08 * sin(fold_spread + i);
        double r_outer = 0.68 + 0.24 * cos(fold_spread * 0.7 - i * 1.3);

        /* Spoke crease from near bob center outward */
        out[count].x0 = cos(a0) * r_inner;
        out[count].y0 = sin(a0) * r_inner;
        out[count].x1 = cos(a0) * r_outer;
        out[count].y1 = sin(a0) * r_outer;
        out[count].mountain = ((i % 2) == 0);
        out[count].tension = stress;
        count++;

        /* Chevron / waterbomb-inspired cross crease */
        double r_chev = r_inner + (r_outer - r_inner) * (0.45 + 0.25 * stress);
        out[count].x0 = cos(a0) * r_chev;
        out[count].y0 = sin(a0) * r_chev;
        out[count].x1 = cos(mid_a) * (r_chev * (0.82 + 0.28 * sin(fold_spread + i)));
        out[count].y1 = sin(mid_a) * (r_chev * (0.82 + 0.28 * sin(fold_spread + i)));
        out[count].mountain = !((i % 2) == 0);
        out[count].tension = stress * 0.85;
        count++;

        if (count < max_out) {
            out[count].x0 = out[count - 1].x1;
            out[count].y0 = out[count - 1].y1;
            out[count].x1 = cos(a1) * r_chev;
            out[count].y1 = sin(a1) * r_chev;
            out[count].mountain = out[count - 1].mountain;
            out[count].tension = stress * 0.85;
            count++;
        }
    }
    return count;
}

/* Distance from point (px, py) to segment (x0,y0)-(x1,y1) */
static double dist_to_segment(double px, double py,
                              double x0, double y0, double x1, double y1) {
    double vx = x1 - x0;
    double vy = y1 - y0;
    double wx = px - x0;
    double wy = py - y0;
    double c1 = vx * wx + vy * wy;
    if (c1 <= 0.0) return hypot(px - x0, py - y0);
    double c2 = vx * vx + vy * vy;
    if (c2 <= c1) return hypot(px - x1, py - y1);
    double b = c1 / c2;
    double pbx = x0 + b * vx;
    double pby = y0 + b * vy;
    return hypot(px - pbx, py - pby);
}

/* Advance pendulum physics driven by syllable stress impulse */
static void step_pendulum(SculptureState *s, double stress, double dt, double q_damp) {
    /* Gravity + rhythmic stress torque */
    double g_over_l = 9.5;
    double torque = -g_over_l * sin(s->theta) + stress * 14.0 * cos(s->theta * 0.5);
    s->omega += torque * dt;
    s->omega *= pow(q_damp, dt * 60.0);
    s->theta += s->omega * dt;
    s->theta = clamp_d(s->theta, -1.15, 1.15);

    /* Brass disc rotation accelerates gently with cadence energy */
    s->azimuth_vel = 0.45 + 1.35 * stress + 0.25 * fabs(s->omega);
    s->azimuth += s->azimuth_vel * dt;
    if (s->azimuth > 2.0 * M_PI) s->azimuth -= 2.0 * M_PI;

    s->crease_phase += (1.2 + 3.8 * stress) * dt;
    s->energy = clamp_d(s->energy * 0.92 + stress * 0.35, 0.05, 1.0);
}

/* Emit a short burst of brass-like harmonic sound samples (s16le PCM) */
static void emit_cadence_audio(FILE *out, const SpeechCadence *c,
                               double stress, double seconds, double phase_acc) {
    int samples = (int)(AUDIO_RATE * seconds);
    if (samples < 1) samples = 1;
    double f0 = c->fundamental_hz * (stress > 0.6 ? 1.25 : 1.0);

    for (int i = 0; i < samples; ++i) {
        double t = (double)i / (double)AUDIO_RATE;
        double env = exp(-t * (2.5 + (1.0 - stress) * 5.0)) * (1.0 - exp(-t * 180.0));
        double p = phase_acc + 2.0 * M_PI * f0 * t;
        /* Metallic overtones (1x, 2.756x, 5.404x brass bell partials) */
        double wave = 0.55 * sin(p)
                    + 0.28 * sin(p * 2.756 + 0.4 * stress)
                    + 0.17 * sin(p * 5.404);
        double val = clamp_d(wave * env * (0.25 + 0.55 * stress), -1.0, 1.0);
        int16_t pcm = (int16_t)(val * 30000.0);
        fwrite(&pcm, sizeof(int16_t), 1, out);
    }
}

/* Render ASCII/ANSI frame showing suspension rod, rotating brass bob, and creases */
static void render_frame(const SculptureState *s, const SpeechCadence *c,
                         char sym_token, double stress, int step_idx,
                         bool use_color) {
    char grid[CANVAS_H][CANVAS_W];
    int crease_type[CANVAS_H][CANVAS_W]; /* 0=none, 1=mountain(/), 2=valley(\) */

    for (int y = 0; y < CANVAS_H; ++y) {
        for (int x = 0; x < CANVAS_W; ++x) {
            grid[y][x] = ' ';
            crease_type[y][x] = 0;
        }
    }

    /* Pivot at top center, rod extends down to brass bob center */
    double pivot_x = CANVAS_W * 0.5;
    double pivot_y = 1.0;
    double rod_len = CANVAS_H * 0.46;

    double bob_cx = pivot_x + sin(s->theta) * rod_len * 1.45;
    double bob_cy = pivot_y + cos(s->theta) * rod_len;

    /* Draw suspension rod */
    int rod_steps = 40;
    for (int i = 0; i <= rod_steps; ++i) {
        double t = (double)i / (double)rod_steps;
        int rx = (int)llround(pivot_x + (bob_cx - pivot_x) * t);
        int ry = (int)llround(pivot_y + (bob_cy - pivot_y) * t);
        if (rx >= 0 && rx < CANVAS_W && ry >= 0 && ry < CANVAS_H) {
            grid[ry][rx] = '|';
        }
    }

    /* Brass pendulum bob radii (aspect-corrected for terminal cells) */
    double rx_bob = 16.5;
    double ry_bob = 8.2;

    CreaseLine creases[MAX_CREASES];
    int n_creases = build_creases(creases, MAX_CREASES, stress,
                                  s->azimuth, s->crease_phase);

    for (int y = 0; y < CANVAS_H; ++y) {
        for (int x = 0; x < CANVAS_W; ++x) {
            double nx = ((double)x - bob_cx) / rx_bob;
            double ny = ((double)y - bob_cy) / ry_bob;
            double rad = hypot(nx, ny);

            if (rad <= 1.0) {
                /* Rotate local bob coordinates by azimuth for perspective projection */
                double ca = cos(-s->azimuth);
                double sa = sin(-s->azimuth);
                double lx = nx * ca - ny * sa;
                double ly = nx * sa + ny * ca;

                /* Subtle brass shading & concentric rings */
                double ring = fabs(sin(rad * 14.0 - s->crease_phase));
                char ch = (ring > 0.85) ? '=' : ((rad > 0.92) ? 'O' : '.');

                double best_d = 1e9;
                bool is_mtn = true;
                for (int k = 0; k < n_creases; ++k) {
                    double d = dist_to_segment(lx, ly, creases[k].x0, creases[k].y0,
                                               creases[k].x1, creases[k].y1);
                    if (d < best_d) {
                        best_d = d;
                        is_mtn = creases[k].mountain;
                    }
                }

                if (best_d < 0.065) {
                    ch = is_mtn ? '^' : 'v';
                    crease_type[y][x] = is_mtn ? 1 : 2;
                } else if (best_d < 0.115) {
                    ch = is_mtn ? '/' : '\\';
                    crease_type[y][x] = is_mtn ? 1 : 2;
                }
                grid[y][x] = ch;
            }
        }
    }

    /* Top anchor & cadence telemetry header */
    grid[0][(int)pivot_x] = '+';
    if (use_color) {
        printf("\033[H\033[2J");
        printf("\033[1;33m[%s]\033[0m  Step:%02d  Token:\033[1;36m%c\033[0m  "
               "Stress:%.2f  Swing:%+.2f rad  Azimuth:%.2f rad\n",
               c->label, step_idx, sym_token, stress, s->theta, s->azimuth);
    } else {
        printf("\n--- [%s] Step:%02d Token:%c Stress:%.2f Swing:%+.2f Azimuth:%.2f ---\n",
               c->label, step_idx, sym_token, stress, s->theta, s->azimuth);
    }

    for (int y = 0; y < CANVAS_H; ++y) {
        for (int x = 0; x < CANVAS_W; ++x) {
            char c_out = grid[y][x];
            if (use_color) {
                if (crease_type[y][x] == 1) {
                    printf("\033[1;37m%c\033[0m", c_out); /* bright mountain crease */
                } else if (crease_type[y][x] == 2) {
                    printf("\033[0;36m%c\033[0m", c_out); /* cyan valley crease */
                } else if (c_out != ' ') {
                    printf("\033[0;33m%c\033[0m", c_out); /* warm brass */
                } else {
                    putchar(' ');
                }
            } else {
                putchar(c_out);
            }
        }
        putchar('\n');
    }
    fflush(stdout);
}

int main(int argc, char **argv) {
    bool pcm_mode = false;
    for (int i = 1; i < argc; ++i) {
        if (strcmp(argv[i], "--pcm") == 0) {
            pcm_mode = true;
        }
    }

    SculptureState state = {
        .theta = 0.25,
        .omega = 0.0,
        .azimuth = 0.0,
        .azimuth_vel = 0.6,
        .crease_phase = 0.0,
        .energy = 0.4
    };

    double audio_phase = 0.0;
    int global_step = 0;

    /* Cycle through speech cadence profiles and animate shifting origami creases */
    for (int c_idx = 0; c_idx < NUM_CADENCES; ++c_idx) {
        const SpeechCadence *cad = &CADENCES[c_idx];
        const char *pat = cad->cadence_pattern;
        size_t len = strlen(pat);
        double beat_sec = 60.0 / cad->tempo_bpm;

        for (size_t i = 0; i < len; ++i) {
            char tok = pat[i];
            double stress = 0.15;
            double dur_scale = 0.5;

            if (tok == 'S') {
                stress = 0.85 + 0.15 * next_unit();
                dur_scale = 0.75;
            } else if (tok == 'w') {
                stress = 0.25 + 0.20 * next_unit();
                dur_scale = 0.45;
            } else {
                /* Caesura / rhythmic breath pause */
                stress = 0.05;
                dur_scale = 0.60;
            }

            double step_dur = beat_sec * dur_scale;
            int sub_steps = 3;
            double dt = step_dur / (double)sub_steps;

            for (int s = 0; s < sub_steps; ++s) {
                double inst_stress = stress * (s == 0 ? 1.0 : 0.65);
                step_pendulum(&state, inst_stress, dt, cad->brass_Q);

                if (pcm_mode) {
                    emit_cadence_audio(stdout, cad, inst_stress, dt, audio_phase);
                    audio_phase += 2.0 * M_PI * cad->fundamental_hz * dt;
                } else {
                    render_frame(&state, cad, tok, inst_stress, global_step++, true);
                    sleep_ms((long)(dt * 1000.0));
                }
            }
        }
    }

    return 0;
}