//! Live Wind & Air Pressure Ink Typography
//! Run with: `rustc ink_wind_type.rs -o ink_wind_type && ./ink_wind_type`
//! Optional env vars: WIND_MPS (e.g. "12.5"), PRESSURE_HPA (e.g. "1008.2"), INK_TEXT="DRIFTING INK"

use std::env;
use std::f64::consts::TAU;
use std::io::{self, Write};
use std::net::TcpStream;
use std::io::{Read as IoRead};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

struct WeatherState {
    wind_speed_mps: f64,
    wind_dir_rad: f64,
    pressure_hpa: f64,
    pressure_delta_hpa: f64, // positive = rising/dense, negative = falling/swirling
}

impl WeatherState {
    // Attempts a quick non-blocking-style HTTP fetch to Open-Meteo for Chicago;
    // falls back seamlessly to organic sinusoidal telemetry if offline.
    fn sample(phase: f64, prev_pressure: f64) -> Self {
        if let Some((w_mps, w_deg, p_hpa)) = fetch_open_meteo_chicago() {
            let delta = (p_hpa - prev_pressure).clamp(-12.0, 12.0);
            return Self {
                wind_speed_mps: w_mps.max(0.2),
                wind_dir_rad: w_deg.to_radians(),
                pressure_hpa: p_hpa,
                pressure_delta_hpa: delta,
            };
        }

        let base_wind = env::var("WIND_MPS")
            .ok()
            .and_then(|s| s.parse::<f64>().ok())
            .unwrap_or_else(|| 6.5 + 4.5 * (phase * 0.17).sin() + 1.8 * (phase * 0.43).cos());

        let wind_dir_rad = (phase * 0.07) + 0.55 * (phase * 0.19).sin();

        let target_pressure = env::var("PRESSURE_HPA")
            .ok()
            .and_then(|s| s.parse::<f64>().ok())
            .unwrap_or_else(|| 1013.25 + 14.0 * (phase * 0.11).sin() - 6.0 * (phase * 0.29).cos());

        let pressure_delta_hpa = (target_pressure - prev_pressure) * 0.35
            + 3.2 * (phase * 0.23).cos();

        Self {
            wind_speed_mps: base_wind.max(0.2),
            wind_dir_rad,
            pressure_hpa: prev_pressure + pressure_delta_hpa * 0.1,
            pressure_delta_hpa,
        }
    }
}

fn fetch_open_meteo_chicago() -> Option<(f64, f64, f64)> {
    let host = "api.open-meteo.com:80";
    let mut stream = TcpStream::connect_timeout(
        &host.parse().ok().or_else(|| {
            use std::net::ToSocketAddrs;
            host.to_socket_addrs().ok()?.next()
        })?,
        Duration::from_millis(350),
    )
    .ok()?;
    stream.set_read_timeout(Some(Duration::from_millis(350))).ok()?;
    stream.set_write_timeout(Some(Duration::from_millis(350))).ok()?;

    let req = concat!(
        "GET /v1/forecast?latitude=41.8781&longitude=-87.6298",
        "&current=wind_speed_10m,wind_direction_10m,surface_pressure HTTP/1.0\r\n",
        "Host: api.open-meteo.com\r\n",
        "Connection: close\r\n\r\n"
    );
    stream.write_all(req.as_bytes()).ok()?;

    let mut raw = String::new();
    stream.read_to_string(&mut raw).ok()?;
    let body = raw.split("\r\n\r\n").nth(1)?;

    let wind_kmh = extract_json_number(body, "wind_speed_10m")?;
    let wind_deg = extract_json_number(body, "wind_direction_10m")?;
    let pressure = extract_json_number(body, "surface_pressure")?;

    Some((wind_kmh / 3.6, wind_deg, pressure))
}

fn extract_json_number(json: &str, key: &str) -> Option<f64> {
    let needle = format!("\"{}\"", key);
    let idx = json.find(&needle)?;
    let rest = &json[idx + needle.len()..];
    let colon = rest.find(':')?;
    let num_str: String = rest[colon + 1..]
        .chars()
        .skip_while(|c| c.is_whitespace())
        .take_while(|c| c.is_ascii_digit() || *c == '.' || *c == '-')
        .collect();
    num_str.parse::<f64>().ok()
}

