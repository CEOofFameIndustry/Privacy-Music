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
 * - Link: https://music.youtube.com/watch?v=<first>&pmlist=<ids>&pmtitle=<name> — Privacy Music (phone or computer)
 *   opens it as the whole playlist to save; YouTube Music ignores the extra fields and plays the first song, so the
 *   link works even without the app. (Old youtube.com/watch_videos links made YouTube show every song as
 *   unavailable; they are still read when someone sends one.)
 * - File "<name>.pmplaylist.json": the whole playlist with titles and artists, imported without asking YouTube.
 * The desktop app reads and writes the same two formats (desktop/src/share.rs).
 */
data class SharedPlaylist(val name: String, val description: String = "", val songs: List<Song> = emptyList(), val ids: List<String> = emptyList())

object PlaylistShare {
    /** A playlist someone sent: shown as a "save it?" dialog by the app. */
    val incoming = MutableStateFlow<SharedPlaylist?>(null)

    private val ID = Regex("^[A-Za-z0-9_-]{11}$")

    /** Songs in one link at most (a longer playlist goes as a file): ~3.6 KB of text, fine for any messenger. */
    const val LINK_MAX = 300

    fun link(name: String, songs: List<Song>): String? {
        val ids = songs.filterNot { it.isLocal }.map { it.id }.filter { ID.matches(it) }.distinct().take(LINK_MAX)
        if (ids.isEmpty()) return null
        return "https://music.youtube.com/watch?v=" + ids.first() + "&pmlist=" + ids.joinToString(",") + "&pmtitle=" + Uri.encode(name)
    }

    fun parseLink(text: String): SharedPlaylist? {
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
