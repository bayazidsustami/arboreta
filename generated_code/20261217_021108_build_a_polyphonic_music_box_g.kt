import java.awt.BasicStroke
import java.awt.Color
import java.awt.Dimension
import java.awt.Font
import java.awt.Graphics
import java.awt.Graphics2D
import java.awt.Polygon
import java.awt.RenderingHints
import java.awt.geom.Ellipse2D
import java.awt.geom.Path2D
import java.awt.geom.Point2D
import java.time.Instant
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import javax.swing.JFrame
import javax.swing.JPanel
import javax.swing.SwingUtilities
import javax.swing.Timer

// Represents a server log anomaly mapped onto a polyphonic music-box strip.
data class AnomalyEvent(
    val timestamp: Instant,
    val service: String,
    val severity: Int, // 1..5
    val latencyMs: Int,
    val statusCode: Int,
    val noteIndices: List<Int>, // Polyphonic chord/cluster across the comb tines
    val punchTime: Double // Logical beat position on the advancing punch card
)

// Represents a single physical pluck trigger when a punch hole passes a comb tine.
data class PluckPulse(
    val tineIndex: Int,
    val intensity: Float,
    val ageSec: Double = 0.0
)

// Synthesizes polyphonic music-box tones via javax.sound.sampled without external assets.
class MusicBoxSynth {
    private val sampleRate = 44100.0
    // Lydian/pentatonic bell scale MIDI notes so polyphonic anomalies sound crystalline rather than harsh.
    private val scaleMidi = intArrayOf(
        60, 62, 64, 67, 69, 71, 74, 76, 79, 81, 83, 86, 88, 91, 93, 96
    )
    private val activeVoices = ConcurrentLinkedQueue<Voice>()

    private data class Voice(
        val freqHz: Double,
        val amp: Double,
        var phase: Double = 0.0,
        var timeSec: Double = 0.0,
        val maxDurationSec: Double = 1.65
    )

    init {
        val thread = Thread({
            try {
                val format = javax.sound.sampled.AudioFormat(
                    sampleRate.toFloat(), 16, 1, true, false
                )
                val line = javax.sound.sampled.AudioSystem.getSourceDataLine(format)
                line.open(format, 4096)
                line.start()

                val bufferSamples = 512
                val byteBuffer = ByteArray(bufferSamples * 2)
                val dt = 1.0 / sampleRate

                while (!Thread.currentThread().isInterrupted) {
                    for (i in 0 until bufferSamples) {
                        var sample = 0.0
                        val iter = activeVoices.iterator()
                        while (iter.hasNext()) {
                            val v = iter.next()
                            v.timeSec += dt
                            if (v.timeSec >= v.maxDurationSec) {
                                iter.remove()
                                continue
                            }
                            // Metal tine attack + metallic overtone shimmer + exponential decay.
                            val attack = min(1.0, v.timeSec / 0.004)
                            val decay = kotlin.math.exp(-v.timeSec * 3.1)
                            val env = attack * decay
                            v.phase += 2.0 * PI * v.freqHz * dt
                            val fundamental = sin(v.phase)
                            val overtone = 0.28 * sin(v.phase * 2.756) * kotlin.math.exp(-v.timeSec * 8.5)
                            val subBell = 0.12 * sin(v.phase * 0.5) * kotlin.math.exp(-v.timeSec * 5.0)
                            sample += (fundamental + overtone + subBell) * env * v.amp
                        }
                        val clamped = max(-0.85, min(0.85, sample))
                        val pcm = (clamped * Short.MAX_VALUE).toInt().toShort()
                        byteBuffer[i * 2] = (pcm.toInt() and 0xFF).toByte()
                        byteBuffer[i * 2 + 1] = ((pcm.toInt() ushr 8) and 0xFF).toByte()
                    }
                    line.write(byteBuffer, 0, byteBuffer.size)
                }
                line.drain()
                line.close()
            } catch (_: Exception) {
                // Gracefully continue visual animation if audio device is unavailable.
            }
        }, "MusicBoxSynthThread").apply {
            isDaemon = true
            start()
        }
        thread.priority = Thread.MAX_PRIORITY
    }

