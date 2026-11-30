import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import javax.sound.sampled.AudioFormat
import javax.sound.sampled.AudioSystem
import javax.sound.sampled.SourceDataLine
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

// Live network telemetry sampled against a distant lighthouse target (TCP connect probe + ICMP fallback).
data class Telemetry(
    val rttMs: Double,
    val jitterMs: Double,
    val packetLoss: Double,
    val seq: Long
)

// Finite state machine states for each polyphonic music-box voice.
enum class VoiceState {
    SILENT,
    PLUCKING,
    RINGING,
    DAMPENING
}

// Self-evolving rules governing voice transitions, pitch drift, and harmonic intervals.
data class EvolutionGene(
    var jitterThresholdMs: Double = 22.0,
    var lossThreshold: Double = 0.25,
    var decayRate: Double = 4.2,
    var semitoneOffset: Double = 0.0,
    var harmonicRatio: Double = 1.0,
    var fitness: Double = 0.5
) {
    fun mutate(telemetry: Telemetry) {
        // Adapt thresholds and pitch toward calm harmonic resonance when telemetry stabilizes.
        val calmFactor = ((1.0 - telemetry.packetLoss) * (1.0 / (1.0 + telemetry.jitterMs / 30.0))).coerceIn(0.0, 1.0)
        val step = (0.15 + telemetry.packetLoss * 0.6 + (telemetry.jitterMs / 100.0)).coerceIn(0.15, 1.2)
        val dir = if (telemetry.packetLoss > lossThreshold || telemetry.jitterMs > jitterThresholdMs) 1.0 else -1.0

        jitterThresholdMs = (jitterThresholdMs + dir * step * 4.5).coerceIn(5.0, 120.0)
        lossThreshold = (lossThreshold + dir * step * 0.08).coerceIn(0.02, 0.85)
        decayRate = (decayRate + (telemetry.jitterMs - 15.0) * 0.04).coerceIn(1.5, 11.0)

        // Subtle pitch evolution: jitter bends tuning slightly, loss shifts harmonic overtones.
        val tuningDrift = ((telemetry.jitterMs - 20.0) / 80.0) * 0.35 * dir
        semitoneOffset = (semitoneOffset + tuningDrift).coerceIn(-7.0, 7.0)

        val overtones = doubleArrayOf(1.0, 1.25, 1.5, 2.0, 0.75)
        if (telemetry.packetLoss > 0.35 || calmFactor > 0.85) {
            val idx = (abs(telemetry.seq) % overtones.size).toInt()
            harmonicRatio = overtones[idx]
        }

        // Reward genes that survive high jitter without losing all musicality.
        val score = (calmFactor * 0.6) + (min(1.0, telemetry.jitterMs / 50.0) * 0.4)
        fitness = (fitness * 0.75 + score * 0.25).coerceIn(0.0, 1.0)
    }
}

