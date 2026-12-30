#include <algorithm>
#include <cmath>
#include <complex>
#include <fstream>
#include <iomanip>
#include <iostream>
#include#include <numeric>
#include <set>
#include <sstream>
#include <string>
#include <vector>

using Cx = std::complex<double>;
constexpr double kPi = 3.14159265358979323846;

struct Tile {
    int id = 0;
    int depth = 0;
    int state = 0;
    int prime_sum = 2;
    double resonance = 0.0;
    Cx center{0.0, 0.0};
    std::vector<Cx> verts;
    std::vector<int> neighbors;
};

// Mobius transformation on the Poincare disk: f(z) = e^{i*theta} * (z + a) / (1 + conj(a)*z), |a| < 1
inline Cx mobius(Cx z, Cx a, double phase = 0.0) {
    Cx rot(std::cos(phase), std::sin(phase));
    return rot * (z + a) / (1.0 + std::conj(a) * z);
}

// Hyperbolic distance on the Poincare disk
inline double hyp_dist(Cx u, Cx v) {
    double num = 2.0 * std::norm(u - v);
    double den = (1.0 - std::norm(u)) * (1.0 - std::norm(v));
    return std::acosh(1.0 + num / std::max(1e-12, den));
}

// Canonical key for deduplicating hyperbolic points inside the disk
inline long long point_key(Cx z, double scale = 1e6) {
    long long x = static_cast<long long>(std::llround(z.real() * scale));
    long long y = static_cast<long long>(std::llround(z.imag() * scale));
    return (x << 32) ^ (y * 2654435761LL);
}

// Sum of prime factors (with multiplicity); maps n <= 1 to 2 for clean harmonic denominators
int prime_factor_sum(int n) {
    if (n <= 1) return 2;
    int sum = 0;
    while (n % 2 == 0) {
        sum += 2;
        n /= 2;
    }
    for (int d = 3; d * d <= n; d += 2) {
        while (n % d == 0) {
            sum += d;
            n /= d;
        }
    }
    if (n > 1) sum += n;
    return std::max(2, sum);
}

// Build a {7, 3} hyperbolic heptagonal tiling within a target Poincare radius
std::vector<Tile> build_poincare_tiles(int max_depth = 3, double max_radius = 0.93) {
    // In a regular {7, 3} tiling, interior angle is 2*pi/3 and central angle is 2*pi/7
    // Hyperbolic circumradius r of a regular p-gon with vertex angle 2*pi/q:
    // cosh(r) = cos(pi/p) / sin(pi/q) -> in Poincare disk, euclidean radius = tanh(r/2)
    constexpr int p = 7;
    constexpr int q = 3;
    double cosh_r = std::cos(kPi / p) / std::sin(kPi / q);
    double r_hyp = std::acosh(std::max(1.0001, cosh_r));
    double euclid_r = std::tanh(0.5 * r_hyp);

    // Distance from origin to edge midpoint for reflection across an edge
    double cosh_m = std::cos(kPi / q) / std::sin(kPi / p);
    double m_hyp = std::acosh(std::max(1.0001, cosh_m));
    double step_hyp = 2.0 * m_hyp;
    double step_euclid = std::tanh(0.5 * step_hyp);

    auto make_heptagon = [&](Cx c, double rot_angle) {
        std::vector<Cx> v;
        v.reserve(p);
        for (int k = 0; k < p; ++k) {
            double ang = rot_angle + 2.0 * kPi * k / p;
            Cx local_pt(euclid_r * std::cos(ang), euclid_r * std::sin(ang));
            // Translate local_pt from origin to c via Poincare addition
            Cx placed = mobius(local_pt, c, 0.0);
            if (std::abs(placed) > 0.985) {
                placed *= 0.985 / std::abs(placed);
            }
            v.push_back(placed);
        }
        return v;
    };

    std::vector<Tile> tiles;
    std::map<long long, int> seen;

    auto try_add = [&](Cx center, double rot, int depth) -> int {
        if (std::abs(center) > max_radius) return -1;
        long long k = point_key(center);
        auto it = seen.find(k);
        if (it != seen.end()) return it->second;

        int id = static_cast<int>(tiles.size());
        Tile t;
        t.id = id;
        t.depth = depth;
        t.center = center;
        t.verts = make_heptagon(center, rot);
        t.prime_sum = prime_factor_sum(id + 2);
        t.state = (t.prime_sum % 7);
        seen[k] = id;
        tiles.push_back(std::move(t));
        return id;
    };

    struct QueueItem {
        int id;
        double rot;
    };
    std::vector<QueueItem> frontier;
    int root_id = try_add({0.0, 0.0}, kPi / 2.0, 0);
    frontier.push_back({root_id, kPi / 2.0});

    for (int d = 1; d <= max_depth; ++d) {
        std::vector<QueueItem> next_frontier;
        for (const auto& item : frontier) {
            const Tile& cur = tiles[item.id];
            for (int e = 0; e < p; ++e) {
                double edge_normal_ang = item.rot + 2.0 * kPi * (e + 0.5) / p;
                Cx dir(std::cos(edge_normal_ang), std::sin(edge_normal_ang));
                Cx step_vec = step_euclid * dir;
                Cx next_center = mobius(step_vec, cur.center, 0.0);
                double next_rot = edge_normal_ang + kPi;
                int nid = try_add(next_center, next_rot, d);
                if (nid >= 0) {
                    next_frontier.push_back({nid, next_rot});
                }
            }
        }
        frontier = std::move(next_frontier);
    }

    // Connect hyperbolic neighbors by shared vertices or proximity in hyperbolic space
    for (size_t i = 0; i < tiles.size(); ++i) {
        for (size_t j = i + 1; j < tiles.size(); ++j) {
            int shared_verts = 0;
            for (const auto& vi : tiles[i].verts) {
                for (const auto& vj : tiles[j].verts) {
                    if (std::abs(vi - vj) < 1e-3) {
                        ++shared_verts;
                    }
                }
            }
            if (shared_verts >= 2 || hyp_dist(tiles[i].center, tiles[j].center) < 2.25 * m_hyp) {
                tiles[i].neighbors.push_back(static_cast<int>(j));
                tiles[j].neighbors.push_back(static_cast<int>(i));
            }
        }
    }

    return tiles;
}

