import Cocoa
import AVFoundation
import Speech
import CoreImage

// Extracts dominant colors from an NSImage via CoreImage area average + quantized sampling.
final class PaletteExtractor {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func extractPalette(from image: NSImage?, count: Int = 5) -> [NSColor] {
        let fallback: [NSColor] = [
            NSColor(calibratedRed: 0.94, green: 0.42, blue: 0.31, alpha: 1.0),
            NSColor(calibratedRed: 0.98, green: 0.76, blue: 0.29, alpha: 1.0),
            NSColor(calibratedRed: 0.20, green: 0.65, blue: 0.68, alpha: 1.0),
            NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.36, alpha: 1.0),
            NSColor(calibratedRed: 0.95, green: 0.92, blue: 0.86, alpha: 1.0)
        ]
        guard let image = image,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return fallback
        }

        let ciImage = CIImage(cgImage: cgImage)
        let extent = ciImage.extent
        guard !extent.isEmpty else { return fallback }

        // Sample a 16x16 grid across the artwork for vibrant, distinct colors.
        let gridSize = 16
        var sampled: [(color: NSColor, saturation: CGFloat)] = []
        let stepX = extent.width / CGFloat(gridSize)
        let stepY = extent.height / CGFloat(gridSize)

        for y in 0..<gridSize {
            for x in 0..<gridSize {
                let rect = CGRect(
                    x: extent.origin.x + CGFloat(x) * stepX,
                    y: extent.origin.y + CGFloat(y) * stepY,
                    width: max(1, stepX),
                    height: max(1, stepY)
                )
                guard let avgFilter = CIFilter(name: "CIAreaAverage", parameters: [
                    kCIInputImageKey: ciImage,
                    kCIInputExtentKey: CIVector(cgRect: rect)
                ]),
                let outImage = avgFilter.outputImage else { continue }

                var pixel = [UInt8](repeating: 0, count: 4)
                ciContext.render(
                    outImage,
                    toBitmap: &pixel,
                    rowBytes: 4,
                    bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                    format: .RGBA8,
                    colorSpace: CGColorSpaceCreateDeviceRGB()
                )

                let r = CGFloat(pixel[0]) / 255.0
                let g = CGFloat(pixel[1]) / 255.0
                let b = CGFloat(pixel[2]) / 255.0
                let nsColor = NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0)
                let hsb = nsColor.usingColorSpace(.deviceRGB) ?? nsColor
                sampled.append((color: nsColor, saturation: hsb.saturationComponent))
            }
        }

        guard !sampled.isEmpty else { return fallback }

        // Sort by saturation to favor expressive cover tones, then pick evenly spaced candidates.
        sampled.sort { $0.saturation > $1.saturation }
        var chosen: [NSColor] = []
        let strideStep = max(1, sampled.count / count)
        for idx in stride(from: 0, to: sampled.count, by: strideStep) {
            chosen.append(sampled[idx].color)
            if chosen.count == count { break }
        }
        return chosen.isEmpty ? fallback : chosen
    }
}

// Polls currently playing music info via macOS AppleScript (Music / Spotify) and loads album art.
final class NowPlayingWatcher {
    var onArtworkChanged: (([NSColor], String) -> Void)?
    private let extractor = PaletteExtractor()
    private var timer: Timer?
    private var lastSignature: String = ""

