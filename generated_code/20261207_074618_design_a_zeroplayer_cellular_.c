/*
 * Weather-Woven Cellular Automaton (Zero-Player)
 * Compile: cc -O2 -Wall -Wextra weather_loom.c -o weather_loom
 *
 * A distant city's live wind speed and barometric pressure govern the rule
 * and warp drift of a cellular tapestry, while local weather shifts
 * progressively unravel ("fray") woven rows into static/ash.
 */

#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <ctype.h>
#include <math.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define GRID_W 96
#define GRID_H 32
#define POLL_INTERVAL_SEC 20

/* Distant loom anchor: Reykjavik, Iceland (64.1466, -21.9426) */
#define DISTANT_HOST "api.open-meteo.com"
#define DISTANT_PATH "/v1/forecast?latitude=64.1466&longitude=-21.9426&current=wind_speed_10m,surface_pressure"

/* Local unraveling anchor: Gunnison, CO (38.5458, -106.9253) */
#define LOCAL_PATH "/v1/forecast?latitude=38.5458&longitude=-106.9253&current=temperature_2m,wind_speed_10m,surface_pressure,weather_code"

/* Cell states: 0 = warp void, 1..4 = woven thread hues, 5 = unraveled fray */
enum {
    CELL_VOID = 0,
    CELL_WARP_A = 1,
    CELL_WARP_B = 2,
    CELL_WEFT_C = 3,
    CELL_WEFT_D = 4,
    CELL_FRAY = 5
};

typedef struct {
    double wind_kmh;
    double pressure_hpa;
    double temp_c;
    int weather_code;
    int valid;
} WeatherSample;

typedef struct {
    unsigned char grid[GRID_H][GRID_W];
    unsigned char fray_mask[GRID_H][GRID_W];
    int rule_code;        /* 8-bit elementary-like rule derived from distant wind & pressure */
    int drift;            /* Horizontal shear shift per row from distant wind */
    int unravel_budget;   /* Remaining rows/cells actively unraveling from local shift */
    int fray_cursor_y;
    int fray_cursor_x;
    WeatherSample distant;
    WeatherSample prev_distant;
    WeatherSample local;
    WeatherSample prev_local;
    unsigned int rng;
} LoomState;

static unsigned int xorshift32(unsigned int *state) {
    unsigned int x = *state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *state = x ? x : 0x9e3779b9u;
    return *state;
}

/* Minimal HTTP/1.0 GET over POSIX sockets; no external libraries required. */
static int http_get(const char *host, const char *path, char *out, size_t out_sz) {
    struct addrinfo hints, *res = NULL, *rp = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;

    if (getaddrinfo(host, "80", &hints, &res) != 0 || !res) {
        return -1;
    }

    int sock = -1;
    for (rp = res; rp != NULL; rp = rp->ai_next) {
        sock = socket(rp->ai_family, rp->ai_socktype, rp->ai_protocol);
        if (sock < 0) continue;

        struct timeval tv = { .tv_sec = 3, .tv_usec = 0 };
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        if (connect(sock, rp->ai_addr, rp->ai_addrlen) == 0) {
            break;
        }
        close(sock);
        sock = -1;
    }
    freeaddrinfo(res);

    if (sock < 0) return -1;

    char req[512];
    int len = snprintf(req, sizeof(req),
                       "GET %s HTTP/1.0\r\n"
                       "Host: %s\r\n"
                       "User-Agent: weather-loom/1.0\r\n"
                       "Connection: close\r\n\r\n",
                       path, host);
    if (len <= 0 || send(sock, req, (size_t)len, 0) < 0) {
        close(sock);
        return -1;
    }

    size_t total = 0;
    while (total + 1 < out_sz) {
        ssize_t n = recv(sock, out + total, out_sz - 1 - total, 0);
        if (n <= 0) break;
        total += (size_t)n;
    }
    out[total] = '\0';
    close(sock);

    char *body = strstr(out, "\r\n\r\n");
    if (!body) return -1;
    memmove(out, body + 4, strlen(body + 4) + 1);
    return 0;
}

static int parse_json_number(const char *json, const char *key, double *val) {
    const char *p = strstr(json, key);
    if (!p) return -1;
    p = strchr(p, ':');
    if (!p) return -1;
    p++;
    while (*p && isspace((unsigned char)*p)) p++;
    char *end = NULL;
    double v = strtod(p, &end);
    if (end == p || !isfinite(v)) return -1;
    *val = v;
    return 0;
}