    fun pluck(tineIndex: Int, velocity: Float) {
        val clampedIdx = max(0, min(scaleMidi.lastIndex, tineIndex))
        val midi = scaleMidi[clampedIdx]
        val freq = 440.0 * Math.pow(2.0, (midi - 69) / 12.0)
        val amp = (0.06 + velocity.coerceIn(0.1f, 1.0f) * 0.14).toDouble()
        activeVoices.add(Voice(freqHz = freq, amp = amp))
    }
}

// Simulates real-time server log anomalies and converts each into a polyphonic hole pattern.
class AnomalyLogStream(private val synth: MusicBoxSynth) {
    private val services = listOf("auth-edge", "ledger-db", "search-idx", "billing-gw", "stream-bus")
    private val statusCodes = listOf(429, 500, 502, 503, 504)
    private var rngSeed = 0x5EED_C0DEL
    private var logicalBeat = 0.0

    val events = ConcurrentLinkedQueue<AnomalyEvent>()
    val pulses = ConcurrentLinkedQueue<PluckPulse>()
    private val triggeredHoleKeys = HashSet<Long>()

    private fun nextRand(): Double {
        rngSeed = (rngSeed * 6364136223846793005L + 1442695040888963407L)
        return ((rngSeed ushr 11) and ((1L shl 53) - 1)) / ((1L shl 53).toDouble())
    }

    // Emits a burst or single server anomaly and maps telemetry into polyphonic tine holes.
    fun emitAnomaly(beatPos: Double) {
        val svc = services[(nextRand() * services.size).toInt().coerceIn(0, services.lastIndex)]
        val severity = 1 + (nextRand() * 5).toInt().coerceIn(0, 4)
        val latency = 140 + severity * 260 + (nextRand() * 420).toInt()
        val code = statusCodes[(nextRand() * statusCodes.size).toInt().coerceIn(0, statusCodes.lastIndex)]

        // Map service, severity, and HTTP status into a polyphonic chord (2 to 4 simultaneous tines).
        val root = ((svc.hashCode().let { if (it < 0) -it else it }) + code) % 10
        val notes = mutableListOf(root)
        notes.add((root + 2 + (severity % 2)) % 16)
        if (severity >= 3) notes.add((root + 4) % 16)
        if (severity >= 4) notes.add((root + 7) % 16)

        val uniqueNotes = notes.distinct().sorted()
        events.add(
            AnomalyEvent(
                timestamp = Instant.now(),
                service = svc,
                severity = severity,
                latencyMs = latency,
                statusCode = code,
                noteIndices = uniqueNotes,
                punchTime = beatPos
            )
        )
        while (events.size > 48) {
            events.poll()
        }
    }

    // Advances the card position and triggers comb plucks as punch holes cross the read line.
    fun advance(dtSec: Double, tempoBeatsPerSec: Double) {
        val prevBeat = logicalBeat
        logicalBeat += dtSec * tempoBeatsPerSec

        // Occasionally spawn an anomaly burst on beat boundaries.
        if (kotlin.math.floor(logicalBeat) > kotlin.math.floor(prevBeat)) {
            if (nextRand() < 0.72) {
                emitAnomaly(logicalBeat + 4.5)
                if (nextRand() < 0.35) {
                    emitAnomaly(logicalBeat + 5.25) // Syncopated polyphonic echo
                }
            }
        }

        // Check punch holes crossing the pluck line (readHeadBeat = logicalBeat - 1.2).
        val readBeat = logicalBeat - 1.2
        for (ev in events) {
            val delta = readBeat - ev.punchTime
            if (delta in -0.06..0.08) {
                for (tine in ev.noteIndices) {
                    val holeKey = (ev.punchTime * 100.0).toLong() * 31L + tine
                    if (triggeredHoleKeys.add(holeKey)) {
                        val vel = (0.35f + ev.severity * 0.13f).coerceAtMost(1.0f)
                        synth.pluck(tine, vel)
                        pulses.add(PluckPulse(tineIndex = tine, intensity = vel))
                    }
                }
            }
        }

        // Prune old events far behind the read line.
        events.removeIf { it.punchTime < readBeat - 3.5 }
        if (triggeredHoleKeys.size > 2000) {
            triggeredHoleKeys.clear()
        }

        val pulseIter = pulses.iterator()
        while (pulseIter.hasNext()) {
            val p = pulseIter.next()
            p.ageSec += dtSec
            if (p.ageSec > 0.65) {
                pulseIter.remove()
            }
        }
    }

