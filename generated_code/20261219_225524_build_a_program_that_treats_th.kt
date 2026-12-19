import java.awt.BasicStroke
import java.awt.BorderLayout
import java.awt.Color
import java.awt.Dimension
import java.awt.Font
import java.awt.Graphics
import java.awt.Graphics2D
import java.awt.RenderingHints
import java.awt.event.KeyAdapter
import java.awt.event.KeyEvent
import java.util.Locale
import javax.swing.JFrame
import javax.swing.JPanel
import javax.swing.SwingUtilities
import javax.swing.Timer
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

// Topographical grid dimensions and rendering scale
private const val GRID_W = 140
private const val GRID_H = 88
private const val CELL_SIZE = 8
private const val PAUSE_THRESHOLD_MS = 320L

private data class FaultScar(
    val x0: Double,
    val y0: Double,
    val x1: Double,
    val y1: Double,
    val intensity: Double,
    var ageMs: Double = 0.0,
    var healed: Double = 0.0
)

private class TectonicContinentSimulation {
    var elevation = Array(GRID_H) { DoubleArray(GRID_W) }
    private var nextElevation = Array(GRID_H) { DoubleArray(GRID_W) }
    private var lastKeyTimeNs = 0L
    private var smoothedCadenceMs = 240.0
    private var activeFaultAngle = 0.35
    private var activeFaultCenterX = GRID_W * 0.5
    private var activeFaultCenterY = GRID_H * 0.5
    private var seismicEnergy = 0.0
    private val scars = ArrayDeque<FaultScar>()

    var lastRhythmLabel = "DORMANT"
        private set
    var isEroding = true
        private set

    init {
        seedContinent()
    }

    // Build an initial imaginary continent using layered harmonic ridges and radial falloff
    private fun seedContinent() {
        for (y in 0 until GRID_H) {
            for (x in 0 until GRID_W) {
                val nx = (x.toDouble() / GRID_W) * 2.0 - 1.0
                val ny = (y.toDouble() / GRID_H) * 2.0 - 1.0
                val radial = sqrt(nx * nx * 1.15 + ny * ny * 1.35)
                val continentMask = max(0.0, 1.0 - radial * radial * 0.92)

                val h1 = sin(nx * 3.1 + 0.4) * cos(ny * 2.7 - 0.3)
                val h2 = sin((nx * 5.8 - ny * 4.9) + 1.1) * 0.45
                val h3 = cos((nx * 10.5 + ny * 9.2) - 0.7) * 0.2
                val raw = (0.55 + 0.35 * h1 + 0.2 * h2 + 0.1 * h3) * continentMask
                elevation[y][x] = (raw * 1.35 - 0.28).coerceIn(-1.0, 1.0)
            }
        }
    }

    // Translate keystroke timing rhythm into fault angle, slip, and fracture intensity
    fun onKeystroke(keyCode: Int, nowNs: Long = System.nanoTime()) {
        val elapsedMs = if (lastKeyTimeNs == 0L) 220.0 else ((nowNs - lastKeyTimeNs) / 1_000_000.0).coerceIn(25.0, 2500.0)
        lastKeyTimeNs = nowNs

        val instantDelta = abs(elapsedMs - smoothedCadenceMs)
        smoothedCadenceMs = smoothedCadenceMs * 0.68 + elapsedMs * 0.32

        // Rapid bursts build high seismic stress; sudden rhythm shifts fracture along new planes
        val cadenceSpeed = (360.0 / smoothedCadenceMs).coerceIn(0.35, 3.2)
        val syncopation = (instantDelta / 180.0).coerceIn(0.1, 2.5)
        val keyBias = ((keyCode % 17) - 8) * 0.045

        activeFaultAngle = (activeFaultAngle + (syncopation - 0.6) * 0.42 + keyBias) % (PI * 2.0)
        val drift = (5.0 + cadenceSpeed * 4.5)
        activeFaultCenterX = (activeFaultCenterX + cos(activeFaultAngle) * drift).coerceIn(14.0, GRID_W - 15.0)
        activeFaultCenterY = (activeFaultCenterY + sin(activeFaultAngle) * drift).coerceIn(14.0, GRID_H - 15.0)

        val slip = (0.045 * cadenceSpeed * (0.65 + 0.55 * syncopation)).coerceAtMost(0.24)
        seismicEnergy = min(1.0, seismicEnergy + slip * 2.4)
        isEroding = false

        lastRhythmLabel = when {
            syncopation > 1.35 -> "RIFT FRACTURE"
            cadenceSpeed > 1.75 -> "THRUST SURGE"
            else -> "STRIKE SLIP"
        }

        applyTectonicSlip(slip, syncopation)
    }