    func start() {
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func applyImage(_ image: NSImage, label: String) {
        let palette = extractor.extractPalette(from: image)
        onArtworkChanged?(palette, label)
    }

    private func poll() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            if let (title, artist, artworkData) = self.queryMusicApp() {
                let sig = "\(artist)-\(title)-\(artworkData?.count ?? 0)"
                if sig != self.lastSignature {
                    self.lastSignature = sig
                    let img = artworkData.flatMap { NSImage(data: $0) }
                    let palette = self.extractor.extractPalette(from: img)
                    let label = artist.isEmpty ? title : "\(artist) — \(title)"
                    DispatchQueue.main.async {
                        self.onArtworkChanged?(palette, label.isEmpty ? "Now Playing" : label)
                    }
                }
            }
        }
    }

    private func queryMusicApp() -> (String, String, Data?)? {
        let scriptSource = """
        tell application "System Events"
            set musicRunning to (name of processes) contains "Music"
            set spotifyRunning to (name of processes) contains "Spotify"
        end tell
        if musicRunning then
            tell application "Music"
                if player state is playing then
                    set tName to name of current track
                    set tArtist to artist of current track
                    try
                        set rawArt to data of artwork 1 of current track
                        return {tName, tArtist, rawArt}
                    on error
                        return {tName, tArtist, ""}
                    end try
                end if
            end tell
        end if
        if spotifyRunning then
            tell application "Spotify"
                if player state is playing then
                    set tName to name of current track
                    set tArtist to artist of current track
                    set artUrl to artwork url of current track
                    return {tName, tArtist, artUrl}
                end if
            end tell
        end if
        return {}
        """
        guard let script = NSAppleScript(source: scriptSource) else { return nil }
        var errorDict: NSDictionary?
        let result = script.executeAndReturnError(&errorDict)
        guard errorDict == nil, result.numberOfItems >= 2 else { return nil }

        let title = result.atIndex(1)?.stringValue ?? ""
        let artist = result.atIndex(2)?.stringValue ?? ""
        var artData: Data? = nil

        if result.numberOfItems >= 3, let third = result.atIndex(3) {
            if let urlStr = third.stringValue, urlStr.hasPrefix("http"), let url = URL(string: urlStr) {
                artData = try? Data(contentsOf: url)
            } else if third.data.count > 0 {
                artData = third.data
            }
        }
        return (title, artist, artData)
    }
}

// Analyzes microphone input for phonetic cadence (syllable transients, stress energy, and spoken words).
final class PhoneticCadenceAnalyzer {
    var onCadencePulse: ((_ stress: CGFloat, _ cadenceRate: CGFloat, _ token: String?) -> Void)?

    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    private var previousRMS: Float = 0
    private var syllableTimestamps: [TimeInterval] = []
    private var lastTranscriptLength: Int = 0
    private var syntheticTimer: Timer?
    private var isRunning = false

    init() {
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self = self, self.isRunning else { return }
                if status == .authorized {
                    self.startLiveAudioAndSpeech()
                } else {
                    self.startFallbackCadence()
                }
            }
        }
    }

    func stop() {
        isRunning = false
        syntheticTimer?.invalidate()
        syntheticTimer = nil
        recognitionTask?.cancel()
        recognitionRequest?.endAudio()
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
    }

    private func startLiveAudioAndSpeech() {
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            startFallbackCadence()
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.recognitionRequest = request

        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let fullText = result.bestTranscription.formattedString
                if fullText.count > self.lastTranscriptLength {
                    let words = fullText.split(separator: " ")
                    let lastWord = words.last.map(String.init)
                    self.lastTranscriptLength = fullText.count
                    DispatchQueue.main.async {
                        self.onCadencePulse?(0.85, 0.75, lastWord)
                    }
                }
            }
            if error != nil || (result?.isFinal ?? false) {
                // Keep visual cadence flowing even if speech recognizer pauses.
            }
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            request.append(buffer)

            guard let channelData = buffer.floatChannelData?[0] else { return }
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { return }

            var sumSquares: Float = 0
            for i in 0..<frameLength {
                let s = channelData[i]
                sumSquares += s * s
            }
            let rms = sqrt(sumSquares / Float(frameLength))
            let delta = max(0, rms - self.previousRMS)
            self.previousRMS = rms * 0.7 + self.previousRMS * 0.3

            // Detect phonetic onset / syllable transient when energy rises sharply.
            if delta > 0.015 && rms > 0.02 {
                let now = CACurrentMediaTime()
                self.syllableTimestamps.append(now)
                self.syllableTimestamps = self.syllableTimestamps.filter { now - $0 < 2.5 }

                let syllablesPerSec = CGFloat(self.syllableTimestamps.count) / 2.5
                let cadenceNormalized = min(1.0, syllablesPerSec / 6.0)
                let stressNormalized = min(1.0, CGFloat(rms * 14.0))

                DispatchQueue.main.async {
                    self.onCadencePulse?(stressNormalized, cadenceNormalized, nil)
                }
            }
        }

        do {
            try audioEngine.start()
        } catch {
            startFallbackCadence()
        }
    }

    // Gentle rhythmic poetry cadence fallback when mic/speech permissions are unavailable.
    private func startFallbackCadence() {
        let sampleLines = ["Soft", "rain", "on", "glass", "and", "iron", "spire", "ech-o"]
        var idx = 0
        syntheticTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let word = sampleLines[idx % sampleLines.count]
            idx += 1
            let stress = CGFloat(0.35 + 0.55 * abs(sin(Double(idx) * 0.9)))
            let rate = CGFloat(0.45 + 0.4 * cos(Double(idx) * 0.5))
            self.onCadencePulse?(stress, rate, word)
        }
    }
}

