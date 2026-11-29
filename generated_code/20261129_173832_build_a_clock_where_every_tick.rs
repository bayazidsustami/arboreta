// Self-rewriting clock & weather-driven sundial-to-abstract-painting renderer (zero external crates).
// Compile & run: `rustc clock_painter.rs -o clock_painter && ./clock_painter`
// Pass `--once` to execute a single tick; pass `--recompile` to recompile `file!()` after each rewrite.

use std::env;
use std::fs;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const TICK_COUNT: u32 = 1;
const TIME_SCALE: f64 = 1.000;
const MORPH_PROGRESS: f64 = 0.000;
const TELEMETRY_TEMP_C: f64 = 12.0;
const TELEMETRY_WIND_KPH: f64 = 14.0;
const TELEMETRY_HUMIDITY: f64 = 65.0;
const TELEMETRY_PRESSURE_HPA: f64 = 1013.0;
const TELEMETRY_CONDITION_SEED: u64 = 42;

#[derive(Clone, Copy)]
struct WeatherTelemetry {
    temp_c: f64,
    wind_kph: f64,
    humidity: f64,
    pressure_hpa: f64,
    seed: u64,
}

fn epoch_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

// Fetches live local weather via wttr.in JSON when available, falling back to mutated state.
fn fetch_local_weather(fallback: WeatherTelemetry) -> WeatherTelemetry {
    let output = Command::new("curl")
        .args(["-fsSL", "--max-time", "2", "[https://wttr.in/?format=j1](https://wttr.in/?format=j1)"])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output();

    let Ok(out) = output else {
        return fallback;
    };
    if !out.status.success() {
        return fallback;
    }
    let body = String::from_utf8_lossy(&out.stdout);
    let temp_c = extract_json_num(&body, "\"temp_C\"").unwrap_or(fallback.temp_c);
    let wind_kph = extract_json_num(&body, "\"windspeedKmph\"").unwrap_or(fallback.wind_kph);
    let humidity = extract_json_num(&body, "\"humidity\"").unwrap_or(fallback.humidity);
    let pressure_hpa = extract_json_num(&body, "\"pressure\"").unwrap_or(fallback.pressure_hpa);

    let mut h: u64 = 0xcbf29ce484222325;
    for b in body.bytes().take(2048) {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }

    WeatherTelemetry {
        temp_c,
        wind_kph,
        humidity,
        pressure_hpa,
        seed: if h == 0 { fallback.seed ^ 0x9e3779b97f4a7c15 } else { h },
    }
}

fn extract_json_num(json: &str, key: &str) -> Option<f64> {
    let idx = json.find(key)?;
    let rest = &json[idx + key.len()..];
    let colon = rest.find(':')?;
    let after_colon = rest[colon + 1..].trim_start().trim_start_matches('"');
    let num_str: String = after_colon
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == '.' || *c == '-')
        .collect();
    num_str.parse::<f64>().ok()
}

fn xorshift64(state: &mut u64) -> f64 {
    let mut x = *state;
    if x == 0 {
        x = 0x517cc1b727220a95;
    }
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    (x as f64) / (u64::MAX as f64)
}

// Computes warped clock time from real epoch seconds and accumulated TIME_SCALE.
fn warped_time(raw_epoch: u64, time_scale: f64, morph: f64, w: WeatherTelemetry) -> (f64, u32, u32, u32) {
    let phase = (raw_epoch as f64) * 0.017453292519943295; // radians
    let weather_drift = (w.pressure_hpa - 1013.25) * 0.002 + (w.wind_kph / 120.0) * phase.sin();
    let effective_rate = (time_scale + weather_drift * morph).clamp(0.25, 3.5);
    let warped_sec = (raw_epoch as f64) * effective_rate;

    let day_secs = warped_sec.rem_euclid(86400.0);
    let hours = ((day_secs / 3600.0).floor() as u32) % 24;
    let minutes = ((day_secs / 60.0).floor() as u32) % 60;
    let seconds = (day_secs.floor() as u32) % 60;
    (effective_rate, hours, minutes, seconds)
}