// Individual polyphonic voice modeled as a finite state machine driven by network weather.
class MusicBoxVoice(
    val id: Int,
    private val baseFreqHz: Double,
    val gene: EvolutionGene = EvolutionGene()
) {
    var state: VoiceState = VoiceState.SILENT
        private set
    private var phase: Double = 0.0
    private var envelope: Double = 0.0
    private var stateAgeSec: Double = 0.0
    private var evolutionCooldown: Int = 0

    fun stepTransition(telemetry: Telemetry, beatTrigger: Boolean, dt: Double) {
        stateAgeSec += dt
        if (evolutionCooldown > 0) evolutionCooldown--

        val highLoss = telemetry.packetLoss >= gene.lossThreshold
        val highJitter = telemetry.jitterMs >= gene.jitterThresholdMs

        // FSM transitions driven by beat, packet loss, and latency jitter.
        state = when (state) {
            VoiceState.SILENT -> when {
                beatTrigger && !highLoss -> {
                    envelope = 0.0
                    stateAgeSec = 0.0
                    VoiceState.PLUCKING
                }
                highLoss && beatTrigger && ((telemetry.seq + id) % 3L == 0L) -> {
                    // Packet loss can force a staccato ghost pluck on select voices.
                    envelope = 0.0
                    stateAgeSec = 0.0
                    VoiceState.PLUCKING
                }
                else -> VoiceState.SILENT
            }

            VoiceState.PLUCKING -> when {
                stateAgeSec >= 0.025 -> {
                    stateAgeSec = 0.0
                    VoiceState.RINGING
                }
                highLoss -> {
                    stateAgeSec = 0.0
                    VoiceState.DAMPENING
                }
                else -> VoiceState.PLUCKING
            }

            VoiceState.RINGING -> when {
                highLoss || highJitter && stateAgeSec > 0.14 -> {
                    stateAgeSec = 0.0
                    VoiceState.DAMPENING
                }
                envelope < 0.004 || stateAgeSec > 1.2 -> {
                    stateAgeSec = 0.0
                    VoiceState.SILENT
                }
                else -> VoiceState.RINGING
            }

            VoiceState.DAMPENING -> when {
                envelope < 0.002 || stateAgeSec > 0.18 -> {
                    stateAgeSec = 0.0
                    VoiceState.SILENT
                }
                beatTrigger && !highLoss && !highJitter -> {
                    stateAgeSec = 0.0
                    VoiceState.PLUCKING
                }
                else -> VoiceState.DAMPENING
            }
        }

        // Self-evolve when a voice is dampened or silenced under shifting network conditions.
        if ((state == VoiceState.DAMPENING || state == VoiceState.SILENT) && evolutionCooldown == 0) {
            gene.mutate(telemetry)
            evolutionCooldown = 8
        }
    }

    fun renderSample(sampleRate: Double, jitterMs: Double): Double {
        val dt = 1.0 / sampleRate
        when (state) {
            VoiceState.SILENT -> {
                envelope = max(0.0, envelope - dt * 20.0)
                return 0.0
            }
            VoiceState.PLUCKING -> {
                envelope = min(1.0, envelope + dt * 45.0)
            }
            VoiceState.RINGING -> {
                val effectiveDecay = gene.decayRate * (1.0 + (jitterMs / 120.0))
                envelope *= exp(-effectiveDecay * dt)
            }
            VoiceState.DAMPENING -> {
                envelope *= exp(-24.0 * dt)
            }
        }

        val evolvedFreq = baseFreqHz * Math.pow(2.0, gene.semitoneOffset / 12.0)
        // Jitter introduces subtle FM shimmer like wind around a lighthouse tower.
        val jitterMod = 1.0 + sin(phase * 0.25) * (min(jitterMs, 150.0) / 150.0) * 0.012
        val freq = evolvedFreq * jitterMod

        phase += 2.0 * PI * freq * dt
        if (phase > 2.0 * PI * 1024.0) phase -= 2.0 * PI * 1024.0

        // Music-box tine timbre: fundamental + bright metallic harmonic + soft octave.
        val fundamental = sin(phase)
        val tineOverton = 0.32 * sin(phase * 2.756 * gene.harmonicRatio)
        val octave = 0.14 * sin(phase * 2.0)
        return (fundamental + tineOverton + octave) * envelope * 0.28
    }
}

// Probes a remote lighthouse host over TCP (with system ping fallback) to measure RTT, jitter, and loss.
class LighthouseProber(
    private val host: String,
    private val port: Int
) {
    private var lastRtt: Double? = null
    private var jitterEma: Double = 10.0
    private var windowTotal: Int = 0
    private var windowLost: Int = 0
    private var seq: Long = 0

    fun sample(): Telemetry {
        seq++
        windowTotal++

        val rtt = measureRttMs()
        if (rtt == null) {
            windowLost++
        } else {
            lastRtt?.let { prev ->
                val diff = abs(rtt - prev)
                jitterEma = jitterEma * 0.7 + diff * 0.3
            }
            lastRtt = rtt
        }

        val loss = if (windowTotal > 0) windowLost.toDouble() / windowTotal.toDouble() else 0.0
        if (windowTotal >= 12) {
            windowTotal = 6
            windowLost = (loss * 6.0).toInt()
        }

        val effectiveRtt = rtt ?: ((lastRtt ?: 85.0) + 45.0)
        if (rtt == null) {
            jitterEma = min(140.0, jitterEma * 1.25 + 8.0)
        }

        return Telemetry(
            rttMs = effectiveRtt,
            jitterMs = jitterEma,
            packetLoss = loss.coerceIn(0.0, 1.0),
            seq = seq
        )
    }

    private fun measureRttMs(): Double? {
        // Attempt fast TCP connect probe first; fall back to OS ping if unreachable/blocked.
        try {
            val startNs = System.nanoTime()
            Socket().use { sock ->
                sock.soTimeout = 450
                sock.connect(InetSocketAddress(host, port), 450)
            }
            return (System.nanoTime() - startNs) / 1_000_000.0
        } catch (_: Exception) {
            return pingFallbackMs()
        }
    }

    private fun pingFallbackMs(): Double? {
        return try {
            val isWin = System.getProperty("os.name").lowercase().contains("win")
            val cmd = if (isWin) {
                listOf("ping", "-n", "1", "-w", "400", host)
            } else {
                listOf("ping", "-c", "1", "-W", "1", host)
            }
            val proc = ProcessBuilder(cmd).redirectErrorStream(true).start()
            val finished = proc.waitFor(600, TimeUnit.MILLISECONDS)
            if (!finished) {
                proc.destroyForcibly()
                return null
            }
            val output = BufferedReader(InputStreamReader(proc.inputStream)).readText()
            if (proc.exitValue() != 0) return null
            val match = Regex("""time[=<]\s*(\d+(?:\.\d+)?)\s*ms""", RegexOption.IGNORE_CASE).find(output)
            match?.groupValues?.getOrNull(1)?.toDoubleOrNull()
        } catch (_: Exception) {
            null
        }
    }
}

