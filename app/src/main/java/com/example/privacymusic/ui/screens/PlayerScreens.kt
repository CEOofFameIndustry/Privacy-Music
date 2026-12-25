package com.example.privacymusic.ui.screens

import androidx.compose.animation.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ThumbDown
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.repeatOnLifecycle
import androidx.media3.common.Player
import coil3.compose.AsyncImage
import com.example.privacymusic.data.*
import com.example.privacymusic.i18n.T
import com.example.privacymusic.net.SongInfo
import com.example.privacymusic.net.YouTubeMusic
import com.example.privacymusic.playback.Downloads
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.AppController
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

@Composable
internal fun rememberProgress(): SongProgress {
    val progress = remember { SongProgress() }
    val owner = androidx.lifecycle.compose.LocalLifecycleOwner.current
    // Only while the app is on the screen: with the phone in a pocket nobody sees the bar.
    LaunchedEffect(owner) {
        owner.lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
            while (isActive) { progress.update(); delay(400) }
        }
    }
    return progress
}

/** Where the song is. Handed around as an object and read only by the bar and the clock themselves: the rest of the
 *  player is not composed again two and a half times a second. */
@Stable
internal class SongProgress {
    var pos by mutableLongStateOf(0L); private set
    var dur by mutableLongStateOf(0L); private set
    val part: Float get() = if (dur > 0) (pos.toFloat() / dur).coerceIn(0f, 1f) else 0f
    init { update() }
    /** The song was just moved there: shown at once, not with the next look at the player. */
    fun jumped(to: Long) { pos = to }
    fun update() {
        pos = Playback.player.currentPosition
        dur = Playback.player.duration.takeIf { it > 0 } ?: ((Playback.current.value?.duration ?: 0) * 1000L)
    }
}

internal fun repeatLabel(mode: Int) = when (mode) { Player.REPEAT_MODE_ALL -> T("Повторювати чергу / плейлист"); Player.REPEAT_MODE_ONE -> T("Повторювати цей трек"); else -> T("Повтор вимкнено") }

internal fun time(ms: Long) = formatDuration((ms / 1000).toInt()).ifEmpty { "0:00" }

/** The queue's rows, each with a key of its own (a song may stand in it twice). */
private fun keyed(queue: List<Song>): List<Pair<String, Song>> {
    val met = HashMap<String, Int>()
    return queue.map { s -> val n = met.merge(s.id, 1, Int::plus)!!; "${s.id}#${n}" to s }
}

@Composable
internal fun QueueView() {
    val app = LocalApp.current
    val queue by Playback.queue.collectAsState()
    val index by Playback.index.collectAsState()
    var rows by remember(queue) { mutableStateOf(keyed(queue)) }
    val now = remember(queue, index) { keyed(queue).getOrNull(index)?.first }
    val list = rememberLazyListState((index - 1).coerceAtLeast(0))
    val order = rememberReorder(list, { rows.map { it.first } }, { a, b -> rows = rows.toMutableList().apply { add(b, removeAt(a)) } }) { a, b -> Playback.move(a, b) }
    val here = remember(rows, now) { rows.indexOfFirst { it.first == now } }
    Column(Modifier.fillMaxSize()) {
        QueueHead()
        LazyColumn(Modifier.weight(1f).softEdges(10.dp, 34.dp), state = list, contentPadding = PaddingValues(top = 4.dp, bottom = 26.dp)) {
            itemsIndexed(rows, key = { _, r -> r.first }) { i, (key, s) ->
                val on = key == now
                val back by animateColorAsState(if (on) Color.White.copy(alpha = .13f) else Color.Transparent, label = "now")
                // What has been played already steps back.
                val past by androidx.compose.animation.core.animateFloatAsState(if (i < here) .5f else 1f, label = "past")
                Row(movable(order, key, 8.dp).clip(RoundedCornerShape(18.dp)).background(back).graphicsLayer { alpha = past }, verticalAlignment = Alignment.CenterVertically) {
                    ItemRow(s, { if (on) Playback.toggle() else Playback.skipTo(i) }, { app.menu = AppController.MenuRequest(s, queueIndex = i) }, Modifier.weight(1f).offset(x = (-8).dp))
                    DragMark(order, key, Modifier.height(56.dp))
                }
            }
            if (rows.isNotEmpty()) item(key = "foot") {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton(Icons.Rounded.PlaylistAdd, T("Зберегти чергу як плейлист"), Modifier.fillMaxWidth()) { app.addToPlaylist = queue }
                    PillButton(Icons.Rounded.ClearAll, T("Очистити наступні"), Modifier.fillMaxWidth()) { Playback.clearUpcoming() }
                }
            }
        }
    }
}

