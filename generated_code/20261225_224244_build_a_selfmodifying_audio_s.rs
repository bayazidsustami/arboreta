// Self-Modifying Source Code Polyrhythmic & Harmonic Drone Synthesizer
// Compile & run: rustc self_synth.rs -O && ./self_synth
// Edit this file while running to shift polyrhythms, syllable accents, and drones.

use std::collections::hash_map::DefaultHasher;
use std::env;
use std::fs;
use std::hash::{Hash, Hasher};
use std::io::{self, Write};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime};

// [LIVE_STATE] pulses=4 drone_hz=110.0 edits=0

#[derive(Clone, Debug)]
struct SynthConfig {
    bpm: f64,
    base_freq: f64,
    kick_step: usize,
    snare_step: usize,
    hat_step: usize,
    drone_ratios: Vec<f64>,
    stress_weights: Vec<f64>,
}

impl Default for SynthConfig {
    fn default() -> Self {
        Self {
            bpm: 120.0,
            base_freq: 110.0,
            kick_step: 4,
            snare_step: 6,
            hat_step: 3,
            drone_ratios: vec![1.0, 1.5, 2.0],
            stress_weights: vec![1.0],
        }
    }
}

/// Counts approximate stressed syllables in a word using vowel-group heuristics.
fn word_stress(word: &str) -> f64 {
    let vowels = ['a', 'e', 'i', 'o', 'u', 'y', 'A', 'E', 'I', 'O', 'U', 'Y'];
    let mut groups = 0usize;
    let mut in_vowel = false;
    for ch in word.chars() {
        let is_v = vowels.contains(&ch);
        if is_v && !in_vowel {
            groups += 1;
        }
        in_vowel = is_v;
    }
    let syllables = groups.max(1) as f64;
    let len_boost = (word.chars().count() as f64 / 6.0).min(1.8);
    (syllables * 0.65 + len_boost * 0.35).clamp(0.4, 3.0)
}

/// Parses source text into polyrhythmic divisions, syllable stress envelopes, and harmonic ratios.
fn analyze_source(src: &str) -> SynthConfig {
    let mut semicolons = 0usize;
    let mut commas = 0usize;
    let mut braces = 0usize;
    let mut colons = 0usize;
    let mut line_lengths = Vec::new();
    let mut stress_weights = Vec::new();

    for line in src.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("// [LIVE_STATE]") {
            continue;
        }
        line_lengths.push(trimmed.chars().count());

        for ch in trimmed.chars() {
            match ch {
                ';' => semicolons += 1,
                ',' => commas += 1,
                '{' | '}' => braces += 1,
                ':' => colons += 1,
                _ => {}
            }
        }

        for token in trimmed.split(|c: char| !c.is_alphanumeric() && c != '_') {
            if !token.is_empty() {
                stress_weights.push(word_stress(token));
            }
        }
    }

    if stress_weights.is_empty() {
        stress_weights.push(1.0);
    }

    let avg_line_len = if line_lengths.is_empty() {
        24.0
    } else {
        line_lengths.iter().sum::<usize>() as f64 / line_lengths.len() as f64
    };

    // Punctuation drives interlocking polyrhythmic cycle lengths.
    let kick_step = ((semicolons % 5) + 3).max(2);
    let snare_step = ((commas % 7) + 4).max(3);
    let hat_step = ((braces % 5) + 2).max(2);

    // Line rhythm and colons modulate tempo and drone root.
    let bpm = (96.0 + (avg_line_len % 48.0) + (colons as f64 * 1.5)).clamp(80.0, 175.0);
    let base_freq = (82.41 + ((semicolons * 7 + braces * 11) % 110) as f64).clamp(65.0, 261.63);

    // Build harmonic drone ratios from line cadence and punctuation balance.
    let fifth = if commas >= semicolons { 1.5 } else { 1.498 };
    let octave = 2.0;
    let overtone = 1.0 + ((line_lengths.len() % 5) as f64) * 0.25;
    let drone_ratios = vec![1.0, fifth, octave, overtone];

    SynthConfig {
        bpm,
        base_freq,
        kick_step,
        snare_step,
        hat_step,
        drone_ratios,
        stress_weights,
    }
}