// 1D Elementary + Phonetic Cellular Automaton driving skyline block heights and palette indices.
final class SkylineAutomaton {
    private(set) var cells: [Int]
    private(set) var colorIndices: [Int]
    private(set) var generation: Int = 0
    private var rule: UInt8 = 110

    init(columnCount: Int) {
        self.cells = (0..<columnCount).map { i in
            (i == columnCount / 2 || i % 7 == 0) ? 1 : 0
        }
        self.colorIndices = (0..<columnCount).map { $0 % 5 }
    }

    func resize(to newCount: Int) {
        guard newCount > 4, newCount != cells.count else { return }
        var updatedCells = Array(repeating: 0, count: newCount)
        var updatedColors = Array(repeating: 0, count: newCount)
        for i in 0..<newCount {
            updatedCells[i] = cells[i % cells.count]
            updatedColors[i] = colorIndices[i % colorIndices.count]
        }
        cells = updatedCells
        colorIndices = updatedColors
    }

    func step(stress: CGFloat, cadenceRate: CGFloat, paletteCount: Int) {
        guard !cells.isEmpty, paletteCount > 0 else { return }
        generation += 1

        // Map phonetic cadence rate and stress to classic elementary CA rules (30, 90, 110, 150, 184).
        let rulePool: [UInt8] = [110, 90, 30, 150, 184]
        let ruleIdx = Int(min(CGFloat(rulePool.count - 1), floor(cadenceRate * CGFloat(rulePool.count))))
        rule = rulePool[ruleIdx]

        let count = cells.count
        var nextCells = Array(repeating: 0, count: count)
        var nextColors = colorIndices

        for i in 0..<count {
            let left = cells[(i - 1 + count) % count]
            let center = cells[i]
            let right = cells[(i + 1) % count]
            let neighborhood = (left << 2) | (center << 1) | right
            let bit = (rule >> neighborhood) & 1

            // Phonetic stress perturbs cell state to sculpt taller or stepped towers.
            let accentBoost = (stress > 0.65 && (i + generation) % 5 == 0) ? 1 : 0
            nextCells[i] = Int(bit) ^ accentBoost

            if nextCells[i] == 1 {
                let shift = Int((cadenceRate * 4.0) + (stress * 3.0))
                nextColors[i] = (colorIndices[i] + shift + (i % 2)) % paletteCount
            }
        }

        cells = nextCells
        colorIndices = nextColors
    }
}

// Custom NSView rendering evolving skyline towers and album-derived color strata.
final class SkylineView: NSView {
    var automaton: SkylineAutomaton
    var palette: [NSColor]
    var nowPlayingTitle: String = "Listening for Music & Spoken Cadence..."
    var lastSpokenToken: String = ""
    var currentStress: CGFloat = 0.3

    private var towerHeights: [CGFloat]

