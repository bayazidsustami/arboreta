import Foundation
import SwiftSyntax
import SwiftParser

// Reads its own source file, parses its syntax tree into musical notes and chords,
// and renders a dynamic tapestry of shifting geometric patterns in the terminal.

let selfPath = URL(fileURLWithPath: #filePath)
let sourceCode = (try? String(contentsOf: selfPath, encoding: .utf8)) ?? """
struct Harmony {
    let note: Int = 60
    func weave(step: Int) -> Int { note + step * 7 }
}
"""

// Walks the syntax tree and collects rhythmic frequencies and harmonic intervals.
final class ScoreCollector: SyntaxVisitor {
    var tokens: [(kind: String, depth: Int, length: Int)] = []
    private var depth = 0

    override func visit(_ node: TokenSyntax) -> SyntaxVisitorContinueKind {
        let kindName = String(describing: node.tokenKind).components(separatedBy: "(").first ?? "tok"
        tokens.append((kind: kindName, depth: depth, length: max(1, node.text.count)))
        return .visitChildren
    }

    override func visit(_ node: DeclSyntax) -> SyntaxVisitorContinueKind {
        depth += 1
        return .visitChildren
    }

    override func visitPost(_ node: DeclSyntax) {
        depth = max(0, depth - 1)
    }
}

let tree = Parser.parse(source: sourceCode)
let collector = ScoreCollector(viewMode: .sourceAccurate)
collector.walk(tree)

let scaleIntervals = [0, 2, 4, 7, 9, 12, 14, 16, 19, 24]
let noteNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

struct Voice {
    let midi: Int
    let name: String
    let weight: Int
}

// Converts syntax tokens into a sequence of harmonic triads.
let score: [[Voice]] = stride(from: 0, to: collector.tokens.count, by: 3).map { idx in
    let slice = collector.tokens[idx..<min(idx + 3, collector.tokens.count)]
    return slice.enumerated().map { offset, item in
        let hashValue = item.kind.utf8.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1) }
        let degree = abs(hashValue &+ item.depth * 3 &+ offset * 5) % scaleIntervals.count
        let midi = 48 + scaleIntervals[degree] + (item.depth % 3) * 12
        let label = "\(noteNames[midi % 12])\((midi / 12) - 1)"
        return Voice(midi: midi, name: label, weight: item.length)
    }
}

let glyphs = ["·", "✦", "◈", "◆", "⬖", "⬗", "⬢", "✶", "◉", "✺", "⌘", "✧"]
let width = 72
let height = 22
let frames = 16
let clearScreen = "\u{001B}[2J\u{001B}[H"
let resetColor = "\u{001B}[0m"

func ansiColor(for hue: Double) -> String {
    let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    let sector = Int(h / 60.0) % 6
    let f = (h / 60.0) - floor(h / 60.0)
    let q = 1.0 - f
    let rgb: (Double, Double, Double)
    switch sector {
    case 0: rgb = (1.0, f, 0.2)
    case 1: rgb = (q, 1.0, 0.2)
    case 2: rgb = (0.2, 1.0, f)
    case 3: rgb = (0.2, q, 1.0)
    case 4: rgb = (f, 0.2, 1.0)
    default: rgb = (1.0, 0.2, q)
    }
    let r = Int(rgb.0 * 255)
    let g = Int(rgb.1 * 255)
    let b = Int(rgb.2 * 255)
    return "\u{001B}[38;2;\(r);\(g);\(b)m"
}

// Weaves each measure's harmony into shifting interference and mandala geometry.
for frame in 0..<frames {
    let chord = score[frame % max(1, score.count)]
    let rootMidi = Double(chord.first?.midi ?? 60)
    let intervalSpan = Double((chord.last?.midi ?? 72) - (chord.first?.midi ?? 60))
    let phase = Double(frame) * 0.45 + (rootMidi - 48.0) * 0.08
    let symmetry = max(3, (Int(rootMidi) % 8) + 3)

    var buffer = ""
    buffer.reserveCapacity(width * height * 16)
    buffer += clearScreen

    let chordSummary = chord.map { $0.name }.joined(separator: " - ")
    buffer += "Measure \(frame + 1)/\(frames) | Harmony: [\(chordSummary)] | Fold: \(symmetry) | Syntax Tokens: \(collector.tokens.count)\n"

    for y in 0..<height {
        let ny = (Double(y) / Double(height - 1)) * 2.0 - 1.0
        for x in 0..<width {
            let nx = ((Double(x) / Double(width - 1)) * 2.0 - 1.0) * 1.45
            let radius = sqrt(nx * nx + ny * ny)
            let angle = atan2(ny, nx)

            // Harmonic standing waves driven by chord intervals and radial symmetry.
            let harmonicA = sin(nx * (3.0 + rootMidi.truncatingRemainder(dividingBy: 9.0) * 0.4) + phase)
            let harmonicB = cos(ny * (4.0 + abs(intervalSpan) * 0.25) - phase * 1.3)
            let rosette = cos(Double(symmetry) * angle + radius * 7.0 - phase * 1.7)
            let lattice = sin((nx + ny) * 6.0 + phase) * cos((nx - ny) * 6.0 - phase)

            let interference = (harmonicA + harmonicB + rosette * 1.2 + lattice) / 4.2
            let normalized = max(0.0, min(0.999, (interference + 1.0) * 0.5))

            let glyphIndex = Int(normalized * Double(glyphs.count))
            let hue = (rootMidi * 11.0) + (normalized * 140.0) + Double(frame) * 18.0 + radius * 45.0
            buffer += ansiColor(for: hue)
            buffer += glyphs[glyphIndex]
        }
        buffer += "\(resetColor)\n"
    }

    print(buffer, terminator: "")
    fflush(stdout)
    usleep(180_000)
}