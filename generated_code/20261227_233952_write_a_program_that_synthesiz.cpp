#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <numbers>
#include <string>
#include <thread>
#include <vector>

namespace {

constexpr double kPi = std::numbers::pi;
constexpr double kTwoPi = 2.0 * kPi;
constexpr double kMuEarth = 398600.4418; // km^3 / s^2
constexpr double kREarth = 6378.137;     // km

struct OrbitalElements {
    double semi_major_axis_km; // a
    double eccentricity;         // e
    double inclination_rad;      // i
    double raan_rad;             // Omega
    double arg_perigee_rad;      // omega
    double mean_anomaly0_rad;    // M0 at t = 0
};

struct TelemetrySample {
    double time_s;
    double altitude_km;
    double speed_km_s;
    double latitude_deg;
    double longitude_deg;
    double inclination_norm;
    double eccentricity_norm;
    double fundamental_hz;
};

// Solve Kepler's equation M = E - e*sin(E) via Newton-Raphson
double solve_kepler(double M, double e) {
    double norm_M = std::fmod(M, kTwoPi);
    if (norm_M < 0.0) norm_M += kTwoPi;
    double E = (e < 0.8) ? norm_M : kPi;
    for (int iter = 0; iter < 12; ++iter) {
        double f = E - e * std::sin(E) - norm_M;
        double f_prime = 1.0 - e * std::cos(E);
        double delta = f / f_prime;
        E -= delta;
        if (std::abs(delta) < 1e-11) break;
    }
    return E;
}

// Propagate two-body orbital telemetry and map orbital state to harmonic pitch
TelemetrySample sample_telemetry(const OrbitalElements& orb, double t_sim) {
    const double n = std::sqrt(kMuEarth / std::pow(orb.semi_major_axis_km, 3.0)); // rad/s
    const double M = orb.mean_anomaly0_rad + n * t_sim;
    const double E = solve_kepler(M, orb.eccentricity);

    const double cos_E = std::cos(E);
    const double sin_E = std::sin(E);
    const double sqrt_one_minus_e2 = std::sqrt(std::max(0.0, 1.0 - orb.eccentricity * orb.eccentricity));

    // Radius and velocity magnitude (vis-viva)
    const double r_km = orb.semi_major_axis_km * (1.0 - orb.eccentricity * cos_E);
    const double v_km_s = std::sqrt(kMuEarth * std::max(0.0, (2.0 / r_km) - (1.0 / orb.semi_major_axis_km)));

    // True anomaly nu
    const double sin_nu = (sqrt_one_minus_e2 * sin_E) / (1.0 - orb.eccentricity * cos_E);
    const double cos_nu = (cos_E - orb.eccentricity) / (1.0 - orb.eccentricity * cos_E);
    const double nu = std::atan2(sin_nu, cos_nu);
    const double u = orb.arg_perigee_rad + nu;

    // Geocentric latitude & rotating Earth longitude
    const double sin_lat = std::clamp(std::sin(orb.inclination_rad) * std::sin(u), -1.0, 1.0);
    const double lat_rad = std::asin(sin_lat);

    const double x_orb = std::cos(u);
    const double y_orb = std::cos(orb.inclination_rad) * std::sin(u);
    const double inertial_lon = orb.raan_rad + std::atan2(y_orb, x_orb);
    constexpr double kEarthRotRadPerSec = kTwoPi / 86164.0905;
    double lon_deg = std::fmod((inertial_lon - kEarthRotRadPerSec * t_sim) * 180.0 / kPi, 360.0);
    if (lon_deg > 180.0) lon_deg -= 360.0;
    if (lon_deg < -180.0) lon_deg += 360.0;

    const double alt_km = r_km - kREarth;
    const double inc_norm = std::clamp(orb.inclination_rad / kPi, 0.0, 1.0);
    const double ecc_norm = std::clamp(orb.eccentricity, 0.0, 0.95);

    // Map orbital velocity & altitude into an ambient pentatonic/harmonic base frequency (55 Hz - 220 Hz)
    const double alt_norm = std::clamp((alt_km - 200.0) / 1800.0, 0.0, 1.0);
    const double vel_norm = std::clamp((v_km_s - 6.5) / 2.0, 0.0, 1.0);
    const double base_hz = 65.41 * std::pow(2.0, 0.5 * alt_norm + 0.75 * vel_norm); // C2 scale anchor

    return TelemetrySample{
        t_sim,
        alt_km,
        v_km_s,
        lat_rad * 180.0 / kPi,
        lon_deg,
        inc_norm,
        ecc_norm,
        base_hz
    };
}

// Compute multi-partial harmonic field value H(x, y) for topographical contour rendering
double harmonic_field(double x, double y, const TelemetrySample& s, double phase_drift) {
    const double w1 = 1.0;
    const double w2 = 1.5 * (0.5 + 0.5 * s.inc_norm);
    const double w3 = 2.0 * (0.6 + 0.4 * s.ecc_norm);
    const double w4 = 3.0;

    const double k1 = 2.2 + 1.4 * s.inc_norm;
    const double k2 = 2.8 + 1.8 * s.ecc_norm;

    const double h1 = w1 * std::sin(k1 * x + phase_drift) * std::cos(k1 * y - 0.5 * phase_drift);
    const double h2 = w2 * std::sin(k2 * (x * 0.8 + y * 0.6) - 1.3 * phase_drift);
    const double h3 = w3 * std::cos(3.4 * (x * -0.5 + y * 0.86) + 0.9 * phase_drift);

    // Orbital ground-track ridge/basin perturbation
    const double dx = x - (s.longitude_deg / 180.0);
    const double dy = y - (s.latitude_deg / 90.0);
    const double dist2 = dx * dx + dy * dy;
    const double ridge = w4 * std::exp(-5.5 * dist2) * std::cos(6.0 * std::sqrt(dist2) - 2.0 * phase_drift);

    return h1 + h2 + h3 + ridge;
}

// Render shifting topographical contour map using elevation bands & contour ridge glyphs
std::string render_contour_map(const TelemetrySample& s, int cols, int rows, double phase_drift) {
    static constexpr const char* kPalette = " .:-=+*#%@";
    const int palette_len = static_cast<int>(std::char_traits<char>::length(kPalette));

    std::vector<std::vector<double>> grid(rows, std::vector<double>(cols, 0.0));
    double min_v = 1e9;
    double max_v = -1e9;

    for (int r = 0; r < rows; ++r) {
        const double ny = 1.0 - (2.0 * r) / std::max(1, rows - 1); // +1 top to -1 bottom
        for (int c = 0; c < cols; ++c) {
            const double nx = -1.0 + (2.0 * c) / std::max(1, cols - 1); // -1 left to +1 right
            const double val = harmonic_field(nx, ny, s, phase_drift);
            grid[r][c] = val;
            min_v = std::min(min_v, val);
            max_v = std::max(max_v, val);
        }
    }

    const double span = std::max(1e-6, max_v - min_v);
    std::string out;
    out.reserve(static_cast<std::size_t>((cols + 2) * (rows + 4)));

    for (int r = 0; r < rows; ++r) {
        for (int c = 0; c < cols; ++c) {
            const double norm = std::clamp((grid[r][c] - min_v) / span, 0.0, 0.9999);
            // Highlight iso-contour crossings across 8 elevation levels
            const double band_pos = norm * 8.0;
            const double frac = band_pos - std::floor(band_pos);
            const bool on_contour = (frac < 0.09) || (frac > 0.91);

            if (on_contour) {
                // Choose contour line character based on local gradient steepness
                double gx = (c + 1 < cols) ? (grid[r][c + 1] - grid[r][c]) : 0.0;
                double gy = (r + 1 < rows) ? (grid[r + 1][c] - grid[r][c]) : 0.0;
                if (std::abs(gx) > std::abs(gy) * 1.4) {
                    out.push_back('|');
                } else if (std::abs(gy) > std::abs(gx) * 1.4) {
                    out.push_back('~');
                } else {
                    out.push_back('/');
                }
            } else {
                const int idx = std::clamp(static_cast<int>(norm * palette_len), 0, palette_len - 1);
                out.push_back(kPalette[idx]);
            }
        }
        out.push_back('\n');
    }
    return out;
}

// Synthesize a stereo 16-bit PCM WAV file driven by orbital telemetry & harmonic partials
void write_ambient_wav(const std::string& filename, const OrbitalElements& orb, double duration_sec = 4.0) {
    constexpr uint32_t kSampleRate = 22050;
    constexpr uint16_t kChannels = 2;
    constexpr uint16_t kBitsPerSample = 16;
    const uint32_t total_samples = static_cast<uint32_t>(kSampleRate * duration_sec);

    std::vector<int16_t> pcm(total_samples * kChannels, 0);

    double p1 = 0.0, p2 = 0.0, p3 = 0.0, p4 = 0.0, lfo_p = 0.0;
    const double dt = 1.0 / static_cast<double>(kSampleRate);

    for (uint32_t i = 0; i < total_samples; ++i) {
        const double t_audio = i * dt;
        // Time-compressed orbital progression so a short WAV captures shifting harmonics
        const double t_orb = t_audio * 180.0;
        const TelemetrySample s = sample_telemetry(orb, t_orb);

        const double f1 = s.fundamental_hz;
        const double f2 = f1 * (1.5 + 0.02 * std::sin(0.25 * t_audio));
        const double f3 = f1 * (2.0 + 0.03 * std::cos(0.19 * t_audio));
        const double f4 = f1 * 3.0;

        lfo_p += kTwoPi * (0.12 + 0.25 * s.ecc_norm) * dt;
        const double pan = 0.5 + 0.45 * std::sin(lfo_p); // stereo sweep

        p1 += kTwoPi * f1 * dt;
        p2 += kTwoPi * f2 * dt;
        p3 += kTwoPi * f3 * dt;
        p4 += kTwoPi * f4 * dt;

        // Smooth attack/release envelope
        const double env_in = std::min(1.0, t_audio / 0.25);
        const double env_out = std::min(1.0, (duration_sec - t_audio) / 0.35);
        const double env = std::max(0.0, env_in * env_out) * 0.28;

        const double harmonic_mix =
            0.45 * std::sin(p1) +
            0.25 * std::sin(p2 + 0.4 * std::sin(p1)) +
            0.18 * std::sin(p3) +
            0.12 * std::sin(p4);

        const double sample_val = harmonic_mix * env;
        const int16_t left = static_cast<int16_t>(std::clamp(sample_val * (1.0 - pan) * 1.4, -0.95, 0.95) * 32767.0);
        const int16_t right = static_cast<int16_t>(std::clamp(sample_val * pan * 1.4, -0.95, 0.95) * 32767.0);

        pcm[i * 2] = left;
        pcm[i * 2 + 1] = right;
    }

    const uint32_t data_bytes = static_cast<uint32_t>(pcm.size() * sizeof(int16_t));
    const uint32_t byte_rate = kSampleRate * kChannels * (kBitsPerSample / 8);
    const uint16_t block_align = kChannels * (kBitsPerSample / 8);
    const uint32_t riff_chunk_size = 36 + data_bytes;

    std::ofstream out(filename, std::ios::binary);
    if (!out) return;

    auto write_u32 = [&out](uint32_t v) { out.write(reinterpret_cast<const char*>(&v), sizeof(v)); };
    auto write_u16 = [&out](uint16_t v) { out.write(reinterpret_cast<const char*>(&v), sizeof(v)); };

    out.write("RIFF", 4);
    write_u32(riff_chunk_size);
    out.write("WAVE", 4);
    out.write("fmt ", 4);
    write_u32(16);
    write_u16(1); // PCM
    write_u16(kChannels);
    write_u32(kSampleRate);
    write_u32(byte_rate);
    write_u16(block_align);
    write_u16(kBitsPerSample);
    out.write("data", 4);
    write_u32(data_bytes);
    out.write(reinterpret_cast<const char*>(pcm.data()), data_bytes);
}

} // namespace

