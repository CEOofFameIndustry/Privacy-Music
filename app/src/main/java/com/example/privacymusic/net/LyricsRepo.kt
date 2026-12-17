package com.example.privacymusic.net

import com.example.privacymusic.i18n.T

import com.example.privacymusic.data.Lyrics
import com.example.privacymusic.data.Settings
import com.example.privacymusic.data.Song
import com.example.privacymusic.data.SyncedLine
import com.example.privacymusic.data.WatchEndpoint
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/**
 * Lyrics from every source at once, best first ([all]):
 *  - YouTube Music itself: each line's time (Musixmatch's, for this very recording) as its app gets them, else plain
 *    text — always, YouTube already knows what plays;
 *  - word by word: Better Lyrics (api.betterlyrics.org, Apple Music's timing for every word; free for apps to use) and
 *    NetEase Cloud Music (its "yrc" word timing) — opt-in ("wordLyrics");
 *  - LRCLIB, an open lyrics database with per-line timestamps (Spotify-style live lyrics) — opt-in ("lrclib").
 * The opt-in ones get the track title, artist, album and duration (no account, no identifiers). Same as the computer
 * (desktop/src/lyrics.rs).
 */
object LyricsRepo {
    private val cache = ConcurrentHashMap<String, List<Lyrics>>()

    /** Forget cached results, e.g. after the user turns LRCLIB on. */
    fun clear() = cache.clear()

    /** The best lyrics of the song (the first of [all]). */
    suspend fun get(song: Song): Lyrics? = all(song).firstOrNull()

    /**
     * Every source that has the song's lyrics, all asked at once, best first: word by word, then timed lines, then plain
     * text — and within each, Better Lyrics, NetEase, YouTube Music, LRCLIB.
     */
    suspend fun all(song: Song): List<Lyrics> = coroutineScope {
        if (song.isLocal) return@coroutineScope emptyList()
        val word = Settings.wordLyrics.value
        val synced = Settings.lrclib.value
        val key = "${song.id}|$synced|$word"
        cache[key]?.let { return@coroutineScope it }
        val better = async { if (word) betterLyrics(song) else null }
        val ne = async { if (word) netease(song) else null }
        val lr = async { if (synced) lrclib(song) else null }
        val yt = async { try { Result.success(youtube(song)) } catch (e: CancellationException) { throw e } catch (e: Exception) { Result.failure(e) } }
        val b = better.await()
        val n = ne.await()
        val l = lr.await()
        val (timed, plain) = yt.await().getOrElse { if (b == null && n == null && l == null) throw it else null to null }
        listOfNotNull(b, n, timed, l, plain).sortedBy { if (byWord(it)) 0 else if (it.synced != null) 1 else 2 }
            .also { cache[key] = it }
    }

    /** YouTube Music's lyrics of this recording: timed lines when it has them, else the plain text. */
    private suspend fun youtube(song: Song): Pair<Lyrics?, Lyrics?> {
        val id = YouTubeMusic.next(WatchEndpoint(song.id)).lyricsBrowseId ?: return null to null
        YouTubeMusic.timedLyrics(id)?.let { return it to null }
        return null to YouTubeMusic.lyrics(id)?.let { it.copy(source = Parser.youtubeSource(it.source)) }
    }

    private fun fetch(url: okhttp3.HttpUrl, referer: String? = null): Pair<Int, String?> =
        Firewall.client.newCall(Request.Builder().url(url).apply { referer?.let { header("Referer", it) } }.build()).execute()
            .use { it.code to it.body?.string() }

    /** Most lines are timed word by word. */
    fun byWord(l: Lyrics) = l.synced?.let { s -> s.count { it.marks.isNotEmpty() } * 2 >= s.size } == true

    /** Timed rows (word by word where the service has it). */
    private fun wordTimed(lrc: String, source: String): Lyrics? {
        val lines = parseLrc(lrc).filter { it.text.isNotEmpty() }
        if (lines.size < 3) return null
        return Lyrics(lines.joinToString("\n") { it.text }, source, lines)
    }

