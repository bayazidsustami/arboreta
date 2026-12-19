import java.net.InetSocketAddress
import java.net.Socket
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// Represents a single geological layer shaped by network jitter and tectonic forces.
data class Stratum(
    val id: Int,
    val rockType: String,
    var thickness: Double,      // Meters (affected by erosion & deposition)
    var density: Double,        // g/cm^3 (affected by packet payload/RTT & overburden)
    var stress: Double,         // MPa (accumulated from jitter spikes)
    var foldedAngle: Double     // Degrees of tilt/folding from tectonic compression
)

// Probe measures round-trip time (RTT) and inter-packet jitter against a target host.
class JitterProbe(
    private val host: String = "1.1.1.1",
    private val port: Int = 53,
    private val timeoutMs: Int = 250
) {
    private var lastRttMs: Double? = null

    // Returns Pair(rttMs, jitterMs); falls back gracefully to synthetic wave if offline/firewalled.
    fun sample(tick: Long): Pair<Double, Double> {
        val measuredRtt = measureTcpRtt()
        val rtt = measuredRtt ?: syntheticFallbackRtt(tick)
        val prev = lastRttMs ?: rtt
        val jitter = abs(rtt - prev)
        lastRttMs = rtt
        return rtt to jitter
    }

    private fun measureTcpRtt(): Double? = try {
        val start = System.nanoTime()
        Socket().use { socket ->
            socket.connect(InetSocketAddress(host, port), timeoutMs)
        }
        (System.nanoTime() - start) / 1_000_000.0
    } catch (_: Exception) {
        null
    }

    private fun syntheticFallbackRtt(tick: Long): Double {
        // Organic multi-frequency oscillation simulating real link jitter when sandboxed.
        val t = tick * 0.37
        val burst = if (tick % 11 == 0L) 42.0 else 0.0
        return 24.0 + 9.5 * kotlin.math.sin(t) + 4.2 * kotlin.math.cos(t * 2.7) + burst
    }
}