int main() {
    // Representative inclined elliptical low-to-medium Earth orbit
    const OrbitalElements orb{
        7120.0,          // semi-major axis (~742 km mean altitude)
        0.045,           // mild eccentricity
        51.6 * kPi / 180.0,
        0.4 * kPi,
        0.2 * kPi,
        0.0
    };

    const std::string wav_file = "orbital_ambient.wav";
    write_ambient_wav(wav_file, orb, 4.0);

    constexpr int kFrames = 24;
    constexpr int kCols = 76;
    constexpr int kRows = 20;

    for (int frame = 0; frame < kFrames; ++frame) {
        // Advance orbital time by 90 seconds per frame for vivid topographical & harmonic evolution
        const double t_sim = frame * 90.0;
        const TelemetrySample s = sample_telemetry(orb, t_sim);
        const double phase_drift = t_sim * 0.012;

        // Clear screen & home cursor via ANSI escape sequences
        std::cout << "\x1b[2J\x1b[H";
        std::cout << std::fixed << std::setprecision(2);
        std::cout << "ORBITAL HARMONIC CONTOUR SYNTHESIZER  |  Frame " << (frame + 1) << "/" << kFrames
                  << "  |  WAV: " << wav_file << "\n";
        std::cout << "Alt: " << s.altitude_km << " km  |  Vel: " << s.speed_km_s << " km/s"
                  << "  |  Lat/Lon: " << s.latitude_deg << " deg, " << s.longitude_deg << " deg"
                  << "  |  f0: " << s.fundamental_hz << " Hz\n";
        std::cout << std::string(kCols, '-') << "\n";
        std::cout << render_contour_map(s, kCols, kRows, phase_drift);
        std::cout << std::string(kCols, '-') << "\n";
        std::cout << "Contours: | ~ /   Elevation bands: .:-=+*#%@   Ctrl+C to exit\n" << std::flush;

        std::this_thread::sleep_for(std::chrono::milliseconds(140));
    }

    return 0;
}