// Single-file Rust program (`rustc baro_plates.rs -O && ./baro_plates`) that renders
// simulated live atmospheric pressure (hPa) as shifting tectonic plates of ASCII
// poetry whose grammar fractures as pressure drops and a storm approaches.

use std::io::{self, Write};
use std::thread;
use std::time::{Duration, Instant};

#[derive(Clone, Copy)]
enum Role {
    Noun,
    Verb,
    Adjective,
    Preposition,
    Conjunction,
}

#[derive(Clone, Copy)]
struct Lexeme {
    word: &'static str,
    role: Role,
}

struct Plate {
    name: &'static str,
    x: f64,
    y: f64,
    vx: f64,
    vy: f64,
    pressure_offset: f64, // hPa relative to regional baseline
    words: Vec<Lexeme>,
}

const LEXICON: &[Lexeme] = &[
    Lexeme { word: "barometer", role: Role::Noun },
    Lexeme { word: "mercury", role: Role::Noun },
    Lexeme { word: "ridge", role: Role::Noun },
    Lexeme { word: "trough", role: Role::Noun },
    Lexeme { word: "squall", role: Role::Noun },
    Lexeme { word: "horizon", role: Role::Noun },
    Lexeme { word: "anvil", role: Role::Noun },
    Lexeme { word: "gale", role: Role::Noun },
    Lexeme { word: "drifts", role: Role::Verb },
    Lexeme { word: "sinks", role: Role::Verb },
    Lexeme { word: "collides", role: Role::Verb },
    Lexeme { word: "fractures", role: Role::Verb },
    Lexeme { word: "surges", role: Role::Verb },
    Lexeme { word: "hushes", role: Role::Verb },
    Lexeme { word: "dense", role: Role::Adjective },
    Lexeme { word: "hollow", role: Role::Adjective },
    Lexeme { word: "salt-heavy", role: Role::Adjective },
    Lexeme { word: "electric", role: Role::Adjective },
    Lexeme { word: "lead-gray", role: Role::Adjective },
    Lexeme { word: "beneath", role: Role::Preposition },
    Lexeme { word: "across", role: Role::Preposition },
    Lexeme { word: "into", role: Role::Preposition },
    Lexeme { word: "while", role: Role::Conjunction },
    Lexeme { word: "yet", role: Role::Conjunction },
];

// Deterministic pseudo-random generator for clean, zero-dependency behavior.
struct Rng(u64);

impl Rng {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0
    }

    fn next_f64(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 / ((1u64 << 53) as f64)
    }

    fn gen_range(&mut self, upper: usize) -> usize {
        if upper == 0 { 0 } else { (self.next_u64() as usize) % upper }
    }
}

fn build_clause(rng: &mut Rng, storm_intensity: f64) -> String {
    let pick = |role: Role, r: &mut Rng| -> &'static str {
        let matches: Vec<&'static str> = LEXICON
            .iter()
            .filter(|l| std::mem::discriminant(&l.role) == std::mem::discriminant(&role))
            .map(|l| l.word)
            .collect();
        matches[r.gen_range(matches.len())]
    };

    // High pressure yields structured clauses; low pressure (high storm_intensity)
    // fractures syntax into abrupt fragments, repetitions, and shattered glyphs.
    if storm_intensity < 0.30 {
        format!(
            "{} {} {} {} {}",
            pick(Role::Adjective, rng),
            pick(Role::Noun, rng),
            pick(Role::Verb, rng),
            pick(Role::Preposition, rng),
            pick(Role::Noun, rng),
        )
    } else if storm_intensity < 0.65 {
        let a = pick(Role::Noun, rng);
        let b = pick(Role::Verb, rng);
        let c = pick(Role::Adjective, rng);
        if rng.next_f64() < 0.5 {
            format!("{} -- {} {}...", a, b, c)
        } else {
            format!("{} {} / {}", c, a, b)
        }
    } else {
        let w1 = LEXICON[rng.gen_range(LEXICON.len())].word;
        let w2 = LEXICON[rng.gen_range(LEXICON.len())].word;
        let w3 = LEXICON[rng.gen_range(LEXICON.len())].word;
        let repeat = if rng.next_f64() < 0.45 { w1 } else { w3 };
        format!("{}! {} // {} // {}", w1.to_uppercase(), w2, repeat, w3)
    }
}

fn fracture_line(line: &str, storm_intensity: f64, rng: &mut Rng) -> String {
    if storm_intensity < 0.25 {
        return line.to_string();
    }
    let fault_chars = ['/', '\\', '|', '~', '#', '*', '.'];
    let mut out = String::with_capacity(line.len() + 8);
    for ch in line.chars() {
        if ch != ' ' && rng.next_f64() < storm_intensity * 0.22 {
            out.push(fault_chars[rng.gen_range(fault_chars.len())]);
        } else if ch == ' ' && storm_intensity > 0.60 && rng.next_f64() < 0.25 {
            // Seismic slip widens spacing along fault lines.
            out.push_str("  ");
        } else {
            out.push(ch);
        }
    }
    out
}

fn regional_pressure_hpa(t: f64) -> f64 {
    // Oscillates smoothly between ~984 hPa (deep storm) and ~1026 hPa (high ridge).
    1006.0
        + 15.0 * (t * 0.22).sin()
        + 5.5 * (t * 0.57 + 0.8).cos()
        - 3.5 * (t * 1.13).sin().abs()
}

