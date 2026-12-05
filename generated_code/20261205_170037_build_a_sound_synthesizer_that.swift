import Foundation
import AVFoundation
import Darwin

// Run on macOS with `swift drone.swift [PID]` (defaults to current process).
// Synthesizes a polyrhythmic ambient drone driven by real-time page-fault and GC/sweep jitter.

struct TelemetrySample {
    let pageFaultRate: Double      // Faults per second (smoothed)
    let faultJitter: Double        // Inter-fault interval irregularity [0, 1]
    let allocationJitter: Double   // Heap/memory churn irregularity [0, 1]
    let gcPulse: Double            // Transient impulse [0, 1] when memory churn spikes
}

final class ProcessTelemetryMonitor {
    private let pid: pid_t
    private var prevTotalFaults: UInt64 = 0
    private var prevTaskSize: UInt64 = 0
    private var prevTimestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var lastFaultTime: TimeInterval?
    private var faultIntervalEMA: Double = 0.25
    private var faultJitterEMA: Double = 0.0
    private var allocRateEMA: Double = 0.0
    private var allocJitterEMA: Double = 0.0
    private var gcEnvelope: Double = 0.0

    init(pid: pid_t) {
        self.pid = pid
        if let snap = readMachTaskSnapshot() {
            prevTotalFaults = snap.faults
            prevTaskSize = snap.footprint
        }
    }

    private func readMachTaskSnapshot() -> (faults: UInt64, footprint: UInt64)? {
        var port: mach_port_t = 0
        let kr = task_for_pid(mach_task_self_, pid, &port)
        guard kr == KERN_SUCCESS, port != MACH_PORT_NULL else {
            return nil
        }
        defer { mach_port_deallocate(mach_task_self_, port) }

        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let infoResult = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(port, task_flavor_t(MACH_TASK_BASIC_INFO), intPtr, &count)
            }
        }
        guard infoResult == KERN_SUCCESS else { return nil }
        return (faults: UInt64(info.faults), footprint: UInt64(info.resident_size))
    }

    func sample() -> TelemetrySample {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = max(now - prevTimestamp, 0.005)
        prevTimestamp = now

        // Fallback synthetic chaos keeps the drone alive if task_for_pid is restricted by SIP/entitlements.
        guard let snap = readMachTaskSnapshot() else {
            let syntheticFaultRate = 15.0 + 35.0 * (0.5 + 0.5 * sin(now * 0.73))
            let syntheticFaultJitter = min(1.0, max(0.0, 0.5 + 0.4 * sin(now * 1.9) * cos(now * 0.31)))
            let syntheticAllocJitter = min(1.0, max(0.0, 0.5 + 0.45 * sin(now * 1.17 + 1.2)))
            let pulse = (sin(now * 0.53) > 0.96) ? 0.85 : max(0.0, gcEnvelope * exp(-dt * 4.5))
            gcEnvelope = pulse
            return TelemetrySample(
                pageFaultRate: syntheticFaultRate,
                faultJitter: syntheticFaultJitter,
                allocationJitter: syntheticAllocJitter,
                gcPulse: pulse
            )
        }

        let deltaFaults = snap.faults >= prevTotalFaults ? snap.faults - prevTotalFaults : 0
        prevTotalFaults = snap.faults

        let faultRate = Double(deltaFaults) / dt
        if deltaFaults > 0 {
            let avgSpacing = dt / Double(deltaFaults)
            if let prevFault = lastFaultTime {
                let actualSpacing = max(now - prevFault, 0.0005)
                let ratioDiff = abs(actualSpacing - faultIntervalEMA) / max(faultIntervalEMA, 0.0005)
                let instJitter = min(1.0, ratioDiff / 2.0)
                faultJitterEMA = 0.72 * faultJitterEMA + 0.28 * instJitter
            }
            faultIntervalEMA = 0.80 * faultIntervalEMA + 0.20 * avgSpacing
            lastFaultTime = now
        } else {
            // Quiet intervals slowly decay jitter toward calm repose.
            faultJitterEMA *= exp(-dt * 1.8)
        }

        let sizeDelta = abs(Int64(snap.footprint) - Int64(prevTaskSize))
        prevTaskSize = snap.footprint
        let churnRate = Double(sizeDelta) / dt
        let churnDelta = abs(churnRate - allocRateEMA) / max(allocRateEMA, 1024.0)
        let instAllocJitter = min(1.0, churnDelta / 2.5)
        allocJitterEMA = 0.75 * allocJitterEMA + 0.25 * instAllocJitter
        allocRateEMA = 0.85 * allocRateEMA + 0.15 * churnRate

        // Sharp drops/spikes in footprint mimic GC compaction or sweep/allocation bursts.
        let spikeTrigger = (churnRate > max(allocRateEMA * 2.4, 256_000.0) && instAllocJitter > 0.55) ? 1.0 : 0.0
        gcEnvelope = max(spikeTrigger, gcEnvelope * exp(-dt * 3.8))

        return TelemetrySample(
            pageFaultRate: faultRate,
            faultJitter: min(1.0, max(0.0, faultJitterEMA)),
            allocationJitter: min(1.0, max(0.0, allocJitterEMA)),
            gcPulse: min(1.0, max(0.0, gcEnvelope))
        )
    }
}