    private fun applyTectonicSlip(slip: Double, syncopation: Double) {
        val nxFault = -sin(activeFaultAngle)
        val nyFault = cos(activeFaultAngle)
        val txFault = cos(activeFaultAngle)
        val tyFault = sin(activeFaultAngle)
        val halfSpan = 16.0 + syncopation * 11.0
        val bandWidth = 5.5 + slip * 18.0

        for (y in 1 until GRID_H - 1) {
            for (x in 1 until GRID_W - 1) {
                val dx = x - activeFaultCenterX
                val dy = y - activeFaultCenterY
                val along = dx * txFault + dy * tyFault
                val perp = dx * nxFault + dy * nyFault

                val spanWeight = exp(-(along * along) / (2.0 * halfSpan * halfSpan))
                val bandWeight = exp(-(perp * perp) / (2.0 * bandWidth * bandWidth))
                if (spanWeight * bandWeight < 0.01) continue

                // Opposite sides of the fault shift and uplift/subsidence creates a sharp scarp
                val sideSign = if (perp >= 0.0) 1.0 else -1.0
                val shiftX = (txFault * slip * 9.5 * sideSign * spanWeight * bandWeight).toInt()
                val shiftY = (tyFault * slip * 9.5 * sideSign * spanWeight * bandWeight).toInt()
                val sx = (x + shiftX).coerceIn(0, GRID_W - 1)
                val sy = (y + shiftY).coerceIn(0, GRID_H - 1)

                val scarpLift = sideSign * slip * 0.55 * spanWeight * bandWeight
                val trenchCut = -abs(perp.coerceAtMost(2.5)) * 0.012 * slip * spanWeight * exp(-(perp * perp) / 4.0)
                elevation[y][x] = (elevation[sy][sx] * 0.72 + elevation[y][x] * 0.28 + scarpLift + trenchCut)
                    .coerceIn(-1.0, 1.0)
            }
        }

        val x0 = (activeFaultCenterX - txFault * halfSpan).coerceIn(2.0, GRID_W - 3.0)
        val y0 = (activeFaultCenterY - tyFault * halfSpan).coerceIn(2.0, GRID_H - 3.0)
        val x1 = (activeFaultCenterX + txFault * halfSpan).coerceIn(2.0, GRID_W - 3.0)
        val y1 = (activeFaultCenterY + tyFault * halfSpan).coerceIn(2.0, GRID_H - 3.0)
        scars.addLast(FaultScar(x0, y0, x1, y1, (slip * 4.2).coerceIn(0.25, 1.0)))
        if (scars.size > 48) {
            scars.removeFirst()
        }
    }

    // When typing pauses, hydraulic and thermal erosion smooth steep scarps and heal fault scars
    fun step(dtMs: Double, nowNs: Long = System.nanoTime()) {
        val msSinceKey = if (lastKeyTimeNs == 0L) 9999.0 else (nowNs - lastKeyTimeNs) / 1_000_000.0
        val paused = msSinceKey >= PAUSE_THRESHOLD_MS
        isEroding = paused

        seismicEnergy = max(0.0, seismicEnergy - dtMs * if (paused) 0.0014 else 0.0003)

        val erosionRate = if (paused) {
            val pauseFactor = min(2.6, 0.45 + (msSinceKey - PAUSE_THRESHOLD_MS) / 900.0)
            (dtMs / 16.0) * 0.036 * pauseFactor
        } else {
            (dtMs / 16.0) * 0.0035
        }

        for (y in 0 until GRID_H) {
            for (x in 0 until GRID_W) {
                val h = elevation[y][x]
                if (x == 0 || y == 0 || x == GRID_W - 1 || y == GRID_H - 1) {
                    nextElevation[y][x] = max(-1.0, h - erosionRate * 0.25)
                    continue
                }

                // Laplacian smoothing models downhill sediment creep and rain erosion
                val n = elevation[y - 1][x]
                val s = elevation[y + 1][x]
                val w = elevation[y][x - 1]
                val e = elevation[y][x + 1]
                val avgNeighbors = (n + s + w + e) * 0.25
                val localSlope = abs(h - avgNeighbors)

                // Steeper tectonic scarps erode faster; gentle plateaus settle toward equilibrium
                val adaptiveRate = erosionRate * (1.0 + localSlope * 3.4)
                var updated = h + (avgNeighbors - h) * min(0.45, adaptiveRate)

                // Gentle continent-wide healing toward balanced sea-level/landform profile
                if (paused) {
                    val nx = (x.toDouble() / GRID_W) * 2.0 - 1.0
                    val ny = (y.toDouble() / GRID_H) * 2.0 - 1.0
                    val radial = sqrt(nx * nx * 1.15 + ny * ny * 1.35)
                    val target = ((1.0 - radial * radial * 0.92) * 0.72 - 0.18).coerceIn(-0.85, 0.75)
                    updated += (target - updated) * min(0.08, erosionRate * 0.14)
                }

                nextElevation[y][x] = updated.coerceIn(-1.0, 1.0)
            }
        }

        val tmp = elevation
        elevation = nextElevation
        nextElevation = tmp

        val iterator = scars.iterator()
        while (iterator.hasNext()) {
            val scar = iterator.next()
            scar.ageMs += dtMs
            if (paused) {
                scar.healed = min(1.0, scar.healed + dtMs * 0.00055)
            } else {
                scar.healed = min(1.0, scar.healed + dtMs * 0.00006)
            }
            if (scar.healed >= 1.0) {
                iterator.remove()
            }
        }

        if (paused && scars.isEmpty() && seismicEnergy < 0.02) {
            lastRhythmLabel = "HEALING / EROSION"
        }
    }

