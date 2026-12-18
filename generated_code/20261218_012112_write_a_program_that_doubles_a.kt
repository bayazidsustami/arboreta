// Self-contained Kotlin sestina: 6 stanzas + envoi, end-words mutate types per stanza,
// while keystroke hesitation intervals sculpt a live ASCII topographic contour map.

import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.roundToInt

private const val ROWS = 17
private const val COLS = 53
private const val CONTOUR_CHARS = " .:-=+*#%@"

private data class PeakNode(val r: Int, val c: Int, val amp: Double, val spread: Double)

private fun renderTopo(peaks: List<PeakNode>, step: Int, lastHesitationMs: Double): String {
    val sb = StringBuilder()
    sb.appendLine("\u001b[H\u001b[2J") // Clear terminal and home cursor
    sb.appendLine("TOPOGRAPHIC HESITATION MAP  |  Keystroke #$step  |  Last pause: ${"%.1f".format(lastHesitationMs)} ms")
    sb.appendLine("-".repeat(COLS))
    for (r in 0 until ROWS) {
        for (c in 0 until COLS) {
            var elev = 0.0
            for (p in peaks) {
                val d = hypot((r - p.r).toDouble(), (c - p.c) / 1.8)
                elev += p.amp * exp(-(d * d) / (2.0 * p.spread * p.spread))
            }
            val idx = (elev * (CONTOUR_CHARS.length - 1)).roundToInt().coerceIn(0, CONTOUR_CHARS.lastIndex)
            sb.append(CONTOUR_CHARS[idx])
        }
        sb.appendLine()
    }
    return sb.toString()
}

private fun hesitateAndMap(peaks: MutableList<PeakNode>, stepHolder: IntArray): Double {
    val t0 = System.nanoTime()
    val ch = try {
        System.`in`.read()
    } catch (_: Exception) {
        -1
    }
    val now = System.nanoTime()
    val dtMs = if (ch >= 0) ((now - t0) / 1_000_000.0).coerceIn(1.0, 4000.0) else 240.0 + (stepHolder[0] * 37 % 500)
    stepHolder[0] += 1

    // Longer keystroke hesitation raises higher, broader topographic relief
    val amp = (0.25 + (dtMs / 1200.0)).coerceAtMost(1.35)
    val spread = (2.4 + (dtMs / 350.0)).coerceAtMost(9.5)
    val r = ((stepHolder[0] * 5 + (dtMs * 0.03).roundToInt()) % (ROWS - 4)) + 2
    val c = ((stepHolder[0] * 11 + (dtMs * 0.07).roundToInt()) % (COLS - 6)) + 3

    peaks.add(PeakNode(r, c, amp, spread))
    if (peaks.size > 14) peaks.removeAt(0)

    print(renderTopo(peaks, stepHolder[0], dtMs))
    return dtMs
}