final class AmbientDroneEngine {
    private let engine = AVAudioEngine()
    private let sampleRate: Double
    private var sourceNode: AVAudioSourceNode!

    // Shared atomic-style state updated from telemetry thread and read on audio render thread.
    private let lock = NSLock()
    private var faultRate: Double = 10.0
    private var faultJitter: Double = 0.15
    private var allocJitter: Double = 0.15
    private var gcPulse: Double = 0.0

    // DSP oscillator & polyrhythmic pulse state (audio thread only).
    private var dronePhases: [Double] = [0, 0, 0, 0]
    private var subPhase: Double = 0
    private var lfoPhase: Double = 0
    private var filterLowStateL: Double = 0
    private var filterBandStateL: Double = 0
    private var filterLowStateR: Double = 0
    private var filterBandStateR: Double = 0

    // Polyrhythmic voice accumulators: 3, 5, and 7 subdivisions against a slow drone cycle.
    private var polyPhases: [Double] = [0, 0, 0]
    private var polyEnvelopes: [Double] = [0, 0, 0]
    private var rngState: UInt64 = 0x5EED_CAFE_1234_5678

    // Dorian-inspired harmonic ratios over a 55 Hz (A1) root.
    private let chordRatios: [Double] = [1.0, 1.5, 1.7778, 2.25]
    private let polyRatios: [Double] = [3.0, 5.0, 7.0]

    init() throws {
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 48_000.0
        let renderFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!

        sourceNode = AVAudioSourceNode(format: renderFormat) { [weak self] _, _, frameCount, audioBufferList in
            guard let self = self else { return noErr }
            self.renderAudio(frameCount: frameCount, audioBufferList: audioBufferList)
            return noErr
        }

        engine.attach(sourceNode)
        engine.connect(sourceNode, to: engine.mainMixerNode, format: renderFormat)
        engine.mainMixerNode.outputVolume = 0.85
    }

    func updateTelemetry(_ sample: TelemetrySample) {
        lock.lock()
        faultRate = sample.pageFaultRate
        faultJitter = sample.faultJitter
        allocJitter = sample.allocationJitter
        gcPulse = sample.gcPulse
        lock.unlock()
    }

    func start() throws {
        try engine.start()
    }

    func stop() {
        engine.stop()
    }

    private func nextUnitNoise() -> Double {
        rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
        let shifted = (rngState >> 11) & ((1 << 53) - 1)
        return (Double(shifted) / Double(1 << 53)) * 2.0 - 1.0
    }

    private func renderAudio(frameCount: AVAudioFrameCount, audioBufferList: UnsafeMutablePointer<AudioBufferList>) {
        lock.lock()
        let fRate = faultRate
        let fJitter = faultJitter
        let aJitter = allocJitter
        let gc = gcPulse
        lock.unlock()

        let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
        guard abl.count >= 2,
              let leftPtr = abl[0].mData?.assumingMemoryBound(to: Float.self),
              let rightPtr = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
            return
        }

        let baseRootHz = 55.0
        let faultPitchMod = min(1.5, log1p(fRate) * 0.08) * (0.25 + fJitter)
        let rootHz = baseRootHz * (1.0 + faultPitchMod * 0.12)

        // Base polyrhythmic pulse cadence scales with fault rate and warps with jitter.
        let baseTempoHz = 0.45 + min(2.2, log1p(fRate) * 0.22)
        let lfoRateHz = 0.07 + aJitter * 0.65 + gc * 0.8

        // State-variable filter cutoff opens with allocation jitter and GC pulses.
        let targetCutoffHz = 180.0 + aJitter * 1400.0 + gc * 2400.0 + fJitter * 500.0
        let clampedCutoff = min(max(targetCutoffHz, 90.0), sampleRate * 0.35)
        let fCoef = 2.0 * sin(.pi * clampedCutoff / sampleRate)
        let resonance = max(0.18, 0.72 - aJitter * 0.45)

