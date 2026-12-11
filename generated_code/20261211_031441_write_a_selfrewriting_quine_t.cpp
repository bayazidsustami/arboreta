#include <iostream>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <random>
#include <chrono>
#include <algorithm>
#include <cctype>

// Self-rewriting quine organism: emits its own source, applies simulated cosmic
// radiation mutations to its mutable genome, rewrites itself on disk when
// requested, and renders an interactive ASCII/ANSI botanical tree of lineage.

namespace {

// Mutable organism genome: encodes generation, radiation flux, and syntax traits.
struct Genome {
    int generation = 0;
    double flux = 0.15; // Simulated cosmic ray hit probability per mutable locus
    std::string codons = "ATGCCGTA_SYNTAX_BLOOM_v1";
};

// Render an interactive-style botanical tree of the mutation lineage in terminal.
void render_botanical_tree(const Genome& g, const std::vector<std::string>& history, int focus_idx) {
    const std::string reset = "\033[0m";
    const std::string bark  = "\033[38;5;130m";
    const std::string leaf  = "\033[38;5;71m";
    const std::string bloom = "\033[38;5;208m";
    const std::string ray   = "\033[38;5;141m";

    std::cout << "\n" << ray << "[Cosmic Flux: " << g.flux
              << " | Generation: " << g.generation
              << " | Genome: " << g.codons << "]" << reset << "\n\n";

    // Crown / canopy built from recorded mutation events
    for (size_t i = 0; i < history.size(); ++i) {
        bool selected = (static_cast<int>(i) == focus_idx);
        std::string indent(history.size() - i, ' ');
        std::string branch = (i % 2 == 0) ? "/~" : "~\\";
        std::string color = selected ? bloom : leaf;
        std::string marker = selected ? " [SELECTED]" : "";
        std::cout << indent << color << branch << " (" << i << ") "
                  << history[i] << marker << reset << "\n";
    }

    // Trunk & roots
    std::string trunk_pad(history.size() + 1, ' ');
    std::cout << trunk_pad << bark << "||" << reset << "\n";
    std::cout << trunk_pad << bark << "/||\\" << reset << "\n";
    std::cout << trunk_pad << bark << "__/||\\__" << reset << "\n\n";
}

// Simulate cosmic radiation striking mutable codons and syntax alias tokens.
bool irradiate(Genome& g, std::vector<std::string>& history, std::mt19937_64& rng) {
    static const char alphabet[] = "ACGT0123456789_+-*~^";
    std::uniform_real_distribution<double> chance(0.0, 1.0);
    std::uniform_int_distribution<size_t> pos_dist(0, g.codons.size() - 1);
    std::uniform_int_distribution<size_t> sym_dist(0, sizeof(alphabet) - 2);

    bool mutated = false;
    int hits = std::max(1, static_cast<int>(g.codons.size() * g.flux));
    for (int h = 0; h < hits; ++h) {
        if (chance(rng) < g.flux) {
            size_t idx = pos_dist(rng);
            char old_c = g.codons[idx];
            char new_c = alphabet[sym_dist(rng)];
            if (old_c != new_c) {
                g.codons[idx] = new_c;
                mutated = true;
                std::ostringstream ev;
                ev << "gen " << (g.generation + 1) << ": locus[" << idx << "] "
                   << old_c << " -> " << new_c;
                history.push_back(ev.str());
            }
        }
    }
    if (mutated) {
        ++g.generation;
    }
    return mutated;
}

// Escape C++ string literal characters so the quine reproduces itself faithfully.
std::string escape_cpp(const std::string& s) {
    std::string out;
    out.reserve(s.size() * 2);
    for (unsigned char c : s) {
        switch (c) {
            case '\\': out += "\\\\"; break;
            case '"':  out += "\\\""; break;
            case '\n': out += "\\n";  break;
            case '\r': out += "\\r";  break;
            case '\t': out += "\\t";  break;
            default:   out += static_cast<char>(c); break;
        }
    }
    return out;
}

// Assemble full self-reproducing source code embedding current genome & history.
std::string build_quine_source(const Genome& g, const std::vector<std::string>& history) {
    // Prefix and suffix wrap a serialized snapshot of state so running the emitted
    // program reproduces the exact evolved source code.
    static const char* kPrefix = R"QUINE_PREFIX(#include <iostream>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>
#include <random>
#include <chrono>
#include <algorithm>
#include <cctype>

namespace {

struct Genome {
    int generation;
    double flux;
    std::string codons;
};

void render_botanical_tree(const Genome& g, const std::vector<std::string>& history, int focus_idx) {
    const std::string reset = "\033[0m";
    const std::string bark  = "\033[38;5;130m";
    const std::string leaf  = "\033[38;5;71m";
    const std::string bloom = "\033[38;5;208m";
    const std::string ray   = "\033[38;5;141m";

    std::cout << "\n" << ray << "[Cosmic Flux: " << g.flux
              << " | Generation: " << g.generation
              << " | Genome: " << g.codons << "]" << reset << "\n\n";

    for (size_t i = 0; i < history.size(); ++i) {
        bool selected = (static_cast<int>(i) == focus_idx);
        std::string indent(history.size() > i ? history.size() - i : 0, ' ');
        std::string branch = (i % 2 == 0) ? "/~" : "~\\";
        std::string color = selected ? bloom : leaf;
        std::string marker = selected ? " [SELECTED]" : "";
        std::cout << indent << color << branch << " (" << i << ") "
                  << history[i] << marker << reset << "\n";
    }

    std::string trunk_pad(history.size() + 1, ' ');
    std::cout << trunk_pad << bark << "||" << reset << "\n";
    std::cout << trunk_pad << bark << "/||\\" << reset << "\n";
    std::cout << trunk_pad << bark << "__/||\\__" << reset << "\n\n";
}

bool irradiate(Genome& g, std::vector<std::string>& history, std::mt19937_64& rng) {
    static const char alphabet[] = "ACGT0123456789_+-*~^";
    std::uniform_real_distribution<double> chance(0.0, 1.0);
    std::uniform_int_distribution<size_t> pos_dist(0, g.codons.size() - 1);
    std::uniform_int_distribution<size_t> sym_dist(0, sizeof(alphabet) - 2);

    bool mutated = false;
    int hits = std::max(1, static_cast<int>(g.codons.size() * g.flux));
    for (int h = 0; h < hits; ++h) {
        if (chance(rng) < g.flux) {
            size_t idx = pos_dist(rng);
            char old_c = g.codons[idx];
            char new_c = alphabet[sym_dist(rng)];
            if (old_c != new_c) {
                g.codons[idx] = new_c;
                mutated = true;
                std::ostringstream ev;
                ev << "gen " << (g.generation + 1) << ": locus[" << idx << "] "
                   << old_c << " -> " << new_c;
                history.push_back(ev.str());
            }
        }
    }
    if (mutated) {
        ++g.generation;
    }
    return mutated;
}

std::string escape_cpp(const std::string& s) {
    std::string out;
    out.reserve(s.size() * 2);
    for (unsigned char c : s) {
        switch (c) {
            case '\\': out += "\\\\"; break;
            case '"':  out += "\\\""; break;
            case '\n': out += "\\n";  break;
            case '\r': out += "\\r";  break;
            case '\t': out += "\\t";  break;
            default:   out += static_cast<char>(c); break;
        }
    }
    return out;
}

)QUINE_PREFIX";

    std::ostringstream state_block;
    state_block << "Genome init_genome{" << g.generation << ", " << g.flux
                << ", \"" << escape_cpp(g.codons) << "\"};\n";
    state_block << "std::vector<std::string> init_history = {";
    for (size_t i = 0; i < history.size(); ++i) {
        if (i > 0) state_block << ", ";
        state_block << "\"" << escape_cpp(history[i]) << "\"";
    }
    state_block << "};\n";

    static const char* kSuffix = R"QUINE_SUFFIX(
std::string assemble_source(const Genome& g, const std::vector<std::string>& history,
                            const std::string& prefix, const std::string& suffix) {
    std::ostringstream sb;
    sb << "Genome init_genome{" << g.generation << ", " << g.flux
       << ", \"" << escape_cpp(g.codons) << "\"};\n";
    sb << "std::vector<std::string> init_history = {";
    for (size_t i = 0; i < history.size(); ++i) {
        if (i > 0) sb << ", ";
        sb << "\"" << escape_cpp(history[i]) << "\"";
    }
    sb << "};\n";

    std::ostringstream out;
    out << prefix;
    out << "static const char* kSavedPrefix = \"" << escape_cpp(prefix) << "\";\n";
    out << "static const char* kSavedSuffix = \"" << escape_cpp(suffix) << "\";\n";
    out << sb.str();
    out << suffix;
    return out.str();
}

} // namespace

int main(int argc, char** argv) {
    Genome genome = init_genome;
    std::vector<std::string> history = init_history;
    int focus = history.empty() ? -1 : static_cast<int>(history.size()) - 1;

    std::mt19937_64 rng(static_cast<uint64_t>(
        std::chrono::steady_clock::now().time_since_epoch().count()));

    // Non-interactive CLI mode when flags are passed; otherwise interactive loop.
    if (argc > 1) {
        for (int i = 1; i < argc; ++i) {
            std::string arg = argv[i];
            if (arg == "--evolve") {
                irradiate(genome, history, rng);
                focus = history.empty() ? -1 : static_cast<int>(history.size()) - 1;
            } else if (arg == "--quine") {
                std::cout << assemble_source(genome, history, kSavedPrefix, kSavedSuffix);
                return 0;
            } else if (arg.rfind("--rewrite=", 0) == 0) {
                std::string path = arg.substr(10);
                std::ofstream ofs(path);
                if (ofs) {
                    ofs << assemble_source(genome, history, kSavedPrefix, kSavedSuffix);
                    std::cout << "Rewrote " << path << " (gen " << genome.generation << ")\n";
                }
                return ofs ? 0 : 1;
            } else if (arg.rfind("--flux=", 0) == 0) {
                genome.flux = std::clamp(std::stod(arg.substr(7)), 0.0, 1.0);
            }
        }
        render_botanical_tree(genome, history, focus);
        return 0;
    }

    std::cout << "Quine Organism Online. Commands: [r]adiate, [n]ext node, [p]rev node, "
                 "[+]flux, [-]flux, [q]uine stdout, [w]rite self (.cpp), [e]xit\n";

    std::string cmd;
    while (true) {
        render_botanical_tree(genome, history, focus);
        std::cout << "> ";
        if (!(std::cin >> cmd)) break;

        if (cmd == "r" || cmd == "radiate") {
            if (!irradiate(genome, history, rng)) {
                history.push_back("gen " + std::to_string(genome.generation) + ": shielded (no hit)");
            }
            focus = static_cast<int>(history.size()) - 1;
        } else if (cmd == "n" || cmd == "next") {
            if (!history.empty()) focus = (focus + 1) % static_cast<int>(history.size());
        } else if (cmd == "p" || cmd == "prev") {
            if (!history.empty()) {
                focus = (focus <= 0) ? static_cast<int>(history.size()) - 1 : focus - 1;
            }
        } else if (cmd == "+") {
            genome.flux = std::min(1.0, genome.flux + 0.1);
        } else if (cmd == "-") {
            genome.flux = std::max(0.0, genome.flux - 0.1);
        } else if (cmd == "q" || cmd == "quine") {
            std::cout << assemble_source(genome, history, kSavedPrefix, kSavedSuffix);
        } else if (cmd == "w" || cmd == "write") {
            std::string target = "evolved_quine.cpp";
            std::ofstream ofs(target);
            if (ofs) {
                ofs << assemble_source(genome, history, kSavedPrefix, kSavedSuffix);
                std::cout << "Self-rewritten to " << target << "\n";
            } else {
                std::cout << "Failed to write " << target << "\n";
            }
        } else if (cmd == "e" || cmd == "exit") {
            break;
        }
    }
    return 0;
}
)QUINE_SUFFIX";

    std::ostringstream out;
    out << kPrefix;
    out << "static const char* kSavedPrefix = \"" << escape_cpp(kPrefix) << "\";\n";
    out << "static const char* kSavedSuffix = \"" << escape_cpp(kSuffix) << "\";\n";
    out << state_block.str();
    out << kSuffix;
    return out.str();
}

} // namespace

