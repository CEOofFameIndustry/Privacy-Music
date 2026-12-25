package com.example.privacymusic.ui.screens

import android.view.accessibility.AccessibilityManager
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.*
import com.example.privacymusic.i18n.T
import com.example.privacymusic.net.LyricsRepo
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.isActive
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.sin

@Composable
private fun rememberPosition(): State<Long> = produceState(Playback.player.currentPosition) {
    // A smooth playback clock for lyrics. The player's own position jitters by tens of ms from frame to frame
    // (and is extrapolated between audio timestamps), which made the fill stutter. This clock advances by the real
    // frame time and is gently steered toward the player (never jumps, never runs backwards); only a real seek or
    // a big drift snaps it.
    var clock = Playback.player.currentPosition.toDouble()
    var last = 0L
    while (isActive) withFrameNanos { now ->
        val p = Playback.player
        val reported = p.currentPosition.toDouble()
        if (!p.isPlaying || last == 0L) { clock = reported; last = now; value = reported.toLong(); return@withFrameNanos }
        val dt = (now - last) / 1_000_000.0 * p.playbackParameters.speed
        last = now
        clock += dt
        val err = reported - clock
        clock = if (abs(err) > 600) reported else clock + (err * 0.06).coerceAtLeast(-dt * 0.5)
        value = clock.toLong()
    }
}

/** The lyrics: the line being sung is bright, the others wait dimmed; tap a line to jump to it. */
@Composable
internal fun LyricsPane(song: Song) {
    val lrclib by Settings.lrclib.state.collectAsState()
    val wordLyrics by Settings.wordLyrics.state.collectAsState()
    val hintHidden by Settings.lrclibHintHidden.state.collectAsState()
    // Every source that has the song's lyrics, best first; the one shown can be switched.
    var all by remember(song.id, lrclib, wordLyrics) { mutableStateOf<List<Lyrics>>(emptyList()) }
    var pick by remember(song.id, lrclib, wordLyrics) { mutableIntStateOf(0) }
    var state by remember(song.id, lrclib, wordLyrics) { mutableStateOf("loading") }
    LaunchedEffect(song.id, lrclib, wordLyrics) {
        try { all = LyricsRepo.all(song); state = if (all.isEmpty()) "none" else "ok" }
        catch (e: CancellationException) { throw e } catch (_: Exception) { state = "error" }
    }
    val at = pick.coerceIn(0, (all.size - 1).coerceAtLeast(0))
    val l = all.getOrNull(at)
    val synced = l?.synced
    Column(Modifier.fillMaxSize()) {
        // One tap to get live lyrics: it's opt-in because it needs one request to lrclib.net.
        AnimatedVisibility(!lrclib && !wordLyrics && !hintHidden && !song.isLocal && state != "loading" && synced == null, enter = expandVertically(glide()) + fadeIn(), exit = shrinkVertically(glide()) + fadeOut(tween(120))) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp).drop(RoundedCornerShape(22.dp)).padding(18.dp)) {
                Text(T("Текст у такт музиці"), style = title(17))
                Text(T("Щоб рядки підсвічувалися в момент виконання, як у Spotify, потрібен запит до відкритої бази LRCLIB (lrclib.net): ") +
                    T("надсилаються лише назва, виконавець і тривалість — без акаунта й ідентифікаторів."), Modifier.padding(top = 6.dp, bottom = 14.dp), color = Dim, fontSize = 13.sp)
                PillButton(Icons.Rounded.Lyrics, T("Увімкнути синхронізацію"), Modifier.fillMaxWidth(), main = true) { LyricsRepo.clear(); Settings.lrclib.set(true) }
                // Closed once = never shown again (it can still be turned on in Settings → Privacy).
                Text(T("Більше не показувати"), Modifier.align(Alignment.CenterHorizontally).padding(top = 12.dp).press { Settings.lrclibHintHidden.set(true) }, color = Dim, fontSize = 14.sp)
            }
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            when {
                state == "loading" -> SkeletonLyrics()
                state == "none" -> EmptyState(Icons.Rounded.Lyrics, T("Текст недоступний"), if (song.isLocal) T("Для локальних файлів текст не завантажується.") else T("Для цієї пісні немає тексту."))
                state == "error" -> ErrorBox(T("Не вдалося завантажити текст"), null)
                synced != null -> key(song.id, at) { SyncedLyrics(synced, all, at) { pick = it } }
                else -> PlainLyrics(l!!, all, at) { pick = it }
            }
        }
    }
}

