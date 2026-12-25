package com.example.privacymusic.ui.screens

import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeDown
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.i18n.T
import com.example.privacymusic.net.Link
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.MINI
import com.example.privacymusic.ui.components.PillButton
import com.example.privacymusic.ui.components.SoftSlider
import com.example.privacymusic.ui.components.Thumb
import com.example.privacymusic.ui.theme.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs

/** The paired computer that plays while nothing plays here (shown in the dock instead of the phone's song, with its controls). */
@Composable
fun rememberRemoteDevice(): Link.Device? {
    val playing by Playback.isPlaying.collectAsState()
    val devices by Link.devices.collectAsState()
    val controlling by Link.controlling.collectAsState()
    if (playing) return null
    return devices.firstOrNull { d -> d.online && d.remote?.song != null && (d.remote.playing || controlling == d.id) }
}

/** Where the computer's song is now: read again twice a second while it plays. */
@Composable
private fun remotePosition(r: Link.Remote): () -> Long {
    var tick by remember { mutableIntStateOf(0) }
    LaunchedEffect(r.playing) { while (r.playing) { delay(500); tick++ } }
    val now by rememberUpdatedState(r)
    return { tick; now.position() }
}

@Composable
private fun PlaysOn(name: String, size: Int, color: Color = Pal.accent) = Row(verticalAlignment = Alignment.CenterVertically) {
    Icon(Icons.Rounded.Computer, null, Modifier.size((size + 2).dp), tint = color)
    Text(T("Відтворюється на «{0}»", name), Modifier.padding(start = 6.dp), maxLines = 1, overflow = TextOverflow.Ellipsis, color = color, fontSize = size.sp, fontWeight = FontWeight.Medium)
}

/** The computer's song in the dock: the same row, the same gestures as the phone's own ([MiniPlayer]). */
@Composable
fun RemoteMiniPlayer(device: Link.Device, small: Boolean = false) {
    val r = device.remote ?: return
    val song = r.song ?: return
    val app = LocalApp.current
    val swipe = remember { Animatable(0f) }
    val shown by remember { derivedStateOf { app.sheet.value < .001f } }
    LaunchedEffect(device.id) { if (Link.controlling.value != device.id) Link.controlling.value = device.id }
    val pos = remotePosition(r)
    Row(Modifier.fillMaxWidth().height(MINI.dp).dockRow(swipe, { Link.remote(device.id, "prev") }, { Link.remote(device.id, "next") }) { app.playerOpen = true }.padding(start = 9.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Thumb(song.thumbnail, Modifier.size(45.dp).onGloballyPositioned { app.smallCover = it.boundsInRoot() }.graphicsLayer { alpha = if (shown) 1f else 0f }, 160, RoundedCornerShape(13.dp))
        Column(Modifier.weight(1f).padding(horizontal = 12.dp).graphicsLayer { translationX = swipe.value / 2.4f; alpha = 1f - (abs(swipe.value) / 520f).coerceAtMost(.7f) }) {
            Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp)
            PlaysOn(device.name, 12)
        }
        val accent = Pal.accent
        RoundButton({ Link.remote(device.id, "toggle") }, Modifier.size(48.dp).drawBehind {
            val part = if (r.dur > 0) (pos().toFloat() / r.dur).coerceIn(0f, 1f) else 0f
            val k = 19.dp.toPx(); val st = Stroke(2.6.dp.toPx(), cap = StrokeCap.Round); val box = Size(k * 2, k * 2); val at = center - Offset(k, k)
            drawArc(Color.White.copy(alpha = .16f), 0f, 360f, false, at, box, style = st); drawArc(accent, -90f, 360f * part, false, at, box, style = st)
        }) { PlayPause(r.playing, 24.dp) }
        AnimatedVisibility(!small) { RoundButton({ Link.remote(device.id, "next") }, Modifier.size(46.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(28.dp)) } }
    }
}

/**
 * The player of what plays on the computer. It is the same sheet as the phone's own ([PlayerSheet]): it follows the finger
 * up and down, grows out of the dock, the cover flies. A swipe over the cover skips there; the slider is that computer's volume.
 */
