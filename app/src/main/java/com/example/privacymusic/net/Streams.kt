package com.example.privacymusic.net

import com.example.privacymusic.i18n.T

import com.example.privacymusic.data.AudioQuality
import com.example.privacymusic.data.Settings
import okhttp3.Request as OkRequest
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.localization.ContentCountry
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/**
 * Audio stream resolution via the open-source NewPipe extractor (handles signature / throttling deobfuscation
 * without any Google SDK). All of its traffic goes through [Firewall].
 */
object Streams {
    data class Resolved(val url: String, val mimeType: String, val bitrate: Int, val itag: Int, val expiresAt: Long, val length: Long?)

    private val resolved = ConcurrentHashMap<String, Resolved>()
    @Volatile private var initialized = false

    private object PrivateDownloader : Downloader() {
        override fun execute(request: Request): Response {
            val body = request.dataToSend()?.toRequestBody()
            val builder = OkRequest.Builder().url(request.url()).method(request.httpMethod(), body)
            request.headers().forEach { (name, values) -> builder.removeHeader(name); values.forEach { builder.addHeader(name, it) } }
            Firewall.client.newCall(builder.build()).execute().use { r ->
                if (r.code == 429) throw org.schabi.newpipe.extractor.exceptions.ReCaptchaException("Rate limited", request.url())
                return Response(r.code, r.message, r.headers.toMultimap(), r.body?.string(), r.request.url.toString())
            }
        }
    }

    @Synchronized fun init() {
        if (initialized) return
        NewPipe.init(PrivateDownloader, Localization(Settings.language.value, Settings.region.value), ContentCountry(Settings.region.value))
        initialized = true
    }

    fun invalidate(videoId: String) { resolved.remove(videoId) }

    fun cached(videoId: String): Resolved? = resolved[videoId]?.takeIf { it.expiresAt > System.currentTimeMillis() + 60_000 }

    /**
     * Blocking; call from a background thread. YouTube hands out a stream address that refuses to serve (HTTP 403)
     * now and then — about one in seven. With [verify] the address is tried first (one tiny ranged request past the
     * first megabyte, where a bad one fails) and asked for again if refused; playback itself skips that check to
     * start sooner, and the player's retry policy swaps a refused address mid-song instead (see Playback).
     */
    fun resolve(videoId: String, metered: Boolean, verify: Boolean = false): Resolved {
        cached(videoId)?.let { return it }
        init()
        var last: Exception? = null
        repeat(if (verify) 3 else 1) {
            try {
                val r = extract(videoId, metered)
                if (!verify || usable(r)) return r.also { resolved[videoId] = it }
                last = IOException("YouTube refused the stream (403)")
            } catch (e: org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException) { throw e
            } catch (e: Exception) { last = e }
        }
        throw last ?: IOException("No audio stream for $videoId")
    }

    /** False only when YouTube refuses the address (it then refuses every later part of the file too). */
    private fun usable(r: Resolved): Boolean {
        val len = r.length ?: 4_000_000L
        val at = if (len > 1_300_000) 1_200_000L else len / 2
        val req = OkRequest.Builder().url(r.url).header("Range", "bytes=$at-${at + 1}").build()
        return runCatching { Firewall.client.newCall(req).execute().use { it.code != 403 && it.code != 410 } }.getOrDefault(true)
    }

    /** Resolves (and checks) the songs that will play next, one at a time in the background, so they start at once. */
    private val ahead = java.util.concurrent.Executors.newSingleThreadExecutor { r -> Thread(r, "streams-ahead").apply { isDaemon = true; priority = Thread.MIN_PRIORITY } }
    private val pending = ConcurrentHashMap.newKeySet<String>()
    fun prefetch(videoIds: List<String>, metered: Boolean) {
        for (id in videoIds) {
            if (cached(id) != null || !pending.add(id)) continue
            ahead.execute { try { runCatching { resolve(id, metered, verify = true) } } finally { pending.remove(id) } }
        }
    }

    private fun extract(videoId: String, metered: Boolean): Resolved {
        val extractor = ServiceList.YouTube.getStreamExtractor("https://www.youtube.com/watch?v=${videoId}")
        extractor.fetchPage()
        SongInfo.remember(videoId, extractor)
        val audio = extractor.audioStreams.filter { it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl }
        if (audio.isEmpty()) throw IOException("No audio stream for ${videoId}")
        // Prefer the original audio track (not an auto-dubbed one).
        val original = audio.filter { it.audioTrackType == null || it.audioTrackType == AudioTrackType.ORIGINAL }.ifEmpty { audio }
        val low = when (Settings.audioQuality) { AudioQuality.LOW -> true; AudioQuality.HIGH -> false; AudioQuality.AUTO -> metered }
        val pick: AudioStream = if (low) original.minBy { it.averageBitrate.takeIf { b -> b > 0 } ?: Int.MAX_VALUE }
            else original.maxBy { it.averageBitrate }
        val url = pick.content
        val expire = Regex("[?&]expire=(\\d+)").find(url)?.groupValues?.get(1)?.toLongOrNull()?.times(1000)
            ?: (System.currentTimeMillis() + 3 * 3600_000)
        val length = Regex("[?&]clen=(\\d+)").find(url)?.groupValues?.get(1)?.toLongOrNull()
        return Resolved(url, pick.format?.mimeType ?: "audio/*", pick.averageBitrate, pick.itag, expire, length)
    }
}