fun main(args: Array<String>) {
    val targetHost = args.getOrNull(0) ?: "1.1.1.1"
    val targetPort = args.getOrNull(1)?.toIntOrNull() ?: 443
    val sampleRate = 44100.0

    // C major pentatonic music-box scale across two registers.
    val scaleHz = listOf(
        261.63, // C4
        293.66, // D4
        329.63, // E4
        392.00, // G4
        440.00, // A4
        523.25, // C5
        587.33, // D5
        659.25  // E5
    )

    val voices = scaleHz.mapIndexed { idx, freq -> MusicBoxVoice(idx, freq) }
    val latestTelemetry = AtomicReference(Telemetry(20.0, 8.0, 0.0, 0L))
    val running = AtomicBoolean(true)

    val prober = LighthouseProber(targetHost, targetPort)
    val probeExecutor = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "lighthouse-prober").apply { isDaemon = true }
    }

    probeExecutor.scheduleAtFixedRate({
        if (running.get()) {
            latestTelemetry.set(prober.sample())
        }
    }, 0L, 350L, TimeUnit.MILLISECONDS)

    val audioFormat = AudioFormat(sampleRate.toFloat(), 16, 1, true, false)
    val line: SourceDataLine? = try {
        AudioSystem.getSourceDataLine(audioFormat).apply {
            open(audioFormat, (sampleRate * 0.15).toInt() * 2)
            start()
        }
    } catch (_: Exception) {
        null
    }

    Runtime.getRuntime().addShutdownHook(Thread {
        running.set(false)
        probeExecutor.shutdownNow()
        line?.drain()
        line?.close()
    })

    // Arpeggiated music-box pattern indices per step.
    val pattern = listOf(0, 2, 4, 5, 7, 5, 4, 2, 1, 3, 5, 6, 4, 2, 3, 1)
    var stepIndex = 0
    var stepAccumulatorSec = 0.0
    var logAccumulatorSec = 0.0
    var stepDurationSec = 0.22

    val chunkFrames = 256
    val pcmBuffer = ByteBuffer.allocate(chunkFrames * 2)
    val dt = 1.0 / sampleRate

    println("Lighthouse Music Box listening to $targetHost:$targetPort (Ctrl+C to stop)")

    while (running.get() && !Thread.currentThread().isInterrupted) {
        val tel = latestTelemetry.get()

        // Jitter slightly stretches or contracts step tempo like sea swell.
        stepDurationSec = (0.18 + (tel.jitterMs / 250.0) * 0.22).coerceIn(0.14, 0.55)
        stepAccumulatorSec += chunkFrames * dt
        var beatTrigger = false
        if (stepAccumulatorSec >= stepDurationSec) {
            stepAccumulatorSec -= stepDurationSec
            beatTrigger = true
            stepIndex = (stepIndex + 1) % pattern.size
        }

        val activeVoiceIdx = pattern[stepIndex]
        for (i in voices.indices) {
            val triggerForVoice = beatTrigger && (i == activeVoiceIdx || (tel.packetLoss > 0.45 && i == (activeVoiceIdx + 2) % voices.size))
            voices[i].stepTransition(tel, triggerForVoice, chunkFrames * dt)
        }

        pcmBuffer.clear()
        for (f in 0 until chunkFrames) {
            var mixed = 0.0
            for (v in voices) {
                mixed += v.renderSample(sampleRate, tel.jitterMs)
            }
            // Soft limiter to prevent clipping during polyphonic swells.
            val clamped = (mixed / (1.0 + abs(mixed) * 0.35)).coerceIn(-1.0, 1.0)
            val sample16 = (clamped * Short.MAX_VALUE).toInt().toShort()
            pcmBuffer.putShort(sample16)
        }

        line?.write(pcmBuffer.array(), 0, pcmBuffer.position())

        logAccumulatorSec += chunkFrames * dt
        if (logAccumulatorSec >= 0.7) {
            logAccumulatorSec = 0.0
            val statesSummary = voices.joinToString(" ") { v ->
                "V${v.id}:${v.state.name.take(3)}(${String.format("%+.1f", v.gene.semitoneOffset)}st)"
            }
            println(
                String.format(
                    "RTT=%.1fms Jitter=%.1fms Loss=%.0f%% | %s",
                    tel.rttMs,
                    tel.jitterMs,
                    tel.packetLoss * 100.0,
                    statesSummary
                )
            )
        }
    }
}