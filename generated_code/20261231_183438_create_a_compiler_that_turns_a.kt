import java.io.File
import java.util.Locale
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

// Core 3D vector algebra used across romantic shaders and ray intersections.
data class Vec3(val x: Double, val y: Double, val z: Double) {
    operator fun plus(o: Vec3) = Vec3(x + o.x, y + o.y, z + o.z)
    operator fun minus(o: Vec3) = Vec3(x - o.x, y - o.y, z - o.z)
    operator fun times(s: Double) = Vec3(x * s, y * s, z * s)
    operator fun times(o: Vec3) = Vec3(x * o.x, y * o.y, z * o.z)
    fun dot(o: Vec3) = x * o.x + y * o.y + z * o.z
    fun length() = sqrt(x * x + y * y + z * z)
    fun normalized(): Vec3 {
        val len = length()
        return if (len > 1e-9) Vec3(x / len, y / len, z / len) else Vec3(0.0, 0.0, 0.0)
    }
    fun reflect(normal: Vec3): Vec3 = this - normal * (2.0 * this.dot(normal))
    fun clamp01(): Vec3 = Vec3(x.coerceIn(0.0, 1.0), y.coerceIn(0.0, 1.0), z.coerceIn(0.0, 1.0))
}

data class Ray(val origin: Vec3, val direction: Vec3)

data class Sphere(
    val center: Vec3,
    val radius: Double,
    val baseColor: Vec3,
    val metaphor: MetaphorKind
)

data class Hit(
    val t: Double,
    val point: Vec3,
    val normal: Vec3,
    val sphere: Sphere
)

// Romantic metaphors map to distinct lighting & surface response models.
enum class MetaphorKind {
    STARLIGHT,   // Warm point/emissive glow + soft specular highlight
    VELVET,      // Deep diffuse wrap + low-gloss sheen
    MIRROR_EYE,  // Crisp reflection + gentle tint
    EMBER        // Fiery rim/warmth + high-contrast falloff
}

// Compiled scene and recursive heartbreak unwind rules extracted from a love letter.
data class CompiledScene(
    val spheres: List<Sphere>,
    val lightPos: Vec3,
    val lightColor: Vec3,
    val ambientColor: Vec3,
    val maxDepth: Int,
    val heartbreakThreshold: Double,
    val unwindLog: MutableList<String> = mutableListOf()
)

class HeartbreakUnwindException(val depth: Int, val reason: String) : RuntimeException(reason)

