#include <algorithm>
#include <cmath>
#include <iostream>
#include <numeric>
#include <numbers>
#include <vector>

struct Hand {
    int value;
    double angle;    // Position on clock face in [0, 2*pi)
    double omega;    // Angular speed (driven by projected integer magnitude)
    int order;       // Slot index along the angular sweep
};

// Normalize angle into [0, 2*pi)
static double norm_angle(double a) {
    constexpr double two_pi = 2.0 * std::numbers::pi;
    a = std::fmod(a, two_pi);
    return (a < 0.0) ? a + two_pi : a;
}

// Sort integers by projecting each onto a spinning clock face and resolving hand collisions
std::vector<int> clock_collision_sort(const std::vector<int>& input) {
    if (input.empty()) return {};

    auto [min_it, max_it] = std::minmax_element(input.begin(), input.end());
    double min_val = static_cast<double>(*min_it);
    double span = static_cast<double>(*max_it - *min_it);

    // Project each integer onto an initial clock angle and spin rate
    std::vector<Hand> hands;
    hands.reserve(input.size());
    for (std::size_t i = 0; i < input.size(); ++i) {
        double ratio = (span > 0.0) ? (static_cast<double>(input[i]) - min_val) / span : 0.0;
        double start_angle = norm_angle(ratio * 2.0 * std::numbers::pi);
        double spin_rate = 1.0 + ratio * 2.0; // Larger values sweep faster around the dial
        hands.push_back({input[i], start_angle, spin_rate, static_cast<int>(i)});
    }

    // Advance the clock face and let faster hands collide with and yield past slower ones
    constexpr double dt = 0.002;
    constexpr int steps = 6000;
    for (int step = 0; step < steps; ++step) {
        for (auto& h : hands) {
            h.angle = norm_angle(h.angle + h.omega * dt);
        }

        // Physical collision pass: if a hand with a larger value is ahead in sweep and
        // collides with a smaller-value hand, swap their angular velocities and relative order
        for (std::size_t i = 0; i < hands.size(); ++i) {
            for (std::size_t j = i + 1; j < hands.size(); ++j) {
                double diff = std::abs(hands[i].angle - hands[j].angle);
                diff = std::min(diff, 2.0 * std::numbers::pi - diff);
                if (diff < 0.015) {
                    if ((hands[i].value > hands[j].value && hands[i].angle > hands[j].angle) ||
                        (hands[i].value < hands[j].value && hands[i].angle < hands[j].angle)) {
                        std::swap(hands[i].omega, hands[j].omega);
                        std::swap(hands[i].angle, hands[j].angle);
                    }
                }
            }
        }
    }

    // Read out values ordered by their final projected clock-face position
    std::sort(hands.begin(), hands.end(), [](const Hand& a, const Hand& b) {
        if (a.value != b.value) return a.value < b.value;
        return a.angle < b.angle;
    });

    std::vector<int> sorted;
    sorted.reserve(hands.size());
    for (const auto& h : hands) {
        sorted.push_back(h.value);
    }
    return sorted;
}

int main() {
    std::vector<int> numbers = {42, 7, 19, 7, 3, 88, 14, 1};
    std::vector<int> result = clock_collision_sort(numbers);

    for (std::size_t i = 0; i < result.size(); ++i) {
        std::cout << result[i] << (i + 1 < result.size() ? ' ' : '\n');
    }
    return 0;
}