/// Mutates the live telemetry comment inside the source file on disk when edited.
fn self_modify_source(path: &PathBuf, cfg: &SynthConfig, edit_count: usize) -> io::Result<()> {
    let content = fs::read_to_string(path)?;
    let status_line = format!(
        "// [LIVE_STATE] pulses={} drone_hz={:.1} edits={}",
        cfg.kick_step, cfg.base_freq, edit_count
    );

    let mut updated_lines = Vec::new();
    let mut replaced = false;
    for line in content.lines() {
        if line.trim_start().starts_with("// [LIVE_STATE]") {
            updated_lines.push(status_line.clone());
            replaced = true;
        } else {
            updated_lines.push(line.to_string());
        }
    }

    if !replaced {
        updated_lines.insert(0, status_line);
    }

    let mut new_content = updated_lines.join("\n");
    if content.ends_with('\n') {
        new_content.push('\n');
    }

    if new_content != content {
        fs::write(path, new_content)?;
    }
    Ok(())
}

/// Deterministic pseudo-random sample in [-1.0, 1.0] for percussive noise bursts.
fn noise_sample(seed: u64) -> f64 {
    let mut hasher = DefaultHasher::new();
    seed.hash(&mut hasher);
    let h = hasher.finish();
    ((h as f64 / u64::MAX as f64) * 2.0) - 1.0
}

/// Synthesizes 16-bit mono PCM audio chunks and writes raw PCM to stdout if piped.
fn audio_thread(cfg_arc: Arc<Mutex<SynthConfig>>, write_pcm_stdout: bool) {
    let sample_rate: f64 = 44_100.0;
    let mut phase_drone: Vec<f64> = vec![0.0; 4];
    let mut kick_phase: f64 = 1.0;
    let mut snare_phase: f64 = 1.0;
    let mut hat_phase: f64 = 1.0;
    let mut step_counter: usize = 0;
    let mut samples_in_step: usize = 0;
    let mut global_sample: u64 = 0;

    let mut stdout = io::stdout();

    loop {
        let cfg = {
            let guard = cfg_arc.lock().unwrap();
            guard.clone()
        };

        let sixteenth_sec = 60.0 / cfg.bpm / 4.0;
        let step_len_samples = (sixteenth_sec * sample_rate).max(1.0) as usize;

        if samples_in_step == 0 {
            let stress = cfg.stress_weights[step_counter % cfg.stress_weights.len()];
            let accent = (stress / 2.2).clamp(0.35, 1.45);

            if step_counter % cfg.kick_step == 0 {
                kick_phase = 0.0;
            }
            if step_counter % cfg.snare_step == 0 {
                snare_phase = 0.0;
            }
            if step_counter % cfg.hat_step == 0 {
                hat_phase = 0.0;
            }

            if !write_pcm_stdout {
                let k = if step_counter % cfg.kick_step == 0 { "K" } else { "." };
                let s = if step_counter % cfg.snare_step == 0 { "S" } else { "." };
                let h = if step_counter % cfg.hat_step == 0 { "H" } else { "." };
                eprint!(
                    "\r[BPM {:5.1} | Root {:5.1}Hz | Stress {:.2}] {}{}{} step {:02}",
                    cfg.bpm,
                    cfg.base_freq,
                    accent,
                    k,
                    s,
                    h,
                    step_counter % 32
                );
                let _ = io::stderr().flush();
            }
        }

        let chunk_samples = 256usize;
        let mut pcm_bytes = Vec::with_capacity(chunk_samples * 2);

        for _ in 0..chunk_samples {
            // Shifting harmonic drone bank with subtle slow detuning.
            let mut drone_mix = 0.0;
            for (idx, ratio) in cfg.drone_ratios.iter().enumerate() {
                let lfo = 1.0 + 0.004 * ((global_sample as f64 * 0.00015) + idx as f64).sin();
                let freq = cfg.base_freq * ratio * lfo;
                phase_drone[idx] = (phase_drone[idx] + freq / sample_rate) % 1.0;
                let amp = 0.14 / (idx as f64 + 1.0);
                drone_mix += (phase_drone[idx] * std::f64::consts::TAU).sin() * amp;
            }

            // Polyrhythmic kick (pitch-swept sine).
            let mut kick_mix = 0.0;
            if kick_phase < 1.0 {
                let env = (1.0 - kick_phase).powf(2.5);
                let pitch = 55.0 + 95.0 * (1.0 - kick_phase).powf(3.0);
                kick_mix = (kick_phase * pitch * 0.12).sin() * env * 0.45;
                kick_phase += 1.0 / (sample_rate * 0.14);
            }

            // Polyrhythmic snare (filtered noise + body).
            let mut snare_mix = 0.0;
            if snare_phase < 1.0 {
                let env = (1.0 - snare_phase).powf(2.0);
                snare_mix = noise_sample(global_sample) * env * 0.28;
                snare_phase += 1.0 / (sample_rate * 0.11);
            }

            // Polyrhythmic hi-hat (crisp high-rate burst).
            let mut hat_mix = 0.0;
            if hat_phase < 1.0 {
                let env = (1.0 - hat_phase).powf(3.5);
                let bit = if (global_sample % 3) == 0 { 1.0 } else { -1.0 };
                hat_mix = noise_sample(global_sample ^ 0x9E3779B9) * bit * env * 0.16;
                hat_phase += 1.0 / (sample_rate * 0.045);
            }

            let sample = (drone_mix + kick_mix + snare_mix + hat_mix).clamp(-0.95, 0.95);
            let i16_val = (sample * i16::MAX as f64) as i16;
            pcm_bytes.extend_from_slice(&i16_val.to_le_bytes());

            global_sample += 1;
            samples_in_step += 1;
            if samples_in_step >= step_len_samples {
                samples_in_step = 0;
                step_counter = step_counter.wrapping_add(1);
            }
        }

        if write_pcm_stdout && stdout.write_all(&pcm_bytes).is_err() {
            break;
        }
    }
}