// Smooth periodic value noise for liquid ink distortion
fn hash2(ix: i64, iy: i64) -> f64 {
    let n = ix.wrapping_mul(374761393)
        .wrapping_add(iy.wrapping_mul(668265263))
        ^ (ix.wrapping_mul(1274126177));
    let m = (n ^ (n >> 13)).wrapping_mul(1274126177);
    let u = ((m ^ (m >> 16)) as u64) & 0xFFFF_FFFF;
    (u as f64) / (0xFFFF_FFFF_u64 as f64)
}

fn smoothstep(t: f64) -> f64 {
    t * t * (3.0 - 2.0 * t)
}

fn value_noise(x: f64, y: f64) -> f64 {
    let ix = x.floor() as i64;
    let iy = y.floor() as i64;
    let fx = smoothstep(x - x.floor());
    let fy = smoothstep(y - y.floor());

    let v00 = hash2(ix, iy);
    let v10 = hash2(ix + 1, iy);
    let v01 = hash2(ix, iy + 1);
    let v11 = hash2(ix + 1, iy + 1);

    let top = v00 + (v10 - v00) * fx;
    let bot = v01 + (v11 - v01) * fx;
    top + (bot - top) * fy
}

fn fbm(x: f64, y: f64) -> f64 {
    let mut sum = 0.0;
    let mut amp = 0.55;
    let mut freq = 1.0;
    let mut norm = 0.0;
    for _ in 0..3 {
        sum += amp * value_noise(x * freq, y * freq);
        norm += amp;
        amp *= 0.48;
        freq *= 2.03;
    }
    sum / norm
}

// Curl-like 2D flow field driven by wind vector and barometric pressure shifts
fn ink_velocity(x: f64, y: f64, t: f64, wx: &WeatherState) -> (f64, f64) {
    let wind_mag = (wx.wind_speed_mps / 12.0).clamp(0.15, 2.2);
    let adv_x = wx.wind_dir_rad.cos() * wind_mag * 1.4;
    let adv_y = wx.wind_dir_rad.sin() * wind_mag * 0.7;

    // Pressure drops spin eddies faster; pressure rises thicken & calm the ink
    let swirl_strength = (0.85 - wx.pressure_delta_hpa * 0.14).clamp(0.25, 2.1);
    let eps = 0.08;
    let n_y1 = fbm(x * 0.11 + t * 0.12, (y + eps) * 0.16 - t * 0.09);
    let n_y0 = fbm(x * 0.11 + t * 0.12, (y - eps) * 0.16 - t * 0.09);
    let n_x1 = fbm((x + eps) * 0.11 + t * 0.12, y * 0.16 - t * 0.09);
    let n_x0 = fbm((x - eps) * 0.11 + t * 0.12, y * 0.16 - t * 0.09);

    let curl_x = (n_y1 - n_y0) / (2.0 * eps);
    let curl_y = -(n_x1 - n_x0) / (2.0 * eps);

    (
        adv_x + curl_x * swirl_strength * 2.4,
        adv_y + curl_y * swirl_strength * 1.3,
    )
}

struct InkGlyph {
    ch: char,
    base_x: f64,
    base_y: f64,
    x: f64,
    y: f64,
    vx: f64,
    vy: f64,
    phase: f64,
}

fn build_glyphs(text: &str, cols: usize, rows: usize) -> Vec<InkGlyph> {
    let lines: Vec<&str> = text.split('\n').collect();
    let mut glyphs = Vec::new();
    let total_lines = lines.len() as f64;

    for (li, line) in lines.iter().enumerate() {
        let chars: Vec<char> = line.chars().collect();
        let spacing = 3.0_f64;
        let line_w = (chars.len() as f64) * spacing;
        let start_x = ((cols as f64) - line_w) * 0.5;
        let center_y = (rows as f64) * 0.5;
        let offset_y = (li as f64 - (total_lines - 1.0) * 0.5) * 4.5;
        let base_y = center_y + offset_y;

        for (ci, &ch) in chars.iter().enumerate() {
            if ch == ' ' {
                continue;
            }
            let base_x = start_x + (ci as f64) * spacing;
            glyphs.push(InkGlyph {
                ch,
                base_x,
                base_y,
                x: base_x,
                y: base_y,
                vx: 0.0,
                vy: 0.0,
                phase: (ci as f64) * 0.71 + (li as f64) * 1.37,
            });
        }
    }
    glyphs
}