        for i in 0..<Int(frameCount) {
            lfoPhase += lfoRateHz / sampleRate
            if lfoPhase >= 1.0 { lfoPhase -= 1.0 }
            let slowDrift = sin(lfoPhase * 2.0 * .pi)

            // Sub-bass anchor oscillator.
            subPhase += (rootHz * 0.5) / sampleRate
            if subPhase >= 1.0 { subPhase -= 1.0 }
            var droneSum = sin(subPhase * 2.0 * .pi) * 0.36

            // Evolving harmonic drone voices with micro-detuning driven by allocation jitter.
            for v in 0..<dronePhases.count {
                let detuneCents = Double(v - 1) * (4.0 + aJitter * 28.0) * slowDrift
                let ratio = pow(2.0, detuneCents / 1200.0)
                let freq = rootHz * chordRatios[v] * ratio
                dronePhases[v] += freq / sampleRate
                if dronePhases[v] >= 1.0 { dronePhases[v] -= 1.0 }

                let p = dronePhases[v]
                // Blend warm sine and soft folded triangle/saw harmonics.
                let sineWave = sin(p * 2.0 * .pi)
                let foldWave = tanh(sineWave * (1.4 + gc * 2.5))
                let voiceWeight = 0.22 / Double(v + 1)
                droneSum += (sineWave * (1.0 - 0.45 * aJitter) + foldWave * (0.45 * aJitter)) * voiceWeight
            }

            // Polyrhythmic 3:5:7 metric voices: fault jitter stretches step durations organically.
            var polySum = 0.0
            for idx in 0..<polyRatios.count {
                let jitterWarp = 1.0 + nextUnitNoise() * fJitter * 0.14
                let stepHz = baseTempoHz * (polyRatios[idx] / 3.0) * jitterWarp
                polyPhases[idx] += stepHz / sampleRate
                if polyPhases[idx] >= 1.0 {
                    polyPhases[idx] -= 1.0
                    polyEnvelopes[idx] = 0.65 + 0.35 * gc
                }
                let decayRate = 2.5 + (1.0 - fJitter) * 4.0
                polyEnvelopes[idx] *= exp(-decayRate / sampleRate)

                let voiceFreq = rootHz * 2.0 * chordRatios[(idx + 1) % chordRatios.count]
                let ping = sin(2.0 * .pi * voiceFreq * (Double(i) / sampleRate) + polyPhases[idx] * 6.2831853)
                polySum += ping * polyEnvelopes[idx] * 0.14
            }

            // Subtle filtered breath/shimmer during GC spikes.
            let shimmer = nextUnitNoise() * (0.015 + gc * 0.08)
            let monoIn = droneSum + polySum + shimmer

            // Stereo state-variable filter with slight channel spread.
            let cutoffL = min(max(clampedCutoff * (1.0 + 0.12 * slowDrift), 80.0), sampleRate * 0.35)
            let fL = 2.0 * sin(.pi * cutoffL / sampleRate)
            let highL = monoIn - filterLowStateL - resonance * filterBandStateL
            filterBandStateL += fL * highL
            filterLowStateL += fL * filterBandStateL
            let outL = filterLowStateL * 0.85 + filterBandStateL * (0.15 + gc * 0.25)

            let cutoffR = min(max(clampedCutoff * (1.0 - 0.12 * slowDrift), 80.0), sampleRate * 0.35)
            let fR = 2.0 * sin(.pi * cutoffR / sampleRate)
            let highR = monoIn - filterLowStateR - resonance * filterBandStateR
            filterBandStateR += fR * highR
            filterLowStateR += fR * filterBandStateR
            let outR = filterLowStateR * 0.85 + filterBandStateR * (0.15 + gc * 0.25)

            _ = fCoef
            leftPtr[i] = Float(tanh(outL * 1.25))
            rightPtr[i] = Float(tanh(outR * 1.25))
        }
    }
}

// Parse optional target PID from CLI arguments; default to this process's PID.
let targetPID: pid_t = {
    if CommandLine.arguments.count > 1, let parsed = Int32(CommandLine.arguments[1]), parsed > 0 {
        return parsed
    }
    return getpid()
}()

let monitor = ProcessTelemetryMonitor(pid: targetPID)
let synth = try AmbientDroneEngine()

// Background memory-churn generator so self-targeted runs produce rich GC/fault texture.
var scratchBuffers: [[UInt8]] = []
let churnQueue = DispatchQueue(label: "drone.memory.churn", qos: .background)
var running = true

signal(SIGINT) { _ in
    running = false
}

try synth.start()
fputs("Synthesizing telemetry drone for PID \(targetPID). Press Ctrl+C to stop.\n", stderr)

churnQueue.async {
    var tick = 0
    while running {
        tick += 1
        // Periodically allocate and release pages to create rhythmic heap/fault variation.
        if tick % 7 == 0 {
            let block = [UInt8](repeating: UInt8(tick & 0xFF), count: 2_000_000)
            scratchBuffers.append(block)
            if scratchBuffers.count > 6 {
                scratchBuffers.removeFirst(3)
            }
        } else if tick % 3 == 0 {
            let touch = [UInt8](repeating: 1, count: 256_000)
            _ = touch.last
        }
        usleep(140_000)
    }
}

let pollQueue = DispatchQueue(label: "drone.telemetry.poll")
let timer = DispatchSource.makeTimerSource(queue: pollQueue)
timer.schedule(deadline: .now(), repeating: .milliseconds(65))
timer.setEventHandler {
    guard running else { return }
    let sample = monitor.sample()
    synth.updateTelemetry(sample)
}
timer.resume()

while running {
    RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.1))
}

timer.cancel()
synth.stop()