// Compiles free-form romantic prose into scene geometry, shaders, and recursion limits.
class LoveLetterCompiler {
    fun compile(letter: String): CompiledScene {
        val tokens = letter.lowercase(Locale.US)
            .split(Regex("[^a-z0-9]+"))
            .filter { it.isNotBlank() }

        var lightPos = Vec3(3.5, 5.0, -2.5)
        var lightColor = Vec3(1.0, 0.86, 0.72)
        var ambientColor = Vec3(0.08, 0.06, 0.12)
        var maxDepth = 4
        var heartbreakThreshold = 0.04
        val spheres = mutableListOf<Sphere>()

        // Seed a central heart-like cluster so any letter renders a coherent composition.
        spheres += Sphere(Vec3(0.0, 0.0, -4.2), 1.05, Vec3(0.92, 0.24, 0.36), MetaphorKind.VELVET)
        spheres += Sphere(Vec3(-1.55, 0.45, -4.8), 0.78, Vec3(0.95, 0.82, 0.55), MetaphorKind.STARLIGHT)
        spheres += Sphere(Vec3(1.55, -0.25, -4.6), 0.82, Vec3(0.75, 0.88, 1.0), MetaphorKind.MIRROR_EYE)

        for ((idx, word) in tokens.withIndex()) {
            val angle = idx * 0.85
            val orbitR = 1.8 + (idx % 4) * 0.45
            val pos = Vec3(
                cos(angle) * orbitR * 0.65,
                sin(angle * 0.7) * 0.9,
                -4.0 - (idx % 5) * 0.55
            )

            when {
                word in setOf("star", "stars", "starlight", "shine", "shining", "glow", "light", "sun") -> {
                    lightColor = Vec3(1.0, 0.92, 0.75)
                    if (spheres.size < 9) {
                        spheres += Sphere(pos, 0.42, Vec3(1.0, 0.86, 0.45), MetaphorKind.STARLIGHT)
                    }
                }
                word in setOf("velvet", "soft", "whisper", "whispers", "warm", "warmth", "hold", "embracing") -> {
                    ambientColor = ambientColor + Vec3(0.02, 0.01, 0.02)
                    if (spheres.size < 9) {
                        spheres += Sphere(pos, 0.48, Vec3(0.84, 0.28, 0.48), MetaphorKind.VELVET)
                    }
                }
                word in setOf("eye", "eyes", "mirror", "reflect", "reflections", "gaze", "see", "seen") -> {
                    maxDepth = minOf(7, maxDepth + 1)
                    if (spheres.size < 9) {
                        spheres += Sphere(pos, 0.46, Vec3(0.72, 0.86, 0.98), MetaphorKind.MIRROR_EYE)
                    }
                }
                word in setOf("flame", "fire", "burn", "burning", "ember", "embers", "passion", "wild") -> {
                    lightPos = Vec3(2.5, 4.2, -1.8)
                    lightColor = Vec3(1.0, 0.58, 0.32)
                    if (spheres.size < 9) {
                        spheres += Sphere(pos, 0.45, Vec3(0.96, 0.42, 0.22), MetaphorKind.EMBER)
                    }
                }
                word in setOf("heartbreak", "broken", "ache", "aching", "goodbye", "apart", "fade", "fading", "tears") -> {
                    // Heartbreak tightens energy survival threshold and shortens recursion depth.
                    maxDepth = max(2, maxDepth - 1)
                    heartbreakThreshold = minOf(0.22, heartbreakThreshold + 0.03)
                }
            }
        }

        return CompiledScene(
            spheres = spheres,
            lightPos = lightPos,
            lightColor = lightColor.clamp01(),
            ambientColor = ambientColor.clamp01(),
            maxDepth = maxDepth,
            heartbreakThreshold = heartbreakThreshold
        )
    }
}

class Raytracer(private val scene: CompiledScene) {
    private fun intersectSphere(ray: Ray, sphere: Sphere): Double? {
        val oc = ray.origin - sphere.center
        val b = oc.dot(ray.direction)
        val c = oc.dot(oc) - sphere.radius * sphere.radius
        val disc = b * b - c
        if (disc < 0.0) return null
        val sqrtDisc = sqrt(disc)
        val t1 = -b - sqrtDisc
        val t2 = -b + sqrtDisc
        return when {
            t1 > 1e-4 -> t1
            t2 > 1e-4 -> t2
            else -> null
        }
    }

    private fun closestHit(ray: Ray): Hit? {
        var best: Hit? = null
        for (s in scene.spheres) {
            val t = intersectSphere(ray, s) ?: continue
            if (best == null || t < best.t) {
                val p = ray.origin + ray.direction * t
                val n = (p - s.center).normalized()
                best = Hit(t, p, n, s)
            }
        }
        return best
    }

    private fun isInShadow(point: Vec3, normal: Vec3): Boolean {
        val toLight = scene.lightPos - point
        val distToLight = toLight.length()
        val shadowRay = Ray(point + normal * 1e-3, toLight.normalized())
        val hit = closestHit(shadowRay) ?: return false
        return hit.t < distToLight
    }

