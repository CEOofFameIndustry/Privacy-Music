package com.example.privacymusic.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerDefaults
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.outlined.ThumbDown
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.Player
import com.example.privacymusic.data.*
import com.example.privacymusic.i18n.T
import com.example.privacymusic.playback.Downloads
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.AppController
import com.example.privacymusic.ui.Finger
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.MINI
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

internal fun mix(a: Float, b: Float, t: Float) = a + (b - a) * t
internal fun mix(a: Rect, b: Rect, t: Float) = Rect(mix(a.left, b.left, t), mix(a.top, b.top, t), mix(a.right, b.right, t), mix(a.bottom, b.bottom, t))
internal fun part(v: Float, from: Float, to: Float) = ((v - from) / (to - from)).coerceIn(0f, 1f)

/** Drawn, and touched, only while [shown]; it stays composed, so showing it costs nothing. */
internal fun Modifier.placedWhen(shown: () -> Boolean) = layout { m, c -> val p = m.measure(c); layout(p.width, p.height) { if (shown()) p.place(0, 0) } }

/** Play turns into pause and back. */
@Composable
fun PlayPause(playing: Boolean, size: Dp, tint: Color = Color.White) {
    AnimatedContent(playing, transitionSpec = { (scaleIn(bounce(), .4f) + fadeIn(tween(120))) togetherWith (scaleOut(tween(140), .4f) + fadeOut(tween(110))) }, contentAlignment = Alignment.Center, label = "pp") {
        Icon(if (it) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, T("Відтворити/пауза"), Modifier.size(size), tint = tint)
    }
}

/** The heart: jumps when lit and throws a few sparks. */
@Composable
fun Heart(liked: Boolean, modifier: Modifier = Modifier, size: Dp = 26.dp, onClick: () -> Unit) {
    val jump = remember { Animatable(1f) }; val sparks = remember { Animatable(1f) }
    val scope = rememberCoroutineScope()
    val color = Pal.accent
    RoundButton(onClick = {
        if (!liked) { scope.launch { jump.snapTo(.45f); jump.animateTo(1f, spring(.42f, 420f)) }; scope.launch { sparks.snapTo(0f); sparks.animateTo(1f, tween(560, easing = SoftOut)) } }
        onClick()
    }, modifier.size(48.dp).drawBehind {
        val t = sparks.value; if (t >= 1f) return@drawBehind
        for (i in 0 until 9) { val a = i / 9f * 2 * PI.toFloat() + .3f; val d = (16 + 12 * t + i % 3 * 3).dp.toPx() * (.5f + .5f * t)
            drawCircle(color, 2.6.dp.toPx() * (1 - t) + .3f, center + Offset(kotlin.math.cos(a) * d, sin(a) * d)) }
    }) { Icon(if (liked) Icons.Rounded.Favorite else Icons.Rounded.FavoriteBorder, T("Подобається"), Modifier.size(size).graphicsLayer { scaleX = jump.value; scaleY = jump.value }, tint = if (liked) color else Color.White) }
}

/** The titles of a song change places: the new one comes from the side of the skip. */
@Composable
private fun SongTitle(s: Song, modifier: Modifier = Modifier, content: @Composable (Song) -> Unit) {
    val app = LocalApp.current
    AnimatedContent(s, modifier, transitionSpec = {
        val way = app.skip
        (slideInHorizontally(glide()) { it / 5 * way } + fadeIn(tween(220, 60))) togetherWith (slideOutHorizontally(tween(180)) { -it / 6 * way } + fadeOut(tween(110))) using SizeTransform(clip = false)
    }, contentKey = { it.id }, label = "title") { content(it) }
}

// ---------------------------------------------------------------------------------------------
// The dock's row
// ---------------------------------------------------------------------------------------------

/** The player follows the finger up and down. */
@Composable
internal fun Modifier.raises(): Modifier {
    val app = LocalApp.current
    val finger = remember { Finger() }
    return pointerInput(finger) {
        awaitEachGesture {
            val d = awaitFirstDown(false, PointerEventPass.Initial); finger.down(d.position.y, d.uptimeMillis)
            do { val e = awaitPointerEvent(PointerEventPass.Initial); e.changes.firstOrNull { it.id == d.id }?.let { finger.at(it.position.y, it.uptimeMillis) } } while (e.changes.any { it.pressed })
        }
    }.draggable(rememberDraggableState { app.dragSheet(it) }, Orientation.Vertical, onDragStarted = { app.startSheetDrag() }, onDragStopped = { app.releaseSheet(it, finger) })
}

