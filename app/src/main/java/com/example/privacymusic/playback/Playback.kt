package com.example.privacymusic.playback

import com.example.privacymusic.i18n.T

import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.net.Uri
import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.*
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.*
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.example.privacymusic.data.*
import com.example.privacymusic.net.Firewall
import com.example.privacymusic.net.Parser
import com.example.privacymusic.net.Streams
import com.example.privacymusic.net.YouTubeMusic
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** Where the current queue came from, so it can keep growing like YouTube Music's endless radio. */
data class QueueSource(val endpoint: WatchEndpoint, val continuation: String?, val title: String? = null)

@OptIn(UnstableApi::class)
object Playback {
    private lateinit var app: Context
    lateinit var player: ExoPlayer; private set
    lateinit var cache: SimpleCache; private set
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val songs = HashMap<String, Song>()
    private var source: QueueSource? = null
    private var extending: Job? = null
    private var controllerFuture: com.google.common.util.concurrent.ListenableFuture<MediaController>? = null

    val current = MutableStateFlow<Song?>(null)
    val isPlaying = MutableStateFlow(false)
    val buffering = MutableStateFlow(false)
    val queue = MutableStateFlow<List<Song>>(emptyList())
    val index = MutableStateFlow(-1)
    val shuffle = MutableStateFlow(false)
    val repeat = MutableStateFlow(Player.REPEAT_MODE_OFF)
    val error = MutableStateFlow<String?>(null)
    /** The song that failed when the user chose it: it stays (no jump to another song) and can be tried again. */
    val failed = MutableStateFlow<String?>(null)
    /** The current song was chosen by the user (tapped, skipped to), not reached by the queue moving on by itself. */
    @Volatile private var userPicked = false
    internal fun markAutomatic() { userPicked = false }
    val queueTitle = MutableStateFlow<String?>(null)
    private val _sleepAt = MutableStateFlow<Long?>(null)
    val sleepAt = _sleepAt.asStateFlow()
    val sleepEndOfSong = MutableStateFlow(false)
    private var sleepJob: Job? = null
    private var recordedFor: String? = null
    private val retries = HashMap<String, Int>()

    fun init(context: Context) {
        app = context.applicationContext
        // Read while the player is being made (both take a moment), so the app opens sooner.
        val saved = scope.async(Dispatchers.IO) { readQueue() }
        cache = SimpleCache(File(app.cacheDir, "audio"), LeastRecentlyUsedCacheEvictor(Settings.cacheMb.value * 1024L * 1024L), StandaloneDatabaseProvider(app))
        Eq.init()
        // The app's own equalizer sits in the audio chain (works on every phone, heard at once).
        player = ExoPlayer.Builder(app, renderersFactory())
            .setMediaSourceFactory(mediaSourceFactory())
            // Start as soon as ~1 s is buffered (the default waits for 2.5 s), keep up to a minute ahead.
            .setLoadControl(androidx.media3.exoplayer.DefaultLoadControl.Builder().setBufferDurationsMs(20_000, 60_000, 900, 2_000).build())
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .setSeekBackIncrementMs(10_000).setSeekForwardIncrementMs(10_000)
            .build()
        player.skipSilenceEnabled = Settings.skipSilence.value
        player.addListener(listener)
        // Save listening progress periodically so statistics survive the process being killed mid-song.
        scope.launch { while (isActive) { delay(30_000); if (player.isPlaying) { tick(); persist(session, final = false) } } }
        runBlocking { saved.await() }?.let(::restoreQueue)
        // Each song can have its own equalizer setting.
        scope.launch { current.collect { Eq.forSong(it?.id) } }
        Crossfade.start(scope)
    }

