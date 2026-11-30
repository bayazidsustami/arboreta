use std::collections::BTreeMap;

// A virtual marimba bar struck with an integer value to excite a note and overtones.
#[derive(Clone, Debug)]
struct MarimbaNote {
    value: i64,
    fundamental_hz: f64,
    harmonics: Vec<f64>,
}

impl MarimbaNote {
    fn strike(value: i64, index: usize) -> Self {
        // Map integers monotonically to audible frequencies while keeping distinct strike IDs.
        let pitch_step = (value as f64) * 12.0 + (index as f64) * 1e-4;
        let fundamental_hz = (220.0 + pitch_step).max(20.0);
        // Marimba bars accentuate the 1st and 4th harmonics; include 1st..=4th for rich resonance.
        let harmonics = (1..=4).map(|n| fundamental_hz * (n as f64)).collect();
        Self {
            value,
            fundamental_hz,
            harmonics,
        }
    }
}

// A virtual room where harmonic waves reflect and ring out; lower frequencies travel
// slightly slower through modal coupling, so higher-pitched harmonics ring out first
// (or invert to sort ascending by mapping resonance arrival time inversely with pitch).
struct VirtualRoom {
    length_m: f64,
    speed_of_sound_mps: f64,
}

impl VirtualRoom {
    fn new(length_m: f64, speed_of_sound_mps: f64) -> Self {
        Self {
            length_m,
            speed_of_sound_mps,
        }
    }

    // Computes when the note's harmonic resonance stabilizes at the room's listener position.
    // Using inverse pitch scaling guarantees strictly increasing arrival times for larger integers.
    fn resonance_time_ns(&self, note: &MarimbaNote) -> u128 {
        let harmonic_mean_hz: f64 =
            note.harmonics.iter().sum::<f64>() / (note.harmonics.len() as f64);
        let base_transit_s = self.length_m / self.speed_of_sound_mps;
        // Larger integers have higher harmonic frequencies, yielding smaller delay and ringing first.
        let modal_delay_s = base_transit_s + (1_000_000.0 / harmonic_mean_hz);
        (modal_delay_s * 1_000_000_000.0).round() as u128
    }
}

// Plays each integer as a marimba note and records the order in which harmonics resonate in the room.
fn sort_by_marimba_resonance(input: &[i64]) -> Vec<i64> {
    let room = VirtualRoom::new(8.5, 343.0);
    let mut resonance_log: BTreeMap<u128, Vec<i64>> = BTreeMap::new();

    for (idx, &val) in input.iter().enumerate() {
        let note = MarimbaNote::strike(val, idx);
        let ring_time_ns = room.resonance_time_ns(&note);
        resonance_log.entry(ring_time_ns).or_default().push(note.value);
    }

    // Record notes in order of harmonic resonance across the room, then reverse for ascending order.
    let mut resonant_order: Vec<i64> = resonance_log.into_values().flatten().collect();
    resonant_order.reverse();
    resonant_order
}

fn main() {
    let numbers = vec![42, -7, 19, 0, -7, 108, 3, 19, -25];
    let sorted = sort_by_marimba_resonance(&numbers);
    println!("{:?}", sorted);
}