// Renders a hybrid canvas: crisp sundial gnomon & hour arcs morphing into abstract brushstrokes.
fn render_canvas(
    width: usize,
    height: usize,
    hours: u32,
    minutes: u32,
    seconds: u32,
    morph: f64,
    w: WeatherTelemetry,
) -> String {
    let mut out = String::with_capacity(width * height * 24 + 512);
    let mut rng = w.seed ^ ((seconds as u64 + 1) * 0x9e3779b97f4a7c15);

    // Solar elevation & azimuth approximated from warped clock time.
    let solar_t = ((hours as f64 + minutes as f64 / 60.0 + seconds as f64 / 3600.0) / 24.0)
        * std::f64::consts::TAU;
    let shadow_angle = solar_t - std::f64::consts::FRAC_PI_2;
    let shadow_len = (0.35 + 0.45 * (1.0 - (solar_t - std::f64::consts::PI).cos()).abs())
        * (width.min(height * 2) as f64)
        * 0.35;

    let cx = (width as f64) * 0.5;
    let cy = (height as f64) * 0.5;

    // Weather-driven RGB palettes: warmth from temp_c, cool mist from humidity, motion from wind_kph.
    let warm = ((w.temp_c + 10.0) / 45.0).clamp(0.0, 1.0);
    let humid = (w.humidity / 100.0).clamp(0.0, 1.0);
    let gust = (w.wind_kph / 80.0).clamp(0.0, 1.0);

    let bg_r = (14.0 + warm * 48.0 + morph * 25.0) as u8;
    let bg_g = (18.0 + (1.0 - humid) * 32.0 + morph * 35.0) as u8;
    let bg_b = (28.0 + humid * 65.0 + morph * 45.0) as u8;

    let fg_r = (180.0 + warm * 75.0) as u8;
    let fg_g = (140.0 + (1.0 - gust) * 90.0) as u8;
    let fg_b = (95.0 + humid * 145.0) as u8;

    for y in 0..height {
        for x in 0..width {
            let fx = x as f64;
            let fy = y as f64 * 2.0; // aspect compensation for terminal cells
            let fcy = cy * 2.0;

            let dx = fx - cx;
            let dy = fy - fcy;
            let dist = (dx * dx + dy * dy).sqrt();
            let radius = (width as f64).min(height as f64 * 2.0) * 0.42;

            // Sundial dial ring, 12 hour ticks, and cast shadow ray.
            let ring_dist = (dist - radius).abs();
            let is_dial_ring = ring_dist < 1.15;

            let angle = dy.atan2(dx);
            let tick_sector = ((angle + std::f64::consts::PI) / std::f64::consts::TAU) * 12.0;
            let tick_phase = (tick_sector - tick_sector.round()).abs();
            let is_hour_tick = (dist - radius * 0.92).abs() < 1.4 && tick_phase < 0.08;

            // Distance from line segment (cx, fcy) -> (cx + cos*len, fcy + sin*len).
            let sx = shadow_angle.cos();
            let sy = shadow_angle.sin();
            let proj = (dx * sx + dy * sy).clamp(0.0, shadow_len);
            let perp_x = dx - proj * sx;
            let perp_y = dy - proj * sy;
            let shadow_dist = (perp_x * perp_x + perp_y * perp_y).sqrt();
            let is_gnomon_shadow = shadow_dist < (1.2 + gust * 2.5);

            // Abstract flow field waves modulated by weather telemetry and morph progress.
            let flow_x = fx * (0.045 + gust * 0.04) + (w.temp_c * 0.12) + morph * 3.1;
            let flow_y = fy * (0.045 + humid * 0.035) - (w.pressure_hpa * 0.015);
            let wave = (flow_x.sin() + (flow_y + flow_x * 0.6).cos()) * 0.5;
            let swirl = ((dist * 0.08 - morph * 6.0 + angle * (2.0 + (gust * 4.0).floor()))).sin();
            let paint_field = (wave * 0.6 + swirl * 0.4 + (xorshift64(&mut rng) - 0.5) * 0.25 * morph)
                .clamp(-1.0, 1.0);

            // Blend sundial structure out as morph approaches 1.0, revealing abstract painting.
            let sundial_weight = (1.0 - morph * 0.85).max(0.0);
            let mut ch = ' ';
            let mut r = bg_r;
            let mut g = bg_g;
            let mut b = bg_b;

            if sundial_weight > 0.2 && (is_dial_ring || is_hour_tick) {
                ch = if is_hour_tick { '+' } else { '.' };
                r = fg_r;
                g = fg_g;
                b = fg_b;
            } else if sundial_weight > 0.15 && is_gnomon_shadow {
                ch = '/';
                r = (bg_r as f64 * 0.45) as u8;
                g = (bg_g as f64 * 0.45) as u8;
                b = (bg_b as f64 * 0.55) as u8;
            }

            if morph > 0.05 || paint_field.abs() > 0.35 {
                let intensity = ((paint_field + 1.0) * 0.5).clamp(0.0, 1.0);
                let glyphs = [' ', '.', ':', '-', '=', '+', '*', '#', '%', '@'];
                let g_idx = ((intensity * (glyphs.len() - 1) as f64) as usize).min(glyphs.len() - 1);
                let paint_ch = glyphs[g_idx];

                let pr = ((bg_r as f64) * (1.0 - intensity)
                    + ((60.0 + warm * 185.0 + swirl.abs() * 50.0).min(255.0)) * intensity)
                    as u8;
                let pg = ((bg_g as f64) * (1.0 - intensity)
                    + ((55.0 + (1.0 - gust) * 140.0 + wave.abs() * 75.0).min(255.0)) * intensity)
                    as u8;
                let pb = ((bg_b as f64) * (1.0 - intensity)
                    + ((80.0 + humid * 170.0 + (1.0 - warm) * 60.0).min(255.0)) * intensity)
                    as u8;

                let mix = (morph * 0.85 + 0.15 * intensity).clamp(0.0, 1.0);
                r = ((r as f64) * (1.0 - mix) + (pr as f64) * mix) as u8;
                g = ((g as f64) * (1.0 - mix) + (pg as f64) * mix) as u8;
                b = ((b as f64) * (1.0 - mix) + (pb as f64) * mix) as u8;
                if mix > 0.45 || ch == ' ' {
                    ch = paint_ch;
                }
            }

            out.push_str(&format!("\x1b[38;2;{r};{g};{b}m{ch}"));
        }
        out.push_str("\x1b[0m\n");
    }

    out.push_str(&format!(
        "\x1b[1mSUNDIAL -> ABSTRACT CANVAS\x1b[0m | Tick #{TICK_COUNT} | Warped {:02}:{:02}:{:02} (rate {effective_rate:.3}x) | Morph {:.1}% | {:.1}C, wind {:.1}kph, rh {:.0}%, {:.0}hPa\n",
        hours,
        minutes,
        seconds,
        (1.000), // placeholder overwritten below with actual rate
        morph * 100.0,
        w.temp_c,
        w.wind_kph,
        w.humidity,
        w.pressure_hpa
    ));
    let _ = effective_rate;
    out
}