// Compute harmonic resonance from neighbor prime-factor sums and advance cellular automaton
void step_automaton(std::vector<Tile>& tiles, int tick) {
    const int num_states = 8;
    std::vector<int> next_states(tiles.size(), 0);
    std::vector<double> next_resonance(tiles.size(), 0.0);

    for (size_t i = 0; i < tiles.size(); ++i) {
        const Tile& t = tiles[i];
        double harmonic_sum = 0.0;
        double phase_wave = 0.0;

        for (int n_idx : t.neighbors) {
            const Tile& nb = tiles[n_idx];
            double dist = std::max(0.1, hyp_dist(t.center, nb.center));
            // Harmonic ratio between prime-factor sums weighted by hyperbolic decay
            double ratio = static_cast<double>(nb.prime_sum) / static_cast<double>(t.prime_sum);
            double overtone = std::cos(2.0 * kPi * ratio + 0.35 * tick + 0.7 * nb.state);
            double weight = 1.0 / (1.0 + 0.5 * dist);
            harmonic_sum += weight * (overtone / std::max(1.0, std::abs(nb.prime_sum - t.prime_sum) + 1.0));
            phase_wave += std::sin(kPi * ratio * (nb.state + 1)) * weight;
        }

        double self_osc = std::cos(0.4 * tick * (t.prime_sum % 5 + 1) + std::arg(t.center + 1e-4));
        double total_resonance = harmonic_sum + 0.25 * self_osc;
        next_resonance[i] = total_resonance;

        // Map continuous harmonic resonance + neighbor state parity into discrete glass state [0..7]
        double norm_res = 0.5 + 0.5 * std::tanh(1.8 * total_resonance + 0.6 * phase_wave);
        int delta = static_cast<int>(std::floor(norm_res * num_states)) + (t.state % 2);
        next_states[i] = (t.state + delta + num_states) % num_states;
    }

    for (size_t i = 0; i < tiles.size(); ++i) {
        tiles[i].resonance = next_resonance[i];
        tiles[i].state = next_states[i];
        // Slowly modulate prime-factor seed via state transition for rich long-horizon evolution
        tiles[i].prime_sum = prime_factor_sum(tiles[i].prime_sum + next_states[i] + (tick % 3));
    }
}

// Map glass state & resonance to a luminous stained-glass hex color
std::string glass_color(int state, double resonance, int depth) {
    static const char* palette[8] = {
        "#D92B4B", // Ruby
        "#E87A1E", // Amber
        "#F2C12E", // Topaz Gold
        "#1D9A78", // Emerald
        "#1877B8", // Cobalt Sapphire
        "#6A4C93", // Amethyst
        "#C84B8A", // Rose Quartz
        "#2BB0A6"  // Turquoise Glass
    };
    std::string base = palette[state % 8];
    if (std::abs(resonance) > 0.65 && depth <= 2) {
        return (resonance > 0.0) ? "#FFD166" : "#3A86FF";
    }
    return base;
}

