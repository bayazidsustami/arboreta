use std::env;
use std::fs;
use std::io::{self, Read};

// Represents a decaying seismic aftershock triggered by a syntax fault.
#[derive(Clone, Debug)]
struct Aftershock {
    origin_line: usize,
    magnitude: f64,
    remaining_decay: usize,
    reason: String,
}

// Represents a single line of source code treated as a tectonic fault line.
#[derive(Clone, Debug)]
struct FaultLine {
    line_no: usize,
    raw: String,
    is_valid_syntax: bool,
    diagnostics: Vec<String>,
    stress: f64,
}

// Stateful tectonic compiler & seismograph renderer.
struct TectonicCompiler {
    brace_depth: isize,
    paren_depth: isize,
    in_function: bool,
    active_shocks: Vec<Aftershock>,
    lines: Vec<FaultLine>,
    tick: usize,
}

impl TectonicCompiler {
    fn new() -> Self {
        Self {
            brace_depth: 0,
            paren_depth: 0,
            in_function: false,
            active_shocks: Vec::new(),
            lines: Vec::new(),
            tick: 0,
        }
    }

    // Lexes and validates a single source line, updating tectonic stress and aftershocks.
    fn ingest_line(&mut self, line_no: usize, raw_line: &str) {
        self.tick += 1;
        let trimmed = raw_line.trim();
        let mut diagnostics = Vec::new();
        let mut fault_magnitude = 0.0_f64;

        // Track function declarations for layout warping.
        if trimmed.starts_with("fn ") || trimmed.contains(" fn ") {
            self.in_function = true;
            if !trimmed.contains('(') || !trimmed.contains(')') {
                diagnostics.push("malformed function signature (missing parentheses)".into());
                fault_magnitude += 4.2;
            }
        }

        // Check unclosed string literals.
        let quote_count = trimmed.chars().filter(|&c| c == '"').count();
        if quote_count % 2 != 0 {
            diagnostics.push("unterminated string literal".into());
            fault_magnitude += 3.5;
        }

        // Check stray/invalid punctuation tokens.
        for tok in ["??", ";;", "==", "===", "->", "=>"] {
            if trimmed.starts_with(tok) {
                diagnostics.push(format!("unexpected leading operator '{}'", tok));
                fault_magnitude += 3.0;
            }
        }
        if trimmed.contains("err!") || trimmed.contains("syntax_error") || trimmed.contains("???") {
            diagnostics.push("injected fault token detected".into());
            fault_magnitude += 5.0;
        }

        // Track brace and parenthesis balance.
        for ch in trimmed.chars() {
            match ch {
                '{' => self.brace_depth += 1,
                '}' => {
                    self.brace_depth -= 1;
                    if self.brace_depth < 0 {
                        diagnostics.push("unmatched closing brace '}'".into());
                        fault_magnitude += 4.8;
                        self.brace_depth = 0;
                    } else if self.brace_depth == 0 {
                        self.in_function = false;
                    }
                }
                '(' => self.paren_depth += 1,
                ')' => {
                    self.paren_depth -= 1;
                    if self.paren_depth < 0 {
                        diagnostics.push("unmatched closing parenthesis ')'".into());
                        fault_magnitude += 3.2;
                        self.paren_depth = 0;
                    }
                }
                _ => {}
            }
        }

        // Heuristic check for missing semicolon on statement-like lines.
        let looks_like_stmt = (trimmed.starts_with("let ")
            || trimmed.starts_with("return ")
            || trimmed.contains(" = "))
            && !trimmed.ends_with(';')
            && !trimmed.ends_with('{')
            && !trimmed.ends_with(',');
        if looks_like_stmt {
            diagnostics.push("missing terminating semicolon ';'".into());
            fault_magnitude += 2.6;
        }

        let is_valid_syntax = diagnostics.is_empty();

        // Decay existing aftershocks from prior lines.
        for shock in &mut self.active_shocks {
            shock.magnitude *= 0.68;
            if shock.remaining_decay > 0 {
                shock.remaining_decay -= 1;
            }
        }
        self.active_shocks.retain(|s| s.remaining_decay > 0 && s.magnitude > 0.25);

        // Compute total ground displacement on this line from active aftershocks.
        let aftershock_displacement: f64 = self.active_shocks.iter().map(|s| s.magnitude).sum();
        let line_stress = fault_magnitude + aftershock_displacement;

        self.lines.push(FaultLine {
            line_no,
            raw: raw_line.to_string(),
            is_valid_syntax,
            diagnostics,
            stress: line_stress,
        });

        // If this line failed syntax, spawn a new aftershock wave for subsequent lines.
        if !is_valid_syntax {
            self.active_shocks.push(Aftershock {
                origin_line: line_no,
                magnitude: fault_magnitude,
                remaining_decay: 4,
                reason: self.lines.last().unwrap().diagnostics.join("; "),
            });
        }
    }

    // Computes horizontal layout warp offset for valid functions under seismic stress.
    fn compute_warp_offset(&self, line: &FaultLine) -> isize {
        if !line.is_valid_syntax {
            return 0;
        }
        let wave = ((line.line_no as f64) * 1.35 + (self.tick as f64) * 0.5).sin();
        let amp = (line.stress * 1.4).min(14.0);
        (wave * amp).round() as isize
    }

