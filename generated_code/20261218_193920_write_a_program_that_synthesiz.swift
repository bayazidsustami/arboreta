import SwiftUI
import AVFoundation

// Sentiment result for a completed word: valence in [-1, 1] and descriptive label.
struct SentimentState {
    var valence: Double = 0.0
    var label: String = "Neutral"
    var hueShift: Double = 0.52
    var petalSharpness: Double = 0.35
    var bloomScale: Double = 1.0
}

// Real-time audio engine synthesizing short plucked/bell notes from typing cadence.
final class CadenceSynthEngine: ObservableObject {
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let sampleRate: Double = 44100.0

    // Shared atomic-like mutable state accessed by the audio render callback.
    private var currentFreq: Double = 440.0
    private var phase: Double = 0.0
    private var env: Double = 0.0
    private var envDecay: Double = 0.9995
    private var brightness: Double = 0.5
    private var lastKeyTime: CFAbsoluteTime?
    private var noteIndex: Int = 0

    // Pentatonic scales mapped by sentiment mood.
    private let brightScaleHz: [Double] = [523.25, 587.33, 659.25, 783.99, 880.00, 1046.50] // C5 major pentatonic
    private let neutralScaleHz: [Double] = [440.00, 493.88, 554.37, 659.25, 739.99, 880.00] // A major pentatonic
    private let moodyScaleHz: [Double] = [349.23, 392.00, 415.30, 523.25, 587.33, 698.46]   // F minor pentatonic

    init() {
        setupAudio()
    }

    deinit {
        engine.stop()
    }

    private func setupAudio() {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!

        let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self = self else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let twoPi = Double.pi * 2.0

            for frame in 0..<Int(frameCount) {
                // Combine fundamental sine with a harmonic overtone scaled by sentiment brightness.
                let fundamental = sin(self.phase)
                let overtone = sin(self.phase * 2.0) * (0.15 + 0.45 * self.brightness)
                let sample = Float((fundamental + overtone) * self.env * 0.22)

                for buffer in ablPointer {
                    let buf = UnsafeMutableBufferPointer<Float>(buffer)
                    buf[frame] = sample
                }

                self.phase += twoPi * self.currentFreq / self.sampleRate
                if self.phase >= twoPi { self.phase -= twoPi }
                self.env *= self.envDecay
                if self.env < 0.0001 { self.env = 0.0 }
            }
            return noErr
        }

        self.sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
        } catch {
            print("Audio engine failed to start: \(error)")
        }
    }

    // Triggers a short musical note based on time since previous keystroke and current sentiment.
    func triggerFromCadence(valence: Double) -> Double {
        let now = CFAbsoluteTimeGetCurrent()
        let delta: Double
        if let prev = lastKeyTime {
            delta = max(0.04, min(1.5, now - prev))
        } else {
            delta = 0.28
        }
        lastKeyTime = now

        let scale: [Double]
        if valence > 0.2 {
            scale = brightScaleHz
        } else if valence < -0.2 {
            scale = moodyScaleHz
        } else {
            scale = neutralScaleHz
        }

        // Map inter-keystroke interval (fast typing -> leaps upward, slow typing -> steps gently).
        let stepJump = delta < 0.14 ? 2 : (delta < 0.30 ? 1 : -1)
        noteIndex = (noteIndex + stepJump + scale.count * 4) % scale.count

        // Subtle cadence pitch bend: faster cadence nudges frequency slightly higher.
        let cadenceRatio = 1.0 + (0.30 - min(0.30, delta)) * 0.12
        currentFreq = scale[noteIndex] * cadenceRatio

        // Shorter decay for rapid bursts, slightly longer sustain for deliberate strokes.
        let decaySeconds = max(0.09, min(0.38, delta * 0.65))
        envDecay = pow(0.001, 1.0 / (decaySeconds * sampleRate))
        brightness = max(0.0, min(1.0, (valence + 1.0) * 0.5))
        env = 1.0

        return currentFreq
    }
}

// Lightweight lexicon analyzer mapping completed words to sentiment valence in [-1, 1].
enum SentimentAnalyzer {
    private static let positiveWords: Set<String> = [
        "love", "joy", "happy", "bright", "hope", "peace", "calm", "warm", "shine", "glow",
        "wonder", "sweet", "grace", "light", "clear", "bloom", "thrive", "smile", "kind", "good",
        "amazing", "awesome", "beautiful", "bliss", "delight", "free", "alive", "harmonious", "zen"
    ]