    fun activeScars(): List<FaultScar> = scars.toList()
}

private class TopographicCanvas(private val sim: TectonicContinentSimulation) : JPanel() {
    init {
        preferredSize = Dimension(GRID_W * CELL_SIZE, GRID_H * CELL_SIZE)
        background = Color(10, 16, 26)
        isFocusable = true
    }

    private fun elevationColor(h: Double): Color {
        return when {
            h < -0.55 -> Color(11, 34, 68)
            h < -0.22 -> Color(20, 66, 118)
            h < 0.0 -> Color(38, 108, 158)
            h < 0.08 -> Color(214, 198, 148)
            h < 0.34 -> Color(68, 136, 74)
            h < 0.62 -> Color(46, 102, 58)
            h < 0.82 -> Color(118, 106, 94)
            else -> Color(236, 240, 246)
        }
    }

    override fun paintComponent(g: Graphics) {
        super.paintComponent(g)
        val g2 = g as Graphics2D
        g2.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON)

        val grid = sim.elevation
        for (y in 0 until GRID_H) {
            for (x in 0 until GRID_W) {
                val h = grid[y][x]
                val base = elevationColor(h)

                // Subtle northwest hillshade for crisp relief perception
                val hx = if (x + 1 < GRID_W) grid[y][x + 1] else h
                val hy = if (y + 1 < GRID_H) grid[y + 1][x] else h
                val shade = ((h - hx) * 0.65 + (h - hy) * 0.65).coerceIn(-0.35, 0.35)
                val r = (base.red + shade * 110).toInt().coerceIn(0, 255)
                val gr = (base.green + shade * 110).toInt().coerceIn(0, 255)
                val b = (base.blue + shade * 110).toInt().coerceIn(0, 255)

                g2.color = Color(r, gr, b)
                g2.fillRect(x * CELL_SIZE, y * CELL_SIZE, CELL_SIZE, CELL_SIZE)
            }
        }

        // Render active fault scars fading as erosion heals the crust
        for (scar in sim.activeScars()) {
            val remaining = (1.0 - scar.healed).coerceIn(0.0, 1.0)
            if (remaining <= 0.02) continue
            val alpha = (remaining * scar.intensity * 215).toInt().coerceIn(0, 220)
            g2.color = Color(255, 128, 72, alpha)
            g2.stroke = BasicStroke((1.2 + remaining * 2.2).toFloat())
            g2.drawLine(
                (scar.x0 * CELL_SIZE).toInt(),
                (scar.y0 * CELL_SIZE).toInt(),
                (scar.x1 * CELL_SIZE).toInt(),
                (scar.y1 * CELL_SIZE).toInt()
            )
        }

        // Compact HUD overlay showing tectonic state and pause-driven healing
        g2.color = Color(8, 13, 22, 185)
        g2.fillRoundRect(12, 12, 430, 56, 10, 10)
        g2.color = Color(235, 242, 250)
        g2.font = Font("SansSerif", Font.BOLD, 13)
        val stateText = if (sim.isEroding) "PAUSED — EROSION HEALING SCARS" else "ACTIVE — ${sim.lastRhythmLabel}"
        g2.drawString("Type anywhere to drive fault shifts | $stateText", 22, 33)
        g2.color = Color(165, 185, 205)
        g2.font = Font("SansSerif", Font.PLAIN, 12)
        g2.drawString(
            String.format(Locale.US, "Open Fault Scars: %d", sim.activeScars().size),
            22,
            54
        )
    }
}

fun main() {
    SwingUtilities.invokeLater {
        val sim = TectonicContinentSimulation()
        val canvas = TopographicCanvas(sim)

        canvas.addKeyListener(object : KeyAdapter() {
            override fun keyPressed(e: KeyEvent) {
                sim.onKeystroke(e.keyCode, System.nanoTime())
                canvas.repaint()
            }
        })

        val frame = JFrame("Tectonic Keystroke Continent")
        frame.defaultCloseOperation = JFrame.EXIT_ON_CLOSE
        frame.layout = BorderLayout()
        frame.add(canvas, BorderLayout.CENTER)
        frame.pack()
        frame.setLocationRelativeTo(null)
        frame.isVisible = true
        canvas.requestFocusInWindow()

        var lastTickNs = System.nanoTime()
        Timer(16) {
            val now = System.nanoTime()
            val dtMs = ((now - lastTickNs) / 1_000_000.0).coerceIn(1.0, 60.0)
            lastTickNs = now
            sim.step(dtMs, now)
            canvas.repaint()
        }.start()
    }
}