// Warps a single glyph into a liquid ink filament / plume across nearby cells
fn stamp_ink_glyph(
    grid: &mut Vec<Vec<(f64, u8, u8, u8)>>, // (density, r, g, b)
    g: &InkGlyph,
    t: f64,
    wx: &WeatherState,
) {
    let rows = grid.len();
    let cols = grid[0].len();

    // Pressure delta shifts ink hue: falling pressure -> deep indigo/violet; rising -> teal/cerulean
    let p_shift = (wx.pressure_delta_hpa / 6.0).clamp(-1.0, 1.0);
    let wind_norm = (wx.wind_speed_mps / 14.0).clamp(0.0, 1.0);

    let r = (35.0 + 95.0 * (0.5 - 0.5 * p_shift) + 45.0 * wind_norm).clamp(0.0, 255.0) as u8;
    let gr = (115.0 + 75.0 * (0.5 + 0.5 * p_shift) + 30.0 * (g.phase + t).sin().abs()).clamp(0.0, 255.0) as u8;
    let b = (195.0 + 55.0 * (1.0 - wind_norm * 0.5)).clamp(0.0, 255.0) as u8;

    // Sample a local field around the glyph and advect sample points backward/forward
    let radius_x = 5.0 + wind_norm * 4.5;
    let radius_y = 3.2 + (1.0 - p_shift.abs()) * 1.8;

    let min_c = ((g.x - radius_x).floor() as isize).max(0) as usize;
    let max_c = ((g.x + radius_x).ceil() as isize).min(cols as isize - 1) as usize;
    let min_r = ((g.y - radius_y).floor() as isize).max(0) as usize;
    let max_r = ((g.y + radius_y).ceil() as isize).min(rows as isize - 1) as usize;

    let warp_amp = 0.75 + wind_norm * 1.65;

    for row in min_r..=max_r {
        for col in min_c..=max_c {
            let fx = col as f64;
            let fy = row as f64;

            // Warp coordinates like ink bleeding along streamlines
            let n_field = fbm(
                fx * 0.14 + g.phase * 0.3 + t * 0.15,
                fy * 0.22 - t * 0.11,
            );
            let angle = n_field * TAU * 1.5 + wx.wind_dir_rad;
            let wx_off = angle.cos() * warp_amp;
            let wy_off = angle.sin() * warp_amp * 0.55;

            let dx = (fx + wx_off - g.x) / (radius_x * 0.42);
            let dy = (fy + wy_off - g.y) / (radius_y * 0.45);
            let dist2 = dx * dx + dy * dy;

            if dist2 < 2.6 {
                // Character-specific silhouette modulation so the letter remains recognizable yet melted
                let char_seed = ((g.ch as u32).wrapping_mul(2654435761) % 97) as f64 * 0.05;
                let filament = (0.5 + 0.5 * ((fx * 0.55 + fy * 0.85) + n_field * 5.0 + char_seed + t * 1.4).sin()).powf(1.4);
                let core = (-dist2 * 1.35).exp();
                let ink = core * (0.45 + 0.75 * filament);

                let cell = &mut grid[row][col];
                let new_d = (cell.0 + ink).min(1.0);
                let blend = if new_d > 0.0 { ink / (cell.0 + ink) } else { 0.0 };
                cell.1 = ((cell.1 as f64) * (1.0 - blend) + (r as f64) * blend) as u8;
                cell.2 = ((cell.2 as f64) * (1.0 - blend) + (gr as f64) * blend) as u8;
                cell.3 = ((cell.3 as f64) * (1.0 - blend) + (b as f64) * blend) as u8;
                cell.0 = new_d;
            }
        }
    }
}

fn density_to_char(d: f64, ch: char, is_center: bool) -> char {
    if is_center && d > 0.32 {
        return ch;
    }
    const RAMP: &[char] = &[' ', '·', '∙', '░', '▒', '▓', '█'];
    let idx = ((d * (RAMP.len() as f64 - 0.001)).floor() as usize).min(RAMP.len() - 1);
    RAMP[idx]
}

