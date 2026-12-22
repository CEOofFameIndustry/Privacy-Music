package com.example.privacymusic.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import com.example.privacymusic.data.Settings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Songs blend into each other (Settings → Playback → crossfade), the same way as in the computer app.
 *
 * The main player keeps the queue, the notification and the media session; it simply moves on to the next song when
 * the blend begins. The last seconds of the song that is ending are played by a second "tail" player (from the disk
 * cache, so no network), which fades out while the new song comes in:
 *  1. ~2.5 s before the blend, the tail opens the same song at the blend's start, paused;
 *  2. just before that moment it starts, and once its sound runs, the two hand over in 50 ms (same music in both);
 *  3. the main player jumps to the next song — it comes in over 0.2 s, so its first beat keeps its punch — while the
 *     tail leaves on an equal-power curve over the whole blend, a little lower once the new song is fully in.
 * Songs of one album join without a blend (if chosen), and nothing blends with "repeat one" or "stop after this song".
 */
@OptIn(UnstableApi::class)
internal object Crossfade {
    private const val PREPARE_MS = 2500L
    /** A paused player needs about this long from play() to sound. */
    private const val START_LATENCY_MS = 45L

    private lateinit var scope: CoroutineScope
    private var tail: ExoPlayer? = null
    private var job: Job? = null
    /** Song index / blend start / blend length the tail was prepared for. */
    private var armedIndex = -1
    private var fadeAt = 0L
    private var fadeMs = 0L
    /** The main player moved on because of the blend (not because the user skipped). */
    private var ownSeek = false

    fun start(scope: CoroutineScope) {
        this.scope = scope
        scope.launch {
            while (isActive) {
                // Nothing to blend while paused: wait for the music instead of waking the phone five times a second.
                if (tail == null && job == null && !Playback.isPlaying.value) Playback.isPlaying.first { it }
                runCatching { tick() }
                delay(if (tail != null && job == null) 20 else 200)
            }
        }
    }

    /** The main player changed songs: fine if the blend did it, otherwise (a skip, a new queue) the blend is off. */
    fun onTransition() {
        if (ownSeek) { ownSeek = false; return }
        cancel()
    }

    /** Stops a blend at once (the tail fades out in a few ms, so nothing clicks). */
    fun cancel() {
        job?.cancel(); job = null
        val t = tail ?: run { restoreMain(); return }
        tail = null; armedIndex = -1
        scope.launch {
            val v = t.volume
            for (i in 1..4) { t.volume = v * (1f - i / 4f); delay(12) }
            t.release()
        }
        restoreMain()
    }

    private fun restoreMain() { if (Playback.player.volume != 1f) Playback.player.volume = 1f }

    private fun tick() {
        val p = Playback.player
        if (job != null) return
        val armed = tail
        if (armed != null) {
            // Prepared and waiting: still the same song and position, still wanted?
            // (A seek back before it, or past it, also calls it off.)
            if (p.currentMediaItemIndex != armedIndex || !p.playWhenReady || p.currentPosition < fadeAt - PREPARE_MS - 1000 || p.currentPosition > fadeAt + 300) { cancel(); return }
            if (p.currentPosition >= fadeAt - START_LATENCY_MS) {
                if (armed.playbackState == Player.STATE_READY) blend(armed) else cancel()
            }
            return
        }
        val secs = Settings.crossfade.value
        if (secs <= 0 || !p.isPlaying || Playback.sleepEndOfSong.value) return
        if (p.repeatMode == Player.REPEAT_MODE_ONE || !p.hasNextMediaItem()) return
        val dur = p.duration
        if (dur == C.TIME_UNSET || dur <= 0) return
        val cur = Playback.songAt(p.currentMediaItemIndex)
        val next = Playback.songAt(p.nextMediaItemIndex)
        if (Settings.albumGapless.value && cur?.album?.id != null && cur.album.id == next?.album?.id) return
        // Never longer than half of either song.
        var ms = secs * 1000L
        ms = minOf(ms, dur / 2)
        next?.duration?.takeIf { it > 0 }?.let { ms = minOf(ms, it * 500L) }
        if (ms < 1000) return
        val left = dur - p.currentPosition
        if (left > ms + PREPARE_MS || left < ms - 200) return
        val item = p.currentMediaItem ?: return
        armedIndex = p.currentMediaItemIndex
        fadeMs = ms
        fadeAt = dur - ms
        tail = Playback.tailPlayer().apply {
            volume = 0f
            skipSilenceEnabled = false
            setMediaItem(item, fadeAt)
            playWhenReady = false
            prepare()
        }
    }

    private fun blend(t: ExoPlayer) {
        val p = Playback.player
        job = scope.launch {
            t.play()
            // Wait until the tail actually sounds (its clock moves), at most 400 ms.
            val t0 = System.nanoTime()
            while (t.currentPosition <= fadeAt + 5 && System.nanoTime() - t0 < 400_000_000L) delay(8)
            if (t.currentPosition <= fadeAt + 5) { job = null; cancel(); return@launch }
            // Hand over: the same music in both for 50 ms.
            for (i in 1..5) { val k = i / 5f; t.volume = k; p.volume = 1f - k; delay(10) }
            ownSeek = true
            Playback.markAutomatic()
            p.seekToNextMediaItem()
            if (!p.playWhenReady) p.play()
            // The blend: time counts only while playing (a pause holds both).
            var elapsed = 0L
            var last = System.nanoTime()
            while (isActive && elapsed < fadeMs) {
                delay(16)
                val now = System.nanoTime()
                if (p.playWhenReady) {
                    if (!t.playWhenReady) t.play()
                    elapsed += (now - last) / 1_000_000
                } else if (t.playWhenReady) t.pause()
                last = now
                val k = (elapsed.toFloat() / fadeMs).coerceIn(0f, 1f)
                val attack = (elapsed / 200f).coerceIn(0f, 1f)
                p.volume = sin(attack * PI.toFloat() / 2)
                t.volume = cos(k * PI.toFloat() / 2) * (1f - 0.3f * attack)
            }
            p.volume = 1f
            tail = null; armedIndex = -1; job = null
            t.release()
        }
    }
}