// Render a tile as a stained-glass facet with inner bevel highlight and lead came border
void write_stained_glass_svg(const std::vector<Tile>& tiles, const std::string& filename, int tick) {
    constexpr int size = 1000;
    constexpr double cx = size * 0.5;
    constexpr double cy = size * 0.5;
    constexpr double disk_r = size * 0.46;

    auto to_svg = [&](Cx z) -> std::pair<double, double> {
        return {cx + z.real() * disk_r, cy - z.imag() * disk_r};
    };

    std::ofstream out(filename);
    out << std::fixed << std::setprecision(2);
    out << "<svg xmlns=\"[http://www.w3.org/2000/svg](http://www.w3.org/2000/svg)\" viewBox=\"0 0 " << size << " " << size
        << "\" width=\"" << size << "\" height=\"" << size << "\">\n";
    out << "  <defs>\n"
        << "    <radialGradient id=\"bgGlow\" cx=\"50%\" cy=\"50%\" r=\"55%\">\n"
        << "      <stop offset=\"0%\" stop-color=\"#1B1826\"/>\n"
        << "      <stop offset=\"82%\" stop-color=\"#0D0C14\"/>\n"
        << "      <stop offset=\"100%\" stop-color=\"#060609\"/>\n"
        << "    </radialGradient>\n"
        << "    <clipPath id=\"poincareClip\">\n"
        << "      <circle cx=\"" << cx << "\" cy=\"" << cy << "\" r=\"" << disk_r << "\"/>\n"
        << "    </clipPath>\n"
        << "  </defs>\n";

    out << "  <rect width=\"" << size << "\" height=\"" << size << "\" fill=\"url(#bgGlow)\"/>\n";
    out << "  <g clip-path=\"url(#poincareClip)\">\n";

    // Draw outer tiles first so central tiles sit cleanly above overlap
    std::vector<int> order(tiles.size());
    std::iota(order.begin(), order.end(), 0);
    std::sort(order.begin(), order.end(), [&](int a, int b) {
        return std::abs(tiles[a].center) > std::abs(tiles[b].center);
    });

    for (int idx : order) {
        const Tile& t = tiles[idx];
        if (t.verts.size() < 3) continue;

        std::string fill = glass_color(t.state, t.resonance, t.depth);
        double opacity = std::clamp(0.62 + 0.30 * std::tanh(std::abs(t.resonance) + 0.3), 0.55, 0.95);

        out << "    <polygon points=\"";
        for (size_t k = 0; k < t.verts.size(); ++k) {
            auto [px, py] = to_svg(t.verts[k]);
            if (k > 0) out << " ";
            out << px << "," << py;
        }
        out << "\" fill=\"" << fill << "\" fill-opacity=\"" << opacity
            << "\" stroke=\"#121018\" stroke-width=\"3.2\" stroke-linejoin=\"round\"/>\n";

        // Inner bevel facet pulled slightly toward tile centroid for stained-glass depth
        Cx centroid{0.0, 0.0};
        for (const auto& v : t.verts) centroid += v;
        centroid /= static_cast<double>(t.verts.size());

        out << "    <polygon points=\"";
        for (size_t k = 0; k < t.verts.size(); ++k) {
            Cx inset = centroid + 0.72 * (t.verts[k] - centroid);
            auto [px, py] = to_svg(inset);
            if (k > 0) out << " ";
            out << px << "," << py;
        }
        out << "\" fill=\"none\" stroke=\"#FFF8E7\" stroke-opacity=\"0.24\" stroke-width=\"1.2\"/>\n";

        // Resonance node dot at tile center
        auto [ccx, ccy] = to_svg(t.center);
        double dot_r = std::clamp(2.2 + 2.8 * std::abs(t.resonance), 2.0, 6.5);
        out << "    <circle cx=\"" << ccx << "\" cy=\"" << ccy << "\" r=\"" << dot_r
            << "\" fill=\"#FFFDF7\" fill-opacity=\"0.42\"/>\n";
    }

    out << "  </g>\n";
    // Outer brass/leaded boundary ring for the Poincare disk
    out << "  <circle cx=\"" << cx << "\" cy=\"" << cy << "\" r=\"" << disk_r
        << "\" fill=\"none\" stroke=\"#C9A24D\" stroke-width=\"5\"/>\n";
    out << "  <text x=\"" << cx << "\" y=\"" << (size - 16)
        << "\" text-anchor=\"middle\" fill=\"#D8CFE8\" font-family=\"sans-serif\" font-size=\"14\">"
        << "Poincare {7,3} Harmonic Prime Automaton - Frame " << tick << "</text>\n";
    out << "</svg>\n";
}

int main() {
    constexpr int kDepth = 3;
    constexpr int kFrames = 6;

    std::vector<Tile> tiles = build_poincare_tiles(kDepth, 0.93);
    if (tiles.empty()) {
        std::cerr << "Failed to generate Poincare tiles.\n";
        return 1;
    }

    for (int f = 0; f < kFrames; ++f) {
        std::ostringstream fname;
        fname << "stained_glass_poincare_" << std::setw(2) << std::setfill('0') << f << ".svg";
        write_stained_glass_svg(tiles, fname.str(), f);
        step_automaton(tiles, f);
    }

    std::cout << "Generated " << kFrames << " stained-glass SVG frames across "
              << tiles.size() << " hyperbolic tiles.\n";
    return 0;
}