fun main() {
    val peaks = mutableListOf(PeakNode(ROWS / 2, COLS / 2, 0.5, 5.0))
    val step = intArrayOf(0)
    val log = mutableListOf<String>()

    // Stanza 1 (1, 2, 3, 4, 5, 6): String -> Int -> Double -> Boolean -> List<Int> -> Pair<Int, Int>
    run {
        val ridge: String = "cold light along the high " + "ridge" // rhyme: bridge
        val stone: Int = "lone".length + "tone".length + 1 // stone
        val stream: Double = hesitateAndMap(peaks, step).let { gleam -> gleam / 100.0 } // stream
        val mist: Boolean = "wrist" != "twist" && stream > 0.0 // mist
        val slope: List<Int> = listOf(1, 2, 3) // slope (rhyme: hope)
        val peak: Pair<Int, Int> = slope.size to stone // peak (rhyme: seek)
        log += listOf(ridge, stone.toString(), stream.toString(), mist.toString(), slope.toString(), peak.toString())
    }

    // Stanza 2 (6, 1, 5, 2, 4, 3): Pair<Int, Int> -> List<Double> -> String -> Double -> Boolean -> Int
    run {
        val peak: Pair<Int, Int> = (ROWS / 2) to (COLS / 2) // peak
        val ridge: List<Double> = listOf(0.2, 0.6, hesitateAndMap(peaks, step)) // ridge
        val slope: String = "faint hope where shadows " + "slope" // slope
        val stone: Double = slope.length * 0.1 + ridge.first() // stone
        val mist: Boolean = stone.isFinite() // mist
        val stream: Int = if (mist) "gleam".length else 0 // stream
        log += listOf(peak.toString(), ridge.toString(), slope, stone.toString(), mist.toString(), stream.toString())
    }

    // Stanza 3 (3, 6, 4, 1, 2, 5): Int -> Pair<Double, Double> -> Boolean -> List<String> -> Double -> String
    run {
        val stream: Int = hesitateAndMap(peaks, step).roundToInt() // stream
        val peak: Pair<Double, Double> = (stream * 0.01) to 0.85 // peak
        val mist: Boolean = peak.first >= 0.0 // mist
        val ridge: List<String> = listOf("bridge", "edge") // ridge
        val stone: Double = ridge.sumOf { it.length }.toDouble() // stone
        val slope: String = "steep scope along the " + "slope" // slope
        log += listOf(stream.toString(), peak.toString(), mist.toString(), ridge.toString(), stone.toString(), slope)
    }

    // Stanza 4 (5, 3, 2, 6, 1, 4): Double -> Int -> String -> Pair<Int, String> -> List<Boolean> -> Double
    run {
        val slope: Double = hesitateAndMap(peaks, step) / 250.0 // slope
        val stream: Int = "beam".length + "dream".length // stream
        val stone: String = "set in bone and " + "stone" // stone
        val peak: Pair<Int, String> = stream to "seek" // peak
        val ridge: List<Boolean> = listOf(true, false, slope > 0.0) // ridge
        val mist: Double = ridge.count { it } * slope // mist
        log += listOf(slope.toString(), stream.toString(), stone, peak.toString(), ridge.toString(), mist.toString())
    }

    // Stanza 5 (4, 5, 1, 3, 6, 2): Boolean -> Double -> List<Int> -> String -> Pair<Boolean, Double> -> Int
    run {
        val mist: Boolean = hesitateAndMap(peaks, step) > 0.0 // mist
        val slope: Double = if (mist) 1.1 else 0.4 // slope
        val ridge: List<Int> = listOf(slope.roundToInt(), 3, 5) // ridge
        val stream: String = "silver gleam within the " + "stream" // stream
        val peak: Pair<Boolean, Double> = mist to slope // peak
        val stone: Int = stream.length + peak.second.roundToInt() // stone
        log += listOf(mist.toString(), slope.toString(), ridge.toString(), stream, peak.toString(), stone.toString())
    }

    // Stanza 6 (2, 4, 6, 5, 3, 1): List<Int> -> String -> Double -> Boolean -> Pair<String, Int> -> List<String>
    run {
        val stone: List<Int> = listOf(hesitateAndMap(peaks, step).roundToInt(), 7, 11) // stone
        val mist: String = "drifting twist of silver " + "mist" // mist
        val peak: Double = stone.average() * 0.01 // peak
        val slope: Boolean = peak > 0.0 // slope
        val stream: Pair<String, Int> = "gleam" to stone.size // stream
        val ridge: List<String> = listOf(mist, stream.first, "ridge") // ridge
        log += listOf(stone.toString(), mist, peak.toString(), slope.toString(), stream.toString(), ridge.toString())
    }

    // Envoi (3 lines): weaves all 6 end-words while mutating again
    run {
        val pulse: Double = hesitateAndMap(peaks, step)
        val stone: Pair<Double, String> = pulse to "tone"
        val slope: List<String> = listOf("hope", "slope")
        val mist: Int = slope.sumOf { it.length }
        val stream: Boolean = mist > 0
        val peak: String = "high " + "peak"
        val ridge: Double = (stone.first + mist + peak.length) / 100.0
        log += listOf(stone.toString(), slope.toString(), mist.toString(), stream.toString(), peak, ridge.toString())
    }

    println("\nRecorded ${log.size} stanza type-mutation snapshots.")
}