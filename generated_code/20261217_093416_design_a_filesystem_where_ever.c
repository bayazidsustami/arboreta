#define _POSIX_C_SOURCE 200809L
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/*
 * Celestial Filesystem (CelestiFS):
 * Encodes each poetic verse into a file's permission bits (lower 9 rwx bits:
 * 6 bits for glyph index, 3 bits for drift velocity/hue class) and modification
 * timestamp (nanoseconds encode phase/orbit radius; seconds encode star order).
 * Traversing the directory tree projects the verses into a drifting terminal
 * constellation of glowing glyph trails.
 */

#define BASE_DIR "/tmp/celestifs_constellation"
#define CANVAS_W 84
#define CANVAS_H 24
#define TRAIL_LEN 9
#define MAX_STARS 32

static const char *GLYPHS =
    " .*+xoO@#*~^v<>|/\\-=:;!?"
    "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";

typedef struct {
    char glyph;
    double base_x;
    double base_y;
    double radius_x;
    double radius_y;
    double speed;
    double phase;
    int color_id;
    char verse[96];
} Star;

typedef struct {
    const char *rel_path;
    const char *verse;
    int order;
} PoemSeed;

static const PoemSeed POEM[] = {
    {"lyra/dawn/first_light.star",     "Silence folds its paper wings across the frost.", 1},
    {"lyra/dawn/ember_trace.star",     "A single coal remembers how the hearth was warm.", 2},
    {"cygnus/drift/tide_echo.star",    "Tides recite a quiet alphabet in silver foam.", 3},
    {"cygnus/drift/glass_reed.star",   "Reeds lean inward where the cold river keeps its name.", 4},
    {"orion/vault/ash_lantern.star",   "Lanterns swing from rafters woven out of dusk.", 5},
    {"orion/vault/clock_moss.star",    "Green moss measures centuries without a dial.", 6},
    {"draco/arc/iron_root.star",       "Deep roots drink the dark and answer back in leaf.", 7},
    {"draco/arc/wind_spool.star",      "High wind spools the distant thunder into thread.", 8},
    {"aquila/wake/salt_prism.star",    "Salt crystals catch a fraction of the vanished sun.", 9},
    {"aquila/wake/star_cinder.star",   "Every ember drifts until it finds a sky.", 10},
};