    // Evaluates romantic metaphor lighting shaders at a surface hit.
    private fun shadeLocal(hit: Hit): Vec3 {
        val toLight = (scene.lightPos - hit.point).normalized()
        val viewDir = (Vec3(0.0, 0.0, 0.0) - hit.point).normalized()
        val diff = max(0.0, hit.normal.dot(toLight))
        val shadowScale = if (isInShadow(hit.point, hit.normal)) 0.25 else 1.0
        val halfVec = (toLight + viewDir).normalized()
        val spec = max(0.0, hit.normal.dot(halfVec)).pow(32.0)

        return when (hit.sphere.metaphor) {
            MetaphorKind.STARLIGHT -> {
                val emissive = hit.sphere.baseColor * 0.35
                val lit = hit.sphere.baseColor * (diff * shadowScale) + scene.lightColor * (spec * 0.9 * shadowScale)
                emissive + lit + scene.ambientColor
            }
            MetaphorKind.VELVET -> {
                // Soft wrapped diffuse + grazing rim sheen.
                val wrappedDiff = max(0.0, (hit.normal.dot(toLight) + 0.35) / 1.35)
                val rim = (1.0 - max(0.0, hit.normal.dot(viewDir))).pow(3.0) * 0.22
                val lit = hit.sphere.baseColor * (wrappedDiff * shadowScale) + scene.lightColor * rim
                lit + scene.ambientColor
            }
            MetaphorKind.MIRROR_EYE -> {
                val lit = hit.sphere.baseColor * (diff * 0.35 * shadowScale) + scene.lightColor * (spec * 0.6 * shadowScale)
                lit + scene.ambientColor * 0.5
            }
            MetaphorKind.EMBER -> {
                val rimHeat = (1.0 - max(0.0, hit.normal.dot(viewDir))).pow(2.2) * 0.45
                val lit = hit.sphere.baseColor * (diff * 1.15 * shadowScale) + Vec3(1.0, 0.45, 0.15) * rimHeat
                lit + scene.ambientColor
            }
        }.clamp01()
    }

    // Traces rays recursively; heartbreak unwinds the call stack when depth or energy breaks.
    fun trace(ray: Ray, depth: Int, energy: Double, trackUnwind: Boolean = false): Vec3 {
        if (energy < scene.heartbreakThreshold) {
            if (trackUnwind) {
                throw HeartbreakUnwindException(
                    depth,
                    "ray energy ${"%.3f".format(Locale.US, energy)} < heartbreak threshold ${"%.3f".format(Locale.US, scene.heartbreakThreshold)}"
                )
            }
            return scene.ambientColor * 0.4
        }

        if (depth >= scene.maxDepth) {
            if (trackUnwind) {
                throw HeartbreakUnwindException(
                    depth,
                    "reached emotional recursion limit (depth=$depth)"
                )
            }
            return skyGradient(ray.direction)
        }

        val hit = closestHit(ray) ?: return skyGradient(ray.direction)
        val localColor = shadeLocal(hit)

        val reflectivity = when (hit.sphere.metaphor) {
            MetaphorKind.MIRROR_EYE -> 0.78
            MetaphorKind.STARLIGHT -> 0.28
            MetaphorKind.EMBER -> 0.22
            MetaphorKind.VELVET -> 0.12
        }

        val reflDir = ray.direction.reflect(hit.normal).normalized()
        val reflRay = Ray(hit.point + hit.normal * 1e-3, reflDir)

        return try {
            val reflectedColor = trace(reflRay, depth + 1, energy * reflectivity, trackUnwind)
            (localColor * (1.0 - reflectivity * 0.5) + reflectedColor * reflectivity).clamp01()
        } catch (hb: HeartbreakUnwindException) {
            // Stack unwind handler records heartbreak frame and gracefully returns cooled-down color.
            if (trackUnwind && scene.unwindLog.size < 8) {
                scene.unwindLog += "Unwound frame depth=${hb.depth}: ${hb.reason}"
            }
            (localColor * 0.75 + Vec3(0.14, 0.08, 0.18) * 0.25).clamp01()
        }
    }