int main(int argc, char** argv) {
    Genome genome;
    std::vector<std::string> history = {"seed: primordial syntax"};
    int focus = 0;

    std::mt19937_64 rng(static_cast<uint64_t>(
        std::chrono::steady_clock::now().time_since_epoch().count()));

    if (argc > 1) {
        for (int i = 1; i < argc; ++i) {
            std::string arg = argv[i];
            if (arg == "--evolve") {
                irradiate(genome, history, rng);
                focus = static_cast<int>(history.size()) - 1;
            } else if (arg == "--quine") {
                std::cout << build_quine_source(genome, history);
                return 0;
            } else if (arg.rfind("--rewrite=", 0) == 0) {
                std::string path = arg.substr(10);
                std::ofstream ofs(path);
                if (ofs) {
                    ofs << build_quine_source(genome, history);
                    std::cout << "Rewrote " << path << " (gen " << genome.generation << ")\n";
                }
                return ofs ? 0 : 1;
            } else if (arg.rfind("--flux=", 0) == 0) {
                genome.flux = std::clamp(std::stod(arg.substr(7)), 0.0, 1.0);
            }
        }
        render_botanical_tree(genome, history, focus);
        return 0;
    }

    std::cout << "Quine Organism Online. Commands: [r]adiate, [n]ext node, [p]rev node, "
                 "[+]flux, [-]flux, [q]uine stdout, [w]rite self (.cpp), [e]xit\n";

    std::string cmd;
    while (true) {
        render_botanical_tree(genome, history, focus);
        std::cout << "> ";
        if (!(std::cin >> cmd)) break;

        if (cmd == "r" || cmd == "radiate") {
            if (!irradiate(genome, history, rng)) {
                history.push_back("gen " + std::to_string(genome.generation) + ": shielded (no hit)");
            }
            focus = static_cast<int>(history.size()) - 1;
        } else if (cmd == "n" || cmd == "next") {
            if (!history.empty()) focus = (focus + 1) % static_cast<int>(history.size());
        } else if (cmd == "p" || cmd == "prev") {
            if (!history.empty()) {
                focus = (focus <= 0) ? static_cast<int>(history.size()) - 1 : focus - 1;
            }
        } else if (cmd == "+") {
            genome.flux = std::min(1.0, genome.flux + 0.1);
        } else if (cmd == "-") {
            genome.flux = std::max(0.0, genome.flux - 0.1);
        } else if (cmd == "q" || cmd == "quine") {
            std::cout << build_quine_source(genome, history);
        } else if (cmd == "w" || cmd == "write") {
            std::string target = "evolved_quine.cpp";
            std::ofstream ofs(target);
            if (ofs) {
                ofs << build_quine_source(genome, history);
                std::cout << "Self-rewritten to " << target << "\n";
            } else {
                std::cout << "Failed to write " << target << "\n";
            }
        } else if (cmd == "e" || cmd == "exit") {
            break;
        }
    }
    return 0;
}