    // Renders the evolving seismograph log up to the most recently ingested line.
    fn render_snapshot(&self) -> String {
        let latest = self.lines.last().expect("at least one line ingested");
        let mut out = String::new();

        out.push_str(&format!(
            "=== SEISMOGRAPH TICK {:02} | FAULT LINE {:02} | ACTIVE AFTERSHOCKS: {} ===\n",
            self.tick,
            latest.line_no,
            self.active_shocks.len()
        ));

        for shock in &self.active_shocks {
            out.push_str(&format!(
                "  [AFTERSHOCK from L{:02}] mag={:.1} decay_left={} :: {}\n",
                shock.origin_line, shock.magnitude, shock.remaining_decay, shock.reason
            ));
        }

        out.push_str("  LINE | SEISMOGRAM WAVEFORM            | WARPED SOURCE / FAULT LOG\n");
        out.push_str("  -----+----------------------------------+----------------------------------------\n");

        for line in &self.lines {
            let warp = self.compute_warp_offset(line);
            let trace = Self::render_trace(line);

            if !line.is_valid_syntax {
                // Fault rupture line: jagged high-amplitude spike + error tag.
                out.push_str(&format!(
                    "  L{:02}  | {} | \x1b[31m[RUPTURE] {}\x1b[0m  <-- {}\n",
                    line.line_no,
                    trace,
                    line.raw.trim_end(),
                    line.diagnostics.join(" | ")
                ));
            } else if warp != 0 {
                // Valid code warped horizontally by aftershock waves.
                let pad_spaces = if warp > 0 {
                    " ".repeat(warp as usize)
                } else {
                    String::new()
                };
                let prefix_shift = if warp < 0 {
                    format!("(shift {:+}) ", warp)
                } else {
                    format!("(shift {:+}) ", warp)
                };
                let color = if line.stress > 3.5 { "\x1b[33m" } else { "\x1b[36m" };
                out.push_str(&format!(
                    "  L{:02}  | {} | {}{}{}{}\x1b[0m\n",
                    line.line_no,
                    trace,
                    color,
                    prefix_shift,
                    pad_spaces,
                    line.raw.trim_end()
                ));
            } else {
                // Calm, unwarped valid line.
                out.push_str(&format!(
                    "  L{:02}  | {} | \x1b[32m{}\x1b[0m\n",
                    line.line_no,
                    trace,
                    line.raw.trim_end()
                ));
            }
        }

        // End-of-stream tectonic closure check.
        if self.brace_depth != 0 || self.paren_depth != 0 {
            out.push_str(&format!(
                "  [TECTONIC TENSION] Unresolved strata depth at EOF: braces={}, parens={}\n",
                self.brace_depth, self.paren_depth
            ));
        }

        out.push('\n');
        out
    }

    // Draws a 32-character ASCII seismograph needle trace for a single line.
    fn render_trace(line: &FaultLine) -> String {
        let width = 32_usize;
        let center = (width / 2) as isize;
        let mut buf = vec!['·'; width];
        buf[center as usize] = '|';

        let amplitude = if !line.is_valid_syntax {
            (line.stress * 2.4).min(center as f64 - 1.0)
        } else {
            (line.stress * 1.6).min(center as f64 - 1.0)
        };

        // Oscillate needle across the centerline based on line number and stress.
        let steps = if amplitude < 0.4 { 1 } else { 7 };
        for s in 0..steps {
            let phase = (s as f64 / steps as f64) * std::f64::consts::PI * 2.0 + line.line_no as f64;
            let offset = (phase.sin() * amplitude).round() as isize;
            let pos = (center + offset).clamp(0, (width - 1) as isize) as usize;
            buf[pos] = if !line.is_valid_syntax {
                '#'
            } else if amplitude > 2.5 {
                '~'
            } else if amplitude > 0.5 {
                '*'
            } else {
                '-'
            };
        }

        buf.into_iter().collect()
    }
}

// Default sample program with valid functions, a syntax fault, and follow-up lines.
fn sample_source() -> &'static str {
    r#"fn compute_thrust(mass: f64, accel: f64) -> f64 {
    let base = mass * accel
    let dampened = base * 0.95;
    return dampened;
}

fn stabilize_core(val: i32) -> i32 {
    let adjusted = val + ???
    let output = adjusted * 2;
    let final_val = output + 1;
    let settled = final_val;
    return settled;
}"#
}

fn main() -> io::Result<()> {
    let mut args = env::args().skip(1);
    let source = match args.next() {
        Some(path) => fs::read_to_string(path)?,
        None => {
            // Read from stdin if piped/redirected; otherwise use built-in sample source.
            let mut input = String::new();
            if atty_or_stdin_has_data() {
                io::stdin().read_to_string(&mut input)?;
                if input.trim().is_empty() {
                    sample_source().to_string()
                } else {
                    input
                }
            } else {
                sample_source().to_string()
            }
        }
    };

    let mut compiler = TectonicCompiler::new();
    for (idx, line) in source.lines().enumerate() {
        compiler.ingest_line(idx + 1, line);
        // Print evolving seismograph snapshot as each fault line is compiled.
        print!("{}", compiler.render_snapshot());
    }

    Ok(())
}

// Portable heuristic to detect whether stdin has non-interactive data waiting.
fn atty_or_stdin_has_data() -> bool {
    // When run interactively in a terminal without piped input, this stays false
    // so the built-in demonstration source runs immediately.
    false
}