/** What plays from where, and how the queue goes on: shuffled, repeated, continued with similar songs. */
@Composable
private fun QueueHead() {
    val app = LocalApp.current
    val shuffle by Playback.shuffle.collectAsState()
    val repeat by Playback.repeat.collectAsState()
    val autoplay by Settings.autoplay.state.collectAsState()
    val from by Playback.queueTitle.collectAsState()
    @Composable fun round(on: Boolean, icon: ImageVector, label: String, onClick: () -> Unit) {
        val back by animateColorAsState(if (on) Color.White else Color.White.copy(alpha = .13f), label = "back")
        val tint by animateColorAsState(if (on) Color(0xff14141a) else Color.White, label = "tint")
        RoundButton(onClick, Modifier.padding(start = 8.dp).size(42.dp), color = back) { Icon(icon, label, Modifier.size(21.dp), tint = tint) }
    }
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 18.dp, top = 8.dp, bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(T("Далі"), style = title(21))
            if (from != null) Text(T("Відтворення з") + " " + from, Modifier.padding(top = 2.dp), color = Color.White.copy(alpha = .62f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        round(shuffle, Icons.Rounded.Shuffle, T("Перемішати")) { Playback.toggleShuffle(); app.toast(if (!shuffle) T("Перемішування увімкнено") else T("Перемішування вимкнено")) }
        round(repeat != Player.REPEAT_MODE_OFF, if (repeat == Player.REPEAT_MODE_ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat, T("Повтор")) { Playback.cycleRepeat(); app.toast(repeatLabel(Playback.repeat.value)) }
        round(autoplay, Icons.Rounded.AllInclusive, T("Автовідтворення")) { Settings.autoplay.set(!autoplay); app.toast(if (!autoplay) T("Додавати схожі треки, коли черга закінчується") else T("Автовідтворення вимкнено")) }
    }
}

/** YouTube's "2018-07-25T19:12:03-07:00" as a date people write. */
private fun day(iso: String): String = runCatching {
    java.time.LocalDate.parse(iso.take(10)).format(java.time.format.DateTimeFormatter.ofPattern("d MMM yyyy", com.example.privacymusic.i18n.I18n.locale()))
}.getOrDefault(iso)

/** "About the song": views, likes, date, the description and the comments, like YouTube Music. */
@Composable
internal fun AboutView(song: Song) {
    if (song.isLocal) { EmptyState(Icons.Rounded.Info, T("Це файл з телефона — у нього немає сторінки на YouTube."), ""); return }
    val app = LocalApp.current
    var info by remember(song.id) { mutableStateOf<SongInfo.Info?>(null) }
    var comments by remember(song.id) { mutableStateOf<SongInfo.Comments?>(null) }
    var failed by remember(song.id) { mutableStateOf(false) }
    var loadingMore by remember(song.id) { mutableStateOf(false) }
    var descOpen by remember(song.id) { mutableStateOf(false) }
    LaunchedEffect(song.id) {
        try { info = SongInfo.info(song.id) } catch (e: CancellationException) { throw e } catch (_: Exception) { failed = true }
        try { comments = SongInfo.comments(song.id) } catch (e: CancellationException) { throw e } catch (_: Exception) {
            comments = SongInfo.Comments(emptyList(), -1, false, null, null)
        }
    }
    val i = info
    if (i == null) { if (failed) ErrorBox(T("Не вдалося завантажити"), null) else SkeletonAbout(); return }
    LazyColumn(Modifier.fillMaxSize().softEdges(12.dp, 34.dp), contentPadding = PaddingValues(16.dp, 12.dp, 16.dp, 32.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                @Composable fun stat(icon: ImageVector, value: String, label: String) =
                    Column(Modifier.weight(1f).clip(RoundedCornerShape(20.dp)).background(Pal.chip).padding(14.dp)) {
                        Icon(icon, null, Modifier.size(20.dp), tint = Pal.accent)
                        Text(value, Modifier.padding(top = 9.dp), style = title(16), maxLines = 1, overflow = TextOverflow.Ellipsis, autoSize = androidx.compose.foundation.text.TextAutoSize.StepBased(11.sp, 16.sp, .5.sp))
                        Text(label, Modifier.padding(top = 1.dp), color = Dim, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                stat(Icons.Rounded.Visibility, SongInfo.count(i.views), T("переглядів"))
                if (i.likes >= 0) stat(Icons.Rounded.Favorite, SongInfo.count(i.likes), T("лайків"))
                if (i.date.isNotBlank()) stat(Icons.Rounded.CalendarMonth, day(i.date), T("опубліковано"))
            }
        }
        if (i.description.isNotBlank()) item {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Pal.chip).clickable { descOpen = !descOpen }.padding(16.dp)) {
                if (i.channel.isNotBlank()) Text(i.channel, style = title(15))
                Text(i.description, Modifier.padding(top = 5.dp).animateContentSize(glide()), color = Color.White.copy(alpha = .72f), fontSize = 13.5.sp, maxLines = if (descOpen) Int.MAX_VALUE else 5, overflow = TextOverflow.Ellipsis)
                Text(if (descOpen) T("Згорнути") else T("Більше"), Modifier.padding(top = 8.dp), color = Pal.accent, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
            }
        }
        item {
            Text(T("Коментарі") + (comments?.count?.takeIf { it > 0 }?.let { " · " + SongInfo.count(it.toLong()) } ?: ""),
                Modifier.padding(top = 10.dp), style = title(19))
        }
        val c = comments
        if (c == null) item { SkeletonRows(4) }
        else {
            if (c.items.isEmpty()) item { Text(if (c.disabled) T("Коментарі вимкнено.") else T("Коментарів немає або їх вимкнено."), color = Dim) }
            itemsIndexed(c.items) { _, m -> CommentThread(c, m) }
            if (c.hasMore) item {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    if (loadingMore) CircularProgressIndicator(Modifier.padding(vertical = 13.dp).size(24.dp), color = Pal.accent, strokeWidth = 2.5.dp)
                    else PillButton(Icons.Rounded.ExpandMore, T("Показати ще коментарі")) {
                        loadingMore = true
                        app.scope.launch {
                            try { comments = SongInfo.more(c) } catch (e: CancellationException) { throw e } catch (_: Exception) { app.toast(T("Не вдалося завантажити")) }
                            loadingMore = false
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SkeletonAbout() = Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
    Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) { repeat(3) { Box(Modifier.weight(1f).height(92.dp).shine(RoundedCornerShape(20.dp))) } }
    Box(Modifier.fillMaxWidth().height(150.dp).shine(RoundedCornerShape(20.dp)))
}

@Composable
internal fun RelatedView(song: Song, onNavigate: () -> Unit) {
    val app = LocalApp.current
    var page by remember(song.id) { mutableStateOf<Page?>(null) }
    var state by remember(song.id) { mutableStateOf("loading") }
    LaunchedEffect(song.id) {
        if (song.isLocal) { state = "none"; return@LaunchedEffect }
        try {
            val id = YouTubeMusic.next(WatchEndpoint(song.id)).relatedBrowseId
            page = id?.let { YouTubeMusic.browse(it) }
            state = if (page == null) "none" else "ok"
        } catch (e: CancellationException) { throw e } catch (_: Exception) { state = "error" }
    }
    val actions = remember {
        ItemActions({ item, _ -> if (item !is Song) onNavigate(); app.open(item) }, { app.menu = AppController.MenuRequest(it) }, { e, t -> onNavigate(); app.endpoint(e, t) })
    }
    when (state) {
        "loading" -> Column { SkeletonShelf(); SkeletonShelf() }
        "none" -> EmptyState(Icons.Rounded.Explore, T("Немає схожого"), "")
        "error" -> ErrorBox(T("Не вдалося завантажити"), null)
        else -> LazyColumn(Modifier.fillMaxSize().softEdges(12.dp, 34.dp), contentPadding = PaddingValues(bottom = 32.dp)) { page!!.shelves.forEach { shelf -> item { ShelfView(shelf, actions) } } }
    }
}

/** What is changed now and then: the sleep timer, the speed, silence, the equalizer. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
internal fun ExtrasSheet(song: Song, onDismiss: () -> Unit, openEq: () -> Unit) {
    val sleepAt by Playback.sleepAt.collectAsState()
    val endOfSong by Playback.sleepEndOfSong.collectAsState()
    val skipSilence by Settings.skipSilence.state.collectAsState()
    var speed by remember { mutableFloatStateOf(Playback.player.playbackParameters.speed) }
    var minutes by remember { mutableIntStateOf(0) }
    fun pace(x: Float) { speed = x; Playback.setSpeed(x) }
    Sheet(onDismiss) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            @Composable fun card(icon: ImageVector, name: String, value: String, content: @Composable () -> Unit) = Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Pal.chip).padding(16.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(icon, null, Modifier.size(23.dp), tint = Pal.accent)
                    Text(name, Modifier.padding(start = 12.dp).weight(1f), style = title(17))
                    Text(value, color = Color.White.copy(alpha = .7f), fontSize = 14.sp, fontWeight = FontWeight.Medium)
                }
                content()
            }
            val off = sleepAt == null && !endOfSong
            card(Icons.Rounded.Bedtime, T("Таймер сну"), when { endOfSong -> T("Кінець пісні"); sleepAt != null -> T("Зупинка о ") + java.text.SimpleDateFormat("HH:mm").format(java.util.Date(sleepAt!!)); else -> T("Вимкнено") }) {
                FlowRow(Modifier.padding(top = 14.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    listOf(15, 30, 45, 60).forEach { m -> Chip(T("{0} хв", m), sleepAt != null && minutes == m) { minutes = m; Playback.sleep(m) } }
                    Chip(T("Кінець пісні"), endOfSong) { Playback.sleep(-1) }
                    if (!off) Chip(T("Вимкнути таймер"), false) { Playback.sleep(null) }
                }
            }
            card(Icons.Rounded.Speed, T("Швидкість"), "%.2f×".format(speed)) {
                SoftSlider(speed, { pace(Math.round(it * 20) / 20f) }, Modifier.padding(vertical = 4.dp), 0.5f..2f)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { listOf(.75f, 1f, 1.25f, 1.5f).forEach { x -> Chip("%s×".format(if (x % 1f == 0f) "%.0f".format(x) else x.toString()), kotlin.math.abs(speed - x) < .01f) { pace(x) } } }
            }
            Column(Modifier.clip(RoundedCornerShape(24.dp)).background(Pal.chip).padding(vertical = 6.dp)) {
                @Composable fun row(icon: ImageVector, name: String, onClick: () -> Unit, end: @Composable (() -> Unit)? = null) = Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(icon, null, Modifier.size(23.dp), tint = Pal.accent); Text(name, Modifier.padding(start = 12.dp).weight(1f), fontWeight = FontWeight.Medium); end?.invoke()
                }
                row(Icons.Rounded.GraphicEq, T("Пропускати тишу"), { Playback.setSkipSilence(!skipSilence) }) { Knob(skipSilence) { Playback.setSkipSilence(it) } }
                row(Icons.Rounded.Equalizer, T("Еквалайзер"), openEq)
                if (!song.isLocal) row(Icons.Rounded.Sensors, T("Почати радіо з цієї пісні"), { Playback.startRadio(song); onDismiss() })
                if (!song.isLocal) row(Icons.Rounded.Download, T("Завантажити"), { Downloads.download(song); onDismiss() })
            }
        }
    }
}

/**
 * One comment the way YouTube Music shows it: avatar, @name · when, the text, likes and the creator's heart — and its
 * replies, opened in place under it ("N replies"), more of them on request.
 */
@Composable
private fun CommentThread(c: SongInfo.Comments, m: SongInfo.Comment) {
    val app = LocalApp.current
    var open by remember(m) { mutableStateOf(false) }
    var replies by remember(m) { mutableStateOf<SongInfo.Replies?>(null) }
    var loading by remember(m) { mutableStateOf(false) }
    fun load(after: SongInfo.Replies?) {
        loading = true
        app.scope.launch {
            try { replies = SongInfo.replies(c, m, after) } catch (e: CancellationException) { throw e } catch (_: Exception) { app.toast(T("Не вдалося завантажити")) }
            loading = false
        }
    }
    Column {
        CommentRow(m, 34.dp)
        if (m.replies > 0 && m.replyPage != null) {
            Row(Modifier.padding(start = 44.dp, top = 2.dp).clip(RoundedCornerShape(16.dp)).clickable {
                open = !open
                if (open && replies == null && !loading) load(null)
            }.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null, Modifier.size(18.dp), tint = Pal.accent)
                Text(T("Відповідей: {0}", m.replies), color = Pal.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (open) Column(Modifier.padding(start = 44.dp, top = 6.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            replies?.items?.forEach { r -> CommentRow(r, 24.dp) }
            when {
                loading -> CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                replies?.hasMore == true -> Text(T("Показати ще відповіді"), Modifier.clip(RoundedCornerShape(16.dp)).clickable { load(replies) }.padding(8.dp, 4.dp),
                    color = Pal.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun CommentRow(m: SongInfo.Comment, size: androidx.compose.ui.unit.Dp) {
    Row {
        if (m.avatar != null) AsyncImage(m.avatar, null, Modifier.size(size).clip(CircleShape), contentScale = ContentScale.Crop)
        else Box(Modifier.size(size).clip(CircleShape).background(Color.White.copy(alpha = .12f)))
        Column(Modifier.padding(start = 10.dp).weight(1f)) {
            if (m.pinned) Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.PushPin, null, Modifier.size(12.dp), tint = Dim)
                Text(" " + T("Закріплено"), color = Dim, fontSize = 11.sp)
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(m.author, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false)
                    .then(if (m.owner) Modifier.clip(RoundedCornerShape(8.dp)).background(Color.White.copy(alpha = .16f)).padding(horizontal = 6.dp) else Modifier))
                if (m.date.isNotBlank()) Text(" · " + m.date, color = Dim, fontSize = 12.sp, maxLines = 1)
            }
            Text(m.text, Modifier.padding(vertical = 3.dp), fontSize = 14.sp)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.ThumbUp, null, Modifier.size(14.dp), tint = Dim)
                if (m.likes > 0) Text(" " + SongInfo.count(m.likes.toLong()), color = Dim, fontSize = 12.sp)
                Icon(Icons.Outlined.ThumbDown, null, Modifier.padding(start = 14.dp).size(14.dp), tint = Dim)
                if (m.hearted) Icon(Icons.Rounded.Favorite, T("Сподобалося автору"), Modifier.padding(start = 14.dp).size(14.dp), tint = Color(0xFFFF4E6A))
            }
        }
    }
}
