import javax.sound.midi.MidiChannel
import javax.sound.midi.MidiSystem
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.random.Random

// Self-contained Kotlin script simulating chaotic sand drift in an hourglass
// driving MIDI chord progressions, polyrhythms, and bulb flips on prime note counts.

data class Grain(
    var x: Double,      // Horizontal position in [-1.0, 1.0]
    var y: Double,      // Vertical position in [0.0, 1.0] (0 = top bulb, 1 = bottom bulb)
    var vx: Double,     // Horizontal chaotic velocity
    var vy: Double      // Vertical fall speed
)

private fun isPrime(n: Int): Boolean {
    if (n < 2) return false
    if (n == 2) return true
    if (n % 2 == 0) return false
    var d = 3
    while (d * d <= n) {
        if (n % d == 0) return false
        d += 2
    }
    return true
}

// Lorenz-inspired chaotic drift perturbation so grain motion stays turbulent and deterministic-yet-wild
private fun chaoticDrift(x: Double, y: Double, phase: Double): Double {
    val sigma = 10.0
    val dx = sigma * (y - 0.5) + sin(phase * 1.7 + x * 4.2) * 0.65
    return dx * 0.035 + cos(phase * 2.3 - y * 6.1) * 0.025
}

private fun buildChord(rootMidi: Int, moodIndex: Int): IntArray {
    // Rich modal & suspended voicings selected by hourglass state
    val intervals = when (abs(moodIndex) % 5) {
        0 -> intArrayOf(0, 7, 10, 14, 17) // Dorian/Mixolydian open 9th/11th
        1 -> intArrayOf(0, 5, 7, 12, 19)  // Quartal stack
        2 -> intArrayOf(0, 3, 7, 10, 14)  // Minor 9th
        3 -> intArrayOf(0, 4, 7, 11, 16)  // Major 7th add 9
        else -> intArrayOf(0, 7, 12, 15, 22) // Dark suspended minor
    }
    return intervals.map { max(24, min(108, rootMidi + it)) }.toIntArray()
}