static void ensure_parent_dirs(const char *filepath) {
    char tmp[256];
    snprintf(tmp, sizeof(tmp), "%s", filepath);
    for (char *p = tmp + 1; *p; ++p) {
        if (*p == '/') {
            *p = '\0';
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
}

/* Pack glyph index (0..63) and color class (0..7) into 9 POSIX rwx bits. */
static mode_t encode_mode(char glyph, int color_id) {
    int gidx = 0;
    const char *found = strchr(GLYPHS, glyph);
    if (found) gidx = (int)(found - GLYPHS) & 0x3F; /* 6 bits */
    int cbits = color_id & 0x07;                   /* 3 bits */
    return (mode_t)((cbits << 6) | gidx);
}

static void decode_mode(mode_t mode, char *out_glyph, int *out_color) {
    unsigned int bits = (unsigned int)mode & 0777u;
    int gidx = (int)(bits & 0x3Fu);
    int cbits = (int)((bits >> 6) & 0x07u);
    *out_glyph = GLYPHS[gidx];
    *out_color = cbits;
}

/* Write a file and stamp its mode + mtime (sec = order offset, nsec = phase). */
static void materialize_star_file(const char *rel_path, const char *verse, int order, int idx) {
    char full[256];
    snprintf(full, sizeof(full), "%s/%s", BASE_DIR, rel_path);
    ensure_parent_dirs(full);

    FILE *fp = fopen(full, "wb");
    if (!fp) return;
    fputs(verse, fp);
    fputc('\n', fp);
    fclose(fp);

    int color_id = (idx * 3 + order) & 7;
    char glyph = verse[(size_t)(idx * 5) % strlen(verse)];
    if (glyph == ' ') glyph = '*';

    chmod(full, encode_mode(glyph, color_id));

    struct timespec ts[2];
    ts[0].tv_sec = 1700000000L + order;
    ts[0].tv_nsec = 0;
    ts[1].tv_sec = 1700000000L + order;
    /* Encode phase & orbit scale into nanoseconds (0..999,999,999). */
    ts[1].tv_nsec = ((idx * 137000000L) + (order * 61000000L)) % 999000000L + 100000L;
    utimensat(AT_FDCWD, full, ts, 0);
}

static void build_filesystem(void) {
    size_t n = sizeof(POEM) / sizeof(POEM[0]);
    for (size_t i = 0; i < n; ++i) {
        materialize_star_file(POEM[i].rel_path, POEM[i].verse, POEM[i].order, (int)i);
    }
}

/* Recursively traverse the filesystem to harvest encoded stars. */
static void traverse_dir(const char *path, int depth, Star *stars, int *count) {
    DIR *dir = opendir(path);
    if (!dir) return;

    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL && *count < MAX_STARS) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;

        char child[512];
        snprintf(child, sizeof(child), "%s/%s", path, ent->d_name);

        struct stat st;
        if (stat(child, &st) != 0) continue;

        if (S_ISDIR(st.st_mode)) {
            traverse_dir(child, depth + 1, stars, count);
        } else if (S_ISREG(st.st_mode)) {
            Star *s = &stars[*count];
            memset(s, 0, sizeof(*s));
            decode_mode(st.st_mode, &s->glyph, &s->color_id);

            double nsec_norm = (double)(st.st_mtim.tv_nsec % 1000000000L) / 1e9;
            long sec_mod = st.st_mtim.tv_sec % 100L;

            s->phase = nsec_norm * 6.28318530718;
            s->radius_x = 4.0 + fmod(nsec_norm * 19.0 + depth * 2.5, 11.0);
            s->radius_y = 1.4 + fmod(nsec_norm * 7.0 + depth * 0.7, 3.2);
            s->speed = 0.45 + 0.12 * (double)(depth + 1) + 0.35 * fmod((double)sec_mod, 3.0) / 3.0;

            /* Distribute anchor positions across the canvas using directory depth & index. */
            int idx = *count;
            s->base_x = 14.0 + fmod((double)(idx * 17 + depth * 11), (double)(CANVAS_W - 28));
            s->base_y = 4.0 + fmod((double)(idx * 7 + depth * 5), (double)(CANVAS_H - 8));

            FILE *fp = fopen(child, "rb");
            if (fp) {
                if (fgets(s->verse, sizeof(s->verse), fp)) {
                    s->verse[strcspn(s->verse, "\r\n")] = '\0';
                }
                fclose(fp);
            }
            if (s->verse[0] == '\0') snprintf(s->verse, sizeof(s->verse), "%s", ent->d_name);

            (*count)++;
        }
    }
    closedir(dir);
}

/* Map color_id (0..7) and trail age (0 = brightest head, higher = dimmer tail) to ANSI 256-color. */
static int ansi_glow_code(int color_id, int age) {
    static const int bright[8] = {229, 159, 219, 121, 222, 183, 117, 215};
    static const int mid[8]    = {179, 74,  176, 71,  178, 140, 73,  172};
    static const int dim[8]    = {94,  24,  90,  29,  94,  54,  23,  94};
    int c = color_id & 7;
    if (age <= 1) return bright[c];
    if (age <= 4) return mid[c];
    return dim[c];
}

