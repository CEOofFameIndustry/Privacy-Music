package com.example.privacymusic.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import com.example.privacymusic.data.Settings
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

/**
 * The app's own 10-band equalizer — the same bands, presets and rules as on the computer (desktop/src/audio.rs):
 * one setting for all songs, its own setting for single songs, and presets of one's own. It runs inside the player
 * (works on every phone, unlike the system panel) and changes are heard at once.
 */
object Eq {
    val FREQS = floatArrayOf(32f, 64f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f)
    val FLAT: List<Float> = List(10) { 0f }

    /** Built-in presets; names are Ukrainian source strings (shown through T()). Same values as the computer. */
    val PRESETS: List<Pair<String, List<Float>>> = listOf(
        "Рівно" to FLAT,
        "Більше басів" to listOf(6f, 5f, 4f, 2f, 0f, 0f, 0f, 0f, 0f, 0f),
        "Менше басів" to listOf(-6f, -5f, -4f, -2f, 0f, 0f, 0f, 0f, 0f, 0f),
        "Вокал" to listOf(-2f, -2f, -1f, 0f, 2f, 3f, 3f, 2f, 0f, -1f),
        "Високі" to listOf(0f, 0f, 0f, 0f, 0f, 1f, 2f, 4f, 5f, 6f),
        "Рок" to listOf(4f, 3f, 2f, 0f, -1f, -1f, 1f, 2f, 3f, 4f),
        "Поп" to listOf(-1f, 0f, 2f, 3f, 3f, 2f, 0f, -1f, -1f, -1f),
        "Електронна" to listOf(5f, 4f, 2f, 0f, -1f, 1f, 0f, 1f, 3f, 4f),
        "Акустика" to listOf(3f, 2f, 1f, 1f, 2f, 2f, 3f, 2f, 2f, 1f),
        "Тихо вночі" to listOf(4f, 3f, 1f, 0f, 0f, 0f, 0f, 1f, 3f, 4f),
    )

    data class State(
        val on: Boolean = false,
        val gains: List<Float> = FLAT,
        /** Song id → its own bands (used instead of the main setting, even when that is off). */
        val songs: Map<String, List<Float>> = emptyMap(),
        /** The user's own presets, in the order they were saved. */
        val presets: List<Pair<String, List<Float>>> = emptyList(),
    )

    val state = MutableStateFlow(State())
    private var songId: String? = null

    /** What the audio thread uses now: null = off. */
    @Volatile internal var active: FloatArray? = null
    @Volatile internal var version = 0

    fun init() { state.value = decode(Settings.eq.value); apply() }

    fun forSong(id: String?) { songId = id; apply() }

    private fun apply() {
        val s = state.value
        val g = songId?.let { s.songs[it] } ?: if (s.on) s.gains else null
        active = g?.takeIf { l -> l.any { kotlin.math.abs(it) > 0.05f } }?.toFloatArray()
        version++
    }

    private fun update(f: (State) -> State) {
        state.value = f(state.value)
        Settings.eq.set(encode(state.value))
        apply()
    }

    fun setOn(on: Boolean) = update { it.copy(on = on) }
    fun setGains(g: List<Float>) = update { it.copy(gains = g, on = true) }
    fun setSong(id: String, g: List<Float>) = update { it.copy(songs = it.songs + (id to g)) }
    fun clearSong(id: String) = update { it.copy(songs = it.songs - id) }
    fun savePreset(name: String, g: List<Float>) = update { s -> s.copy(presets = s.presets.filter { it.first != name } + (name to g)) }
    fun deletePreset(name: String) = update { s -> s.copy(presets = s.presets.filter { it.first != name }) }

    /** Presets and per-song settings from another device (link sync): only what is missing here is added. */
    fun mergeFrom(o: JSONObject): Boolean {
        val other = decode(o.toString())
        val s = state.value
        val presets = s.presets + other.presets.filter { p -> s.presets.none { it.first == p.first } }
        val songs = other.songs + s.songs
        if (presets.size == s.presets.size && songs.size == s.songs.size) return false
        update { it.copy(presets = presets, songs = songs) }
        return true
    }

    /** Same JSON shape as the computer: {"on", "gains": [..10], "songs": {id: [..]}, "presets": [[name, [..]]]}. */
    fun encode(s: State): String = JSONObject().put("on", s.on).put("gains", arr(s.gains))
        .put("songs", JSONObject().apply { s.songs.forEach { (k, v) -> put(k, arr(v)) } })
        .put("presets", JSONArray().apply { s.presets.forEach { (n, g) -> put(JSONArray().put(n).put(arr(g))) } }).toString()