@Composable
fun RemotePlayer(device: Link.Device) {
    val app = LocalApp.current
    val r = device.remote ?: return
    val s = r.song ?: return
    val density = LocalDensity.current; val scope = rememberCoroutineScope()
    val shown by remember { derivedStateOf { app.sheet.value > .001f } }
    val drift = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(shown, r.playing) { if (shown && r.playing) while (true) { delay(33); drift.floatValue = (drift.floatValue + .033f / 48f) % 1f } }
    val pos = remotePosition(r)
    // The slider shows the finger's value until the computer has answered.
    var vol by remember(device.id) { mutableStateOf<Float?>(null) }
    LaunchedEffect(r.vol) { vol = null }
    val swipe = remember { Animatable(0f) }
    val still by animateFloatAsState(if (r.playing) 1f else .84f, bounce(), label = "cover")
    val close = { app.playerOpen = false }

    Box(Modifier.fillMaxSize().placedWhen { shown }.draggable(rememberDraggableState { app.dragSheet(it) }, Orientation.Vertical, onDragStarted = { app.startSheetDrag() }, onDragStopped = { app.releaseSheet(it) })) {
        Box(Modifier.fillMaxSize().graphicsLayer {
            val p = app.sheet.value.coerceIn(0f, 1f)
            alpha = (p * 7f).coerceAtMost(1f); clip = p < .999f
            if (clip) shape = Growing(app.dock, p, app.dockRound.dp.toPx())
        }.background(Pal.bg).pointerInput(Unit) {}) { Light(Aura.current, 1f, listOf(.10f, .30f, .74f), drift = { drift.floatValue }) }
        BoxWithConstraints(Modifier.fillMaxSize().graphicsLayer { val p = app.sheet.value.coerceIn(0f, 1f); clip = p < .999f; if (clip) shape = Growing(app.dock, p, app.dockRound.dp.toPx()) }.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).statusBarsPadding().navigationBarsPadding()) {
            val wide = maxWidth > maxHeight; val roomy = maxHeight > 660.dp
            fun Modifier.arrives(from: Float, by: Dp = 46.dp) = graphicsLayer { val k = part(app.sheet.value, from, (from + .42f).coerceAtMost(1f)); alpha = k; translationY = (1f - k) * by.toPx() }
            val header: @Composable () -> Unit = {
                Row(Modifier.fillMaxWidth().height(64.dp).arrives(.3f).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    RoundButton(close, Modifier.size(48.dp)) { Icon(Icons.Rounded.KeyboardArrowDown, T("Згорнути"), Modifier.size(32.dp)) }
                    Column(Modifier.weight(1f).padding(horizontal = 6.dp)) {
                        PlaysOn(device.name, 13, Color.White.copy(alpha = .78f))
                        r.title?.takeIf { it.isNotBlank() }?.let { Text(it, Modifier.padding(top = 1.dp), fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                    }
                    BarGroup { DevicesButton() }
                }
            }
            val cover: @Composable (Modifier) -> Unit = { m ->
                BoxWithConstraints(m.draggable(rememberDraggableState { d -> scope.launch { swipe.snapTo(swipe.value + d) } }, Orientation.Horizontal, onDragStopped = { v ->
                    val far = 90.dp.value * app.scale
                    if (swipe.value < -far || v < -1500) { app.skip = 1; Link.remote(device.id, "next") } else if (swipe.value > far || v > 1500) { app.skip = -1; Link.remote(device.id, "prev") }
                    swipe.animateTo(0f, glide())
                }), contentAlignment = Alignment.Center) {
                    val side = minOf(maxWidth - 60.dp, maxHeight - 14.dp).coerceAtLeast(80.dp)
                    Box(Modifier.size(side).onGloballyPositioned { val b = it.boundsInRoot(); if (b != app.bigCover) app.bigCover = b })
                }
            }
            val controls: @Composable ColumnScope.() -> Unit = {
                Column(Modifier.fillMaxWidth().arrives(.36f).padding(start = 26.dp, end = 26.dp, top = 12.dp, bottom = if (roomy) 14.dp else 4.dp)) {
                    AnimatedContent(s, transitionSpec = { val way = app.skip; (slideInHorizontally(glide()) { it / 5 * way } + fadeIn(tween(220, 60))) togetherWith (slideOutHorizontally(tween(180)) { -it / 6 * way } + fadeOut(tween(110))) using SizeTransform(clip = false) }, contentKey = { it.id }, label = "title") { x ->
                        Column {
                            Text(x.title, style = title(25), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(x.artistText, Modifier.padding(top = 3.dp), color = Color.White.copy(alpha = .7f), fontSize = 16.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                SeekLine(pos, r.dur, r.playing && shown, Modifier.padding(horizontal = 26.dp).arrives(.42f)) { Link.remote(device.id, "seek", it) }
                val previous = { app.skip = -1; Link.remote(device.id, "prev") }; val next = { app.skip = 1; Link.remote(device.id, "next") }; val toggle = { Link.remote(device.id, "toggle") }
                if (Pal.minimal) LargeButtons(r.playing, false, previous, toggle, next, Modifier.arrives(.46f))
                else Row(Modifier.fillMaxWidth().arrives(.46f).padding(vertical = if (roomy) 8.dp else 0.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(26.dp, Alignment.CenterHorizontally)) {
                    RoundButton(previous, Modifier.size(60.dp)) { Icon(Icons.Rounded.SkipPrevious, T("Попередня"), Modifier.size(42.dp)) }
                    val corner by animateDpAsState(if (r.playing) 27.dp else 38.dp, bounce(), label = "play")
                    Box(Modifier.size(76.dp).press(.9f, onClick = toggle).background(Color.White, RoundedCornerShape(corner)), contentAlignment = Alignment.Center) { PlayPause(r.playing, 44.dp, Color(0xff14141a)) }
                    RoundButton(next, Modifier.size(60.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(42.dp)) }
                }
                Row(Modifier.padding(horizontal = 26.dp).padding(top = if (roomy) 8.dp else 0.dp).arrives(.5f), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.AutoMirrored.Rounded.VolumeDown, null, tint = Color.White.copy(alpha = .7f))
                    SoftSlider(vol ?: r.vol, { vol = it }, Modifier.weight(1f).padding(horizontal = 12.dp), color = Color.White) { vol?.let { Link.remote(device.id, "vol", it.toDouble()) } }
                    Icon(Icons.AutoMirrored.Rounded.VolumeUp, null, tint = Color.White.copy(alpha = .7f))
                }
                PillButton(Icons.Rounded.Smartphone, T("Слухати на телефоні"), Modifier.fillMaxWidth().padding(start = 26.dp, end = 26.dp, top = 8.dp, bottom = 14.dp).arrives(.54f)) { Link.pull(device.id) }
            }
            if (wide) Row(Modifier.fillMaxSize()) {
                Column(Modifier.weight(1f).fillMaxHeight()) { header(); cover(Modifier.weight(1f).fillMaxWidth()) }
                Column(Modifier.weight(1f).fillMaxHeight(), verticalArrangement = Arrangement.Center) { controls() }
            } else Column(Modifier.fillMaxSize()) { header(); cover(Modifier.weight(1f).fillMaxWidth()); controls() }
        }
        // The one cover there is: from the dock to its place, and with the finger to the sides.
        if (shown && !app.bigCover.isEmpty) {
            val big = app.bigCover
            Crossfade(s.thumbnail, Modifier.size(with(density) { big.width.toDp() }).graphicsLayer {
                val p = app.sheet.value.coerceIn(0f, 1.05f)
                val rest = Rect(big.center, big.width / 2 * mix(still, 1f, (1 - p).coerceIn(0f, 1f)))
                val at = mix(app.smallCover.takeIf { !it.isEmpty } ?: rest, rest, p)
                transformOrigin = TransformOrigin(0f, 0f)
                translationX = at.left + swipe.value * p; translationY = at.top; scaleX = at.width / size.width; scaleY = scaleX
                alpha = 1f - (abs(swipe.value) / (size.width * 1.3f)).coerceAtMost(.6f)
                clip = true; shape = RoundedCornerShape(CornerRadius(mix(13.dp.toPx(), coverRound.dp.toPx(), p) / scaleX.coerceAtLeast(.05f)).x)
                shadowElevation = 22.dp.toPx() * p
            }, tween(260), label = "cover") { Thumb(it, Modifier.fillMaxSize(), 1080, RectangleShape, small = 160) }
        }
    }
}