// Geological simulation engine translating jitter into deposition, density, stress, and erosion.
class StrataTapestry(
    private val maxLayers: Int = 14
) {
    private val strata = ArrayDeque<Stratum>()
    private var nextId = 1
    private var cumulativeErosionMeters = 0.0

    private val palette = listOf(
        "Shale",
        "Limestone",
        "Sandstone",
        "Basalt",
        "Gneiss",
        "Quartzite"
    )

    fun ingest(rttMs: Double, jitterMs: Double) {
        // High jitter signals turbulent bursts -> denser/harder or more fractured strata.
        val normalizedJitter = min(1.0, jitterMs / 45.0)
        val normalizedRtt = min(1.0, rttMs / 120.0)

        // Deposit a fresh layer when jitter is notable or when the column is still forming.
        if (strata.isEmpty() || normalizedJitter > 0.12 || strata.size < 5) {
            val rock = palette[(nextId + (normalizedJitter * 10).roundToInt()) % palette.size]
            val baseDensity = 2.15 + normalizedRtt * 0.55 + normalizedJitter * 0.65
            val initialThickness = 1.2 + normalizedJitter * 3.8
            val initialStress = normalizedJitter * 35.0

            strata.addFirst(
                Stratum(
                    id = nextId++,
                    rockType = rock,
                    thickness = initialThickness,
                    density = baseDensity,
                    stress = initialStress,
                    foldedAngle = (normalizedJitter - 0.5) * 24.0
                )
            )
            if (strata.size > maxLayers) {
                strata.removeLast()
            }
        }

        // Apply tectonic stress, compaction (density), and surface erosion across the column.
        strata.forEachIndexed { depthIndex, layer ->
            val depthFactor = 1.0 + depthIndex * 0.08
            val stressDelta = normalizedJitter * 18.0 / depthFactor
            layer.stress = min(250.0, layer.stress + stressDelta)

            // Tectonic folding increases with accumulated stress and jitter impulses.
            val foldImpulse = (normalizedJitter - 0.35) * 9.5 * (layer.stress / 80.0)
            layer.foldedAngle = (layer.foldedAngle + foldImpulse).coerceIn(-65.0, 65.0)

            // Compaction densifies deeper layers and those under high tectonic stress.
            val compaction = (normalizedJitter * 0.04 + (layer.stress / 250.0) * 0.015) * depthFactor
            layer.density = min(3.45, layer.density + compaction)
        }

        // Erode upper layers; softer/less dense rock erodes faster, while high jitter spikes wind/fluvial scour.
        erodeTopStrata(normalizedJitter)
    }

    private fun erodeTopStrata(normalizedJitter: Double) {
        if (strata.isEmpty()) return

        var scourBudget = 0.35 + normalizedJitter * 2.4
        val iterator = strata.iterator()
        var index = 0

        while (iterator.hasNext() && scourBudget > 0.01 && index < 3) {
            val layer = iterator.next()
            // Lower density and higher stress/fracturing accelerate erosion; exponential decay with depth.
            val erodibility = max(0.08, (3.5 - layer.density) * 0.55 + (layer.stress / 400.0))
            val depthAttenuation = exp(-index * 0.75)
            val removed = min(layer.thickness * 0.45, scourBudget * erodibility * depthAttenuation)

            layer.thickness -= removed
            scourBudget -= removed
            cumulativeErosionMeters += removed

            if (layer.thickness < 0.25) {
                iterator.remove()
            }
            index++
        }
    }

    fun render(tick: Long, rttMs: Double, jitterMs: Double): String = buildString {
        appendLine("==========================================================================================")
        appendLine(
            "TICK %03d | RTT: %6.2f ms | JITTER: %6.2f ms | ERODED: %6.2f m | LAYERS: %d"
                .format(tick, rttMs, jitterMs, cumulativeErosionMeters, strata.size)
        )
        appendLine("==========================================================================================")
        appendLine("STRATIGRAPHIC TAPESTRY (Top = Surface/Erosion  ->  Bottom = Deep Basement)")
        appendLine("Layer      | Rock       | Thick  | Dens   | Stress  | Tilt   | Tapestry Cross-Section")
        appendLine("-----------+------------+--------+--------+---------+--------+-------------------------------")

        strata.forEachIndexed { idx, s ->
            val glyph = glyphFor(s, idx)
            val width = s.thickness.roundToInt().coerceIn(4, 28)
            val tiltShift = ((s.foldedAngle / 65.0) * 3.0).roundToInt()
            val padding = " ".repeat((3 + tiltShift).coerceIn(0, 6))
            val band = glyph.repeat(width)

            appendLine(
                "#%-3d(d%-2d) | %-10s | %5.2fm | %4.2fg  | %5.1fMPa | %+5.1f° | %s%s"
                    .format(s.id, idx, s.rockType, s.thickness, s.density, s.stress, s.foldedAngle, padding, band)
            )
        }
    }

    private fun glyphFor(s: Stratum, depthIndex: Int): String {
        // Encode stress and folding into visual texture glyphs.
        return when {
            s.stress > 140.0 -> "⚡"
            abs(s.foldedAngle) > 25.0 -> if (s.foldedAngle >= 0) "/" else "\\"
            s.density > 2.85 -> "#"
            s.density > 2.45 -> "="
            depthIndex == 0 -> "~"
            else -> "-"
        }
    }
}

fun main(args: Array<String>) {
    val host = args.getOrNull(0) ?: "1.1.1.1"
    val iterations = args.getOrNull(1)?.toIntOrNull() ?: 24
    val delayMs = args.getOrNull(2)?.toLongOrNull() ?: 350L

    val probe = JitterProbe(host = host)
    val tapestry = StrataTapestry()

    for (tick in 1..iterations) {
        val (rtt, jitter) = probe.sample(tick.toLong())
        tapestry.ingest(rtt, jitter)

        // Clear/refresh ANSI screen for an animated tapestry effect in terminals supporting ANSI escapes.
        print("\u001b[H\u001b[2J")
        println(tapestry.render(tick.toLong(), rtt, jitter))

        if (tick < iterations) {
            Thread.sleep(delayMs)
        }
    }
}