fun main(args: Array<String>) {
    val maxNotes = args.firstOrNull()?.toIntOrNull()?.coerceIn(8, 240) ?: 64
    val baseSeed = args.drop(1).firstOrNull()?.toLongOrNull() ?: 20261214L

    val synthesizer = MidiSystem.getSynthesizer().apply { open() }
    val channels: Array<MidiChannel> = synthesizer.channels
    val leadChannel = channels[0]
    val padChannel = channels[1]
    val pulseChannel = channels[2]

    // Configure distinct timbres: warm pad, bell/plucked lead, subtle percussion/wood-like marimba
    padChannel.programChange(89)   // Warm pad
    leadChannel.programChange(11)  // Vibraphone
    pulseChannel.programChange(12) // Marimba

    val rng = Random(baseSeed)
    val grainCount = 72
    var flipped = false
    var notesPlayed = 0
    var chaosPhase = 0.0

    // Initialize grains clustered in the upper bulb (or lower if flipped)
    val grains = List(grainCount) { idx ->
        val spread = (idx.toDouble() / grainCount) * 2.0 - 1.0
        val startY = if (!flipped) rng.nextDouble(0.02, 0.44) else rng.nextDouble(0.56, 0.98)
        Grain(
            x = (spread * 0.75 + rng.nextDouble(-0.15, 0.15)).coerceIn(-0.95, 0.95),
            y = startY,
            vx = rng.nextDouble(-0.02, 0.02),
            vy = 0.015
        )
    }

    // Scale degrees in D minor / Dorian space (MIDI note offsets)
    val scaleOffsets = intArrayOf(0, 2, 3, 5, 7, 8, 10, 12, 14, 15, 17, 19)
    val baseRoot = 50 // D3
    var activePadNotes = intArrayOf()

    fun setChord(newChord: IntArray, velocity: Int) {
        for (n in activePadNotes) {
            padChannel.noteOff(n)
        }
        activePadNotes = newChord
        for (n in activePadNotes) {
            padChannel.noteOn(n, velocity)
        }
    }

    // Seed initial chord
    setChord(buildChord(baseRoot, 0), 58)

    var tick = 0
    var lastLeadNote: Int? = null
    var lastPulseNote: Int? = null

    try {
        while (notesPlayed < maxNotes) {
            tick++
            chaosPhase += 0.11

            // Neck narrowing at y = 0.50; flow direction depends on whether the hourglass is flipped
            val dir = if (!flipped) 1.0 else -1.0
            var neckCrossingCount = 0
            var sumX = 0.0
            var sumY = 0.0

            for (g in grains) {
                val prevY = g.y
                val drift = chaoticDrift(g.x, g.y, chaosPhase)

                // Neck constriction near y = 0.50: grains funnel inward toward x = 0 and accelerate
                val distFromNeck = abs(g.y - 0.50)
                val funnelPull = if (distFromNeck < 0.16) -g.x * 0.24 else 0.0
                val neckSpeedBoost = if (distFromNeck < 0.10) 1.65 else 1.0

                g.vx = ((g.vx * 0.72) + drift + funnelPull + rng.nextDouble(-0.012, 0.012)).coerceIn(-0.14, 0.14)
                val baseFall = (0.016 + abs(g.x) * 0.008) * neckSpeedBoost
                g.vy = (g.vy * 0.65 + baseFall * 0.35 + rng.nextDouble(-0.004, 0.006)).coerceIn(0.005, 0.085)

                g.x += g.vx
                g.y += g.vy * dir

                // Bounce off hourglass glass walls (wider in bulbs, narrow at waist)
                val maxHalfWidth = 0.22 + abs(g.y - 0.50) * 1.55
                if (g.x < -maxHalfWidth) {
                    g.x = -maxHalfWidth
                    g.vx = abs(g.vx) * 0.85
                } else if (g.x > maxHalfWidth) {
                    g.x = maxHalfWidth
                    g.vx = -abs(g.vx) * 0.85
                }

                // Detect passage through the neck (y = 0.50)
                val crossedNeck = (!flipped && prevY < 0.50 && g.y >= 0.50) ||
                    (flipped && prevY > 0.50 && g.y <= 0.50)
                if (crossedNeck) {
                    neckCrossingCount++
                }

                // Recycle grains that reach the far end back into the active reservoir with chaotic jitter
                if (!flipped && g.y > 0.99) {
                    g.y = rng.nextDouble(0.02, 0.22)
                    g.x = rng.nextDouble(-0.75, 0.75)
                    g.vx = rng.nextDouble(-0.03, 0.03)
                } else if (flipped && g.y < 0.01) {
                    g.y = rng.nextDouble(0.78, 0.98)
                    g.x = rng.nextDouble(-0.75, 0.75)
                    g.vx = rng.nextDouble(-0.03, 0.03)
                }

                sumX += g.x
                sumY += g.y
            }

            val meanX = sumX / grainCount
            val meanY = sumY / grainCount

            // Polyrhythmic triggers: voice A (lead) fires on chaotic drift/neck flux, voice B (pulse) fires on a coprime-like cadence
            val leadPeriod = max(2, 7 - min(4, neckCrossingCount))
            val pulsePeriod = if (flipped) 5 else 4

            if (tick % leadPeriod == 0 || neckCrossingCount >= 2) {
                lastLeadNote?.let { leadChannel.noteOff(it) }
                val degreeIdx = abs(((meanX * 18.0) + (meanY * 9.0) + neckCrossingCount * 3.0).toInt()) % scaleOffsets.size
                val octaveShift = if (meanY > 0.55) 12 else 0
                val leadNote = (baseRoot + 12 + scaleOffsets[degreeIdx] + octaveShift).coerceIn(48, 96)
                val velocity = (55 + min(60, abs((meanX * 90.0)).toInt() + neckCrossingCount * 14)).coerceIn(45, 118)

                leadChannel.noteOn(leadNote, velocity)
                lastLeadNote = leadNote
                notesPlayed++

                // Flip the virtual bulb whenever the total note count is prime
                if (isPrime(notesPlayed)) {
                    flipped = !flipped
                    val rootShift = ((meanX * 7.0).toInt() + if (flipped) 5 else -2)
                    val newRoot = (baseRoot + rootShift).coerceIn(38, 62)
                    val mood = notesPlayed + (if (flipped) 1 else 0)
                    setChord(buildChord(newRoot, mood), 64)
                    println("Tick $tick | Notes=$notesPlayed (PRIME) -> FLIPPED=${if (flipped) "UPWARD" else "DOWNWARD"} | Chord root=$newRoot")
                } else if (tick % 8 == 0) {
                    // Subtle harmonic breathing from sand center-of-mass
                    val driftRoot = (baseRoot + (meanX * 5.0).toInt()).coerceIn(40, 60)
                    setChord(buildChord(driftRoot, notesPlayed), 52)
                }
            }

            if (notesPlayed < maxNotes && tick % pulsePeriod == 0) {
                lastPulseNote?.let { pulseChannel.noteOff(it) }
                val pulseDegree = abs(((cos(chaosPhase + meanX * PI) * 6.0) + (if (flipped) 4.0 else 0.0)).toInt()) % scaleOffsets.size
                val pulseNote = (baseRoot + scaleOffsets[pulseDegree]).coerceIn(36, 84)
                val pulseVel = (42 + abs((sin(chaosPhase * 1.3 + meanY * PI) * 45.0)).toInt()).coerceIn(35, 100)

                pulseChannel.noteOn(pulseNote, pulseVel)
                lastPulseNote = pulseNote
                notesPlayed++

                if (isPrime(notesPlayed)) {
                    flipped = !flipped
                    val newRoot = (baseRoot + ((meanY - 0.5) * 10.0).toInt()).coerceIn(38, 62)
                    setChord(buildChord(newRoot, notesPlayed), 62)
                    println("Tick $tick | Notes=$notesPlayed (PRIME) -> FLIPPED=${if (flipped) "UPWARD" else "DOWNWARD"} | Chord root=$newRoot")
                }
            }

            // Dynamic step duration driven by how many grains pass through the waist
            val stepMs = (145L - min(65L, neckCrossingCount * 18L) + (abs(meanX) * 35.0).toLong()).coerceIn(75L, 220L)
            Thread.sleep(stepMs)
        }
    } finally {
        // Cleanly release all active notes and close MIDI synthesizer
        lastLeadNote?.let { leadChannel.noteOff(it) }
        lastPulseNote?.let { pulseChannel.noteOff(it) }
        for (n in activePadNotes) {
            padChannel.noteOff(n)
        }
        synthesizer.close()
    }
}