    private static let negativeWords: Set<String> = [
        "sad", "dark", "fear", "anger", "cold", "storm", "pain", "loss", "grief", "heavy",
        "sharp", "broken", "lost", "ache", "bitter", "shadow", "dread", "harsh", "tired", "bad",
        "hurt", "alone", "bleak", "chaos", "rage", "sorrow", "hollow", "numb", "toxic", "worry"
    ]

    static func analyze(word: String, current: SentimentState) -> SentimentState {
        let cleaned = word.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard !cleaned.isEmpty else { return current }

        var delta: Double = 0.0
        if positiveWords.contains(cleaned) {
            delta = 0.45
        } else if negativeWords.contains(cleaned) {
            delta = -0.45
        } else {
            // Subtle deterministic nudge from word length and vowel balance for neutral words.
            let vowels = cleaned.filter { "aeiou".contains($0) }.count
            let ratio = Double(vowels) / Double(max(1, cleaned.count))
            delta = (ratio - 0.38) * 0.25
        }

        // Blend new word sentiment smoothly into ongoing state.
        let nextValence = max(-1.0, min(1.0, current.valence * 0.55 + delta * 0.75))
        let label: String
        let hueShift: Double
        let petalSharpness: Double
        let bloomScale: Double

        if nextValence > 0.22 {
            label = "Radiant"
            hueShift = 0.11 // Golden-amber
            petalSharpness = 0.18
            bloomScale = 1.16 + nextValence * 0.15
        } else if nextValence < -0.22 {
            label = "Tense"
            hueShift = 0.94 // Crimson-violet
            petalSharpness = 0.88
            bloomScale = 0.88 + nextValence * 0.12
        } else {
            label = "Balanced"
            hueShift = 0.52 // Teal-cyan
            petalSharpness = 0.45
            bloomScale = 1.0
        }

        return SentimentState(
            valence: nextValence,
            label: label,
            hueShift: hueShift,
            petalSharpness: petalSharpness,
            bloomScale: bloomScale
        )
    }
}