    init(frame frameRect: NSRect, automaton: SkylineAutomaton, palette: [NSColor]) {
        self.automaton = automaton
        self.palette = palette
        self.towerHeights = Array(repeating: 40, count: automaton.cells.count)
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func syncHeights(stress: CGFloat) {
        currentStress = stress
        let cols = automaton.cells.count
        if towerHeights.count != cols {
            towerHeights = Array(repeating: 40, count: cols)
        }
        let maxTowerHeight = max(80, bounds.height * 0.68)

        for i in 0..<cols {
            let active = automaton.cells[i] == 1
            let neighborBonus = (automaton.cells[(i + cols - 1) % cols] + automaton.cells[(i + 1) % cols]) * 14
            let target = active
                ? min(maxTowerHeight, 55 + CGFloat(neighborBonus) + stress * maxTowerHeight * 0.55)
                : max(24, towerHeights[i] * 0.82)
            towerHeights[i] = towerHeights[i] * 0.65 + target * 0.35
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !palette.isEmpty else { return }

        let bgDark = palette.last?.blended(withFraction: 0.78, of: .black) ?? NSColor.black
        let bgAccent = palette.first?.blended(withFraction: 0.85, of: .black) ?? NSColor.darkGray
        let skyGradient = NSGradient(starting: bgDark, ending: bgAccent)
        skyGradient?.draw(in: bounds, angle: 90)

        let cols = automaton.cells.count
        guard cols > 0 else { return }
        let colWidth = bounds.width / CGFloat(cols)
        let groundY: CGFloat = 44

        for i in 0..<cols {
            let x = CGFloat(i) * colWidth
            let h = towerHeights[i]
            let colorIdx = automaton.colorIndices[min(i, automaton.colorIndices.count - 1)] % palette.count
            let baseColor = palette[colorIdx]

            let buildingRect = NSRect(x: x + 1, y: groundY, width: max(2, colWidth - 2), height: h)
            baseColor.setFill()
            buildingRect.fill()

            // Render horizontal floor bands in secondary sampled album tones.
            let floorStep: CGFloat = 14
            var yPos = groundY + floorStep
            var bandIdx = 1
            while yPos < groundY + h - 4 {
                let bandColor = palette[(colorIdx + bandIdx) % palette.count].withAlphaComponent(0.45)
                bandColor.setFill()
                NSRect(x: x + 2, y: yPos, width: max(1, colWidth - 4), height: 3).fill()
                yPos += floorStep
                bandIdx += 1
            }
        }

        // Ground datum line.
        NSColor.white.withAlphaComponent(0.25).setFill()
        NSRect(x: 0, y: groundY, width: bounds.width, height: 1).fill()

        // Palette swatches in top-left corner.
        for (idx, c) in palette.enumerated() {
            let swatchRect = NSRect(x: 18 + CGFloat(idx) * 28, y: bounds.height - 36, width: 22, height: 22)
            c.setFill()
            swatchRect.fill()
            NSColor.white.withAlphaComponent(0.6).setStroke()
            NSBezierPath(rect: swatchRect).stroke()
        }

        // HUD status text (album track, generation, and latest spoken phonetic cue).
        let statusText = "\(nowPlayingTitle)   |   Gen \(automaton.generation)   |   Cadence: \(lastSpokenToken.isEmpty ? "live mic" : "\"\(lastSpokenToken)\"")"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9)
        ]
        NSAttributedString(string: statusText, attributes: attrs)
            .draw(at: NSPoint(x: 18 + CGFloat(palette.count) * 28 + 10, y: bounds.height - 32))
    }
}

// Main application controller wiring audio cadence, cellular automata, and album artwork color sampling.
final class SkylineAppController: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var skylineView: SkylineView!
    private let automaton = SkylineAutomaton(columnCount: 72)
    private let watcher = NowPlayingWatcher()
    private let cadenceAnalyzer = PhoneticCadenceAnalyzer()
    private var palette: [NSColor] = PaletteExtractor().extractPalette(from: nil)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let frame = NSRect(x: 0, y: 0, width: 1120, height: 640)
        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Phonetic Cadence & Album Skyline"
        window.center()

        skylineView = SkylineView(frame: frame, automaton: automaton, palette: palette)
        skylineView.autoresizingMask = [.width, .height]
        window.contentView = skylineView
        window.makeKeyAndOrderFront(nil)

        // Allow dropping an image file onto the window to sample custom cover art on demand.
        window.registerForDraggedTypes([.fileURL, .tiff, .png])

        watcher.onArtworkChanged = { [weak self] newPalette, label in
            guard let self = self else { return }
            self.palette = newPalette
            self.skylineView.palette = newPalette
            self.skylineView.nowPlayingTitle = label
            self.skylineView.needsDisplay = true
        }
        watcher.start()

        cadenceAnalyzer.onCadencePulse = { [weak self] stress, cadenceRate, token in
            guard let self = self else { return }
            let targetCols = max(36, min(140, Int(self.skylineView.bounds.width / 14)))
            self.automaton.resize(to: targetCols)
            self.automaton.step(stress: stress, cadenceRate: cadenceRate, paletteCount: self.palette.count)
            if let token = token {
                self.skylineView.lastSpokenToken = token
            }
            self.skylineView.syncHeights(stress: stress)
        }
        cadenceAnalyzer.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cadenceAnalyzer.stop()
        watcher.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

let app = NSApplication.shared
let delegate = SkylineAppController()
app.delegate = delegate
app.run()