    /**
     * Better Lyrics keeps what its YouTube Music extension has played, under the title, artist, album and length YouTube
     * Music shows — which is what we have, so the first question usually hits.
     */
    private suspend fun betterLyrics(song: Song): Lyrics? = withContext(Dispatchers.IO) {
        runCatching {
            val first = song.artists.firstOrNull()?.name ?: return@runCatching null
            val artists = song.artists.joinToString(", ") { it.name }
            val album = song.album?.name.orEmpty()
            val asks = buildList {
                add(artists to album)
                if (album.isNotEmpty()) add(artists to "")
                if (first != artists) add(first to album)
            }
            for ((artist, al) in asks) {
                val url = "https://api.betterlyrics.org/getLyrics".toHttpUrl().newBuilder()
                    .addQueryParameter("s", song.title.trim()).addQueryParameter("a", artist).addQueryParameter("al", al)
                    .apply { song.duration?.let { addQueryParameter("d", it.toString()) } }.build()
                val (code, body) = fetch(url)
                if (code == 401 || code == 404) continue // not kept under this name
                if (code != 200 || body == null) return@runCatching null // busy or down: the next service
                val o = JSONObject(body)
                if (o.has("score") && o.optDouble("score") < 0.6) continue
                wordTimed(ttmlToLrc(o.optString("ttml")), "Better Lyrics")?.let { return@runCatching it }
            }
            null
        }.getOrNull()
    }

    /** Letters and digits only, lower case: "Don't Stop (Remastered)" and "dont stop" compare equal. */
    private fun squash(s: String) = clean(s).filter { it.isLetterOrDigit() }.lowercase()

    /** NetEase Cloud Music: the song with this title, by this artist, of this length (±3 s), and its word timing. */
    private suspend fun netease(song: Song): Lyrics? = withContext(Dispatchers.IO) {
        runCatching {
            val artist = song.artists.firstOrNull()?.name ?: return@runCatching null
            val title = clean(song.title)
            val search = "https://music.163.com/api/cloudsearch/pc".toHttpUrl().newBuilder().addQueryParameter("type", "1")
                .addQueryParameter("offset", "0").addQueryParameter("limit", "10").addQueryParameter("s", "$artist $title").build()
            val songs = fetch(search, NETEASE).second?.let { JSONObject(it).optJSONObject("result")?.optJSONArray("songs") }
                ?: return@runCatching null
            val want = squash(title)
            val who = squash(artist)
            fun off(s: JSONObject) = song.duration?.let { kotlin.math.abs(s.optDouble("dt") / 1000 - it) } ?: 0.0
            val best = (0 until songs.length()).mapNotNull { songs.optJSONObject(it) }
                .filter { s -> squash(s.optString("name")) == want && off(s) <= 3 }
                .filter { s -> s.optJSONArray("ar")?.let { a -> (0 until a.length()).any { squash(a.optJSONObject(it)?.optString("name").orEmpty()) == who } } == true }
                .minByOrNull(::off) ?: return@runCatching null
            val lyric = "https://music.163.com/api/song/lyric/v1".toHttpUrl().newBuilder().addQueryParameter("id", best.optLong("id").toString())
                .apply { for (k in listOf("lv", "kv", "tv", "rv", "yv", "ytv", "yrv")) addQueryParameter(k, "-1") }.build()
            val yrc = fetch(lyric, NETEASE).second?.let { JSONObject(it).optJSONObject("yrc")?.optString("lyric") }
                ?: return@runCatching null
            if (rushed(yrc)) return@runCatching null
            val out = wordTimed(yrcToLrc(yrc), "NetEase") ?: return@runCatching null
            // A row that only names the song ("Обійми - Океан Ельзи") is not sung.
            val lines = out.synced.orEmpty().filter { squash(it.text) != want + who && squash(it.text) != who + want }
            Lyrics(lines.joinToString("\n") { it.text }, out.source, lines)
        }.getOrNull()
    }

    private val yrcTimed = Regex("\\((\\d+),(\\d+),-?\\d+\\)([^(]*)")

    /**
     * NetEase times some songs it has no real timing for by giving letters a few hundredths of a second each — worse than
     * no word timing at all. Real timing has almost no pieces that short.
     */
    fun rushed(yrc: String): Boolean {
        val d = yrcTimed.findAll(yrc).filter { it.groupValues[3].isNotBlank() }.map { it.groupValues[2].toLong() }.toList()
        return d.count { it < 60 } * 5 > d.size
    }

    private const val NETEASE = "https://music.163.com/"

    private fun stamp(ms: Long): String {
        val m = ms.coerceAtLeast(0)
        return String.format(java.util.Locale.ROOT, "%02d:%02d.%03d", m / 60_000, m / 1000 % 60, m % 1000)
    }

    /** One timed piece of a line (ms); a piece that is only a space is the space between two words. */
    internal class Piece(val start: Long, val end: Long, val text: String)

