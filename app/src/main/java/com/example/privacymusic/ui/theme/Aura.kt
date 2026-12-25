package com.example.privacymusic.ui.theme

import android.content.Context
import android.graphics.Bitmap
import android.util.LruCache
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import com.example.privacymusic.net.Parser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cbrt
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.sin

/** The light of one cover: a soft picture of it, and an accent colour that belongs to it (null: a black-and-white cover). */
class CoverLight(val picture: ImageBitmap, val accent: Color?)

/**
 * "Living light": the interface is lit by the cover of the song that plays. The cover is read once as a 48-pixel picture,
 * its colours are made richer and blurred here, so drawing the light costs nothing on any Android version (no blur effect
 * is ever recomputed). The same recipe as on the computer (desktop/src/aura.rs); everything stays on the phone.
 */
object Aura {
    private const val READ = 48
    private const val SOFT = 160
    private val known = LruCache<String, CoverLight>(24)

    /** The light of the song in the player (null: nothing plays, or it is not ready yet). */
    var current by mutableStateOf<CoverLight?>(null); private set

    /** Follows the player: called with every new song. The previous light stays until the next one is ready. */
    suspend fun follow(context: Context, url: String?) { current = if (url == null) null else of(context, url) ?: current }

    fun ready(url: String?): CoverLight? = url?.let(known::get)

    suspend fun of(context: Context, url: String): CoverLight? {
        known.get(url)?.let { return it }
        val loader = SingletonImageLoader.get(context)
        val result = loader.execute(ImageRequest.Builder(context).data(Parser.resize(url, 120)).size(120).allowHardware(false).build())
        val bitmap = (result as? SuccessResult)?.image?.toBitmap() ?: return null
        return withContext(Dispatchers.Default) {
            val px = IntArray(READ * READ)
            Bitmap.createScaledBitmap(bitmap, READ, READ, true).copy(Bitmap.Config.ARGB_8888, false).getPixels(px, 0, READ, 0, 0, READ, READ)
            CoverLight(soften(px).asImageBitmap(), accent(px)?.let { Color(it) }).also { known.put(url, it) }
        }
    }

    // ---------- OKLab: lightness and colour as the eye sees them ----------
    private fun toLinear(c: Float) = if (c <= 0.04045f) c / 12.92f else ((c + 0.055f) / 1.055f).pow(2.4f)
    private fun toSrgb(c: Float) = if (c <= 0.0031308f) c * 12.92f else 1.055f * c.pow(1f / 2.4f) - 0.055f
    internal fun oklab(argb: Int): FloatArray {
        val r = toLinear((argb shr 16 and 255) / 255f); val g = toLinear((argb shr 8 and 255) / 255f); val b = toLinear((argb and 255) / 255f)
        val l = cbrt(0.41222147f * r + 0.53633254f * g + 0.051445995f * b)
        val m = cbrt(0.2119035f * r + 0.6806995f * g + 0.10739696f * b)
        val s = cbrt(0.08830246f * r + 0.28171885f * g + 0.6299787f * b)
        return floatArrayOf(0.21045426f * l + 0.7936178f * m - 0.004072047f * s, 1.9779985f * l - 2.4285922f * m + 0.4505937f * s, 0.025904037f * l + 0.78277177f * m - 0.80867577f * s)
    }
    private fun linearRgb(l: Float, a: Float, b: Float): FloatArray {
        val x = (l + 0.39633778f * a + 0.21580376f * b).pow3(); val y = (l - 0.105561346f * a - 0.06385417f * b).pow3(); val z = (l - 0.08948418f * a - 1.2914855f * b).pow3()
        return floatArrayOf(4.0767417f * x - 3.3077116f * y + 0.23096994f * z, -1.268438f * x + 2.6097574f * y - 0.34131938f * z, -0.0041960863f * x - 0.7034186f * y + 1.7076147f * z)
    }
    private fun Float.pow3() = this * this * this
    /** The colour of that lightness, strength and hue; the strength gives way where a screen can't show it. */
    private fun screen(l: Float, chroma: Float, hue: Float): Int {
        var c = chroma
        while (true) {
            val rgb = linearRgb(l, c * cos(hue), c * sin(hue))
            if (c <= 0.002f || rgb.all { it in -0.001f..1.001f })
                return rgb.fold(255) { n, v -> n shl 8 or Math.round(toSrgb(v.coerceIn(0f, 1f)) * 255f) }
            c *= 0.94f
        }
    }