static void render_frame(const Star *stars, int count, double t, int active_idx) {
    char grid[CANVAS_H][CANVAS_W];
    int color_grid[CANVAS_H][CANVAS_W];
    int age_grid[CANVAS_H][CANVAS_W];

    for (int y = 0; y < CANVAS_H; ++y) {
        for (int x = 0; x < CANVAS_W; ++x) {
            grid[y][x] = ' ';
            color_grid[y][x] = 0;
            age_grid[y][x] = 999;
        }
    }

    /* Plot glowing trails first so newer/brighter heads sit cleanly on top. */
    for (int i = 0; i < count; ++i) {
        const Star *s = &stars[i];
        for (int age = TRAIL_LEN - 1; age >= 0; --age) {
            double sample_t = t - (double)age * 0.14;
            double angle = s->phase + sample_t * s->speed;
            double drift_x = sin(t * 0.22 + s->phase) * 3.0;
            double drift_y = cos(t * 0.17 + s->phase * 0.5) * 1.2;

            int px = (int)llround(s->base_x + drift_x + cos(angle) * s->radius_x);
            int py = (int)llround(s->base_y + drift_y + sin(angle) * s->radius_y);

            if (px >= 1 && px < CANVAS_W - 1 && py >= 1 && py < CANVAS_H - 1) {
                if (age <= age_grid[py][px]) {
                    age_grid[py][px] = age;
                    color_grid[py][px] = ansi_glow_code(s->color_id, age);
                    if (age == 0) {
                        grid[py][px] = (i == active_idx) ? '@' : s->glyph;
                    } else if (age < 4) {
                        grid[py][px] = (age % 2 == 0) ? '.' : '+';
                    } else {
                        grid[py][px] = '.';
                    }
                }
            }
        }
    }

    /* Home cursor and draw top header. */
    printf("\x1b[H\x1b[1;38;5;153mCelestiFS Constellation\x1b[0m \x1b[38;5;244m[mode -> glyph+hue | mtime -> orbit+phase | t=%.1fs]\x1b[0m\n", t);

    for (int y = 0; y < CANVAS_H; ++y) {
        for (int x = 0; x < CANVAS_W; ++x) {
            char ch = grid[y][x];
            if (ch == ' ') {
                putchar(' ');
            } else {
                int fg = color_grid[y][x];
                int bold = (age_grid[y][x] <= 1 || (y == py_active_placeholder())) ? 1 : 0;
                (void)bold;
                printf("\x1b[%d;38;5;%dm%c\x1b[0m", (age_grid[y][x] <= 2) ? 1 : 0, fg, ch);
            }
        }
        putchar('\n');
    }

    if (count > 0) {
        const Star *cur = &stars[active_idx % count];
        int fg = ansi_glow_code(cur->color_id, 0);
        printf("\x1b[K\x1b[1;38;5;%dm[%c] Star #%d:\x1b[0m \x1b[38;5;255m%s\x1b[0m\n",
               fg, cur->glyph, (active_idx % count) + 1, cur->verse);
        printf("\x1b[K\x1b[38;5;245mPress Ctrl+C to exit drift loop (auto-advancing through all %d encoded verses).\x1b[0m\n", count);
    }
    fflush(stdout);
}

static int py_active_placeholder(void) { return -1; }

int main(void) {
    build_filesystem();

    Star stars[MAX_STARS];
    int star_count = 0;
    traverse_dir(BASE_DIR, 0, stars, &star_count);

    /* Hide cursor, clear screen once, then animate drifting glyph trails. */
    printf("\x1b[?25l\x1b[2J");
    struct timespec frame_delay = {0, 80000000L}; /* 80 ms (~12.5 FPS) */

    for (int frame = 0; frame < 320; ++frame) {
        double t = (double)frame * 0.08;
        int active_idx = (frame / 32) % (star_count > 0 ? star_count : 1);
        render_frame(stars, star_count, t, active_idx);
        nanosleep(&frame_delay, NULL);
    }

    /* Restore cursor and print full assembled poem cleanly below canvas. */
    printf("\x1b[?25h\n\x1b[1;38;5;229m--- Encoded Poem ---\x1b[0m\n");
    for (int i = 0; i < star_count; ++i) {
        printf("%2d. %s\n", i + 1, stars[i].verse);
    }
    return 0;
}