static void fetch_weather(const char *path, LoomState *s, WeatherSample *out, double fallback_wind, double fallback_hpa) {
    char buf[8192];
    WeatherSample sample = *out;

    if (http_get(DISTANT_HOST, path, buf, sizeof(buf)) == 0) {
        double w = 0.0, p = 0.0, t = 0.0, code = 0.0;
        if (parse_json_number(buf, "\"wind_speed_10m\"", &w) == 0 &&
            parse_json_number(buf, "\"surface_pressure\"", &p) == 0) {
            sample.wind_kmh = w;
            sample.pressure_hpa = p;
            if (parse_json_number(buf, "\"temperature_2m\"", &t) == 0) sample.temp_c = t;
            if (parse_json_number(buf, "\"weather_code\"", &code) == 0) sample.weather_code = (int)llround(code);
            sample.valid = 1;
            *out = sample;
            return;
        }
    }

    /* Deterministic atmospheric drift fallback when offline */
    unsigned int r = xorshift32(&s->rng);
    double dw = ((double)(r % 100) / 100.0 - 0.5) * 2.4;
    double dp = ((double)((r >> 8) % 100) / 100.0 - 0.5) * 1.6;
    sample.wind_kmh = sample.valid ? fmax(0.0, sample.wind_kmh + dw) : fallback_wind + dw;
    sample.pressure_hpa = sample.valid ? fmax(940.0, fmin(1060.0, sample.pressure_hpa + dp)) : fallback_hpa + dp;
    sample.valid = 1;
    *out = sample;
}

/* Map distant wind & barometric pressure into an 8-bit cellular rule and shear drift. */
static void update_loom_parameters(LoomState *s) {
    int wind_bin = (int)fmin(15.0, floor(s->distant.wind_kmh / 3.5));
    double norm_p = (s->distant.pressure_hpa - 960.0) / 80.0;
    if (norm_p < 0.0) norm_p = 0.0;
    if (norm_p > 1.0) norm_p = 1.0;
    int press_bin = (int)floor(norm_p * 15.0);

    /* Combine pressure and wind into a lively 8-bit rule, avoiding trivial all-0 or all-255 */
    int raw_rule = ((press_bin * 17) ^ (wind_bin * 13 + 30)) & 0xFF;
    if (raw_rule == 0 || raw_rule == 255) raw_rule ^= 0x5A;
    s->rule_code = raw_rule;

    /* Wind speed sets horizontal shear; pressure sign nudges direction */
    int sign = (s->distant.pressure_hpa >= 1013.25) ? 1 : -1;
    s->drift = sign * (1 + (wind_bin % 3));
}

/* Detect meaningful local weather changes that progressively unravel the tapestry. */
static void detect_local_unravel(LoomState *s) {
    if (!s->prev_local.valid) {
        s->prev_local = s->local;
        return;
    }

    double d_wind = fabs(s->local.wind_kmh - s->prev_local.wind_kmh);
    double d_press = fabs(s->local.pressure_hpa - s->prev_local.pressure_hpa);
    double d_temp = fabs(s->local.temp_c - s->prev_local.temp_c);
    int d_code = (s->local.weather_code != s->prev_local.weather_code) ? 1 : 0;

    /* Any shift in local wind, pressure, temperature, or weather code adds fray energy */
    double tension = d_wind * 1.4 + d_press * 1.8 + d_temp * 1.2 + (d_code ? 6.0 : 0.0);
    if (tension >= 0.4) {
        int added = (int)fmin((double)(GRID_W * GRID_H), ceil(tension * 18.0));
        s->unravel_budget += added;
    }

    s->prev_local = s->local;
}

static unsigned char pick_thread(int left, int center, int right, int rule, int row, int col, unsigned int *rng) {
    int l = (left != CELL_VOID && left != CELL_FRAY) ? 1 : 0;
    int c = (center != CELL_VOID && center != CELL_FRAY) ? 1 : 0;
    int r = (right != CELL_VOID && right != CELL_FRAY) ? 1 : 0;
    int neighborhood = (l << 2) | (c << 1) | r;
    int born = (rule >> neighborhood) & 1;

    if (!born) {
        return (xorshift32(rng) % 7 == 0) ? CELL_VOID : CELL_VOID;
    }

    /* Choose thread color from neighbors + weave parity */
    if (c != CELL_VOID && c != CELL_FRAY) {
        return (unsigned char)(((c - 1 + ((row + col) & 1)) % 4) + 1);
    }
    if (l != CELL_VOID && l != CELL_FRAY) {
        return (unsigned char)(((l - 1 + 1) % 4) + 1);
    }
    if (r != CELL_VOID && r != CELL_FRAY) {
        return (unsigned char)(((r - 1 + 2) % 4) + 1);
    }
    return (unsigned char)((((row * 3 + col) % 4)) + 1);
}