    fun currentReadBeat(): Double = logicalBeat - 1.2
}

// Isometric bronze clockwork renderer for punch card, gear train, escapement, and tuned comb.
class IsometricClockworkPanel(
    private val stream: AnomalyLogStream
) : JPanel() {

    private var animTimeSec = 0.0
    private var lastFrameNanos = System.nanoTime()

    // Isometric projection parameters (x right-down, y left-down, z straight up).
    private val isoCos = cos(PI / 6.0) // ~0.866
    private val isoSin = sin(PI / 6.0) // 0.5
    private var originX = 560.0
    private var originY = 330.0

    init {
        preferredSize = Dimension(1120, 680)
        background = Color(14, 12, 11)
        isDoubleBuffered = true

        // Seed initial upcoming anomalies so playback starts immediately with polyphony.
        val startBeat = stream.currentReadBeat()
        for (i in 1..6) {
            stream.emitAnomaly(startBeat + i * 0.85)
        }

        Timer(16) {
            val now = System.nanoTime()
            val dt = ((now - lastFrameNanos) / 1_000_000_000.0).coerceIn(0.001, 0.05)
            lastFrameNanos = now
            animTimeSec += dt
            stream.advance(dt, tempoBeatsPerSec = 2.1)
            repaint()
        }.start()
    }

    private fun iso(x: Double, y: Double, z: Double): Point2D.Double {
        val sx = originX + (x - y) * isoCos
        val sy = originY + (x + y) * isoSin - z
        return Point2D.Double(sx, sy)
    }

    private fun drawIsoBox(
        g2: Graphics2D,
        x0: Double, y0: Double, z0: Double,
        dx: Double, dy: Double, dz: Double,
        topColor: Color, leftColor: Color, rightColor: Color,
        strokeColor: Color = Color(42, 26, 12)
    ) {
        val p000 = iso(x0, y0, z0)
        val p100 = iso(x0 + dx, y0, z0)
        val p110 = iso(x0 + dx, y0 + dy, z0)
        val p010 = iso(x0, y0 + dy, z0)

        val p001 = iso(x0, y0, z0 + dz)
        val p101 = iso(x0 + dx, y0, z0 + dz)
        val p111 = iso(x0 + dx, y0 + dy, z0 + dz)
        val p011 = iso(x0, y0 + dy, z0 + dz)

        // Left face (along +y)
        val leftPoly = Polygon(
            intArrayOf(p010.x.toInt(), p110.x.toInt(), p111.x.toInt(), p011.x.toInt()),
            intArrayOf(p010.y.toInt(), p110.y.toInt(), p111.y.toInt(), p011.y.toInt()),
            4
        )
        g2.color = leftColor
        g2.fillPolygon(leftPoly)
        g2.color = strokeColor
        g2.drawPolygon(leftPoly)

        // Right face (along +x)
        val rightPoly = Polygon(
            intArrayOf(p100.x.toInt(), p110.x.toInt(), p111.x.toInt(), p101.x.toInt()),
            intArrayOf(p100.y.toInt(), p110.y.toInt(), p111.y.toInt(), p101.y.toInt()),
            4
        )
        g2.color = rightColor
        g2.fillPolygon(rightPoly)
        g2.color = strokeColor
        g2.drawPolygon(rightPoly)

        // Top face
        val topPoly = Polygon(
            intArrayOf(p001.x.toInt(), p101.x.toInt(), p111.x.toInt(), p011.x.toInt()),
            intArrayOf(p001.y.toInt(), p101.y.toInt(), p111.y.toInt(), p011.y.toInt()),
            4
        )
        g2.color = topColor
        g2.fillPolygon(topPoly)
        g2.color = strokeColor
        g2.drawPolygon(topPoly)
    }

    // Draws an isometric-tilted bronze gear wheel with teeth and spokes.
    private fun drawIsoGear(
        g2: Graphics2D,
        cx: Double, cy: Double, cz: Double,
        outerRadius: Double, innerRadius: Double, teeth: Int,
        angleRad: Double, bronzeBright: Color, bronzeDark: Color
    ) {
        val steps = teeth * 4
        val outerPts = ArrayList<Point2D.Double>(steps)
        val innerPts = ArrayList<Point2D.Double>(steps)

        for (i in 0 until steps) {
            val t = i / steps.toDouble()
            val theta = angleRad + t * 2.0 * PI
            val phase = i % 4
            val r = if (phase == 1 || phase == 2) outerRadius else innerRadius
            val gx = cx + cos(theta) * r
            val gy = cy + sin(theta) * r
            outerPts.add(iso(gx, gy, cz + 5.0))
            innerPts.add(iso(gx, gy, cz))
        }

        // Gear rim thickness sides
        g2.color = bronzeDark
        for (i in 0 until steps) {
            val next = (i + 1) % steps
            val side = Polygon(
                intArrayOf(
                    outerPts[i].x.toInt(), outerPts[next].x.toInt(),
                    innerPts[next].x.toInt(), innerPts[i].x.toInt()
                ),
                intArrayOf(
                    outerPts[i].y.toInt(), outerPts[next].y.toInt(),
                    innerPts[next].y.toInt(), innerPts[i].y.toInt()
                ),
                4
            )
            g2.fillPolygon(side)
        }

        // Top gear face
        val topGear = Polygon(
            outerPts.map { it.x.toInt() }.toIntArray(),
            outerPts.map { it.y.toInt() }.toIntArray(),
            steps
        )
        g2.color = bronzeBright
        g2.fillPolygon(topGear)
        g2.color = Color(58, 35, 14)
        g2.stroke = BasicStroke(1.2f)
        g2.drawPolygon(topGear)

        // Center hub & spokes
        val hubCenter = iso(cx, cy, cz + 5.0)
        g2.color = Color(218, 175, 92)
        g2.fill(Ellipse2D.Double(hubCenter.x - 9.0, hubCenter.y - 6.0, 18.0, 12.0))
        g2.color = Color(58, 35, 14)
        g2.draw(Ellipse2D.Double(hubCenter.x - 9.0, hubCenter.y - 6.0, 18.0, 12.0))
    }

    override fun paintComponent(g: Graphics) {
        super.paintComponent(g)
        val g2 = g as Graphics2D
        g2.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON)
        g2.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON)

        originX = width * 0.50
        originY = height * 0.44

        // Warm vignette backdrop
        g2.color = Color(15, 13, 11)
        g2.fillRect(0, 0, width, height)

        // Base mahogany & brushed bronze chassis
        drawIsoBox(
            g2,
            x0 = -210.0, y0 = -150.0, z0 = -28.0,
            dx = 420.0, dy = 300.0, dz = 28.0,
            topColor = Color(52, 33, 21),
            leftColor = Color(32, 19, 12),
            rightColor = Color(42, 26, 16)
        )

        // Recessed brass bedplate
        drawIsoBox(
            g2,
            x0 = -190.0, y0 = -132.0, z0 = 0.0,
            dx = 380.0, dy = 264.0, dz = 8.0,
            topColor = Color(122, 90, 42),
            leftColor = Color(78, 55, 24),
            rightColor = Color(98, 70, 32)
        )

        val readBeat = stream.currentReadBeat()
        val gearAngle = readBeat * 0.65

        // Clockwork gear train on the left/rear deck
        drawIsoGear(
            g2, cx = -135.0, cy = -75.0, cz = 8.0,
            outerRadius = 46.0, innerRadius = 39.0, teeth = 16,
            angleRad = gearAngle,
            bronzeBright = Color(204, 154, 72),
            bronzeDark = Color(115, 78, 30)
        )
        drawIsoGear(
            g2, cx = -82.0, cy = -42.0, cz = 12.0,
            outerRadius = 28.0, innerRadius = 23.0, teeth = 12,
            angleRad = -gearAngle * (16.0 / 12.0) + 0.25,
            bronzeBright = Color(224, 176, 88),
            bronzeDark = Color(128, 88, 36)
        )

        // Escapement balance wheel ticking with each beat
        val balanceAngle = sin(readBeat * PI * 2.0) * 0.55
        drawIsoGear(
            g2, cx = -145.0, cy = 72.0, cz = 10.0,
            outerRadius = 34.0, innerRadius = 29.0, teeth = 14,
            angleRad = balanceAngle,
            bronzeBright = Color(235, 192, 104),
            bronzeDark = Color(132, 92, 38)
        )

        // Advancing punch-card strip along y (-115..+115) and x (-45..+125)
        drawIsoBox(
            g2,
            x0 = -45.0, y0 = -118.0, z0 = 8.0,
            dx = 168.0, dy = 236.0, dz = 3.0,
            topColor = Color(236, 214, 168),
            leftColor = Color(172, 148, 102),
            rightColor = Color(196, 171, 122)
        )

        // Punch holes representing real-time server log anomalies
        val beatScalePx = 46.0
        val tineSpanPx = 140.0
        for (ev in stream.events) {
            val relBeat = ev.punchTime - readBeat
            val cardY = relBeat * beatScalePx
            if (cardY < -112.0 || cardY > 112.0) continue

            // Severity tint from amber to crimson-bronze
            val holeColor = when (ev.severity) {
                1 -> Color(68, 48, 26)
                2 -> Color(92, 54, 22)
                3 -> Color(128, 52, 20)
                4 -> Color(156, 38, 24)
                else -> Color(185, 24, 28)
            }

            for (tine in ev.noteIndices) {
                val frac = tine / 15.0
                val cardX = -32.0 + frac * tineSpanPx
                val p0 = iso(cardX - 4.0, cardY - 3.5, 11.2)
                val p1 = iso(cardX + 4.0, cardY - 3.5, 11.2)
                val p2 = iso(cardX + 4.0, cardY + 3.5, 11.2)
                val p3 = iso(cardX - 4.0, cardY + 3.5, 11.2)

                val holePoly = Polygon(
                    intArrayOf(p0.x.toInt(), p1.x.toInt(), p2.x.toInt(), p3.x.toInt()),
                    intArrayOf(p0.y.toInt(), p1.y.toInt(), p2.y.toInt(), p3.y.toInt()),
                    4
                )
                g2.color = holeColor
                g2.fillPolygon(holePoly)
                g2.color = Color(45, 28, 12)
                g2.drawPolygon(holePoly)
            }
        }

        // Pluck read-line indicator across the card at y = 0
        val lineStart = iso(-45.0, 0.0, 11.6)
        val lineEnd = iso(123.0, 0.0, 11.6)
        g2.color = Color(255, 198, 82, 165)
        g2.stroke = BasicStroke(1.8f)
        g2.drawLine(lineStart.x.toInt(), lineStart.y.toInt(), lineEnd.x.toInt(), lineEnd.y.toInt())

        // Tuned bronze comb mounted on the front/right edge (+y side)
        drawIsoBox(
            g2,
            x0 = -48.0, y0 = 118.0, z0 = 8.0,
            dx = 174.0, dy = 22.0, dz = 12.0,
            topColor = Color(198, 148, 66),
            leftColor = Color(120, 82, 30),
            rightColor = Color(148, 104, 40)
        )

        // Active pluck glow map per tine
        val activeGlow = FloatArray(16)
        for (p in stream.pulses) {
            val decay = (1.0 - (p.ageSec / 0.65)).coerceIn(0.0, 1.0).toFloat()
            activeGlow[p.tineIndex] = max(activeGlow[p.tineIndex], p.intensity * decay)
        }

        // 16 individual tuned bronze tines vibrating when plucked
        for (tine in 0 until 16) {
            val frac = tine / 15.0
            val tx = -32.0 + frac * tineSpanPx
            val tineLen = 34.0 - frac * 14.0 // Shorter tines for higher pitch notes
            val glow = activeGlow[tine]
            val vibOffset = if (glow > 0.01f) sin(animTimeSec * 95.0 + tine) * glow * 4.5 else 0.0

            val basePt = iso(tx, 118.0, 18.0)
            val tipPt = iso(tx + vibOffset, 118.0 - tineLen, 18.0)

            val path = Path2D.Double().apply {
                moveTo(basePt.x, basePt.y)
                lineTo(tipPt.x, tipPt.y)
            }
            g2.color = if (glow > 0.05f) {
                Color(255, (180 + glow * 75).toInt().coerceIn(0, 255), 95)
            } else {
                Color(225, 176, 86)
            }
            g2.stroke = BasicStroke(3.2f, BasicStroke.CAP_ROUND, BasicStroke.JOIN_ROUND)
            g2.draw(path)

            if (glow > 0.08f) {
                val r = 5.0 + glow * 9.0
                g2.color = Color(255, 195, 70, (glow * 150).toInt().coerceIn(0, 255))
                g2.fill(Ellipse2D.Double(tipPt.x - r, tipPt.y - r, r * 2.0, r * 2.0))
            }
        }

        // Telemetry & polyphonic chord HUD overlay
        drawHud(g2)
    }

    private fun drawHud(g2: Graphics2D) {
        g2.font = Font("SansSerif", Font.BOLD, 16)
        g2.color = Color(238, 198, 118)
        g2.drawString("ANOMALY POLYPHONIC MUSIC BOX // ISOMETRIC BRONZE CLOCKWORK", 24, 34)

        g2.font = Font("Monospaced", Font.PLAIN, 12)
        g2.color = Color(185, 168, 140)
        g2.drawString(
            "Punch holes = server log anomalies  |  16 tines = Lydian/pentatonic polyphonic scale",
            24, 54
        )

        val recent = stream.events.toList().takeLast(6).reversed()
        var y = 88
        for (ev in recent) {
            val sevBadge = when (ev.severity) {
                1 -> Color(150, 175, 120)
                2 -> Color(215, 185, 95)
                3 -> Color(230, 135, 65)
                4 -> Color(235, 85, 55)
                else -> Color(245, 55, 65)
            }
            g2.color = sevBadge
            val chordStr = ev.noteIndices.joinToString(",") { "T$it" }
            g2.drawString(
                String.format(
                    "SEV-%d  %-11s HTTP %d  %4dms  [%s]",
                    ev.severity, ev.service, ev.statusCode, ev.latencyMs, chordStr
                ),
                24, y
            )
            y += 18
        }
    }
}

fun main() {
    SwingUtilities.invokeLater {
        val synth = MusicBoxSynth()
        val stream = AnomalyLogStream(synth)
        val frame = JFrame("Polyphonic Anomaly Music Box").apply {
            defaultCloseOperation = JFrame.EXIT_ON_CLOSE
            add(IsometricClockworkPanel(stream))
            pack()
            setLocationRelativeTo(null)
            isVisible = true
        }
        frame.requestFocus()
    }
}