    /**
     * Timed pieces of one line as an enhanced-LRC row: "[start]<t>word <t>word<end>". A word sung to its end before the
     * next one starts gets an end tag too, so the fill waits in the space instead of creeping through the word.
     */
    internal fun wordRow(pieces: List<Piece>): String? {
        val out = StringBuilder()
        var lastEnd: Long? = null
        var first: Long? = null
        var space = false
        for (p in pieces) {
            val text = p.text.replace('\r', ' ').replace('\n', ' ')
            val word = text.trim()
            if (word.isEmpty()) { space = space || text.isNotEmpty(); continue }
            space = space || text.first().isWhitespace()
            lastEnd?.let { le -> if (space) { if (le < p.start) out.append('<').append(stamp(le)).append('>'); out.append(' ') } }
            if (first == null) first = p.start
            out.append('<').append(stamp(p.start)).append('>').append(word)
            space = text.last().isWhitespace()
            lastEnd = maxOf(p.end, p.start)
        }
        return "[${stamp(first ?: return null)}]$out<${stamp(lastEnd ?: return null)}>"
    }

    private val yrcHead = Regex("^\\s*\\[(\\d+),(\\d+)](.*)$")
    private val yrcPiece = Regex("\\((\\d+),(\\d+),-?\\d+\\)")

    /** NetEase "yrc": "[line start,length](start,length,0)word(start,length,0)word …" (ms). Its credit lines are JSON. */
    fun yrcToLrc(yrc: String): String = yrc.lines().mapNotNull { line ->
        val body = yrcHead.find(line)?.groupValues?.get(3) ?: return@mapNotNull null
        val tags = yrcPiece.findAll(body).toList()
        wordRow(tags.mapIndexed { k, m ->
            val t = m.groupValues[1].toLong()
            Piece(t, t + m.groupValues[2].toLong(), body.substring(m.range.last + 1, tags.getOrNull(k + 1)?.range?.first ?: body.length))
        })
    }.joinToString("\n")

    private val ttmlP = Regex("<p\\b([^>]*)>(.*?)</p>", RegexOption.DOT_MATCHES_ALL)
    private val ttmlTag = Regex("<(/?)([A-Za-z][\\w:.\\-]*)([^>]*?)(/?)>|([^<]+)")
    private val ttmlAttr = Regex("([\\w:.\\-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')")
    private val entity = Regex("&(#x[0-9a-fA-F]+|#\\d+|amp|lt|gt|quot|apos);")

    private fun attr(tag: String, name: String) =
        ttmlAttr.findAll(tag).firstOrNull { it.groupValues[1] == name }?.let { it.groups[2]?.value ?: it.groups[3]?.value }

    private fun ttmlTime(s: String): Long? {
        val t = s.trim()
        if (t.endsWith("s")) return t.dropLast(1).toDoubleOrNull()?.let { Math.round(it * 1000) }
        var v = 0.0
        for (part in t.split(':')) v = v * 60 + (part.toDoubleOrNull()?.takeIf { it >= 0 } ?: return null)
        return Math.round(v * 1000)
    }

    private fun unescape(s: String) = entity.replace(s) { m ->
        when (val n = m.groupValues[1]) {
            "amp" -> "&"; "lt" -> "<"; "gt" -> ">"; "quot" -> "\""; "apos" -> "'"
            else -> runCatching { String(Character.toChars(if (n.startsWith("#x")) n.drop(2).toInt(16) else n.drop(1).toInt())) }.getOrDefault("")
        }
    }

    private class Span(val skip: Boolean, val time: Pair<Long, Long>?) { val text = StringBuilder() }

    /**
     * Better Lyrics answers with TTML, Apple Music's format: a <p begin end> is a line, a <span begin end> inside it a word
     * or a syllable, and the text between two spans is the space between them. Spans with a role (backing voices,
     * translations, romanizations) are left out. A line with no timed spans keeps its line timing.
     */
    fun ttmlToLrc(ttml: String): String = ttmlP.findAll(ttml).mapNotNull { p ->
        val stack = ArrayDeque<Span>()
        val pieces = mutableListOf<Piece>()
        val plain = StringBuilder()
        for (t in ttmlTag.findAll(p.groupValues[2])) {
            val raw = t.groups[5]?.value
            if (raw != null) {
                if (stack.any { it.skip }) continue
                val text = unescape(raw)
                val timed = stack.lastOrNull { it.time != null }
                when {
                    timed != null -> timed.text.append(text)
                    text.isBlank() -> pieces += Piece(0, 0, " ")
                    else -> plain.append(text)
                }
                continue
            }
            val name = t.groupValues[2].lowercase()
            if (name == "br") { pieces += Piece(0, 0, " "); continue }
            if (name != "span" || t.groupValues[4] == "/") continue
            if (t.groupValues[1] == "/") {
                val s = stack.removeLastOrNull()
                if (s != null && !s.skip && s.time != null) pieces += Piece(s.time.first, s.time.second, s.text.toString())
                continue
            }
            val tag = t.groupValues[3]
            val skip = attr(tag, "ttm:role") != null || stack.lastOrNull()?.skip == true
            val time = attr(tag, "begin")?.let(::ttmlTime)?.let { b -> b to maxOf(b, attr(tag, "end")?.let(::ttmlTime) ?: b) }
            stack.addLast(Span(skip, time))
        }
        wordRow(pieces) ?: attr(p.groupValues[1], "begin")?.let(::ttmlTime)?.let { b ->
            plain.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ").takeIf { it.isNotEmpty() }?.let { "[${stamp(b)}]$it" }
        }
    }.joinToString("\n")