fn resolve_source_path() -> PathBuf {
    // Prefer CLI arg if provided; otherwise locate current source file via file!().
    if let Some(arg) = env::args().nth(1) {
        return PathBuf::from(arg);
    }
    let candidate = PathBuf::from(file!());
    if candidate.exists() {
        return candidate;
    }
    PathBuf::from("self_synth.rs")
}

fn main() {
    let source_path = resolve_source_path();
    let write_pcm_stdout = env::args().any(|a| a == "--pcm");

    let initial_src = fs::read_to_string(&source_path).unwrap_or_default();
    let initial_cfg = analyze_source(&initial_src);
    let cfg_arc = Arc::new(Mutex::new(initial_cfg));

    let audio_cfg = Arc::clone(&cfg_arc);
    thread::spawn(move || {
        audio_thread(audio_cfg, write_pcm_stdout);
    });

    let mut last_modified = fs::metadata(&source_path)
        .and_then(|m| m.modified())
        .unwrap_or_else(|_| SystemTime::now());
    let mut last_src = initial_src;
    let mut edit_count = 0usize;

    if !write_pcm_stdout {
        eprintln!(
            "Watching {} for edits... (Tip: pipe `--pcm` to `aplay -f S16_LE -r 44100`)",
            source_path.display()
        );
    }

    loop {
        thread::sleep(Duration::from_millis(250));

        let Ok(meta) = fs::metadata(&source_path) else {
            continue;
        };
        let Ok(modified) = meta.modified() else {
            continue;
        };

        if modified != last_modified {
            last_modified = modified;
            if let Ok(current_src) = fs::read_to_string(&source_path) {
                // Ignore changes caused solely by our own [LIVE_STATE] comment update.
                let strip_state = |s: &str| -> String {
                    s.lines()
                        .filter(|l| !l.trim_start().starts_with("// [LIVE_STATE]"))
                        .collect::<Vec<_>>()
                        .join("\n")
                };

                if strip_state(&current_src) != strip_state(&last_src) {
                    edit_count += 1;
                    let next_cfg = analyze_source(&current_src);
                    {
                        let mut guard = cfg_arc.lock().unwrap();
                        *guard = next_cfg.clone();
                    }
                    let _ = self_modify_source(&source_path, &next_cfg, edit_count);
                    if let Ok(reloaded) = fs::read_to_string(&source_path) {
                        last_src = reloaded;
                        if let Ok(m2) = fs::metadata(&source_path).and_then(|m| m.modified()) {
                            last_modified = m2;
                        }
                    } else {
                        last_src = current_src;
                    }
                }
            }
        }
    }
}