fn main() -> io::Result<()> {
    let cols: usize = 88;
    let rows: usize = 26;

    let text = env::var("INK_TEXT").unwrap_or_else(|_| "BAROMETRIC\nINK DRIFT".to_string());
    let mut glyphs = build_glyphs(&text, cols, rows);

    let mut wx = WeatherState::sample(0.0, 1013.25);
    let mut last_weather_poll = Instant::now();
    let start = Instant::now();
    let mut prev_frame_time = Instant::now();

    let mut out = io::BufWriter::with_capacity(65536, io::stdout());
    write!(out, "\x1b[?25l\x1b[2J")?;
    out.flush()?;

    let epoch_seed = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as f64;

    loop {
        let now = Instant::now();
        let dt = now.duration_since(prev_frame_time).as_secs_f64().clamp(0.005, 0.08);
        prev_frame_time = now;

        let elapsed = now.duration_since(start).as_secs_f64() + (epoch_seed % 1000.0);

        if last_weather_poll.elapsed() >= Duration::from_secs(3) {
            wx = WeatherState::sample(elapsed, wx.pressure_hpa);
            last_weather_poll = now;
        }

        // Viscous fluid damping: higher pressure delta (stiff/dense) damps faster, lower swirls
        let viscosity = (1.6 + wx.pressure_delta_hpa * 0.25).clamp(0.6, 3.5);
        let tether_stiffness = 0.22;

        // Ink pool grid with slow diffusion/evaporation
        let mut grid = vec![vec![(0.0_f64, 18_u8, 26_u8, 38_u8); cols]; rows];

        for g in &mut glyphs {
            let (fx, fy) = ink_velocity(g.x, g.y, elapsed, &wx);
            // Gentle spring tether keeps letters drifting across the basin without flying off-screen
            let pull_x = (g.base_x + (elapsed * 0.35 + g.phase).sin() * 4.5 - g.x) * tether_stiffness;
            let pull_y = (g.base_y + (elapsed * 0.28 + g.phase).cos() * 2.2 - g.y) * tether_stiffness;

            g.vx = (g.vx + (fx + pull_x) * dt) * (-viscosity * dt).exp();
            g.vy = (g.vy + (fy + pull_y) * dt) * (-viscosity * dt).exp();

            g.x = (g.x + g.vx * dt * 2.4).clamp(2.0, (cols - 3) as f64);
            g.y = (g.y + g.vy * dt * 1.6).clamp(2.0, (rows - 3) as f64);

            stamp_ink_glyph(&mut grid, g, elapsed, &wx);
        }

        // Render frame
        write!(out, "\x1b[H")?;

        let trend_sym = if wx.pressure_delta_hpa > 0.25 {
            "▲ RISING"
        } else if wx.pressure_delta_hpa < -0.25 {
            "▼ FALLING"
        } else {
            "─ STEADY"
        };

        writeln!(
            out,
            "\x1b[38;2;150;190;220mWIND: {:4.1} m/s @ {:3.0}°  |  PRESSURE: {:6.1} hPa ({:+.2} {})  |  Ctrl+C to exit\x1b[0m",
            wx.wind_speed_mps,
            (wx.wind_dir_rad.to_degrees().rem_euclid(360.0)),
            wx.pressure_hpa,
            wx.pressure_delta_hpa,
            trend_sym
        )?;

        for (r, row_cells) in grid.iter().enumerate() {
            for (c, &(d, cr, cg, cb)) in row_cells.iter().enumerate() {
                // Check if a letter core sits right on this cell
                let mut core_char = None;
                for g in &glyphs {
                    let dx = (c as f64 - g.x).abs();
                    let dy = (r as f64 - g.y).abs();
                    if dx < 0.65 && dy < 0.65 && d > 0.38 {
                        core_char = Some(g.ch);
                        break;
                    }
                }

                if d < 0.03 {
                    // Subtle dark water background
                    write!(out, "\x1b[38;2;14;22;34m·\x1b[0m")?;
                } else {
                    let glyph_out = match core_char {
                        Some(ch) => density_to_char(d, ch, true),
                        None => density_to_char(d, ' ', false),
                    };
                    // Brighten ink core as density increases
                    let boost = 0.65 + 0.55 * d;
                    let rr = ((cr as f64) * boost).min(255.0) as u8;
                    let gg = ((cg as f64) * boost).min(255.0) as u8;
                    let bb = ((cb as f64) * boost).min(255.0) as u8;
                    write!(out, "\x1b[38;2;{};{};{}m{}\x1b[0m", rr, gg, bb, glyph_out)?;
                }
            }
            writeln!(out)?;
        }

        out.flush()?;
        thread::sleep(Duration::from_millis(45));
    }
}