    private fun skyGradient(dir: Vec3): Vec3 {
        val t = (dir.y * 0.5 + 0.5).coerceIn(0.0, 1.0)
        val twilightBottom = Vec3(0.16, 0.10, 0.22)
        val twilightTop = Vec3(0.04, 0.05, 0.14)
        return (twilightBottom * (1.0 - t) + twilightTop * t + scene.ambientColor * 0.3).clamp01()
    }

    fun renderPpm(file: File, width: Int = 240, height: Int = 135) {
        val aspect = width.toDouble() / height.toDouble()
        val fovScale = 0.65
        val sb = StringBuilder(width * height * 12)
        sb.append("P3\n$width $height\n255\n")

        for (y in 0 until height) {
            val ndcY = (1.0 - 2.0 * ((y + 0.5) / height)) * fovScale
            for (x in 0 until width) {
                val ndcX = (2.0 * ((x + 0.5) / width) - 1.0) * aspect * fovScale
                val dir = Vec3(ndcX, ndcY, -1.0).normalized()
                val color = trace(Ray(Vec3(0.0, 0.0, 0.0), dir), depth = 0, energy = 1.0)
                val r = (color.x * 255.0).toInt().coerceIn(0, 255)
                val g = (color.y * 255.0).toInt().coerceIn(0, 255)
                val b = (color.z * 255.0).toInt().coerceIn(0, 255)
                sb.append("$r $g $b\n")
            }
        }
        file.writeText(sb.toString())
    }

    fun renderAscii(cols: Int = 64, rows: Int = 24): String {
        val ramp = " .:-=+*#%@"
        val aspect = cols.toDouble() / (rows * 2.0)
        val fovScale = 0.65
        val out = StringBuilder()

        for (r in 0 until rows) {
            val ndcY = (1.0 - 2.0 * ((r + 0.5) / rows)) * fovScale
            for (c in 0 until cols) {
                val ndcX = (2.0 * ((c + 0.5) / cols) - 1.0) * aspect * fovScale
                val dir = Vec3(ndcX, ndcY, -1.0).normalized()
                val col = trace(Ray(Vec3(0.0, 0.0, 0.0), dir), depth = 0, energy = 1.0)
                val lum = (0.2126 * col.x + 0.7152 * col.y + 0.0722 * col.z).coerceIn(0.0, 1.0)
                val idx = (lum * (ramp.length - 1)).toInt().coerceIn(0, ramp.lastIndex)
                out.append(ramp[idx])
            }
            out.append('\n')
        }
        return out.toString()
    }
}

fun main() {
    val sampleLetter = """
        My dearest,
        Your eyes are twin mirrors catching every starlight across my quiet night.
        Wrapped in your velvet warmth, even wild embers feel gentle and true.
        Yet when distance brings heartbreak and fading echoes, my thoughts unwind
        through every reflection until I find our light again.
    """.trimIndent()

    val compiler = LoveLetterCompiler()
    val scene = compiler.compile(sampleLetter)
    val tracer = Raytracer(scene)

    // Probe a central diagonal ray with unwind tracking so recursive heartbreak frames are logged.
    tracer.trace(Ray(Vec3(0.0, 0.0, 0.0), Vec3(0.08, 0.04, -1.0).normalized()), depth = 0, energy = 1.0, trackUnwind = true)

    val outFile = File("love_raytrace.ppm")
    tracer.renderPpm(outFile, width = 240, height = 135)

    println("Compiled spheres: ${scene.spheres.size}, maxDepth: ${scene.maxDepth}, heartbreakThreshold: ${scene.heartbreakThreshold}")
    println("Wrote PPM image: ${outFile.absolutePath}")
    if (scene.unwindLog.isNotEmpty()) {
        println("Heartbreak stack unwind trace:")
        scene.unwindLog.forEach { println("  - $it") }
    }
    println()
    println(tracer.renderAscii())
}