// Rewrites the `const` declarations inside this very source file (`file!()`) on every tick.
fn rewrite_source(
    source_path: &str,
    next_tick: u32,
    next_scale: f64,
    next_morph: f64,
    w: WeatherTelemetry,
) -> Result<(), String> {
    let src = fs::read_to_string(source_path).map_err(|e| format!("read {source_path}: {e}"))?;
    let mut updated = Vec::with_capacity(src.len() + 128);

    for line in src.lines() {
        if line.starts_with("const TICK_COUNT:") {
            updated.push(format!("const TICK_COUNT: u32 = {next_tick};"));
        } else if line.starts_with("const TIME_SCALE:") {
            updated.push(format!("const TIME_SCALE: f64 = {next_scale:.3};"));
        } else if line.starts_with("const MORPH_PROGRESS:") {
            updated.push(format!("const MORPH_PROGRESS: f64 = {next_morph:.3};"));
        } else if line.starts_with("const TELEMETRY_TEMP_C:") {
            updated.push(format!("const TELEMETRY_TEMP_C: f64 = {:.2};", w.temp_c));
        } else if line.starts_with("const TELEMETRY_WIND_KPH:") {
            updated.push(format!("const TELEMETRY_WIND_KPH: f64 = {:.2};", w.wind_kph));
        } else if line.starts_with("const TELEMETRY_HUMIDITY:") {
            updated.push(format!("const TELEMETRY_HUMIDITY: f64 = {:.2};", w.humidity));
        } else if line.starts_with("const TELEMETRY_PRESSURE_HPA:") {
            updated.push(format!("const TELEMETRY_PRESSURE_HPA: f64 = {:.2};", w.pressure_hpa));
        } else if line.starts_with("const TELEMETRY_CONDITION_SEED:") {
            updated.push(format!("const TELEMETRY_CONDITION_SEED: u64 = {};", w.seed));
        } else {
            updated.push(line.to_string());
        }
    }

    let mut final_text = updated.join("\n");
    if src.ends_with('\n') {
        final_text.push('\n');
    }
    fs::write(source_path, final_text).map_err(|e| format!("write {source_path}: {e}"))?;
    Ok(())
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let once = args.iter().any(|a| a == "--once");
    let recompile = args.iter().any(|a| a == "--recompile");
    let source_path = file!();

    loop {
        let initial_weather = WeatherTelemetry {
            temp_c: TELEMETRY_TEMP_C,
            wind_kph: TELEMETRY_WIND_KPH,
            humidity: TELEMETRY_HUMIDITY,
            pressure_hpa: TELEMETRY_PRESSURE_HPA,
            seed: TELEMETRY_CONDITION_SEED,
        };

        let weather = fetch_local_weather(initial_weather);
        let now = epoch_seconds();
        let (effective_rate, h, m, s) = warped_time(now, TIME_SCALE, MORPH_PROGRESS, weather);

        let mut canvas = render_canvas(76, 22, h, m, s, MORPH_PROGRESS, weather);
        // Replace placeholder rate token in footer with live computed effective_rate.
        canvas = canvas.replace("(rate 1.000x)", &format!("(rate {effective_rate:.3}x)"));

        print!("\x1b[2J\x1b[H{canvas}");

        // Evolve time-flow warp and sundial-to-painting morph, then rewrite own source code.
        let next_tick = TICK_COUNT.saturating_add(1);
        let next_morph = (MORPH_PROGRESS + 0.04 + (weather.humidity / 100.0) * 0.02).min(1.0);
        let delta_scale = ((weather.temp_c - 15.0) * 0.002 + ((next_tick as f64) * 0.37).sin() * 0.015)
            .clamp(-0.05, 0.05);
        let next_scale = (TIME_SCALE + delta_scale).clamp(0.35, 3.00);

        if let Err(err) = rewrite_source(source_path, next_tick, next_scale, next_morph, weather) {
            eprintln!("Source rewrite warning: {err}");
        }

        if recompile {
            let exe_path = env::current_exe().unwrap_or_else(|_| "clock_painter".into());
            let _ = Command::new("rustc")
                .args([source_path, "-o", &exe_path.to_string_lossy()])
                .status();
        }

        if once {
            break;
        }
        thread::sleep(Duration::from_secs(2));
    }
}