/* Weave one new row at the bottom and scroll tapestry upward; unravel fray progressively. */
static void step_loom(LoomState *s) {
    unsigned char next[GRID_H][GRID_W];
    unsigned char next_fray[GRID_H][GRID_W];

    for (int y = 0; y < GRID_H - 1; y++) {
        memcpy(next[y], s->grid[y + 1], GRID_W);
        memcpy(next_fray[y], s->fray_mask[y + 1], GRID_W);
    }

    /* Weave new bottom row using sheared neighborhood */
    int y_last = GRID_H - 1;
    for (int x = 0; x < GRID_W; x++) {
        int sx = (x - s->drift) % GRID_W;
        if (sx < 0) sx += GRID_W;

        int xm = (sx - 1 + GRID_W) % GRID_W;
        int xp = (sx + 1) % GRID_W;

        next[y_last][x] = pick_thread(s->grid[y_last][xm],
                                       s->grid[y_last][sx],
                                       s->grid[y_last][xp],
                                       s->rule_code,
                                       y_last,
                                       x,
                                       &s->rng);
        next_fray[y_last][x] = 0;
    }

    memcpy(s->grid, next, sizeof(s->grid));
    memcpy(s->fray_mask, next_fray, sizeof(s->fray_mask));

    /* Progressively unravel woven cells when local weather shifts */
    int steps = (s->unravel_budget > 6) ? 6 : s->unravel_budget;
    for (int i = 0; i < steps; i++) {
        for (int tries = 0; tries < GRID_W * GRID_H; tries++) {
            int y = s->fray_cursor_y;
            int x = s->fray_cursor_x;

            s->fray_cursor_x++;
            if (s->fray_cursor_x >= GRID_W) {
                s->fray_cursor_x = 0;
                s->fray_cursor_y = (s->fray_cursor_y + 1) % GRID_H;
            }

            if (s->grid[y][x] != CELL_VOID && s->grid[y][x] != CELL_FRAY) {
                s->grid[y][x] = CELL_FRAY;
                s->fray_mask[y][x] = 1;
                break;
            }
        }
        s->unravel_budget--;
    }

    /* Frayed threads slowly shed into void dust so the loom can re-weave */
    for (int y = 0; y < GRID_H; y++) {
        for (int x = 0; x < GRID_W; x++) {
            if (s->grid[y][x] == CELL_FRAY && (xorshift32(&s->rng) % 24 == 0)) {
                s->grid[y][x] = CELL_VOID;
                s->fray_mask[y][x] = 0;
            }
        }
    }
}

static void render_frame(const LoomState *s, int tick) {
    printf("\x1b[H\x1b[2J");
    printf("WEATHER LOOM  |  Distant (Reykjavik): Wind %.1f km/h, %.1f hPa, Rule %d (drift %+d)\n",
           s->distant.wind_kmh, s->distant.pressure_hpa, s->rule_code, s->drift);
    printf("LOCAL FRAY    |  Gunnison: %.1f C, Wind %.1f km/h, %.1f hPa  |  Unravel budget: %d  |  Tick %d\n",
           s->local.temp_c, s->local.wind_kmh, s->local.pressure_hpa, s->unravel_budget, tick);

    for (int y = 0; y < GRID_H; y++) {
        for (int x = 0; x < GRID_W; x++) {
            switch (s->grid[y][x]) {
                case CELL_WARP_A: printf("\x1b[36m#\x1b[0m"); break; /* cyan warp */
                case CELL_WARP_B: printf("\x1b[34m+\x1b[0m"); break; /* blue warp */
                case CELL_WEFT_C: printf("\x1b[33m=\x1b[0m"); break; /* gold weft */
                case CELL_WEFT_D: printf("\x1b[35m*\x1b[0m"); break; /* magenta weft */
                case CELL_FRAY:   printf("\x1b[90m~\x1b[0m"); break; /* unraveling fray */
                default:          printf(" "); break;
            }
        }
        putchar('\n');
    }
    fflush(stdout);
}

static void seed_initial_warp(LoomState *s) {
    for (int y = 0; y < GRID_H; y++) {
        for (int x = 0; x < GRID_W; x++) {
            if (x == GRID_W / 2 || ((x + y) % 11 == 0)) {
                s->grid[y][x] = (unsigned char)(((x + y) % 4) + 1);
            } else {
                s->grid[y][x] = CELL_VOID;
            }
        }
    }
}

int main(void) {
    LoomState loom;
    memset(&loom, 0, sizeof(loom));
    loom.rng = (unsigned int)time(NULL) ^ 0x517cc1b7u;
    loom.distant.wind_kmh = 18.0;
    loom.distant.pressure_hpa = 1008.0;
    loom.local.wind_kmh = 10.0;
    loom.local.pressure_hpa = 770.0;
    loom.local.temp_c = -2.0;

    seed_initial_warp(&loom);
    fetch_weather(DISTANT_PATH, &loom, &loom.distant, 18.0, 1008.0);
    fetch_weather(LOCAL_PATH, &loom, &loom.local, 10.0, 770.0);
    loom.prev_local = loom.local;
    update_loom_parameters(&loom);

    struct timespec sleep_dur = { .tv_sec = 0, .tv_nsec = 120000000L };
    time_t last_poll = time(NULL);
    int tick = 0;

    for (;;) {
        time_t now = time(NULL);
        if (now - last_poll >= POLL_INTERVAL_SEC) {
            fetch_weather(DISTANT_PATH, &loom, &loom.distant, 18.0, 1008.0);
            fetch_weather(LOCAL_PATH, &loom, &loom.local, 10.0, 770.0);
            update_loom_parameters(&loom);
            detect_local_unravel(&loom);
            last_poll = now;
        }

        step_loom(&loom);
        render_frame(&loom, tick++);
        nanosleep(&sleep_dur, NULL);
    }

    return 0;
}