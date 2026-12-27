import Foundation

// Deterministic acoustic resonator + 1D cellular automaton driven by live heap/ARC churn
// and pause jitter, emitting a single-pixel-tall (1px height) BMP barcode timeline.

final class HeapNode {
    var payload: [UInt8]
    weak var echo: HeapNode?
    init(size: Int, seed: UInt64) {
        self.payload = [UInt8](repeating: UInt8(truncatingIfNeeded: seed &+ UInt64(size)), count: size)
    }
}

struct PauseSample {
    let pauseNs: UInt64
    let allocatedBytes: Int
    let acousticHz: Double
    let phase: Double
}

struct AcousticResonator {
    private var state: UInt64 = 0x9E3779B97F4A7C15
    private var phase: Double = 0.0

    mutating func nextDeterministicNoise() -> UInt64 {
        state &+= 0xBF58476D1CE4E5B9
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    // Converts measured GC/ARC pause duration and live allocation pressure into a resonant frequency.
    mutating func sample(pauseNs: UInt64, allocatedBytes: Int) -> PauseSample {
        let clampedNs = max(pauseNs, 1)
        let pressure = Double(allocatedBytes) / 65_536.0
        // Inverse-period resonance modulated by heap pressure and deterministic micro-jitter.
        let baseFreq = 1_000_000_000.0 / Double(clampedNs)
        let jitter = Double(nextDeterministicNoise() & 0xFFFF) / 65_535.0
        let acousticHz = max(40.0, min(4_000.0, baseFreq.truncatingRemainder(dividingBy: 1_800.0) + pressure * 19.5 + jitter * 12.0))
        let dt = Double(clampedNs) / 1_000_000_000.0
        phase = (phase + 2.0 * Double.pi * acousticHz * dt).truncatingRemainder(dividingBy: 2.0 * Double.pi)
        return PauseSample(pauseNs: clampedNs, allocatedBytes: allocatedBytes, acousticHz: acousticHz, phase: phase)
    }
}

struct DeterministicAutomaton {
    private(set) var cells: [UInt8]
    private let rule: UInt8

    init(width: Int, rule: UInt8, resonator: inout AcousticResonator) {
        self.rule = rule
        self.cells = (0..<width).map { idx in
            let bit = (resonator.nextDeterministicNoise() >> (idx % 63)) & 1
            return UInt8(bit)
        }
    }

    // Evolves cells deterministically using acoustic standing-wave nodes and rule lookup.
    mutating func step(sample: PauseSample, tick: Int) {
        let n = cells.count
        var next = [UInt8](repeating: 0, count: n)
        let standingWave = cos(sample.phase + Double(tick) * 0.37)

        for i in 0..<n {
            let left = cells[(i + n - 1) % n]
            let center = cells[i]
            let right = cells[(i + 1) % n]
            let neighborhood = (left << 2) | (center << 1) | right
            let ruleBit = (rule >> neighborhood) & 1

            // Acoustic node injects deterministic phase-locked excitation at anti-nodes.
            let spatialPhase = sin(Double(i) * (sample.acousticHz / 220.0) + sample.phase)
            let resonanceCoupling: UInt8 = (spatialPhase * standingWave) > 0.65 ? 1 : 0
            next[i] = ruleBit ^ resonanceCoupling
        }

        // Collapse spatial automaton state + standing-wave interference into a single barcode pixel (RGB).
        let liveDensity = Double(next.reduce(0) { $0 + Int($1) }) / Double(max(n, 1))
        let refWave = sin(Double(tick) * 0.61803398875 + sample.phase * 0.5)
        let interference = abs(liveDensity - (0.5 + 0.5 * refWave))
        let intensity = UInt8(max(0.0, min(255.0, (1.0 - interference) * 255.0)))

        // Encode memory pressure & resonance into RGB channels: R = pressure, G = interference, B = resonance.
        let pressureChannel = UInt8(max(0, min(255, Int(Double(sample.allocatedBytes) / 2048.0))))
        let resonanceChannel = UInt8(max(0, min(255, Int((sin(sample.phase) * 0.5 + 0.5) * 255.0))))
        barcodePixels.append((r: pressureChannel, g: intensity, b: resonanceChannel))

        cells = next
    }