    /** The hue that covers the most of the picture with the most colour, at a lightness that reads on a dark screen. */
    internal fun accent(px: IntArray): Int? {
        val bins = 36
        val w = FloatArray(bins); val sa = FloatArray(bins); val sb = FloatArray(bins)
        var seen = 0
        for (p in px) {
            val (l, a, b) = oklab(p)
            val chroma = hypot(a, b)
            // Near-black and near-white pixels carry no colour the eye would name.
            if (l < 0.16f || l >= 0.97f || chroma < 0.035f) continue
            val k = chroma.pow(1.4f) * (1f - abs(l - 0.62f)).coerceAtLeast(0.1f)
            val turn = (atan2(b, a) / (2f * Math.PI.toFloat())).let { it - kotlin.math.floor(it) }
            val i = (turn * bins).toInt().coerceIn(0, bins - 1)
            w[i] += k; sa[i] += a * k; sb[i] += b * k; seen++
        }
        // Only a few coloured pixels: the cover reads as black and white.
        if (seen < px.size * 0.035f) return null
        fun FloatArray.around(i: Int) = this[(i + bins - 1) % bins] + this[i] + this[(i + 1) % bins]
        val best = (0 until bins).maxBy { w.around(it) }
        val sum = w.around(best); if (sum <= 0f) return null
        val a = sa.around(best) / sum; val b = sb.around(best) / sum
        return screen(0.79f, (hypot(a, b) * 1.15f).coerceIn(0.085f, 0.165f), atan2(b, a))
    }

    /** The cover as soft light: richer colour, no glare and no black holes, blurred until only its light is left. */
    internal fun softPixels(px: IntArray): IntArray {
        val n = READ
        val lit = FloatArray(n * n * 3)
        for (i in px.indices) {
            val (l, a, b) = oklab(px[i])
            val k = minOf(1.75f, 0.2f / hypot(a, b).coerceAtLeast(0.0001f)).coerceAtLeast(1f)
            // Black is lifted to the lightness of the app's own background: darker than that it would be a hole in the light.
            val rgb = linearRgb(0.15f + 0.56f * l, a * k, b * k)
            for (c in 0..2) lit[i * 3 + c] = rgb[c].coerceAtLeast(0f)
        }
        // Gaussian blur, rows then columns.
        val sigma = n / 8.5f; val r = (sigma * 2.6f).toInt()
        val g = FloatArray(2 * r + 1) { val d = it - r; exp(-d * d / (2 * sigma * sigma)) }.let { k -> val s = k.sum(); FloatArray(k.size) { k[it] / s } }
        fun pass(src: FloatArray, along: Int, across: Int) = FloatArray(src.size).also { out ->
            for (y in 0 until n) for (x in 0 until n) for (c in 0..2) {
                var v = 0f
                for (d in -r..r) v += g[d + r] * src[(y * across + (x + d).coerceIn(0, n - 1) * along) * 3 + c]
                out[(y * across + x * along) * 3 + c] = v
            }
        }
        val soft = pass(pass(lit, 1, n), n, 1)
        // Enlarged smoothly (the screen only stretches it further), with half a step of noise against bands.
        val out = IntArray(SOFT * SOFT)
        var seed = 0x1e3779b9
        for (y in 0 until SOFT) for (x in 0 until SOFT) {
            val fx = ((x + .5f) * n / SOFT - .5f).coerceIn(0f, n - 1f); val fy = ((y + .5f) * n / SOFT - .5f).coerceIn(0f, n - 1f)
            val x0 = fx.toInt().coerceAtMost(n - 2); val y0 = fy.toInt().coerceAtMost(n - 2)
            val tx = (fx - x0).let { it * it * (3 - 2 * it) }; val ty = (fy - y0).let { it * it * (3 - 2 * it) }
            var v = 255
            for (c in 0..2) {
                val a = soft[(y0 * n + x0) * 3 + c] * (1 - tx) + soft[(y0 * n + x0 + 1) * 3 + c] * tx
                val b = soft[((y0 + 1) * n + x0) * 3 + c] * (1 - tx) + soft[((y0 + 1) * n + x0 + 1) * 3 + c] * tx
                seed = seed xor (seed shl 13); seed = seed xor (seed ushr 17); seed = seed xor (seed shl 5)
                v = v shl 8 or (toSrgb((a * (1 - ty) + b * ty).coerceIn(0f, 1f)) * 255f + (seed and 0xffff) / 65535f * 1.6f - .3f).toInt().coerceIn(0, 255)
            }
            out[y * SOFT + x] = v
        }
        return out
    }
    private fun soften(px: IntArray): Bitmap = Bitmap.createBitmap(softPixels(px), SOFT, SOFT, Bitmap.Config.ARGB_8888)
}
