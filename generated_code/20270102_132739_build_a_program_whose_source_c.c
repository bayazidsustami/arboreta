#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define W 78
#define H 22
#define MAX_NODES 64
#define MAX_RULES 32

/* G: Program := RuleList EOF ;
   G: RuleList := Rule RuleList | Rule ;
   G: Rule := NonTerm "->" Expr ";" ;
   G: Expr := Term ("|" Term)* ;
   G: Term := Symbol+ ;
   G: Symbol := NonTerm | Lit | Epsilon ; */

typedef enum { NODE_PROGRAM, NODE_RULE, NODE_EXPR, NODE_TERM, NODE_SYM } NodeKind;

typedef struct {
    NodeKind kind;
    char label[32];
    int parent;
    double x, y;
    double radius;
    int gc_tick;   /* tick at which this AST node is garbage-collected */
    int collected;
} AstNode;

typedef struct {
    char lhs[32];
    char rhs[96];
} GrammarRule;

static AstNode nodes[MAX_NODES];
static int node_count = 0;
static GrammarRule rules[MAX_RULES];
static int rule_count = 0;

/* Register an AST node and assign its initial Voronoi seed coordinates. */
static int add_node(NodeKind kind, const char *label, int parent, int gc_tick) {
    if (node_count >= MAX_NODES) return -1;
    int idx = node_count++;
    double angle = idx * 2.39996323; /* golden angle for even seed spread */
    double norm = sqrt((double)(idx + 1) / (double)(MAX_NODES + 2));
    nodes[idx].kind = kind;
    snprintf(nodes[idx].label, sizeof(nodes[idx].label), "%s", label);
    nodes[idx].parent = parent;
    nodes[idx].x = (W * 0.5) + cos(angle) * (W * 0.44) * norm;
    nodes[idx].y = (H * 0.5) + sin(angle) * (H * 0.44) * norm;
    nodes[idx].radius = 18.0;
    nodes[idx].gc_tick = gc_tick;
    nodes[idx].collected = 0;
    return idx;
}

/* Extract inline "G:" grammar productions from this source file's own comments. */
static int load_self_grammar(const char *path) {
    FILE *fp = fopen(path, "r");
    if (!fp) return 0;
    char line[256];
    while (fgets(line, sizeof(line), fp) && rule_count < MAX_RULES) {
        char *tag = strstr(line, "G:");
        if (!tag) continue;
        tag += 2;
        while (*tag == ' ' || *tag == '\t') tag++;
        char *arrow = strstr(tag, "->");
        if (!arrow) continue;
        *arrow = '\0';
        char lhs[32];
        snprintf(lhs, sizeof(lhs), "%s", tag);
        char *end = lhs + strlen(lhs) - 1;
        while (end >= lhs && (*end == ' ' || *end == '\t')) *end-- = '\0';

        char *rhs = arrow + 2;
        while (*rhs == ' ' || *rhs == '\t') rhs++;
        char *semi = strchr(rhs, ';');
        if (semi) *semi = '\0';
        end = rhs + strlen(rhs) - 1;
        while (end >= rhs && (*end == ' ' || *end == '\t' || *end == '\r' || *end == '\n')) *end-- = '\0';

        if (lhs[0] && rhs[0]) {
            snprintf(rules[rule_count].lhs, sizeof(rules[rule_count].lhs), "%s", lhs);
            snprintf(rules[rule_count].rhs, sizeof(rules[rule_count].rhs), "%s", rhs);
            rule_count++;
        }
    }
    fclose(fp);
    return rule_count;
}

/* Build a hierarchical AST from the parsed grammar rules; leaves GC first, root last. */
static void build_ast_from_grammar(void) {
    int root = add_node(NODE_PROGRAM, "Program", -1, 999);
    int total_ticks = rule_count * 3 + 2;
    for (int i = 0; i < rule_count; i++) {
        int r_tick = total_ticks - (i * 2 + 2);
        int r_idx = add_node(NODE_RULE, rules[i].lhs, root, r_tick);
        int e_idx = add_node(NODE_EXPR, "Expr", r_idx, r_tick - 1);

        char buf[96];
        snprintf(buf, sizeof(buf), "%s", rules[i].rhs);
        char *tok = strtok(buf, " \t|");
        int s_offset = 0;
        while (tok && node_count < MAX_NODES) {
            int s_tick = (r_tick - 2 - s_offset > 1) ? (r_tick - 2 - s_offset) : 1;
            add_node(NODE_SYM, tok, e_idx, s_tick);
            s_offset++;
            tok = strtok(NULL, " \t|");
        }
    }
    /* Set root collection tick after all children. */
    nodes[root].gc_tick = total_ticks;
}

/* Advance GC and shrink Voronoi radii for collected nodes until all cells vanish. */
static int step_gc_and_shrink(int tick) {
    int active = 0;
    for (int i = 0; i < node_count; i++) {
        if (tick >= nodes[i].gc_tick) {
            nodes[i].collected = 1;
        }
        if (nodes[i].collected) {
            nodes[i].radius -= 2.4;
            if (nodes[i].radius < 0.0) nodes[i].radius = 0.0;
        }
        if (nodes[i].radius > 0.05) {
            active++;
        }
    }
    return active;
}

/* Render a single frame of the shrinking Voronoi map. */
static void render_voronoi(int tick, int active_cells) {
    printf("\x1b[H\x1b[2J");
    printf("Self-Erasing Grammar Voronoi AST  |  Tick: %02d  |  Active Cells: %02d/%02d\n",
           tick, active_cells, node_count);
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            int best = -1;
            double best_d2 = 1e18;
            for (int i = 0; i < node_count; i++) {
                if (nodes[i].radius <= 0.05) continue;
                double dx = (double)x - nodes[i].x;
                double dy = ((double)y - nodes[i].y) * 2.0; /* aspect correction */
                double d2 = dx * dx + dy * dy;
                double r2 = nodes[i].radius * nodes[i].radius;
                if (d2 <= r2 && d2 < best_d2) {
                    best_d2 = d2;
                    best = i;
                }
            }
            if (best < 0) {
                putchar(' ');
            } else {
                int color = 31 + (best % 6);
                char glyph = nodes[best].label[0];
                if (!glyph) glyph = '#';
                printf("\x1b[%dm%c\x1b[0m", color, glyph);
            }
        }
        putchar('\n');
    }
    fflush(stdout);
}

int main(void) {
    if (!load_self_grammar(__FILE__)) {
        /* Fallback production if source file is unavailable at runtime. */
        snprintf(rules[0].lhs, sizeof(rules[0].lhs), "Seed");
        snprintf(rules[0].rhs, sizeof(rules[0].rhs), "Atom | Void");
        rule_count = 1;
    }

    build_ast_from_grammar();

    int tick = 0;
    while (1) {
        int active = step_gc_and_shrink(tick);
        render_voronoi(tick, active);
        if (active == 0 && tick > 0) break;
        tick++;
        usleep(140000);
    }

    printf("\nAll AST nodes garbage-collected; Voronoi map erased.\n");
    return 0;
}