    fun decode(text: String): State = runCatching {
        val o = JSONObject(text)
        fun bands(a: JSONArray?) = a?.takeIf { it.length() == 10 }?.let { x -> List(10) { x.optDouble(it, 0.0).toFloat().coerceIn(-12f, 12f) } }
        val songs = o.optJSONObject("songs")?.let { m -> m.keys().asSequence().mapNotNull { k -> bands(m.optJSONArray(k))?.let { k to it } }.toMap() }.orEmpty()
        val presets = o.optJSONArray("presets")?.let { a -> (0 until a.length()).mapNotNull { i -> a.optJSONArray(i)?.let { p -> bands(p.optJSONArray(1))?.let { p.optString(0) to it } } } }.orEmpty()
        State(o.optBoolean("on"), bands(o.optJSONArray("gains")) ?: FLAT, songs, presets.filter { it.first.isNotBlank() })
    }.getOrDefault(State())

    private fun arr(g: List<Float>) = JSONArray().apply { g.forEach { put(it.toDouble()) } }
}

/** Ten RBJ peaking filters on the decoded audio (16-bit or float PCM), with headroom so boosts never clip. */
@OptIn(UnstableApi::class)
class EqProcessor : BaseAudioProcessor() {
    private var rate = 44100
    private var channels = 2
    private var float = false
    private var seen = -1
    private var on = false
    private var pre = 1.0
    private val c = Array(10) { DoubleArray(5) }
    private val z = Array(10) { Array(8) { DoubleArray(2) } }

    override fun onConfigure(f: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (f.encoding != C.ENCODING_PCM_16BIT && f.encoding != C.ENCODING_PCM_FLOAT) throw AudioProcessor.UnhandledAudioFormatException(f)
        rate = f.sampleRate; channels = f.channelCount.coerceIn(1, 8); float = f.encoding == C.ENCODING_PCM_FLOAT
        seen = -1
        // Always in the chain (passing audio through when flat), so turning it on later is heard at once.
        return f
    }

    private fun refresh() {
        val v = Eq.version
        if (v == seen) return
        seen = v
        val g = Eq.active
        on = g != null
        if (g == null) return
        for (i in 0 until 10) {
            val a = 10.0.pow(g[i].coerceIn(-12f, 12f) / 40.0)
            val w0 = 2 * PI * minOf(Eq.FREQS[i] / rate.toDouble(), 0.49)
            val alpha = sin(w0) / (2 * 1.1)
            val cs = cos(w0); val a0 = 1 + alpha / a
            c[i][0] = (1 + alpha * a) / a0; c[i][1] = -2 * cs / a0; c[i][2] = (1 - alpha * a) / a0
            c[i][3] = -2 * cs / a0; c[i][4] = (1 - alpha / a) / a0
        }
        pre = 10.0.pow(-(g.maxOrNull() ?: 0f).coerceIn(0f, 12f) / 20.0)
    }

    private fun run(x0: Double, ch: Int): Double {
        var x = x0 * pre
        for (i in 0 until 10) {
            val k = c[i]; val s = z[i][ch]
            val y = k[0] * x + s[0]
            s[0] = k[1] * x - k[3] * y + s[1]
            s[1] = k[2] * x - k[4] * y
            x = y
        }
        return x
    }

    override fun queueInput(input: ByteBuffer) {
        val n = input.remaining()
        if (n == 0) return
        refresh()
        val out = replaceOutputBuffer(n)
        if (!on) { out.put(input); out.flip(); return }
        if (float) {
            while (input.remaining() >= 4 * channels) for (ch in 0 until channels) out.putFloat(run(input.getFloat().toDouble(), ch).toFloat())
        } else {
            while (input.remaining() >= 2 * channels) for (ch in 0 until channels) {
                val y = run(input.getShort() / 32768.0, ch)
                out.putShort((y * 32767.0).coerceIn(-32768.0, 32767.0).toInt().toShort())
            }
        }
        input.position(input.limit())
        out.flip()
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) { for (b in z) for (s in b) s.fill(0.0) }
    @Deprecated("Media3 still calls it on older paths") override fun onFlush() { for (b in z) for (s in b) s.fill(0.0) }
    override fun onReset() { for (b in z) for (s in b) s.fill(0.0); seen = -1 }
}