/** What a song in the dock does under a finger, the phone's own and the computer's. Up: the player follows. Sideways: previous / next. */
@Composable
internal fun Modifier.dockRow(swipe: Animatable<Float, AnimationVector1D>, previous: () -> Unit, next: () -> Unit, open: () -> Unit): Modifier {
    val app = LocalApp.current
    val scope = rememberCoroutineScope()
    return clickable(remember { MutableInteractionSource() }, null, onClickLabel = T("Відкрити плеєр"), onClick = open)
        .raises()
        .draggable(rememberDraggableState { d -> scope.launch { swipe.snapTo(swipe.value + d) } }, Orientation.Horizontal, onDragStopped = { v ->
            if (swipe.value < -120 || v < -1500) next() else if (swipe.value > 120 || v > 1500) previous()
            swipe.animateTo(0f, glide())
        })
}

/** The song in the dock. The ring is the song's progress. */
@Composable
fun MiniPlayer(small: Boolean = false, onOpen: () -> Unit) {
    val song by Playback.current.collectAsState()
    val playing by Playback.isPlaying.collectAsState()
    val buffering by Playback.buffering.collectAsState()
    val progress = rememberProgress()
    val s = song ?: return
    val app = LocalApp.current
    val swipe = remember { Animatable(0f) }
    val shown by remember { derivedStateOf { app.sheet.value < .001f } }
    Row(Modifier.fillMaxWidth().height(MINI.dp).dockRow(swipe, app::previous, app::next, onOpen).padding(start = 9.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        // The player draws this cover while it grows out of here.
        Thumb(s.thumbnail, Modifier.size(45.dp).onGloballyPositioned { app.smallCover = it.boundsInRoot() }.graphicsLayer { alpha = if (shown) 1f else 0f }, 160, RoundedCornerShape(13.dp))
        SongTitle(s, Modifier.weight(1f).padding(horizontal = 12.dp).graphicsLayer { translationX = swipe.value / 2.4f; alpha = 1f - (abs(swipe.value) / 520f).coerceAtMost(.7f) }) {
            Column {
                Text(it.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp)
                Text(it.artistText, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Dim, fontSize = 12.5.sp)
            }
        }
        val accent = Pal.accent
        RoundButton(Playback::toggle, Modifier.size(48.dp).drawBehind {
            val r = 19.dp.toPx(); val st = Stroke(2.6.dp.toPx(), cap = StrokeCap.Round); val box = Size(r * 2, r * 2); val at = center - Offset(r, r)
            drawArc(Color.White.copy(alpha = .16f), 0f, 360f, false, at, box, style = st)
            if (!(buffering && playing)) drawArc(accent, -90f, 360f * progress.part, false, at, box, style = st)
        }) {
            if (buffering && playing) CircularProgressIndicator(Modifier.size(40.dp), color = accent, strokeWidth = 2.6.dp, trackColor = Color.Transparent)
            PlayPause(playing, 24.dp)
        }
        AnimatedVisibility(!small) { RoundButton(app::next, Modifier.size(46.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(28.dp)) } }
    }
}

// ---------------------------------------------------------------------------------------------
// The player
// ---------------------------------------------------------------------------------------------

internal enum class PlayerTab(private val raw: String) { QUEUE("Далі"), LYRICS("Текст"), RELATED("Схожі"), ABOUT("Про пісню"); val label: String get() = T(raw) }

/** The shape of the player on its way from the dock (a rounded bar) to the whole screen. */
internal class Growing(private val dock: Rect, private val p: Float, private val radius: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val full = Rect(0f, 0f, size.width, size.height)
        val from = if (dock.isEmpty) Rect(0f, size.height * .9f, size.width, size.height) else dock
        return Outline.Rounded(RoundRect(mix(from, full, p), CornerRadius(mix(radius, radius * .9f * (1 - part(p, .85f, 1f)), p))))
    }
}

/**
 * The player: one sheet driven by [AppController.sheet] (0 = in the dock, 1 = the whole screen), so it follows the finger
 * both ways. Its background grows out of the dock's glass, the cover flies from the dock's small one to the big one, and
 * the controls come in on the way. The panels (up next, lyrics, related, about) replace only the cover, which shrinks into
 * the corner: the time line and the buttons stay where the thumb knows them.
 */