// Custom mandala shape whose petals and radial symmetry warp with sentiment.
struct MandalaRingShape: Shape {
    var lobes: Int
    var innerRadiusRatio: CGFloat
    var outerRadiusRatio: CGFloat
    var sharpness: Double // 0 = rounded petals, 1 = pointed/star-like petals
    var phaseOffset: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(sharpness, phaseOffset) }
        set {
            sharpness = newValue.first
            phaseOffset = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let baseRadius = min(rect.width, rect.height) * 0.5
        let rInner = baseRadius * innerRadiusRatio
        let rOuter = baseRadius * outerRadiusRatio

        var path = Path()
        let steps = max(72, lobes * 16)

        for i in 0...steps {
            let t = Double(i) / Double(steps)
            let angle = t * Double.pi * 2.0 + phaseOffset
            let rawWave = cos(angle * Double(lobes))
            // Interpolate between smooth cosine petals and sharper pinched waves.
            let pinched = sign(rawWave) * pow(abs(rawWave), max(0.35, 1.35 - sharpness * 0.9))
            let normalized = (pinched + 1.0) * 0.5
            let radius = rInner + (rOuter - rInner) * CGFloat(normalized)

            let pt = CGPoint(
                x: center.x + CGFloat(cos(angle)) * radius,
                y: center.y + CGFloat(sin(angle)) * radius
            )
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

struct ContentView: View {
    @StateObject private var synth = CadenceSynthEngine()
    @State private var typedText: String = ""
    @State private var lastProcessedTokenCount: Int = 0
    @State private var sentiment = SentimentState()
    @State private var lastNoteHz: Double = 440.0
    @State private var pulseAmount: CGFloat = 0.0
    @State private var rotationAngle: Double = 0.0
    @FocusState private var isTypingFocused: Bool

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.07, blue: 0.11)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                headerBar

                ZStack {
                    mandalaCanvas
                        .frame(width: 340, height: 340)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Type rhythmically — complete words with space or punctuation to shift sentiment:")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("Start typing a phrase or story...", text: $typedText)
                        .textFieldStyle(.roundedBorder)
                        .focused($isTypingFocused)
                        .onChange(of: typedText) { _, newValue in
                            handleTextChange(newValue)
                        }
                }
                .padding(.horizontal, 28)
            }
            .padding(.vertical, 22)
        }
        .frame(minWidth: 540, minHeight: 560)
        .onAppear {
            isTypingFocused = true
        }
    }

    private var headerBar: some View {
        HStack(spacing: 16) {
            Label("Mood: \(sentiment.label)", systemImage: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(hue: sentiment.hueShift, saturation: 0.75, brightness: 0.95))

            Spacer()

            Text(String(format: "Valence: %+.2f", sentiment.valence))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            Text(String(format: "%.0f Hz", lastNoteHz))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 28)
    }

    private var mandalaCanvas: some View {
        let baseColor = Color(hue: sentiment.hueShift, saturation: 0.72, brightness: 0.92)
        let secondaryColor = Color(hue: fmod(sentiment.hueShift + 0.14, 1.0), saturation: 0.65, brightness: 0.85)
        let scale = sentiment.bloomScale + pulseAmount * 0.06

        return ZStack {
            MandalaRingShape(
                lobes: 12,
                innerRadiusRatio: 0.52,
                outerRadiusRatio: 0.95,
                sharpness: sentiment.petalSharpness,
                phaseOffset: rotationAngle * 0.02
            )
            .stroke(secondaryColor.opacity(0.65), lineWidth: 2)

            MandalaRingShape(
                lobes: 8,
                innerRadiusRatio: 0.28,
                outerRadiusRatio: 0.72,
                sharpness: sentiment.petalSharpness * 0.8,
                phaseOffset: -rotationAngle * 0.035
            )
            .stroke(baseColor.opacity(0.9), lineWidth: 2.5)

            MandalaRingShape(
                lobes: 6,
                innerRadiusRatio: 0.08,
                outerRadiusRatio: 0.42,
                sharpness: sentiment.petalSharpness * 0.5,
                phaseOffset: rotationAngle * 0.05
            )
            .fill(baseColor.opacity(0.22))
            .overlay(
                MandalaRingShape(
                    lobes: 6,
                    innerRadiusRatio: 0.08,
                    outerRadiusRatio: 0.42,
                    sharpness: sentiment.petalSharpness * 0.5,
                    phaseOffset: rotationAngle * 0.05
                )
                .stroke(baseColor, lineWidth: 1.75)
            )

            Circle()
                .fill(baseColor)
                .frame(width: 14 + pulseAmount * 8, height: 14 + pulseAmount * 8)
        }
        .scaleEffect(scale)
        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: sentiment.bloomScale)
        .animation(.spring(response: 0.28, dampingFraction: 0.65), value: sentiment.petalSharpness)
    }

    private func handleTextChange(_ text: String) {
        // Synthesize a note from the timing between keystrokes.
        let hz = synth.triggerFromCadence(valence: sentiment.valence)
        lastNoteHz = hz

        withAnimation(.easeOut(duration: 0.08)) {
            pulseAmount = 1.0
            rotationAngle += (sentiment.valence >= 0 ? 0.35 : -0.35)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.easeOut(duration: 0.2)) {
                pulseAmount = 0.0
            }
        }

        // Detect completed words whenever whitespace or punctuation follows a word.
        let parts = text.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
        let endsWithBoundary = text.last.map { $0.isWhitespace || $0.isPunctuation } ?? false
        let completedCount = endsWithBoundary ? parts.count : max(0, parts.count - 1)

        if completedCount > lastProcessedTokenCount {
            for idx in lastProcessedTokenCount..<completedCount {
                let word = String(parts[idx])
                sentiment = SentimentAnalyzer.analyze(word: word, current: sentiment)
            }
            lastProcessedTokenCount = completedCount
        } else if completedCount < lastProcessedTokenCount {
            // Re-evaluate cleanly if text was deleted backward.
            var recomputed = SentimentState()
            for idx in 0..<completedCount {
                recomputed = SentimentAnalyzer.analyze(word: String(parts[idx]), current: recomputed)
            }
            sentiment = recomputed
            lastProcessedTokenCount = completedCount
        }
    }
}

@main
struct CadenceMandalaApp: App {
    var body: some Scene {
        WindowGroup("Cadence Synth Mandala") {
            ContentView()
        }
    }
}