    private fun renderersFactory() = object : androidx.media3.exoplayer.DefaultRenderersFactory(app) {
        override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): androidx.media3.exoplayer.audio.AudioSink =
            androidx.media3.exoplayer.audio.DefaultAudioSink.Builder(context)
                .setEnableFloatOutput(enableFloatOutput)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .setAudioProcessors(arrayOf(EqProcessor()))
                .build()
    }

    private fun mediaSourceFactory() = DefaultMediaSourceFactory(dataSourceFactory()).setLoadErrorHandlingPolicy(StreamRetryPolicy())

    /**
     * A second, silent-to-the-system player for the end of the previous song during a crossfade (see [Crossfade]):
     * same sources, cache and equalizer, but it never takes audio focus or a media session.
     */
    internal fun tailPlayer(): ExoPlayer = ExoPlayer.Builder(app, renderersFactory())
        .setMediaSourceFactory(mediaSourceFactory())
        .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), false)
        .build()

    /**
     * YouTube sometimes hands out a stream address that refuses to serve (HTTP 403 — at once, or after the first
     * megabyte). Instead of failing the song, the address is forgotten and the load retried: the next attempt asks
     * for a fresh one and carries on from the same byte, so playback doesn't even stop.
     */
    private class StreamRetryPolicy : androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy() {
        override fun getRetryDelayMsFor(info: androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo): Long {
            var e: Throwable? = info.exception
            while (e != null && e !is HttpDataSource.InvalidResponseCodeException) e = e.cause
            val code = (e as? HttpDataSource.InvalidResponseCodeException)?.responseCode
            if (code != null && code in 400..499) {
                (info.loadEventInfo.dataSpec.key ?: info.loadEventInfo.dataSpec.uri.host)?.let { Streams.invalidate(it) }
                return if (info.errorCount <= 4) 250L * info.errorCount else C.TIME_UNSET
            }
            return super.getRetryDelayMsFor(info)
        }
        override fun getMinimumLoadableRetryCount(dataType: Int) = 5
    }

    /** Next songs in the queue get their stream addresses (checked) in the background, so they start at once. */
    private fun prefetchNext() {
        val i = player.currentMediaItemIndex
        if (i < 0 || Settings.offline.value) return
        val ids = (i + 1..minOf(i + 2, player.mediaItemCount - 1)).map { player.getMediaItemAt(it).mediaId }
            .filter { id -> !id.startsWith("content:") && !id.startsWith("file:") && songs[id]?.isLocal != true }
        if (ids.isEmpty()) return
        val m = metered()
        scope.launch(Dispatchers.IO) {
            // Downloaded or fully cached songs need no address.
            Streams.prefetch(ids.filter { id -> Library.downloadPath(id) == null &&
                !(ContentMetadata.getContentLength(cache.getContentMetadata(id)).let { it > 0 && cache.isCached(id, 0, it) }) }, m)
        }
    }

    /** Binding a controller starts [PlaybackService] (notification, lock screen, headset buttons). */
    fun connect(context: Context) {
        if (controllerFuture != null) return
        controllerFuture = MediaController.Builder(context, SessionToken(context, ComponentName(context, PlaybackService::class.java))).buildAsync()
    }
    fun disconnect() { controllerFuture?.let { MediaController.releaseFuture(it) }; controllerFuture = null }

    // ---------- data source: downloaded file > disk cache > freshly resolved stream ----------
    /**
     * Mobile data (or a hotspot) → "Auto" quality picks the smaller stream. A VPN counts as metered on Android unless
     * its app says otherwise, which made Wi‑Fi under a VPN play the lowest quality (it sounded noisy): with a VPN on,
     * the network under it decides.
     */
    @Suppress("DEPRECATION")
    private fun metered(): Boolean {
        val cm = app.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) } ?: return cm.isActiveNetworkMetered
        if (!caps.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN)) return cm.isActiveNetworkMetered
        val under = cm.allNetworks.mapNotNull { cm.getNetworkCapabilities(it) }
            .filter { !it.hasTransport(android.net.NetworkCapabilities.TRANSPORT_VPN) && it.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) }
        return under.isEmpty() || under.none { it.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED) }
    }

    private fun dataSourceFactory(): DataSource.Factory {
        val remote = CacheDataSource.Factory().setCache(cache)
            .setUpstreamDataSourceFactory(OkHttpDataSource.Factory(Firewall.client))
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        val local = DefaultDataSource.Factory(app)
        val switching = DataSource.Factory { SwitchingDataSource(local.createDataSource(), remote.createDataSource()) }
        return ResolvingDataSource.Factory(switching) { spec ->
            if (spec.uri.scheme != "ytm") return@Factory spec
            val id = spec.uri.host ?: return@Factory spec
            Library.downloadPath(id)?.let { path -> if (File(path).exists()) return@Factory spec.withUri(Uri.fromFile(File(path))) }
            val length = ContentMetadata.getContentLength(cache.getContentMetadata(id))
            if (length > 0 && cache.isCached(id, spec.position, if (spec.length == C.LENGTH_UNSET.toLong()) length - spec.position else spec.length))
                return@Factory spec.buildUpon().setKey(id).build()
            // Any failure here (YouTube's page changed, a timeout) is an IOException for the player: it retries.
            val stream = try { Streams.resolve(id, metered()) } catch (e: java.io.IOException) { throw e } catch (e: Exception) { throw java.io.IOException(e) }
            spec.buildUpon().setUri(stream.url.toUri()).setKey(id).build()
        }
    }

    private class SwitchingDataSource(private val local: DataSource, private val remote: DataSource) : DataSource {
        private var active: DataSource? = null
        override fun addTransferListener(transferListener: TransferListener) { local.addTransferListener(transferListener); remote.addTransferListener(transferListener) }
        override fun open(dataSpec: DataSpec): Long {
            val target = if (dataSpec.uri.scheme in setOf("file", "content", "android.resource")) local else remote
            active = target
            return target.open(dataSpec)
        }
        override fun read(buffer: ByteArray, offset: Int, length: Int) = active!!.read(buffer, offset, length)
        override fun getUri() = active?.uri
        override fun getResponseHeaders() = active?.responseHeaders ?: emptyMap()
        override fun close() { try { active?.close() } finally { active = null } }
    }

    private fun mediaItem(song: Song): MediaItem {
        songs[song.id] = song
        val meta = MediaMetadata.Builder().setTitle(song.title).setArtist(song.artistText).setAlbumTitle(song.album?.name)
            .setArtworkUri(Parser.resize(song.thumbnail, 544)?.toUri())
            .setIsPlayable(true).setIsBrowsable(false).setMediaType(MediaMetadata.MEDIA_TYPE_MUSIC).build()
        val uri = if (song.isLocal) song.id.toUri() else "ytm://${song.id}".toUri()
        return MediaItem.Builder().setMediaId(song.id).setUri(uri).setCustomCacheKey(song.id).setMediaMetadata(meta).build()
    }

    internal fun songAt(index: Int): Song? = if (index in 0 until player.mediaItemCount) songOf(player.getMediaItemAt(index)) else null

    private fun songOf(item: MediaItem?): Song? = item?.let { songs[it.mediaId] }

    // ---------- queue control ----------
    fun playQueue(list: List<Song>, start: Int = 0, from: QueueSource? = null, title: String? = null, shuffled: Boolean = false) {
        if (list.isEmpty()) return
        userPicked = true; failed.value = null
        source = from
        queueTitle.value = title ?: from?.title
        error.value = null
        player.shuffleModeEnabled = false
        // Shuffle physically reorders the queue (like YouTube Music / Spotify), so "Up next" shows the real order.
        originalOrder = if (shuffled) list.map { it.id } else null
        shuffle.value = shuffled
        val ordered = if (shuffled) list.shuffled() else list
        player.setMediaItems(ordered.map(::mediaItem), if (shuffled) 0 else start.coerceIn(list.indices), 0)
        player.prepare(); player.play()
        sync()
    }

    /** Continues a queue that was playing on another device (hand-off): same song, same position. */
    fun playQueueAt(list: List<Song>, index: Int, positionMs: Long, title: String?, play: Boolean) {
        if (list.isEmpty()) return
        userPicked = true; failed.value = null
        source = null
        queueTitle.value = title
        error.value = null
        player.shuffleModeEnabled = false
        originalOrder = null
        shuffle.value = false
        player.setMediaItems(list.map(::mediaItem), index.coerceIn(list.indices), positionMs.coerceAtLeast(0))
        player.prepare()
        if (play) player.play()
        sync()
    }

    /** Tapping a song in YouTube Music starts it plus its radio ("Далі"). */
    fun playSong(song: Song, title: String? = null) {
        if (song.isLocal) { playQueue(listOf(song)); return }
        playQueue(listOf(song), 0, QueueSource(WatchEndpoint(song.id, "RDAMVM${song.id}"), null), title ?: T("Радіо: {0}", song.title))
        loadRadio(WatchEndpoint(song.id, "RDAMVM${song.id}"), keepFirst = true)
    }

    fun playEndpoint(endpoint: WatchEndpoint, title: String? = null, shuffled: Boolean = false) {
        scope.launch {
            try {
                val q = YouTubeMusic.next(endpoint)
                if (q.songs.isEmpty()) { error.value = T("Чергу не вдалося завантажити"); return@launch }
                val start = q.currentIndex.coerceAtLeast(0)
                playQueue(q.songs, start, QueueSource(endpoint.copy(playlistId = q.playlistId ?: endpoint.playlistId), q.continuation, title), title, shuffled)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error.value = T("Немає з'єднання з YouTube Music") }
        }
    }

    fun startRadio(song: Song) = playEndpoint(WatchEndpoint(song.id, "RDAMVM${song.id}"), T("Радіо: {0}", song.title))

    private fun loadRadio(endpoint: WatchEndpoint, keepFirst: Boolean) {
        extending?.cancel()
        extending = scope.launch {
            try {
                val q = YouTubeMusic.next(endpoint)
                val existing = (0 until player.mediaItemCount).map { player.getMediaItemAt(it).mediaId }.toSet()
                val add = q.songs.filter { it.id !in existing && !Library.isDisliked(it.id) }
                if (keepFirst && player.mediaItemCount > 0) player.addMediaItems(add.map(::mediaItem))
                source = QueueSource(endpoint.copy(playlistId = q.playlistId ?: endpoint.playlistId), q.continuation, source?.title)
                sync()
            } catch (e: CancellationException) { throw e } catch (_: Exception) { }
        }
    }

    private fun maybeExtend() {
        if (extending?.isActive == true || player.mediaItemCount == 0) return
        if (player.currentMediaItemIndex < player.mediaItemCount - 3 || player.repeatMode != Player.REPEAT_MODE_OFF) return
        val src = source
        extending = scope.launch {
            try {
                val more = when {
                    src?.continuation != null -> YouTubeMusic.next(src.endpoint, src.continuation).also { source = src.copy(continuation = it.continuation) }.songs
                    Settings.autoplay.value -> {
                        val last = songOf(player.getMediaItemAt(player.mediaItemCount - 1)) ?: return@launch
                        if (last.isLocal) return@launch
                        val ep = WatchEndpoint(last.id, "RDAMVM${last.id}")
                        YouTubeMusic.next(ep).also { source = QueueSource(ep, it.continuation, src?.title) }.songs
                    }
                    else -> emptyList()
                }
                val existing = (0 until player.mediaItemCount).map { player.getMediaItemAt(it).mediaId }.toSet()
                val add = more.filter { it.id !in existing && !Library.isDisliked(it.id) }
                if (add.isNotEmpty()) player.addMediaItems(add.map(::mediaItem))
                sync()
            } catch (e: CancellationException) { throw e } catch (_: Exception) { }
        }
    }

    fun playNext(list: List<Song>) {
        if (player.mediaItemCount == 0) { playQueue(list); return }
        player.addMediaItems(player.currentMediaItemIndex + 1, list.map(::mediaItem)); sync()
    }
    fun addToQueue(list: List<Song>) {
        if (player.mediaItemCount == 0) { playQueue(list); return }
        player.addMediaItems(list.map(::mediaItem)); sync()
    }
    fun removeAt(i: Int) { if (i in 0 until player.mediaItemCount) { player.removeMediaItem(i); sync() } }
    fun move(from: Int, to: Int) { if (from in 0 until player.mediaItemCount && to in 0 until player.mediaItemCount) { player.moveMediaItem(from, to); sync() } }
    fun skipTo(i: Int) { if (i in 0 until player.mediaItemCount) { userPicked = true; failed.value = null; player.seekToDefaultPosition(i); player.prepare(); player.play() } }
    /** Removes everything after the current track (YouTube Music's "Clear queue"). */
    fun clearUpcoming() {
        val i = player.currentMediaItemIndex
        if (i >= 0 && i < player.mediaItemCount - 1) player.removeMediaItems(i + 1, player.mediaItemCount)
        source = null; sync()
    }
    fun clearQueue() { player.clearMediaItems(); source = null; sync() }

    fun toggle() {
        if (player.playbackState == Player.STATE_IDLE) player.prepare()
        if (player.playbackState == Player.STATE_ENDED) player.seekToDefaultPosition(0)
        player.playWhenReady = !player.playWhenReady
    }
    fun next() { userPicked = true; failed.value = null; player.seekToNext(); if (player.playbackState == Player.STATE_IDLE) player.prepare() }
    fun previous() { userPicked = true; failed.value = null; if (player.currentPosition > 3000) player.seekTo(0) else player.seekToPrevious(); if (player.playbackState == Player.STATE_IDLE) player.prepare() }

    /** "Try again" for the song that failed: a fresh stream address, from where it stopped. */
    fun retryFailed() {
        val id = failed.value ?: return
        failed.value = null; error.value = null
        retries.remove(id); Streams.invalidate(id)
        val i = (0 until player.mediaItemCount).firstOrNull { player.getMediaItemAt(it).mediaId == id } ?: return
        userPicked = true
        if (i != player.currentMediaItemIndex) player.seekToDefaultPosition(i)
        player.prepare(); player.play()
    }
    fun seek(ms: Long) = player.seekTo(ms)
    /** Song ids in their original order while shuffle is on (to restore it when shuffle is turned off). */
    private var originalOrder: List<String>? = null

    fun toggleShuffle() = setShuffle(!shuffle.value)

    fun setShuffle(on: Boolean) {
        val count = player.mediaItemCount
        val ids = (0 until count).map { player.getMediaItemAt(it).mediaId }
        if (on) {
            val cur = player.currentMediaItemIndex.coerceAtLeast(0)
            originalOrder = ids
            // Already played + current stay put; everything after the current song is shuffled.
            if (count > 0) reorder(ids.take(cur + 1) + ids.drop(cur + 1).shuffled())
        } else {
            val orig = originalOrder
            if (orig != null) {
                val pool = ids.toMutableList()
                val target = orig.mapNotNull { id -> if (pool.remove(id)) id else null } + pool // songs added later go to the end
                reorder(target)
            }
            originalOrder = null
        }
        shuffle.value = on
        sync()
    }

    /** Moves items into [target] order (ids may repeat) without interrupting the song that's playing. */
    private fun reorder(target: List<String>) {
        for (t in target.indices) {
            val from = (t until player.mediaItemCount).firstOrNull { player.getMediaItemAt(it).mediaId == target[t] } ?: continue
            if (from != t) player.moveMediaItem(from, t)
        }
    }
    fun cycleRepeat() {
        player.repeatMode = when (player.repeatMode) { Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL; Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE; else -> Player.REPEAT_MODE_OFF }
        sync()
    }
    fun setSpeed(speed: Float) { player.playbackParameters = PlaybackParameters(speed, player.playbackParameters.pitch) }
    fun setSkipSilence(on: Boolean) { Settings.skipSilence.set(on); player.skipSilenceEnabled = on }

    fun sleep(minutes: Int?) {
        sleepJob?.cancel(); _sleepAt.value = null; sleepEndOfSong.value = false
        if (minutes == null) return
        if (minutes == -1) { sleepEndOfSong.value = true; return }
        val at = System.currentTimeMillis() + minutes * 60_000L
        _sleepAt.value = at
        sleepJob = scope.launch { delay(minutes * 60_000L); player.pause(); _sleepAt.value = null }
    }

    // ---------- state ----------
    private fun sync() {
        val count = player.mediaItemCount
        queue.value = (0 until count).mapNotNull { songOf(player.getMediaItemAt(it)) }
        index.value = player.currentMediaItemIndex
        current.value = songOf(player.currentMediaItem)
        repeat.value = player.repeatMode
        isPlaying.value = player.isPlaying
        saveQueueSoon()
    }

    // ---------- on-device listening statistics ----------
    private class Session(val song: Song, val startedAt: Long) { var row = -1L; var listened = 0L; var since = 0L }
    private var session: Session? = null
    private val statsIo = Dispatchers.IO.limitedParallelism(1)

    private fun tick() {
        val s = session ?: return
        if (s.since > 0) { val now = android.os.SystemClock.elapsedRealtime(); s.listened += now - s.since; s.since = if (player.isPlaying) now else 0 }
    }

    private fun persist(s: Session?, final: Boolean) {
        if (s == null || !Settings.stats.value || s.listened < 5_000) return
        val listened = s.listened
        val duration = (s.song.duration ?: 0) * 1000L
        val skipped = final && listened < 30_000 && (duration == 0L || listened < duration - 10_000)
        scope.launch(statsIo) {
            if (s.row < 0) s.row = Library.startPlay(s.song, s.startedAt)
            Library.updatePlay(s.row, listened, skipped)
        }
    }

    private fun newSession() {
        val song = current.value ?: run { session = null; return }
        session = Session(song, System.currentTimeMillis()).also { if (player.isPlaying) it.since = android.os.SystemClock.elapsedRealtime() }
    }

    private val listener = object : Player.Listener {
        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            if (sleepEndOfSong.value && reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) { player.pause(); sleepEndOfSong.value = false }
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) userPicked = false
            error.value = null
            tick(); persist(session, final = true)
            retries.clear()
            sync(); maybeExtend(); prefetchNext()
            newSession()
            Crossfade.onTransition()
        }
        override fun onTimelineChanged(timeline: Timeline, reason: Int) { sync(); prefetchNext() }
        override fun onIsPlayingChanged(playing: Boolean) {
            isPlaying.value = playing
            tick()
            if (playing) {
                if (session?.song?.id != current.value?.id) newSession()
                session?.since = android.os.SystemClock.elapsedRealtime()
            } else persist(session, final = false)
            val song = current.value
            if (playing && song != null && recordedFor != "${song.id}@${player.currentMediaItemIndex}") {
                recordedFor = "${song.id}@${player.currentMediaItemIndex}"
                scope.launch(Dispatchers.IO) { Library.recordPlay(song) }
            }
            if (!playing) saveQueueSoon()
        }
        override fun onPlaybackStateChanged(state: Int) { buffering.value = state == Player.STATE_BUFFERING }
        // The notification / headset / car can ask for shuffle: do it the same "real reorder" way.
        override fun onShuffleModeEnabledChanged(enabled: Boolean) {
            if (enabled) { player.shuffleModeEnabled = false; if (!shuffle.value) setShuffle(true) }
        }
        override fun onRepeatModeChanged(mode: Int) = sync()
        override fun onPlayerError(e: PlaybackException) {
            Diag.log("Відтворення: ${e.errorCodeName} ${e.cause?.javaClass?.simpleName.orEmpty()}")
            val id = player.currentMediaItem?.mediaId
            Crossfade.cancel()
            if (id != null && (retries[id] ?: 0) < 2 && !songs[id].let { it?.isLocal == true }) {
                // Stream URLs expire / get refused now and then: ask for a fresh one (twice at most) and go on.
                retries[id] = (retries[id] ?: 0) + 1
                Streams.invalidate(id)
                player.prepare(); player.play()
                return
            }
            val title = songOf(player.currentMediaItem)?.title.orEmpty()
            error.value = T("Не вдалося відтворити «{0}»", title) + ". " + reason(e)
            // A song the user chose stays, with "Try again": the player never jumps to a song nobody picked. Only when
            // the queue reached it by itself (nobody is looking), it moves on to the next one.
            if (userPicked || !player.hasNextMediaItem()) { failed.value = id; return }
            scope.launch { delay(1500); player.seekToNext(); player.prepare(); player.play() }
        }
    }

    /** Why a song can't be played, in plain words (from the extractor's or the network's error). */
    private fun reason(e: PlaybackException): String {
        val chain = generateSequence(e as Throwable) { it.cause }.take(12).toList()
        fun has(name: String) = chain.any { it.javaClass.simpleName == name }
        return when {
            has("SignInConfirmNotBotException") || has("ReCaptchaException") ->
                T("YouTube просить підтвердити, що ви не бот. Так буває з VPN: спробуйте інший сервер VPN або вимкніть його.")
            has("AgeRestrictedContentException") -> T("YouTube віддає цю пісню лише після входу в акаунт (вікове обмеження). Без акаунта її не отримати.")
            has("GeographicRestrictionException") || has("UnsupportedContentInCountryException") -> T("Ця пісня недоступна у вашій країні.")
            has("PrivateContentException") || has("ContentNotAvailableException") || has("PaidContentException") || has("YoutubeMusicPremiumContentException") ->
                T("YouTube прибрав цю пісню або обмежив до неї доступ.")
            e.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED || e.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ||
                chain.any { it is java.net.UnknownHostException || it is java.net.ConnectException || it is java.net.SocketTimeoutException } ->
                T("Немає з'єднання з YouTube. Перевірте інтернет.")
            else -> T("YouTube зараз не віддає цю пісню.")
        }
    }

    // ---------- queue persistence (local file only) ----------
    private var saveJob: Job? = null
    private fun saveQueueSoon() {
        saveJob?.cancel()
        saveJob = scope.launch {
            delay(1500)
            val file = File(app.filesDir, "queue.json")
            if (!Settings.persistQueue.value) { file.delete(); return@launch }
            val json = JSONObject().put("index", player.currentMediaItemIndex).put("position", player.currentPosition)
                .put("title", queueTitle.value)
            val list = queue.value.take(300)
            withContext(Dispatchers.IO) { runCatching { file.writeText(json.put("songs", JSONArray().apply { list.forEach { put(it.toJson()) } }).toString()) } }
        }
    }

    private fun readQueue(): Pair<JSONObject, List<Song>>? = runCatching {
        if (!Settings.persistQueue.value) return null
        val json = JSONObject(File(app.filesDir, "queue.json").readText())
        json to json.getJSONArray("songs").let { a -> (0 until a.length()).map { Song.fromJson(a.getJSONObject(it)) } }
    }.getOrNull()

    private fun restoreQueue(saved: Pair<JSONObject, List<Song>>) {
        val (json, list) = saved
        if (list.isEmpty()) return
        queueTitle.value = json.optString("title").takeUnless { it.isEmpty() || it == "null" }
        // Not prepared on purpose: nothing is requested from YouTube until the user presses play.
        player.setMediaItems(list.map(::mediaItem), json.optInt("index").coerceIn(list.indices), json.optLong("position"))
        sync()
    }

    fun forgetQueueFile() { File(app.filesDir, "queue.json").delete() }
}