@Composable
fun PlayerSheet() {
    val app = LocalApp.current
    val song by Playback.current.collectAsState()
    val s = song ?: return
    val playing by Playback.isPlaying.collectAsState()
    val buffering by Playback.buffering.collectAsState()
    val density = LocalDensity.current
    var tab by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf<PlayerTab?>(null) }
    var extras by remember { mutableStateOf(false) }
    var eqOpen by remember { mutableStateOf(false) }
    val shown by remember { derivedStateOf { app.sheet.value > .001f } }
    val whole by remember { derivedStateOf { app.sheet.value > .999f } }
    // How far a panel is open.
    val open = remember { Animatable(0f) }
    LaunchedEffect(tab != null) { open.animateTo(if (tab != null) 1f else 0f, glideFar()) }
    LaunchedEffect(shown) { if (!shown) { tab = null; open.snapTo(0f) } }
    val paneled by remember { derivedStateOf { open.value > .001f } }
    if (tab != null && app.playerOpen) BackHandler { tab = null }

    // The light drifts slowly while music plays (thirty steps a second are plenty for something this soft).
    val drift = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(shown, playing) { if (shown && playing) while (true) { delay(33); drift.floatValue = (drift.floatValue + .033f / 48f) % 1f } }
    val close = { app.playerOpen = false }

    // A pull down anywhere takes the sheet along (lists and the time line keep their own gestures).
    // (Laid down once, unseen, as soon as there is a song: so the cover knows from the first moment of the first opening where to fly.)
    Box(Modifier.fillMaxSize().placedWhen { shown || app.bigCover.isEmpty }.raises()) {
        Box(Modifier.fillMaxSize().graphicsLayer {
            val p = app.sheet.value.coerceIn(0f, 1f)
            alpha = (p * 7f).coerceAtMost(1f); clip = p < .999f
            if (clip) shape = Growing(app.dock, p, app.dockRound.dp.toPx())
        }.background(Pal.bg).pointerInput(Unit) {}) {
            Light(Aura.current, 1f, listOf(.10f, .30f, .74f), drift = { drift.floatValue })
        }
        // What is on the sheet is not seen outside of it while it grows.
        BoxWithConstraints(Modifier.fillMaxSize().graphicsLayer { val p = app.sheet.value.coerceIn(0f, 1f); clip = p < .999f; if (clip) shape = Growing(app.dock, p, app.dockRound.dp.toPx()) }.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).statusBarsPadding().navigationBarsPadding()) {
            val wide = maxWidth > maxHeight
            val roomy = maxHeight > 660.dp
            // Pieces appear one after another on the way up.
            fun Modifier.arrives(from: Float, by: Dp = 46.dp) = graphicsLayer { val k = part(app.sheet.value, from, (from + .42f).coerceAtMost(1f)); alpha = k; translationY = (1f - k) * by.toPx() }
            val controls: @Composable ColumnScope.() -> Unit = {
                val progress = rememberProgress()
                SeekLine({ progress.pos }, progress.dur, playing && shown, Modifier.padding(horizontal = 26.dp).arrives(.42f)) { Playback.seek(it); progress.jumped(it) }
                Transport(playing, buffering, Modifier.padding(horizontal = 18.dp, vertical = if (roomy && !wide) 10.dp else 0.dp).arrives(.46f))
                PanelTabs(tab, Modifier.padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 10.dp).arrives(.5f)) { tab = if (tab == it) null else it }
            }
            val coverArea: @Composable (Modifier) -> Unit = { m ->
                Box(m) {
                    CoverAndTitle(s, playing || buffering, whole && !paneled, Modifier.fillMaxSize().graphicsLayer { alpha = 1f - part(open.value, 0f, .5f) }, titled = { arr -> arr.arrives(.36f) }, close = close)
                    // A panel covers this area only while it is open (else it would take the touches of the covers).
                    if (paneled) Box(Modifier.fillMaxSize().graphicsLayer { alpha = part(open.value, .45f, 1f); translationY = (1f - open.value) * 40.dp.toPx() }) {
                        var last by remember { mutableStateOf(tab ?: PlayerTab.QUEUE) }
                        LaunchedEffect(tab) { tab?.let { last = it } }
                        AnimatedContent(tab ?: last, transitionSpec = { val way = if (targetState.ordinal > initialState.ordinal) 1 else -1
                            (slideInHorizontally(glide()) { it / 6 * way } + fadeIn(tween(220, 70))) togetherWith (slideOutHorizontally(tween(170)) { -it / 8 * way } + fadeOut(tween(90))) }, label = "panel") { t ->
                            when (t) {
                                PlayerTab.QUEUE -> QueueView()
                                PlayerTab.LYRICS -> LyricsPane(s)
                                PlayerTab.RELATED -> RelatedView(s) { close() }
                                PlayerTab.ABOUT -> AboutView(s)
                            }
                        }
                    }
                }
            }
            if (wide) Row(Modifier.fillMaxSize()) {
                Column(Modifier.weight(1f).fillMaxHeight()) { PlayerHeader(s, { open.value }, Modifier.arrives(.3f), close) { extras = true }; coverArea(Modifier.weight(1f).fillMaxWidth()) }
                Column(Modifier.weight(1f).fillMaxHeight(), verticalArrangement = Arrangement.Center) { controls() }
            } else Column(Modifier.fillMaxSize()) {
                PlayerHeader(s, { open.value }, Modifier.arrives(.3f), close) { extras = true }
                coverArea(Modifier.weight(1f).fillMaxWidth())
                controls()
            }
        }
        // The cover in flight: from the dock to its place, and from there to the corner when a panel opens. At rest the
        // covers of the queue lie in the same spot, ready to be swiped.
        val flying by remember { derivedStateOf { !(app.sheet.value > .999f && open.value < .001f) } }
        val still by animateFloatAsState(if (playing || buffering) 1f else PAUSED, bounce(), label = "cover")
        if (!app.bigCover.isEmpty) {
            val big = app.bigCover
            Thumb(s.thumbnail, Modifier.size(with(density) { big.width.toDp() }).graphicsLayer {
                val p = app.sheet.value.coerceIn(0f, 1.05f); val q = open.value
                val rest = Rect(big.center, big.width / 2 * mix(still, 1f, (1 - p).coerceIn(0f, 1f)))
                val corner = Offset(app.cornerX, app.cornerY).let { Rect(it, Size(46.dp.toPx(), 46.dp.toPx())) }
                val at = mix(app.smallCover.takeIf { !it.isEmpty } ?: rest, mix(rest, corner, q), p)
                transformOrigin = TransformOrigin(0f, 0f)
                translationX = at.left; translationY = at.top; scaleX = at.width / size.width; scaleY = scaleX
                alpha = if (flying) 1f else 0f
                clip = true; shape = RoundedCornerShape(CornerRadius(mix(13.dp.toPx(), mix(coverRound.dp.toPx(), 12.dp.toPx(), q), p) / scaleX.coerceAtLeast(.05f)).x)
                shadowElevation = 22.dp.toPx() * p * (1 - q)
            }, 1080, RectangleShape, small = 160)
        }
    }
    if (extras) ExtrasSheet(s, onDismiss = { extras = false }, openEq = { extras = false; eqOpen = true })
    if (eqOpen) EqualizerSheet(s) { eqOpen = false }
}

