package com.example.privacymusic.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import com.example.privacymusic.net.Parser
import com.example.privacymusic.net.YouTubeMusic
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Sharing a playlist so it arrives as a playlist, not as a list of lines.
 * - Link: https://ceooffameindustry.github.io/Privacy-Music/p/#1.<data> — the project's own page (docs/p/index.html,
 *   GitHub Pages). <data> = the name and the songs (id, title, artist) as raw-deflate JSON in base64url; it sits after
 *   "#", so browsers never send it to a server. The page lists the songs and has "Open in Privacy Music"
 *   (privacymusic://playlist?d=1.<data>, which this app and the Linux app open); people without the app see the list
 *   and can play it in YouTube Music. Links from older versions (…&pmlist=…, youtube.com/watch_videos?…) still open.
 * - File "<name>.pmplaylist.json": the whole playlist with titles and artists, imported without asking YouTube.
 * The desktop app reads and writes the same formats (desktop/src/share.rs).
 */
data class SharedPlaylist(val name: String, val description: String = "", val songs: List<Song> = emptyList(), val ids: List<String> = emptyList(),
                          /** Titles the link itself carries: used for songs YouTube doesn't describe (no network, a refused VPN). */
                          val fromLink: List<Song> = emptyList())

object PlaylistShare {
    /** A playlist someone sent: shown as a "save it?" dialog by the app. */
    val incoming = MutableStateFlow<SharedPlaylist?>(null)

    private val ID = Regex("^[A-Za-z0-9_-]{11}$")
    const val PAGE = "https://ceooffameindustry.github.io/Privacy-Music/p/#"
    /** Longest <data> in a link (~3.9 KB): fits a Telegram message; a longer playlist goes as a file. */
    private const val BUDGET = 3800

    /** How many songs the link for [songs] carries (all of them, unless the playlist is too long for one link). */
    fun linkCount(songs: List<Song>): Int = fitting(songs.filterNot { it.isLocal }.filter { ID.matches(it.id) }.distinctBy { it.id })

    fun link(name: String, songs: List<Song>): String? {
        val list = songs.filterNot { it.isLocal }.filter { ID.matches(it.id) }.distinctBy { it.id }
        if (list.isEmpty()) return null
        return PAGE + pack(name, list.take(fitting(list)))
    }

    private fun fitting(list: List<Song>): Int {
        if (list.isEmpty() || pack("", list).length <= BUDGET) return list.size
        var lo = 1; var hi = list.size
        while (lo < hi) { val mid = (lo + hi + 1) / 2; if (pack("x".repeat(40), list.take(mid)).length <= BUDGET) lo = mid else hi = mid - 1 }
        return lo
    }

    internal fun pack(name: String, songs: List<Song>): String {
        val a = JSONArray(); songs.forEach { a.put(JSONArray().put(it.id).put(it.title.take(60)).put(it.artistText.take(40))) }
        val raw = JSONObject().put("n", name.take(120)).put("s", a).toString().toByteArray()
        val d = java.util.zip.Deflater(java.util.zip.Deflater.BEST_COMPRESSION, true); d.setInput(raw); d.finish()
        val out = java.io.ByteArrayOutputStream(); val buf = ByteArray(4096)
        while (!d.finished()) { val n = d.deflate(buf); out.write(buf, 0, n) }
        d.end()
        return "1." + java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(out.toByteArray())
    }

    internal fun unpack(data: String): SharedPlaylist? = runCatching {
        if (!data.startsWith("1.")) return null
        val bytes = java.util.Base64.getUrlDecoder().decode(data.substring(2).trimEnd('='))
        val inf = java.util.zip.Inflater(true); inf.setInput(bytes)
        val out = java.io.ByteArrayOutputStream(); val buf = ByteArray(8192)
        while (!inf.finished() && out.size() < (1 shl 20)) { val n = inf.inflate(buf); if (n == 0 && (inf.needsInput() || inf.needsDictionary())) break; out.write(buf, 0, n) }
        inf.end()
        val o = JSONObject(out.toString("UTF-8"))
        val a = o.optJSONArray("s") ?: return null
        val rows = (0 until a.length()).mapNotNull { a.optJSONArray(it) }.filter { ID.matches(it.optString(0)) }.distinctBy { it.optString(0) }
        if (rows.isEmpty()) return null
        // The app still asks YouTube Music for the full details (covers); the link's own titles fill any gaps.
        SharedPlaylist(o.optString("n").trim().take(120), ids = rows.map { it.optString(0) },
            fromLink = rows.map { r -> Song(r.optString(0), r.optString(1).ifBlank { r.optString(0) }, r.optString(2).takeIf { it.isNotBlank() }?.let { listOf(Ref(it)) }.orEmpty()) })
    }.getOrNull()

    fun parseLink(text: String): SharedPlaylist? {
        Regex("(?:/p/#|[?&]d=)(1\\.[A-Za-z0-9_-]+)").find(text)?.let { m -> unpack(m.groupValues[1])?.let { return it } }
        val url = Regex("https?://\\S*[?&]pmlist=\\S+").find(text)?.value ?: Regex("https?://\\S*watch_videos\\?\\S+").find(text)?.value ?: return null
        val u = Uri.parse(url)
        val ids = (u.getQueryParameter("pmlist") ?: u.getQueryParameter("video_ids"))?.split(',')?.map { it.trim() }?.filter { ID.matches(it) }?.distinct().orEmpty()
        if (ids.isEmpty()) return null
        return SharedPlaylist((u.getQueryParameter("pmtitle") ?: u.getQueryParameter("title"))?.trim()?.take(120).orEmpty(), ids = ids)
    }

    fun fileJson(name: String, description: String, songs: List<Song>): String = JSONObject()
        .put("pm", "playlist").put("v", 1).put("name", name).put("desc", description)
        .put("songs", JSONArray().apply { songs.filterNot { it.isLocal }.forEach { put(it.toJson()) } }).toString()

    fun parseFile(text: String): SharedPlaylist? = runCatching {
        val o = JSONObject(text)
        if (o.optString("pm") != "playlist") return null
        val a = o.optJSONArray("songs") ?: JSONArray()
        val songs = (0 until a.length()).mapNotNull { runCatching { Song.fromJson(a.getJSONObject(it)) }.getOrNull() }.filter { !it.isLocal && it.id.isNotEmpty() }
        SharedPlaylist(o.optString("name").take(120), o.optString("desc").take(2000), songs)
    }.getOrNull()

    /** Writes the playlist file and opens the share sheet. */
    fun shareFile(context: Context, name: String, description: String, songs: List<Song>) {
        val dir = File(context.cacheDir, "export").apply { mkdirs(); listFiles()?.forEach { it.delete() } }
        val file = File(dir, name.replace(Regex("[^\\p{L}\\p{N} _-]"), "_").ifBlank { "playlist" } + ".pmplaylist.json")
        file.writeText(fileJson(name, description, songs))
        val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("application/json").putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_SUBJECT, name).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null))
    }

    /** Titles and artists for songs that came as bare ids (a link): one guest request per 50 songs. */
    suspend fun resolve(ids: List<String>): List<Song> {
        val found = HashMap<String, Song>()
        ids.chunked(50).forEach { chunk ->
            val r = YouTubeMusic.post("music/get_queue", JSONObject().put("videoIds", JSONArray(chunk)))
            val q = r.optJSONArray("queueDatas") ?: JSONArray()
            for (i in 0 until q.length()) {
                val content = q.optJSONObject(i)?.optJSONObject("content") ?: continue
                (Parser.item(content) as? Song)?.let { found[it.id] = it }
            }
        }
        return ids.mapNotNull { found[it] }
    }
}