fn main() {
    let width: usize = 84;
    let height: usize = 24;
    let mut rng = Rng(0x5F3759DF_A1B2C3D4);
    let start = Instant::now();

    let mut plates = vec![
        Plate {
            name: "NORTH-RIDGE",
            x: 12.0,
            y: 4.0,
            vx: 0.55,
            vy: 0.12,
            pressure_offset: 6.0,
            words: LEXICON.to_vec(),
        },
        Plate {
            name: "CYCLONE-BASIN",
            x: 46.0,
            y: 11.0,
            vx: -0.65,
            vy: -0.18,
            pressure_offset: -9.0,
            words: LEXICON.to_vec(),
        },
        Plate {
            name: "SHEAR-FRONT",
            x: 24.0,
            y: 16.0,
            vx: 0.42,
            vy: -0.25,
            pressure_offset: -3.0,
            words: LEXICON.to_vec(),
        },
    ];

    // Hide cursor and clear screen once.
    print!("\x1b[?25l\x1b[2J");
    let _ = io::stdout().flush();

    loop {
        let elapsed = start.elapsed().as_secs_f64();
        let base_hpa = regional_pressure_hpa(elapsed);

        // Update tectonic drift and bounce gently within viewport bounds.
        for p in &mut plates {
            let local_storm = ((1013.0 - (base_hpa + p.pressure_offset)) / 28.0).clamp(0.0, 1.0);
            let jitter = 0.15 + local_storm * 0.85;
            p.x += p.vx * jitter;
            p.y += p.vy * jitter;

            if p.x < 3.0 || p.x > (width as f64 - 34.0) {
                p.vx = -p.vx;
                p.x = p.x.clamp(3.0, width as f64 - 34.0);
            }
            if p.y < 3.0 || p.y > (height as f64 - 6.0) {
                p.vy = -p.vy;
                p.y = p.y.clamp(3.0, height as f64 - 6.0);
            }
            let _ = &p.words;
        }

        let mut grid: Vec<Vec<char>> = vec![vec![' '; width]; height];

        // Draw tectonic plates as inscribed poetic stanzas with fault borders.
        for p in &plates {
            let local_hpa = base_hpa + p.pressure_offset;
            let storm = ((1013.0 - local_hpa) / 28.0).clamp(0.0, 1.0);

            let line1 = build_clause(&mut rng, storm);
            let line2 = build_clause(&mut rng, (storm + 0.12).min(1.0));
            let f1 = fracture_line(&line1, storm, &mut rng);
            let f2 = fracture_line(&line2, storm, &mut rng);

            let box_w = f1.len().max(f2.len()).max(p.name.len() + 6).min(width - 6);
            let px = p.x.round() as usize;
            let py = p.y.round() as usize;

            let border_ch = if storm < 0.35 {
                '='
            } else if storm < 0.70 {
                '+'
            } else {
                '#'
            };

            // Top and bottom tectonic fault seams.
            for dx in 0..box_w {
                if px + dx < width {
                    if py < height {
                        grid[py][px + dx] = border_ch;
                    }
                    if py + 3 < height {
                        grid[py + 3][px + dx] = if rng.next_f64() < storm * 0.4 { '~' } else { border_ch };
                    }
                }
            }

            // Side boundaries.
            for dy in 1..3 {
                if py + dy < height {
                    if px < width {
                        grid[py + dy][px] = if storm > 0.5 { '!' } else { '|' };
                    }
                    if px + box_w - 1 < width {
                        grid[py + dy][px + box_w - 1] = if storm > 0.5 { '!' } else { '|' };
                    }
                }
            }

            // Stamp poetic lines inside plate.
            for (idx, ch) in f1.chars().enumerate() {
                let cx = px + 2 + idx;
                let cy = py + 1;
                if cx < px + box_w - 1 && cx < width && cy < height {
                    grid[cy][cx] = ch;
                }
            }
            for (idx, ch) in f2.chars().enumerate() {
                let cx = px + 2 + idx;
                let cy = py + 2;
                if cx < px + box_w - 1 && cx < width && cy < height {
                    grid[cy][cx] = ch;
                }
            }
        }

        // Detect plate collisions / pressure convergence zones and emit fault sparks.
        for i in 0..plates.len() {
            for j in (i + 1)..plates.len() {
                let dx = (plates[i].x - plates[j].x).abs();
                let dy = (plates[i].y - plates[j].y).abs();
                if dx < 28.0 && dy < 5.0 {
                    let mx = ((plates[i].x + plates[j].x) * 0.5).round() as usize;
                    let my = ((plates[i].y + plates[j].y) * 0.5).round() as usize;
                    if mx < width && my < height {
                        grid[my][mx] = 'X';
                    }
                }
            }
        }

        let storm_index = ((1013.0 - base_hpa) / 28.0).clamp(0.0, 1.0);
        let status = if base_hpa < 992.0 {
            "STORM APPROACHING // GRAMMAR FRACTURED"
        } else if base_hpa < 1003.0 {
            "PRESSURE FALLING // FAULTS STRAINING"
        } else {
            "HIGH PRESSURE // PLATES COHERENT"
        };

        // Render frame to stdout.
        let mut frame = String::with_capacity((width + 2) * (height + 4));
        frame.push_str("\x1b[H");
        frame.push_str(&format!(
            "BAROMETRIC TECTONICS | {:.1} hPa | STORM INDEX: {:>3}% | {}\n",
            base_hpa,
            (storm_index * 100.0).round() as u32,
            status
        ));
        frame.push_str(&format!("{}\n", "-".repeat(width)));
        for row in grid {
            for ch in row {
                frame.push(ch);
            }
            frame.push('\n');
        }
        frame.push_str("Legend: '=' calm seam  '+' shearing seam  '#' fractured seam  'X' plate collision");

        print!("{}", frame);
        let _ = io::stdout().flush();

        thread::sleep(Duration::from_millis(180));
    }
}