private const val PAUSED = .84f
/** The radius of the big cover (dp). */
internal val coverRound: Int get() = if (Pal.minimal) 34 else 26

/** Top row: where the music comes from — or, with a panel open, the song itself next to its small cover. */
@Composable
private fun PlayerHeader(s: Song, open: () -> Float, modifier: Modifier, close: () -> Unit, openExtras: () -> Unit) {
    val app = LocalApp.current
    val title by Playback.queueTitle.collectAsState()
    val liked by remember(s.id) { Library.observe { Library.isLiked(s.id) } }.collectAsState(false)
    val paneled by remember { derivedStateOf { open() > .5f } }
    Row(modifier.fillMaxWidth().height(64.dp).onGloballyPositioned { val b = it.boundsInRoot(); app.cornerX = b.left + 18f * app.scale; app.cornerY = b.top + 9f * app.scale }.padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f).fillMaxHeight(), contentAlignment = Alignment.CenterStart) {
            Row(Modifier.fillMaxSize().graphicsLayer { alpha = 1f - part(open(), 0f, .4f) }, verticalAlignment = Alignment.CenterVertically) {
                RoundButton(close, Modifier.size(48.dp), enabled = !paneled) { Icon(Icons.Rounded.KeyboardArrowDown, T("Згорнути"), Modifier.size(32.dp)) }
                Column(Modifier.weight(1f).padding(horizontal = 6.dp)) {
                    if (title != null && !Pal.minimal) { Text(T("Відтворення з"), fontSize = 12.sp, color = Color.White.copy(alpha = .62f)); Text(title!!, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                }
            }
            Column(Modifier.padding(start = 70.dp).graphicsLayer { val k = part(open(), .5f, 1f); alpha = k; translationX = (1 - k) * 24.dp.toPx() }) {
                Text(s.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                Text(s.artistText, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Color.White.copy(alpha = .66f), fontSize = 13.5.sp)
            }
        }
        if (paneled) { Heart(liked) { app.like(s, liked) }; RoundButton(close, Modifier.size(48.dp)) { Icon(Icons.Rounded.KeyboardArrowDown, T("Згорнути"), Modifier.size(32.dp)) } }
        else {
            DevicesButton()
            RoundButton(openExtras, Modifier.size(48.dp)) { Icon(Icons.Rounded.Tune, T("Додатково")) }
            RoundButton({ app.menu = AppController.MenuRequest(s) }, Modifier.size(48.dp)) { Icon(Icons.Rounded.MoreVert, T("Більше")) }
        }
    }
}

/** The covers of the queue side by side (a swipe is a skip), with the title and the heart under them. */
@Composable
private fun CoverAndTitle(s: Song, lively: Boolean, live: Boolean, modifier: Modifier, titled: @Composable (Modifier) -> Modifier, close: () -> Unit) {
    val app = LocalApp.current
    val context = LocalContext.current
    val queue by Playback.queue.collectAsState()
    val index by Playback.index.collectAsState()
    val liked by remember(s.id) { Library.observe { Library.isLiked(s.id) } }.collectAsState(false)
    val disliked by remember(s.id) { Library.observe { Library.isDisliked(s.id) } }.collectAsState(false)
    val pager = rememberPagerState(index.coerceAtLeast(0)) { queue.size.coerceAtLeast(1) }
    // The player moved on (or got another queue): the covers follow.
    LaunchedEffect(index, queue.size) { if (index >= 0 && pager.currentPage != index) { if (live && abs(pager.currentPage - index) == 1) pager.animateScrollToPage(index, animationSpec = glide()) else pager.scrollToPage(index) } }
    // A swipe came to rest on another cover: that song plays.
    var swiped by remember { mutableStateOf(false) }
    LaunchedEffect(pager) { pager.interactionSource.interactions.collect { if (it is DragInteraction.Start) swiped = true } }
    LaunchedEffect(pager) { snapshotFlow { pager.settledPage }.drop(1).collect { page -> if (swiped) { swiped = false; if (page != Playback.index.value) { app.skip = if (page > Playback.index.value) 1 else -1; Playback.skipTo(page) } } } }
    val still by animateFloatAsState(if (lively) 1f else PAUSED, bounce(), label = "cover")
    BoxWithConstraints(modifier) {
        // On a phone lying on its side the cover needs the room more.
        val chips = !Pal.minimal && maxHeight > 340.dp
        val under = if (chips) 142.dp else 92.dp
        val side = minOf(maxWidth - (if (Pal.minimal) 36.dp else 60.dp), maxHeight - under - 14.dp).coerceAtLeast(80.dp)
        Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Box(Modifier.size(side).onGloballyPositioned { val b = it.boundsInRoot(); if (b != app.bigCover) app.bigCover = b })
                HorizontalPager(pager, Modifier.fillMaxWidth().height(side).graphicsLayer { alpha = if (live) 1f else 0f }, contentPadding = PaddingValues(horizontal = (this@BoxWithConstraints.maxWidth - side) / 2), pageSpacing = 14.dp,
                    beyondViewportPageCount = 1, userScrollEnabled = live, flingBehavior = PagerDefaults.flingBehavior(pager, snapAnimationSpec = glide())) { page ->
                    val one = queue.getOrNull(page) ?: s
                    Thumb(one.thumbnail, Modifier.fillMaxSize().graphicsLayer {
                        val off = (pager.currentPage - page) + pager.currentPageOffsetFraction; val a = abs(off).coerceAtMost(1f)
                        val k = mix(still, .82f, a); scaleX = k; scaleY = k; rotationY = off.coerceIn(-1f, 1f) * 16f; alpha = 1f - .45f * a; cameraDistance = 14f * density
                        shadowElevation = 22.dp.toPx() * (1 - a); shape = RoundedCornerShape(coverRound.dp); clip = true
                    }, 1080, RectangleShape, small = 160)
                }
            }
            // The airy style: the name in the middle, what can be done with the song on both sides of it.
            if (Pal.minimal) Row(titled(Modifier.fillMaxWidth().height(under)).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                RoundButton({ app.addToPlaylist = listOf(s) }, Modifier.size(50.dp)) { Icon(Icons.Rounded.PlaylistAdd, T("Зберегти"), Modifier.size(28.dp), tint = Color.White.copy(alpha = .84f)) }
                SongTitle(s, Modifier.weight(1f)) { x ->
                    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(x.title, Modifier.softSides(12.dp).basicMarquee(initialDelayMillis = 2500).padding(horizontal = 12.dp), style = title(27), maxLines = 1)
                        Text(x.artistText, Modifier.padding(top = 4.dp).clickable(remember { MutableInteractionSource() }, null, enabled = x.artists.any { it.id != null }) { x.artists.firstNotNullOfOrNull { it.id }?.let { close(); app.browse(it) } }, color = Color.White.copy(alpha = .7f), fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                Heart(liked, size = 28.dp) { app.like(s, liked) }
            } else Column(titled(Modifier.fillMaxWidth().height(under))) {
                Row(Modifier.padding(start = 26.dp, end = 14.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    SongTitle(s, Modifier.weight(1f)) { x ->
                        Column {
                            // The line starts a little to the left, inside the soft edge it runs into.
                            Text(x.title, Modifier.offset(x = (-14).dp).softSides(14.dp).basicMarquee(initialDelayMillis = 2500).padding(horizontal = 14.dp), style = title(25), maxLines = 1)
                            Row(Modifier.padding(top = 3.dp)) {
                                if (x.artists.isEmpty()) Text(x.artistText, color = Color.White.copy(alpha = .7f), fontSize = 16.5.sp, maxLines = 1)
                                x.artists.forEachIndexed { i, a -> Text((if (i > 0) ", " else "") + a.name, Modifier.clickable(remember { MutableInteractionSource() }, null, enabled = a.id != null) { a.id?.let { close(); app.browse(it) } },
                                    color = Color.White.copy(alpha = .7f), fontSize = 16.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                            }
                        }
                    }
                    if (!s.isLocal && chips) RoundButton({ app.dislike(s, disliked) }, Modifier.size(46.dp)) { Icon(if (disliked) Icons.Rounded.ThumbDown else Icons.Outlined.ThumbDown, T("Не подобається"), Modifier.size(22.dp), tint = Color.White.copy(alpha = if (disliked) 1f else .7f)) }
                    Heart(liked, size = 28.dp) { app.like(s, liked) }
                }
                if (chips) LazyRow(Modifier.padding(top = 8.dp), contentPadding = PaddingValues(horizontal = 24.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item { ActionChip(Icons.Rounded.PlaylistAdd, T("Зберегти")) { app.addToPlaylist = listOf(s) } }
                    if (!s.isLocal) {
                        item { ActionChip(Icons.Rounded.Download, T("Завантажити")) { Downloads.download(s); app.toast(T("Завантаження розпочато")) } }
                        item { ActionChip(Icons.Rounded.Sensors, T("Радіо")) { Playback.startRadio(s) } }
                        item { ActionChip(Icons.Rounded.Share, T("Поділитися")) { shareText(context, "https://music.youtube.com/watch?v=${s.id}") } }
                    }
                }
            }
        }
    }
}

@Composable
private fun ActionChip(icon: ImageVector, label: String, onClick: () -> Unit) {
    Row(Modifier.height(38.dp).press(.93f, onClick = onClick).clip(CircleShape).background(Color.White.copy(alpha = .13f)).padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(18.dp)); Spacer(Modifier.width(7.dp)); Text(label, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
    }
}

/** The airy style's buttons: three large signs. */
@Composable
internal fun LargeButtons(playing: Boolean, buffering: Boolean, previous: () -> Unit, toggle: () -> Unit, next: () -> Unit, modifier: Modifier) =
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(34.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        RoundButton(previous, Modifier.size(70.dp)) { Icon(Icons.Rounded.SkipPrevious, T("Попередня"), Modifier.size(54.dp)) }
        RoundButton(toggle, Modifier.size(92.dp)) { if (buffering && playing) CircularProgressIndicator(Modifier.size(50.dp), color = Color.White, strokeWidth = 4.dp) else PlayPause(playing, 78.dp) }
        RoundButton(next, Modifier.size(70.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(54.dp)) }
    }

/** Shuffle · previous · play · next · repeat. The big button is a circle at rest and tightens into a soft square while music plays. */
@Composable
private fun Transport(playing: Boolean, buffering: Boolean, modifier: Modifier) {
    val app = LocalApp.current
    val shuffle by Playback.shuffle.collectAsState()
    val repeat by Playback.repeat.collectAsState()
    @Composable fun toggle(on: Boolean, icon: ImageVector, label: String, onClick: () -> Unit) = RoundButton(onClick, Modifier.size(50.dp)) {
        val tint by animateColorAsState(if (on) Pal.accent else Color.White.copy(alpha = .62f), tween(200), label = "tint")
        Icon(icon, label, Modifier.size(24.dp), tint = tint)
        val dot by animateFloatAsState(if (on) 1f else 0f, bounce(), label = "dot")
        Box(Modifier.align(Alignment.BottomCenter).padding(bottom = 5.dp).size(4.5.dp).graphicsLayer { scaleX = dot; scaleY = dot }.background(tint, CircleShape))
    }
    // The airy style: three large signs and nothing else (shuffle and repeat stand over the queue).
    if (Pal.minimal) LargeButtons(playing, buffering, app::previous, Playback::toggle, app::next, modifier) else Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
        toggle(shuffle, Icons.Rounded.Shuffle, T("Перемішати")) { Playback.toggleShuffle(); app.toast(if (!shuffle) T("Перемішування увімкнено") else T("Перемішування вимкнено")) }
        RoundButton(app::previous, Modifier.size(60.dp)) { Icon(Icons.Rounded.SkipPrevious, T("Попередня"), Modifier.size(42.dp)) }
        val corner by animateDpAsState(if (playing) 27.dp else 38.dp, bounce(), label = "play")
        val source = remember { MutableInteractionSource() }
        Box(Modifier.size(76.dp).gives(source, .9f).clip(RoundedCornerShape(corner)).background(Color.White).clickable(source, null, role = Role.Button, onClick = Playback::toggle), contentAlignment = Alignment.Center) {
            if (buffering && playing) CircularProgressIndicator(Modifier.size(34.dp), color = Color(0xff14141a), strokeWidth = 3.dp) else PlayPause(playing, 44.dp, Color(0xff14141a))
        }
        RoundButton(app::next, Modifier.size(60.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(42.dp)) }
        toggle(repeat != Player.REPEAT_MODE_OFF, if (repeat == Player.REPEAT_MODE_ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat, T("Повтор")) { Playback.cycleRepeat(); app.toast(repeatLabel(Playback.repeat.value)) }
    }
}

/** The four panels as one strip; a drop glides to the open one, and tapping it again brings the cover back. The airy style has signs instead of words. */
@Composable
private fun PanelTabs(open: PlayerTab?, modifier: Modifier, onPick: (PlayerTab) -> Unit) =
    if (Pal.minimal) Segments(PlayerTab.entries.size, open?.ordinal ?: -1, { onPick(PlayerTab.entries[it]) }, modifier.padding(horizontal = 22.dp).fillMaxWidth(), 56.dp) { i, on ->
        val t = PlayerTab.entries[i]
        Icon(when (t) { PlayerTab.QUEUE -> Icons.AutoMirrored.Rounded.QueueMusic; PlayerTab.LYRICS -> Icons.Rounded.Lyrics; PlayerTab.RELATED -> Icons.Rounded.AutoAwesome; PlayerTab.ABOUT -> Icons.Rounded.Info }, t.label, Modifier.size(25.dp), tint = if (on) Color(0xff14141a) else Color.White.copy(alpha = .84f))
    } else Segments(PlayerTab.entries.size, open?.ordinal ?: -1, { onPick(PlayerTab.entries[it]) }, modifier.fillMaxWidth(), 46.dp) { i, on ->
        Text(PlayerTab.entries[i].label, color = if (on) Color(0xff14141a) else Color.White.copy(alpha = .84f), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }

/**
 * The time line. What has been played is a wave that moves while the music does and lies flat on pause; touched, it
 * straightens and grows, and the song jumps when the finger is lifted. In the airy style it is a plain bar without a knob.
 */
@Composable
internal fun SeekLine(pos: () -> Long, dur: Long, moving: Boolean, modifier: Modifier = Modifier, onSeek: (Long) -> Unit) {
    var drag by remember { mutableStateOf<Float?>(null) }
    fun part() = if (dur > 0) (pos().toFloat() / dur).coerceIn(0f, 1f) else 0f
    val seek by rememberUpdatedState(onSeek)
    val plain = Pal.minimal
    val wave by animateFloatAsState(if (moving && drag == null) 1f else 0f, tween(520, easing = SoftOut), label = "wave")
    val grown by animateFloatAsState(if (drag != null) 1f else 0f, bounce(), label = "grown")
    val phase = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(moving, plain) {
        var last = 0L
        if (moving && !plain) while (true) withFrameNanos { if (last == 0L) last = it else if (it - last >= 22_000_000L) { phase.floatValue = (phase.floatValue + (it - last).toFloat() / 1e9f * 4.2f) % (2f * PI.toFloat()); last = it } }
    }
    fun jump(k: Float) = seek((k * dur).toLong())
    Column(modifier) {
        Canvas(Modifier.fillMaxWidth().height(34.dp)
            .semantics { contentDescription = T("Позиція"); progressBarRangeInfo = ProgressBarRangeInfo(part(), 0f..1f); setProgress { k: Float -> jump(k.coerceIn(0f, 1f)); true } }
            .pointerInput(dur) {
                awaitEachGesture {
                    val down = awaitFirstDown(); down.consume()
                    fun at(x: Float) = (x / size.width).coerceIn(0f, 1f)
                    drag = at(down.position.x)
                    val lifted = horizontalDrag(down.id) { it.consume(); drag = at(it.position.x) }
                    val k = drag; drag = null
                    if (lifted && k != null && dur > 0) jump(k)
                }
            }) {
            val k = drag ?: part()
            if (plain) {
                val h = mix(7.dp.toPx(), 15.dp.toPx(), grown.coerceIn(0f, 1.2f)); val y = (size.height - h) / 2; val r = CornerRadius(h / 2)
                clipPath(Path().apply { addRoundRect(RoundRect(0f, y, size.width, y + h, r)) }) { drawRect(Color.White.copy(alpha = .22f)); drawRect(Color.White.copy(alpha = mix(.8f, 1f, grown.coerceIn(0f, 1f))), size = Size(size.width * k, size.height)) }
                return@Canvas
            }
            val mid = size.height / 2; val x = size.width * k; val line = mix(4.6.dp.toPx(), 7.dp.toPx(), grown)
            val gap = 7.dp.toPx()
            if (x + gap < size.width) drawLine(Color.White.copy(alpha = .24f), Offset(x + gap, mid), Offset(size.width - line / 2, mid), line, StrokeCap.Round)
            val end = x - gap
            if (end > line) {
                val path = Path().apply {
                    moveTo(line / 2, mid)
                    val amp = 4.2.dp.toPx() * wave; val len = 34.dp.toPx(); val soft = 22.dp.toPx(); var px = line / 2
                    while (px < end) { px = (px + 3f).coerceAtMost(end); val edge = minOf(1f, px / soft, (end - px) / soft).coerceAtLeast(0f); lineTo(px, mid + sin(px / len * 2 * PI.toFloat() - phase.floatValue) * amp * edge) }
                }
                drawPath(path, Color.White, style = Stroke(line, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
            val w = mix(5.dp.toPx(), 6.dp.toPx(), grown); val h = mix(20.dp.toPx(), 30.dp.toPx(), grown)
            drawRoundRect(Color.White, Offset((x - w / 2).coerceIn(0f, size.width - w), mid - h / 2), Size(w, h), CornerRadius(w / 2))
        }
        Row(Modifier.fillMaxWidth()) {
            val at = drag?.let { (it * dur).toLong() } ?: pos()
            Text(time(at), color = Color.White.copy(alpha = if (drag != null) 1f else .66f), fontSize = 12.5.sp, fontWeight = if (drag != null) FontWeight.Bold else FontWeight.Medium)
            Spacer(Modifier.weight(1f))
            Text("−" + time((dur - at).coerceAtLeast(0)), color = Color.White.copy(alpha = .66f), fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
        }
    }
}