    private(set) var barcodePixels: [(r: UInt8, g: UInt8, b: UInt8)] = []
}

// Generates an uncompressed 24-bit Windows BMP that is strictly 1 pixel tall by `width` pixels wide.
func writeSinglePixelTallBMP(pixels: [(r: UInt8, g: UInt8, b: UInt8)], to path: String) throws {
    let width = pixels.count
    let height = 1
    let rowBytesUnpadded = width * 3
    let rowPadding = (4 - (rowBytesUnpadded % 4)) % 4
    let stride = rowBytesUnpadded + rowPadding
    let pixelDataSize = stride * height
    let fileHeaderSize = 14
    let dibHeaderSize = 40
    let dataOffset = fileHeaderSize + dibHeaderSize
    let fileSize = dataOffset + pixelDataSize

    var data = Data()
    data.reserveCapacity(fileSize)

    func appendU16(_ v: UInt16) {
        var le = v.littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &le) { Array($0) })
    }
    func appendU32(_ v: UInt32) {
        var le = v.littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &le) { Array($0) })
    }
    func appendI32(_ v: Int32) {
        var le = v.littleEndian
        data.append(contentsOf: withUnsafeBytes(of: &le) { Array($0) })
    }

    // BITMAPFILEHEADER
    data.append(contentsOf: [0x42, 0x4D]) // "BM"
    appendU32(UInt32(fileSize))
    appendU16(0)
    appendU16(0)
    appendU32(UInt32(dataOffset))

    // BITMAPINFOHEADER
    appendU32(UInt32(dibHeaderSize))
    appendI32(Int32(width))
    appendI32(Int32(height)) // Strictly 1 pixel tall
    appendU16(1)             // Planes
    appendU16(24)            // 24-bit RGB
    appendU32(0)             // BI_RGB (uncompressed)
    appendU32(UInt32(pixelDataSize))
    appendI32(2835)          // ~72 DPI X
    appendI32(2835)          // ~72 DPI Y
    appendU32(0)
    appendU32(0)

    // Pixel row (BMP stores BGR)
    for px in pixels {
        data.append(px.b)
        data.append(px.g)
        data.append(px.r)
    }
    if rowPadding > 0 {
        data.append(contentsOf: [UInt8](repeating: 0, count: rowPadding))
    }

    try data.write(to: URL(fileURLWithPath: path))
}

func run() {
    let ticks = 128
    let automatonWidth = 64
    var resonator = AcousticResonator()
    var automaton = DeterministicAutomaton(width: automatonWidth, rule: 110, resonator: &resonator)
    var retainedArena: [HeapNode] = []
    retainedArena.reserveCapacity(256)

    for tick in 0..<ticks {
        // Measure live heap allocation + ARC deallocation/reclamation pause nanoseconds.
        let t0 = DispatchTime.now().uptimeNanoseconds

        let burstCount = 16 + (tick % 24)
        var transientBatch: [HeapNode] = []
        transientBatch.reserveCapacity(burstCount)

        for i in 0..<burstCount {
            let chunkBytes = 256 + ((tick * 131 + i * 97) % 16_384)
            let node = HeapNode(size: chunkBytes, seed: UInt64(tick * 1000 + i))
            if let prev = transientBatch.last {
                node.echo = prev
            }
            transientBatch.append(node)
        }

        // Periodically release and rebuild retained heap pressure to induce ARC reclamation pauses.
        if tick % 7 == 0 {
            retainedArena.removeAll(keepingCapacity: true)
        } else {
            retainedArena.append(transientBatch[tick % transientBatch.count])
            if retainedArena.count > 128 {
                retainedArena.removeFirst(retainedArena.count - 128)
            }
        }

        // Force ARC release of transient batch before stopping timer.
        transientBatch.removeAll(keepingCapacity: false)

        let t1 = DispatchTime.now().uptimeNanoseconds
        let pauseNs = t1 >= t0 ? (t1 - t0) : 1
        let liveBytes = retainedArena.reduce(0) { $0 + $1.payload.count }

        let sample = resonator.sample(pauseNs: pauseNs, allocatedBytes: liveBytes)
        automaton.step(sample: sample, tick: tick)
    }

    let outputPath = "/tmp/gc_resonance_barcode.bmp"
    do {
        try writeSinglePixelTallBMP(pixels: automaton.barcodePixels, to: outputPath)
    } catch {
        fputs("Failed to write BMP: \(error)\n", stderr)
        exit(1)
    }

    // Print compact terminal preview of the 1px-tall barcode interference bands + file path.
    let ansiStrip = automaton.barcodePixels.map { px in
        "\u{001B}[38;2;\(px.r);\(px.g);\(px.b)m█"
    }.joined() + "\u{001B}[0m"

    print("1px-tall barcode written to \(outputPath) (\(automaton.barcodePixels.count)x1 px)")
    print(ansiStrip)
}

run()