/** Where the lyrics come from; tapped, the other sources that have this song, to show one of them instead. */
@Composable
private fun LyricsSource(all: List<Lyrics>, at: Int, modifier: Modifier = Modifier, onPick: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val many = all.size > 1
    Box(modifier) {
        Row(Modifier.height(34.dp).press(.95f, many) { open = true }.clip(CircleShape).background(if (many) Color.White.copy(alpha = .12f) else Color.Transparent).padding(start = 14.dp, end = if (many) 8.dp else 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(T("Текст: {0}", all[at].source) + " · " + lyricsTiming(all[at]), Modifier.weight(1f, fill = false), color = Color.White.copy(alpha = .8f), fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (many) Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(20.dp), tint = Color.White.copy(alpha = .8f))
        }
        DropdownMenu(open, { open = false }, Modifier.glass(LocalGlass.current, RoundedCornerShape(20.dp), tint = .72f, blur = 26.dp), shape = RoundedCornerShape(20.dp), containerColor = Color.Transparent, shadowElevation = 0.dp) {
            all.forEachIndexed { i, x ->
                DropdownMenuItem(text = { Text("${x.source} · ${lyricsTiming(x)}", color = if (i == at) Pal.accent else Color.White, fontWeight = if (i == at) FontWeight.SemiBold else FontWeight.Normal) },
                    onClick = { open = false; onPick(i) })
            }
        }
    }
}

private fun lyricsTiming(l: Lyrics) = when {
    LyricsRepo.byWord(l) -> T("по словах")
    l.synced != null -> T("по рядках")
    else -> T("без часу")
}

/** A whole line lights this early: its fade-in takes a moment and the eye needs one too (lit right on the stamp it
 *  reads as late). In karaoke mode the line comes up a little early and the words fill on time. Same as the computer. */
private const val LYRIC_LEAD_LINE = 260L
private const val LYRIC_LEAD_FLOW = 140L
private const val LYRIC_FILL_LEAD = 35L
private const val LYRIC_GLIDE = 420L

/**
 * The lines ride to their places one after another: the list jumps, every line starts from where it was seen and glides
 * home, each a little later than the one above it. The line about to be sung goes first and is on time.
 */
@Stable
private class Ride(n: Int) {
    private val from = FloatArray(n)
    private var first = 0
    private var began = 0L
    private var now by mutableLongStateOf(0L)
    var on by mutableStateOf(false); private set

    /** How far from its place line [i] is seen right now. Read while drawing only. */
    fun shift(i: Int): Float {
        if (!on) return 0f
        val s = (now - began) / 1e9f - max(0, i - first) * .034f
        if (s <= 0f) return from[i]
        // A spring that hardly swings, worked out for the moment instead of being stepped.
        val e = exp(-.86f * SPEED * s); val w = SPEED * .5103f * s
        return from[i] * e * (cos(w) + 1.6853f * sin(w))
    }
    fun start(moved: Float, line: Int) {
        for (i in from.indices) from[i] = if (i in line - 14..line + 16) shift(i) + moved else 0f
        first = line; began = System.nanoTime(); now = began; on = true
    }
    suspend fun run() { while (on) withFrameNanos { now = max(it, began); if ((now - began) / 1e9f > 1.4f) on = false } }
    fun stop() { on = false }
    private companion object { const val SPEED = 12.5f }
}

@Composable
private fun SyncedLyrics(lines: List<SyncedLine>, all: List<Lyrics>, at: Int, onPick: (Int) -> Unit) {
    val clock = rememberPosition()
    val position = remember { derivedStateOf { clock.value - Settings.lyricsOffset.value } }
    val flow by Settings.lyricsFlow.state.collectAsState()
    val pace = remember(lines) { Karaoke.pace(lines) }
    // A line lights LEAD ms early (the eye needs a moment); the scroll aims GLIDE ms ahead so it starts early and
    // lands exactly as the line begins, instead of starting when the line is already being sung.
    val active by remember(lines) { derivedStateOf { val lead = if (Settings.lyricsFlow.value) LYRIC_LEAD_FLOW else LYRIC_LEAD_LINE; lines.indexOfLast { it.time <= position.value + lead } } }
    val aim by remember(lines) { derivedStateOf { lines.indexOfLast { it.time <= position.value + LYRIC_GLIDE } } }
    val list = rememberLazyListState()
    val ride = remember(lines) { Ride(lines.size) }
    // The settings of the lyrics lie over them and go away by themselves; a touch or a pause brings them back.
    val context = LocalContext.current
    val spoken = remember { (context.getSystemService(android.content.Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager)?.isTouchExplorationEnabled == true }
    val playing by Playback.isPlaying.collectAsState()
    var touched by remember { mutableLongStateOf(System.nanoTime()) }
    var tools by remember { mutableStateOf(true) }
    LaunchedEffect(touched, playing) { tools = true; if (playing && !spoken) { delay(4200); tools = false } }
    val lastUser = remember { longArrayOf(0L) }
    // The lines step back from under the settings while these are shown.
    val room by animateFloatAsState(if (tools) 1f else 0f, tween(420), label = "room")
    val covered = with(LocalDensity.current) { (if (all.size > 1) 84 else 40).dp.toPx() }
    LaunchedEffect(list) { list.interactionSource.interactions.collectLatest { if (it is DragInteraction) { lastUser[0] = System.currentTimeMillis(); touched = System.nanoTime(); ride.stop() } } }
    BoxWithConstraints(Modifier.fillMaxSize().clipToBounds()) {
        val high = maxHeight
        val heightPx = with(LocalDensity.current) { high.toPx() }
        // Lines just out of sight are kept, so that they can be seen riding away.
        val spare = 220.dp
        LaunchedEffect(ride.on) { ride.run() }
        LaunchedEffect(aim) {
            val line = aim
            if (line < 0 || System.currentTimeMillis() - lastUser[0] < 3500) return@LaunchedEffect
            val target = list.layoutInfo.visibleItemsInfo.firstOrNull { it.index == line }
            if (target != null && abs(target.offset) < heightPx * .7f) list.scroll { val went = scrollBy(target.offset.toFloat()); if (abs(went) > 1f) ride.start(went, line) }
            else { ride.stop(); if (target != null || line > 0) list.animateScrollToItem(line) }
        }
        LazyColumn(Modifier.fillMaxWidth().requiredHeight(high + spare * 2).graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
            drawContent()
            // Fades out at both ends instead of being cut off.
            val a = spare.toPx() / size.height; val h = 1 - 2 * a; val top = a + covered * room / size.height
            drawRect(Brush.verticalGradient(top to Color.Transparent, top + h * .13f to Color.Black, a + h * .8f to Color.Black, 1 - a to Color.Transparent), blendMode = BlendMode.DstIn)
        }, state = list, contentPadding = PaddingValues(top = spare + high * .3f, bottom = spare + high * .55f)) {
            itemsIndexed(lines, key = { i, _ -> i }) { i, line ->
                LyricLine(lines, i, i - active, position, flow, pace, ride) { lastUser[0] = 0; Playback.seek(line.time) }
            }
            item(key = "src") { Text(T("Текст: {0}", all[at].source), Modifier.padding(24.dp), color = Dim, fontSize = 12.sp) }
        }
        AnimatedVisibility(tools, Modifier.align(Alignment.TopCenter), enter = fadeIn(tween(220)), exit = fadeOut(tween(420))) { LyricsTools(all, at, onPick) { touched = System.nanoTime() } }
    }
}

/** Lines or words, the text earlier or later, and where it comes from. */
@Composable
private fun LyricsTools(all: List<Lyrics>, at: Int, onPick: (Int) -> Unit, touch: () -> Unit) {
    val flow by Settings.lyricsFlow.state.collectAsState()
    val offset by Settings.lyricsOffset.state.collectAsState()
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Segments(2, if (flow) 1 else 0, { touch(); Settings.lyricsFlow.set(it == 1) }, Modifier.weight(1f), 38.dp) { i, on ->
                Text(if (i == 0) T("Рядками") else T("Поступово"), color = if (on) Pal.picked else Color.White, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            // Text earlier / later (50 ms steps): for headphones or speakers that delay the sound.
            Row(Modifier.height(38.dp).drop(CircleShape), verticalAlignment = Alignment.CenterVertically) {
                RoundButton({ touch(); Settings.lyricsOffset.set((offset - 50).coerceAtLeast(-2000)) }, Modifier.size(40.dp, 38.dp)) { Icon(Icons.Rounded.Remove, T("Текст раніше"), Modifier.size(19.dp)) }
                Text("%+.2f".format(offset / 1000.0) + T(" с"), color = Color.White.copy(alpha = if (offset == 0) .7f else 1f), fontSize = 13.sp, fontWeight = FontWeight.Medium)
                RoundButton({ touch(); Settings.lyricsOffset.set((offset + 50).coerceAtMost(2000)) }, Modifier.size(40.dp, 38.dp)) { Icon(Icons.Rounded.Add, T("Текст пізніше"), Modifier.size(19.dp)) }
            }
        }
        if (all.size > 1) LyricsSource(all, at) { touch(); onPick(it) }
    }
}

private val LINE = TextStyle(fontFamily = Display, fontSize = 27.sp, lineHeight = 1.24.em, fontWeight = FontWeight.Bold)

/** One lyric line: the current one comes forward. In "progressive" mode it fills as it's sung (exactly, when the
 *  lyrics carry word timings); in "by lines" mode the whole line lights up at once. The fill is a soft-edged wipe
 *  drawn in the draw phase: no re-composition or text re-layout per frame, so it stays perfectly smooth.
 *  [away]: how many lines from the one being sung (0 = this one, less = sung already). */
@Composable
private fun LyricLine(lines: List<SyncedLine>, i: Int, away: Int, position: State<Long>, flow: Boolean, pace: Double, ride: Ride, onClick: () -> Unit) {
    val line = lines[i]
    val isActive = away == 0
    val scale by animateFloatAsState(if (isActive) 1f else .94f, spring(dampingRatio = .8f, stiffness = 300f), label = "scale")
    val lit by animateFloatAsState(when { isActive -> 1f; away < 0 -> .26f; away == 1 -> .48f; else -> .32f }, tween(if (isActive) 160 else 380), label = "lit")
    val mod = Modifier.fillMaxWidth().graphicsLayer { translationY = ride.shift(i); scaleX = scale; scaleY = scale; transformOrigin = TransformOrigin(0f, .5f) }
        .clickable(remember { MutableInteractionSource() }, null, onClick = onClick).padding(start = 24.dp, end = 30.dp, top = 9.dp, bottom = 9.dp)
    if (line.text.isBlank()) { Pause(lines, i, isActive, { lit }, position, mod); return }
    // The line keeps its two layers while it is being sung only: the dim one below, the bright one filling over it.
    if (!(isActive && flow)) { Text(line.text, mod.graphicsLayer { alpha = lit }, color = Color.White, style = LINE); return }
    var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
    // Cumulative glyph widths (len + 1 entries), computed once per layout.
    val cum = remember(layout) {
        layout?.let { l -> DoubleArray(line.text.length + 1).also { a ->
            for (c in line.text.indices) a[c + 1] = a[c] + l.getBoundingBox(c).width.coerceAtLeast(0f)
        } }
    }
    val edge = with(LocalDensity.current) { 28.dp.toPx() }
    Box(mod) {
        Text(line.text, color = Color.White.copy(alpha = .42f), style = LINE)
        Text(line.text, Modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent {
                val l = layout ?: return@drawWithContent
                // Read here (draw phase only): each frame just redraws this one line.
                val c = cum ?: return@drawWithContent
                val len = line.text.length
                // Even pixel speed: progress is measured in glyph-width units, then turned back into an x position.
                val w = Karaoke.flow(lines, i, position.value + LYRIC_FILL_LEAD, pace, c)
                drawContent()
                if (w >= c[len]) return@drawWithContent
                var k = java.util.Arrays.binarySearch(c, w).let { if (it >= 0) it else -it - 2 }.coerceIn(0, len - 1)
                while (k < len - 1 && c[k + 1] <= w) k++
                val box = l.getBoundingBox(k)
                val x = (box.left + (w - c[k]).toFloat()).coerceAtMost(box.right)
                val cur = l.getLineForOffset(k)
                // The tails of letters hang into the next line: its wipe starts a little lower, so they are not cut.
                val tail = LINE.fontSize.toPx() * .09f
                for (n in 0 until l.lineCount) {
                    val top = l.getLineTop(n) + tail; val bottom = l.getLineBottom(n) + tail
                    when {
                        n < cur -> {}
                        n > cur -> drawRect(Color.Transparent, Offset(0f, top), Size(size.width, bottom - top), blendMode = BlendMode.Clear)
                        else -> {
                            // Soft edge: fully lit up to x, fading out over `edge` pixels after it.
                            drawRect(Brush.horizontalGradient(listOf(Color.Black, Color.Transparent), startX = x, endX = x + edge), Offset(x, top), Size(edge, bottom - top), blendMode = BlendMode.DstIn)
                            drawRect(Color.Transparent, Offset(x + edge, top), Size((size.width - x - edge).coerceAtLeast(0f), bottom - top), blendMode = BlendMode.Clear)
                        }
                    }
                }
            }, color = Color.White, style = LINE, onTextLayout = { layout = it })
    }
}

/** Nobody sings: three dots light up one by one until the next line comes. */
@Composable
private fun Pause(lines: List<SyncedLine>, i: Int, isActive: Boolean, lit: () -> Float, position: State<Long>, modifier: Modifier) {
    Canvas(modifier.height(26.dp)) {
        val r = 5.5.dp.toPx(); val from = lines[i].time; val to = lines.getOrNull(i + 1)?.time ?: (from + 4000)
        val k = if (isActive) ((position.value - from).toFloat() / (to - from).coerceAtLeast(1)).coerceIn(0f, 1f) else 0f
        for (n in 0..2) {
            val on = if (isActive) (k * 3 - n).coerceIn(0f, 1f) else 0f
            val beat = if (isActive) 1f + .16f * sin(position.value / 420f - n * .7f) else 1f
            drawCircle(Color.White.copy(alpha = (if (isActive) .3f + .7f * on else lit()) ), r * beat, Offset(r * 1.4f + n * r * 3.6f, size.height / 2))
        }
    }
}

@Composable
private fun PlainLyrics(l: Lyrics, all: List<Lyrics>, at: Int, onPick: (Int) -> Unit) {
    val lines = remember(l) { l.text.lines() }
    LazyColumn(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
        drawContent(); drawRect(Brush.verticalGradient(0f to Color.Transparent, .05f to Color.Black, .88f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
    }, contentPadding = PaddingValues(start = 24.dp, end = 24.dp, top = 20.dp, bottom = 60.dp)) {
        if (all.size > 1) item { LyricsSource(all, at, Modifier.padding(bottom = 14.dp), onPick) }
        itemsIndexed(lines, key = { i, _ -> i }) { _, line ->
            if (line.isBlank()) Spacer(Modifier.height(20.dp))
            else Text(line, Modifier.padding(vertical = 4.dp), color = Color.White.copy(alpha = .92f), style = LINE.copy(fontSize = 22.sp, lineHeight = 1.32.em, fontWeight = FontWeight.Medium))
        }
        item { Text(T("Текст: {0}", l.source), Modifier.padding(top = 24.dp), color = Dim, fontSize = 12.sp) }
    }
}

/** The lyrics are on their way. */
@Composable
private fun SkeletonLyrics() = Column(Modifier.padding(start = 24.dp, end = 40.dp, top = 80.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
    listOf(.82f, .64f, .9f, .5f, .74f, .86f, .42f).forEach { Box(Modifier.fillMaxWidth(it).height(25.dp).shine(CircleShape)) }
}