    private val noise = Regex("\\(.*?\\)|\\[.*?]|\\s-\\s.*(remaster|version|live|edit|mix).*", RegexOption.IGNORE_CASE)
    private fun clean(s: String) = s.replace(noise, " ").replace(Regex("\\s+"), " ").trim()

    private fun JSONObject.synced() = optString("syncedLyrics").takeIf { it.isNotBlank() && it != "null" }
    private fun JSONObject.plain() = optString("plainLyrics").takeIf { it.isNotBlank() && it != "null" }

    private fun toLyrics(o: JSONObject): Lyrics? {
        val synced = o.synced()?.let(::parseLrc)?.takeIf { it.size >= 2 }
        val plain = o.plain() ?: synced?.joinToString("\n") { it.text } ?: return null
        return Lyrics(plain, "LRCLIB", synced)
    }

    private fun call(url: okhttp3.HttpUrl): String? = Firewall.client.newCall(Request.Builder().url(url).build()).execute().use { r ->
        if (!r.isSuccessful) null else r.body?.string()
    }

    private suspend fun lrclib(song: Song): Lyrics? = withContext(Dispatchers.IO) {
        runCatching {
            val artist = song.artists.firstOrNull()?.name ?: return@runCatching null
            val title = clean(song.title)
            // 1) exact lookup
            val exact = "https://lrclib.net/api/get".toHttpUrl().newBuilder()
                .addQueryParameter("track_name", title).addQueryParameter("artist_name", artist)
                .apply { song.album?.name?.let { addQueryParameter("album_name", it) }; song.duration?.let { addQueryParameter("duration", it.toString()) } }.build()
            call(exact)?.let { toLyrics(JSONObject(it)) }?.takeIf { it.synced != null }?.let { return@runCatching it }
            // 2) fuzzy search; prefer a synced result whose length matches the track
            val search = "https://lrclib.net/api/search".toHttpUrl().newBuilder().addQueryParameter("q", "${artist} ${title}").build()
            val hits = call(search)?.let(::JSONArray)?.let { a -> (0 until a.length()).mapNotNull { a.optJSONObject(it) } }.orEmpty()
            val dur = song.duration
            val best = hits.filter { it.synced() != null && (dur == null || kotlin.math.abs(it.optDouble("duration") - dur) <= 6) }
                .minByOrNull { if (dur == null) 0.0 else kotlin.math.abs(it.optDouble("duration") - dur) }
                ?: hits.firstOrNull { it.plain() != null && (dur == null || kotlin.math.abs(it.optDouble("duration") - dur) <= 6) }
            best?.let(::toLyrics)
        }.getOrNull()
    }

    private val lrcLine = Regex("^((?:\\[\\d+:\\d+(?:[.:]\\d+)?])+)\\s*(.*)$")
    private val stamp = Regex("\\[(\\d+):(\\d+)(?:[.:](\\d+))?]")
    private val wordStamp = Regex("<(\\d+):(\\d+)(?:[.:](\\d+))?>")

    private fun ms(min: String, sec: String, frac: String) =
        min.toLong() * 60_000 + sec.toLong() * 1000 + if (frac.isEmpty()) 0 else (frac + "00").take(3).toInt()

    /**
     * Parses [mm:ss.xx] lines (a line may carry several stamps) into a time-ordered list. Enhanced LRC word stamps
     * (<mm:ss.xx>word) are stripped from the text and kept as word marks for karaoke highlighting.
     */
    fun parseLrc(text: String): List<SyncedLine> = text.lines().flatMap { line ->
        val m = lrcLine.find(line.trim()) ?: return@flatMap emptyList()
        val raw = m.groupValues[2].trim()
        val marks = mutableListOf<Pair<Long, Int>>(); val clean = StringBuilder(); var last = 0
        for (w in wordStamp.findAll(raw)) {
            clean.append(raw, last, w.range.first); last = w.range.last + 1
            val (a, b, c) = w.destructured
            marks += ms(a, b, c) to clean.trimStart().length
        }
        clean.append(raw.substring(last))
        val words = clean.toString().replace(Regex("\\s+"), " ").trim()
        stamp.findAll(m.groupValues[1]).map { s ->
            val (min, sec, frac) = s.destructured
            SyncedLine(ms(min, sec, frac), words, marks.filter { it.second <= words.length })
        }.toList()
    }.sortedBy { it.time }
}
