package com.example.privacymusic.ui.components

import com.example.privacymusic.ui.theme.*
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.border
import com.example.privacymusic.i18n.T


import androidx.compose.foundation.*
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyHorizontalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PageSize
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.example.privacymusic.data.*
import com.example.privacymusic.net.Parser
import com.example.privacymusic.playback.Downloads
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.flies
import androidx.compose.ui.composed
import androidx.compose.animation.core.animateFloat
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.draw.drawBehind

/** A cover. [small]: a copy of that size is probably in memory already and is shown until the sharp one is ready. */
@Composable
fun Thumb(url: String?, modifier: Modifier = Modifier, size: Int = 226, shape: androidx.compose.ui.graphics.Shape = RoundedCornerShape(Pal.corner), fallback: ImageVector = Icons.Rounded.MusicNote, small: Int? = null) {
    Box(modifier.clip(shape).background(Pal.chip), contentAlignment = Alignment.Center) {
        if (url == null) Icon(fallback, null, tint = Dim, modifier = Modifier.fillMaxSize(0.45f))
        else {
            val context = androidx.compose.ui.platform.LocalContext.current
            val model = remember(url, size, small) {
                coil3.request.ImageRequest.Builder(context).data(Parser.resize(url, size)).apply { if (small != null) placeholderMemoryCacheKey(Parser.resize(url, small)) }.build()
            }
            AsyncImage(model = model, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
    }
}

/** A segmented control: a drop glides to the chosen part, its front edge first ([selected] −1 = none is). */
@Composable
fun Segments(count: Int, selected: Int, onPick: (Int) -> Unit, modifier: Modifier = Modifier, height: Dp = 42.dp, patch: Color = Color.White, enabled: (Int) -> Boolean = { true }, content: @Composable (Int, Boolean) -> Unit) {
    val (left, right) = flowing(selected.coerceAtLeast(0).toFloat(), selected.coerceAtLeast(0) + 1f, selected)
    val lit by androidx.compose.animation.core.animateFloatAsState(if (selected >= 0) 1f else 0f, androidx.compose.animation.core.tween(180), label = "lit")
    val shape = RoundedCornerShape(height * .42f)
    Row(modifier.height(height).groove(shape).drawBehind {
        val pad = 3.5.dp.toPx(); val w = (size.width - pad * 2) / count; val r = androidx.compose.ui.geometry.CornerRadius(height.toPx() * .42f - pad)
        val box = androidx.compose.ui.geometry.Rect(pad + w * left.value, pad, pad + w * right.value, size.height - pad)
        if (liquid) { if (lit > 0f) dropOf(androidx.compose.ui.graphics.Outline.Rounded(androidx.compose.ui.geometry.RoundRect(box, r)), 2.1f * lit, if (patch == Color.White) null else patch.copy(alpha = .86f * lit)) }
        else drawRoundRect(patch.copy(alpha = patch.alpha * lit * .94f), box.topLeft, box.size, r)
    }) {
        repeat(count) { i ->
            Box(Modifier.weight(1f).fillMaxHeight().press(.94f, enabled(i)) { onPick(i) }, contentAlignment = Alignment.Center) { content(i, i == selected) }
        }
    }
}

/** A value on a line: thin at rest, the knob grows under the finger. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SoftSlider(value: Float, onChange: (Float) -> Unit, modifier: Modifier = Modifier, range: ClosedFloatingPointRange<Float> = 0f..1f, color: Color = Pal.accent, onDone: (() -> Unit)? = null) {
    val source = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
    val held by source.collectIsDraggedAsState(); val down by source.collectIsPressedAsState()
    val k by androidx.compose.animation.core.animateFloatAsState(if (held || down) 1f else 0f, bounce(), label = "knob")
    Slider(value, onChange, modifier.height(40.dp), onValueChangeFinished = onDone, valueRange = range, interactionSource = source,
        // Held, the knob turns into a drop of clear glass with the line seen through it.
        thumb = { Box(Modifier.size(if (liquid) 30.dp else 22.dp, 22.dp).graphicsLayer { val s = 1f + .3f * k; scaleX = s; scaleY = s }.drawBehind {
            val o = CircleShape.createOutline(size, layoutDirection, this)
            if (!liquid) drawOutline(o, Color.White)
            else { drawOutline(o, Color.White.copy(alpha = 1f - .74f * k.coerceIn(0f, 1f))); if (k > 0f) dropOf(o, 1.4f * k.coerceIn(0f, 1f)) }
        }) },
        track = { s ->
            Canvas(Modifier.fillMaxWidth().height(22.dp)) {
                val part = ((s.value - range.start) / (range.endInclusive - range.start)).coerceIn(0f, 1f); val h = (5f + 2f * k.coerceIn(0f, 1f)).dp.toPx(); val y = (size.height - h) / 2
                val r = androidx.compose.ui.geometry.CornerRadius(h / 2)
                drawRoundRect(Color.White.copy(alpha = .18f), androidx.compose.ui.geometry.Offset(0f, y), androidx.compose.ui.geometry.Size(size.width, h), r)
                drawRoundRect(color, androidx.compose.ui.geometry.Offset(0f, y), androidx.compose.ui.geometry.Size(size.width * part, h), r)
            }
        })
}

fun formatDuration(seconds: Int?): String = seconds?.let { s -> if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60) }.orEmpty()

fun YTItem.subtitleText(): String = when (this) {
    is Song -> listOf(artistText, album?.name.orEmpty().takeIf { artists.isNotEmpty() }.orEmpty(), formatDuration(duration))
        .filter { it.isNotBlank() }.joinToString(" • ").ifBlank { extra.orEmpty() }
    is AlbumItem -> subtitle.ifBlank { artists.joinToString(", ") { it.name } }
    is PlaylistItem -> subtitle
    is ArtistItem -> subtitle
    is NavItem -> ""
    is LocalPlaylistItem -> T("Плейлист • {0}", count)
}

/** Four bars that move while the music plays and rest on pause. */
@Composable
fun NowPlayingBars(modifier: Modifier = Modifier, color: Color = Color.White) {
    val playing by Playback.isPlaying.collectAsState()
    val t = remember { mutableFloatStateOf(0f) }
    LaunchedEffect(playing) { while (playing) { kotlinx.coroutines.delay(42); t.floatValue += .042f } }
    val up by androidx.compose.animation.core.animateFloatAsState(if (playing) 1f else 0f, androidx.compose.animation.core.tween(320), label = "bars")
    Canvas(modifier.semantics { contentDescription = T("Зараз грає") }) {
        val w = size.width / 5.6f; val step = (size.width - w) / 3
        for (i in 0..3) {
            val k = .5f + .5f * kotlin.math.sin(t.floatValue * (5.2f + i * 1.35f) + i * 1.9f) * kotlin.math.cos(t.floatValue * (2.1f + i * .4f))
            val h = size.height * (.2f + .8f * k.coerceIn(0f, 1f) * up)
            drawRoundRect(color, androidx.compose.ui.geometry.Offset(i * step, size.height - h), androidx.compose.ui.geometry.Size(w, h), androidx.compose.ui.geometry.CornerRadius(w / 2))
        }
    }
}

/** Standard list row used everywhere (songs, albums, artists, playlists). */
@Composable
fun ItemRow(item: YTItem, onClick: () -> Unit, onMenu: (() -> Unit)?, modifier: Modifier = Modifier, index: Int? = null, trailing: @Composable (() -> Unit)? = null) {
    // The row is drawn again only when ITS state changes, not with every song or every step of any download.
    val current = Playback.current.collectAsState()
    val downloads = Downloads.progress.collectAsState()
    val playingThis by remember(item) { derivedStateOf { item is Song && current.value?.id == item.id } }
    val downloading by remember(item) { derivedStateOf { item is Song && downloads.value.containsKey(item.id) } }
    val app = LocalApp.current
    // An album's cover flies to its page.
    val key = remember(item) { "row:" + item.key }
    Row(modifier.fillMaxWidth().combinedClickable(onClick = { if (item !is Song) app.flight = key; onClick() }, onLongClick = onMenu).padding(start = Look.side, end = 4.dp, top = Look.row, bottom = Look.row), verticalAlignment = Alignment.CenterVertically) {
        if (index != null) {
            Box(Modifier.width(30.dp), contentAlignment = Alignment.Center) {
                if (playingThis) NowPlayingBars(Modifier.size(17.dp, 15.dp), Pal.accent) else Text("${index}", color = Dim, fontSize = 15.sp, fontWeight = FontWeight.Medium)
            }
            Spacer(Modifier.width(12.dp))
        } else {
            val shape = if (item is ArtistItem) CircleShape else RoundedCornerShape(Pal.corner)
            Box(Modifier.size(Look.cover)) {
                Thumb(item.thumbnail, Modifier.flies(if (app.flight == key) "cover" else null, shape).fillMaxSize(), 160, shape, if (item is ArtistItem) Icons.Rounded.Person else Icons.Rounded.MusicNote)
                if (playingThis) Box(Modifier.fillMaxSize().clip(shape).background(Color.Black.copy(alpha = .54f)), contentAlignment = Alignment.Center) { NowPlayingBars(Modifier.size(20.dp, 18.dp)) }
            }
            Spacer(Modifier.width(14.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = if (Pal.minimal) FontWeight.SemiBold else FontWeight.Medium, fontSize = Look.name, color = if (playingThis) Pal.accent else Color.Unspecified)
            Row(Modifier.padding(top = 1.dp), verticalAlignment = Alignment.CenterVertically) {
                if ((item as? Song)?.explicit == true || (item as? AlbumItem)?.explicit == true) ExplicitBadge()
                if (downloading) Icon(Icons.Rounded.Downloading, null, Modifier.size(15.dp).padding(end = 3.dp), tint = Pal.accent)
                Text(if (item is LocalPlaylistItem) item.subtitleText() else remember(item) { item.subtitleText() }, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Dim, fontSize = Look.note)
            }
        }
        trailing?.invoke()
        if (onMenu != null) RoundButton(onMenu, Modifier.size(46.dp)) { Icon(Icons.Rounded.MoreVert, T("Більше"), Modifier.size(22.dp), tint = Dim) }
    }
}

/** The two big buttons under a header: Play (in the accent colour) and Shuffle. */
@Composable
fun PillButton(icon: ImageVector, label: String, modifier: Modifier = Modifier, enabled: Boolean = true, main: Boolean = false, onClick: () -> Unit) {
    val on = if (main) Pal.onAccent else Color.White
    Row(modifier.height(50.dp).press(.96f, enabled, onClick = onClick).graphicsLayer { alpha = if (enabled) 1f else .4f }.drop(RoundedCornerShape(25.dp), color = if (main) Pal.accent else null).padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(22.dp), tint = on); Spacer(Modifier.width(7.dp))
        Text(label, color = on, fontWeight = FontWeight.SemiBold, fontSize = 15.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** A small button with words only: what can be done with one row or line. */
@Composable
fun SmallButton(label: String, modifier: Modifier = Modifier, enabled: Boolean = true, main: Boolean = false, onClick: () -> Unit) =
    Box(modifier.height(38.dp).press(.94f, enabled, onClick = onClick).graphicsLayer { alpha = if (enabled) 1f else .4f }.drop(CircleShape, 1.15f, if (main) Pal.accent else null).padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
        Text(label, color = if (main) Pal.onAccent else Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }

/** Something to type in: a soft pill whose edge lights up while it is typed in. */
@Composable
fun Field(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, lines: Int = 1, keyboard: androidx.compose.foundation.text.KeyboardOptions = androidx.compose.foundation.text.KeyboardOptions.Default, onDone: (() -> Unit)? = null) {
    var focused by remember { mutableStateOf(false) }
    val edge by androidx.compose.animation.animateColorAsState(if (focused) Pal.accent.copy(alpha = .8f) else Color.Transparent, label = "edge")
    val shape = RoundedCornerShape(if (lines > 1) 20.dp else 25.dp)
    androidx.compose.foundation.text.BasicTextField(value, onChange, modifier.onFocusChanged { focused = it.isFocused }, singleLine = lines == 1, minLines = lines, textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 16.sp, lineHeight = 22.sp),
        cursorBrush = androidx.compose.ui.graphics.SolidColor(Pal.accent), keyboardOptions = keyboard, keyboardActions = if (onDone != null) androidx.compose.foundation.text.KeyboardActions(onAny = { onDone() }) else androidx.compose.foundation.text.KeyboardActions.Default) { inner ->
        Box(Modifier.fillMaxWidth().heightIn(min = 50.dp).drop(shape, .8f).border(1.5.dp, edge, shape).padding(horizontal = 18.dp, vertical = 13.dp), contentAlignment = if (lines > 1) Alignment.TopStart else Alignment.CenterStart) {
            if (value.isEmpty()) Text(hint, color = Dim, fontSize = 16.sp, maxLines = lines, overflow = TextOverflow.Ellipsis)
            inner()
        }
    }
}

@Composable
fun ExplicitBadge() {
    Box(Modifier.padding(end = 4.dp).size(14.dp).clip(RoundedCornerShape(2.dp)).background(Dim), contentAlignment = Alignment.Center) {
        Text("E", color = Color.Black, fontSize = 9.sp, fontWeight = FontWeight.Bold)
    }
}

/** Square / round card used in horizontal carousels. [place]: where it is ("shelf:index"), so its cover can fly to the page it opens. */
@Composable
fun ItemCard(item: YTItem, onClick: () -> Unit, onMenu: () -> Unit, width: Dp = Look.card, place: String? = null) {
    val app = LocalApp.current
    val round = item is ArtistItem
    val wide = item is Song && item.isVideo
    val key = remember(item, place) { "card:" + (place ?: "") + ":" + item.key }
    val shape = if (round) CircleShape else RoundedCornerShape(Pal.corner + (if (Pal.minimal) 14.dp else 6.dp))
    val align = if (round) androidx.compose.ui.text.style.TextAlign.Center else null
    Column(Modifier.width(if (wide) width * 1.55f else width).press(.955f, onLongClick = onMenu) { if (item !is Song) app.flight = key; onClick() }) {
        Thumb(item.thumbnail, Modifier.flies(if (app.flight == key) "cover" else null, shape).fillMaxWidth().aspectRatio(if (wide) 16f / 9f else 1f), if (Pal.minimal) 544 else 400, shape, if (round) Icons.Rounded.Person else Icons.Rounded.Album)
        Spacer(Modifier.height(if (Pal.minimal) 12.dp else 9.dp))
        Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = if (Pal.minimal) 16.sp else 14.5.sp, modifier = if (round) Modifier.fillMaxWidth() else Modifier, textAlign = align)
        val sub = item.subtitleText()
        if (sub.isNotBlank()) Text(sub, maxLines = 1, overflow = TextOverflow.Ellipsis, color = Dim, fontSize = Look.note, modifier = Modifier.padding(top = 1.dp).then(if (round) Modifier.fillMaxWidth() else Modifier), textAlign = align)
    }
}

/** A small tile for things opened often (the pinned ones): two in a row. */
@Composable
fun ItemTile(item: YTItem, onClick: () -> Unit, onMenu: () -> Unit, modifier: Modifier = Modifier) {
    val app = LocalApp.current
    val key = remember(item) { "tile:" + item.key }
    val shape = if (item is ArtistItem) CircleShape else RoundedCornerShape(11.dp)
    Row(modifier.height(64.dp).press(.96f, onLongClick = onMenu) { if (item !is Song) app.flight = key; onClick() }.drop(RoundedCornerShape(18.dp)).padding(7.dp), verticalAlignment = Alignment.CenterVertically) {
        Thumb(item.thumbnail, Modifier.flies(if (app.flight == key) "cover" else null, shape).size(50.dp), 160, shape, if (item is ArtistItem) Icons.Rounded.Person else Icons.Rounded.Album)
        Text(item.title, Modifier.padding(start = 11.dp, end = 6.dp), maxLines = 2, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp, lineHeight = 16.5.sp)
    }
}

/** The airy style's tile: the cover from edge to edge, the name over its darkened foot. */
@Composable
fun Poster(item: YTItem, onClick: () -> Unit, onMenu: () -> Unit, modifier: Modifier = Modifier) {
    val app = LocalApp.current
    val key = remember(item) { "poster:" + item.key }
    val shape = RoundedCornerShape(28.dp)
    Box(modifier.size(168.dp, 212.dp).press(.96f, onLongClick = onMenu) { if (item !is Song) app.flight = key; onClick() }.clip(shape)) {
        Thumb(item.thumbnail, Modifier.flies(if (app.flight == key) "cover" else null, shape).fillMaxSize(), 544, androidx.compose.ui.graphics.RectangleShape, if (item is ArtistItem) Icons.Rounded.Person else Icons.Rounded.Album)
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(.42f to Color.Transparent, .74f to Color.Black.copy(alpha = .62f), 1f to Color.Black.copy(alpha = .8f))).drawBehind { rimOf(shape.createOutline(size, layoutDirection, this), .8f, 2.dp) })
        Column(Modifier.align(Alignment.BottomStart).padding(horizontal = 16.dp, vertical = 15.dp)) {
            Text(item.title, style = title(17), maxLines = 2, overflow = TextOverflow.Ellipsis)
            val sub = if (item is ArtistItem) T("Виконавець") else item.subtitleText()
            if (sub.isNotBlank()) Text(sub, Modifier.padding(top = 2.dp), color = Color.White.copy(alpha = .74f), fontSize = 12.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** A genre or mood: a tile in its own colour (deepened, so the name reads on any of them). */
@Composable
fun NavButton(item: NavItem, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val own = item.color?.let { Color(it.toInt()).copy(alpha = 1f) } ?: Color(0xff6a6a78)
    fun deep(k: Float) = androidx.compose.ui.graphics.lerp(Color(0xff14141c), own, k)
    Box(modifier.height(if (Pal.minimal) 104.dp else 78.dp).press(.95f, onClick = onClick).clip(RoundedCornerShape(if (Pal.minimal) 26.dp else 18.dp)).background(Brush.linearGradient(listOf(deep(.82f), deep(.52f), deep(.3f)))).drawBehind {
        val c = androidx.compose.ui.geometry.Offset(size.width - 4.dp.toPx(), 0f)
        drawCircle(Color.White.copy(alpha = .09f), 58.dp.toPx(), c); drawCircle(Color.White.copy(alpha = .12f), 36.dp.toPx(), c)
    }) {
        Text(item.title, Modifier.align(Alignment.BottomStart).padding(horizontal = 14.dp, vertical = 11.dp), maxLines = 2, overflow = TextOverflow.Ellipsis, style = title(if (Pal.minimal) 17 else 15))
    }
}

@Composable
fun ShelfHeader(title: String?, strapline: String? = null, onMore: (() -> Unit)? = null, onPlay: (() -> Unit)? = null, thumbnail: String? = null, onRefresh: (() -> Unit)? = null) {
    if (title == null && strapline == null) { Spacer(Modifier.height(8.dp)); return }
    // The title itself opens the whole shelf; what can be done with it stands on the right.
    Row(Modifier.fillMaxWidth().padding(start = Look.side, end = 8.dp, top = if (Pal.minimal) 40.dp else 26.dp, bottom = if (Pal.minimal) 14.dp else 10.dp), verticalAlignment = Alignment.CenterVertically) {
        if (thumbnail != null) { Thumb(thumbnail, Modifier.size(42.dp), 120, CircleShape); Spacer(Modifier.width(12.dp)) }
        Column(Modifier.weight(1f).then(if (onMore != null) Modifier.press(.97f, onClick = onMore) else Modifier)) {
            if (title != null) Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f, fill = false), style = title(Look.shelf), maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (onMore != null) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, T("Більше"), Modifier.size(26.dp), tint = Dim)
            }
            if (strapline != null && !Pal.minimal) Text(strapline.lowercase().replaceFirstChar { it.titlecase() }, Modifier.padding(top = 2.dp), color = Dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (onRefresh != null) RefreshIcon(onRefresh, Dim)
        if (onPlay != null) RoundButton(onPlay, Modifier.padding(start = 4.dp, end = 6.dp).size(38.dp), color = Pal.chip) { Icon(Icons.Rounded.PlayArrow, T("Відтворити все"), Modifier.size(24.dp)) }
    }
}

/** "Pick again": spins once per tap so the new picks feel like a fresh shuffle. */
@Composable
private fun RefreshIcon(onClick: () -> Unit, tint: androidx.compose.ui.graphics.Color) {
    var turns by remember { mutableStateOf(0) }
    val angle by androidx.compose.animation.core.animateFloatAsState(turns * 360f, androidx.compose.animation.core.spring(.7f, 90f), label = "spin")
    RoundButton({ turns++; onClick() }, Modifier.size(44.dp)) { Icon(Icons.Rounded.Refresh, T("Підібрати наново"), Modifier.graphicsLayer { rotationZ = angle }, tint = tint) }
}

/** Callbacks a shelf needs; provided by the screen. */
class ItemActions(
    val open: (YTItem, List<YTItem>) -> Unit,
    val menu: (YTItem) -> Unit,
    val endpoint: (Endpoint, String?) -> Unit,
)

@Composable
fun ShelfView(shelf: Shelf, actions: ItemActions, startIndex: Int = 0, numbered: Boolean = false, onRefresh: (() -> Unit)? = null) {
    val onMore = shelf.more?.let { e -> { actions.endpoint(e, shelf.title) } }
    val onPlay = shelf.play?.let { e -> { actions.endpoint(e, shelf.title) } }
    when (shelf.style) {
        ShelfStyle.QUICK_PICKS -> {
            ShelfHeader(shelf.title, shelf.strapline, onMore, onPlay, onRefresh = onRefresh)
            val pages = shelf.items.chunked(if (Pal.minimal) 3 else 4)
            val pager = rememberPagerState { pages.size }
            // The airy style lays them on cards of glass.
            if (Pal.minimal) HorizontalPager(pager, contentPadding = PaddingValues(start = Look.side, end = Look.side + 18.dp), pageSpacing = 12.dp, verticalAlignment = Alignment.Top) { p ->
                Column(Modifier.graphicsLayer { val off = kotlin.math.abs((pager.currentPage - p) + pager.currentPageOffsetFraction).coerceAtMost(1f); val k = 1f - .05f * off; scaleX = k; scaleY = k; alpha = 1f - .35f * off }.drop(RoundedCornerShape(30.dp), .8f).padding(vertical = 9.dp)) {
                    pages[p].forEach { item -> ItemRow(item, { actions.open(item, shelf.items) }, { actions.menu(item) }) }
                }
            } else
            HorizontalPager(pager, pageSize = PageSize.Fixed(androidx.compose.ui.platform.LocalConfiguration.current.screenWidthDp.dp - 48.dp),
                verticalAlignment = Alignment.Top) { p ->
                Column(Modifier.graphicsLayer { val off = kotlin.math.abs((pager.currentPage - p) + pager.currentPageOffsetFraction).coerceAtMost(1f); alpha = 1f - .4f * off }) { pages[p].forEach { item -> ItemRow(item, { actions.open(item, shelf.items) }, { actions.menu(item) }) } }
            }
        }
        ShelfStyle.CAROUSEL -> {
            ShelfHeader(shelf.title, shelf.strapline, onMore, onPlay, onRefresh = onRefresh)
            LazyRow(contentPadding = PaddingValues(horizontal = Look.side), horizontalArrangement = Arrangement.spacedBy(if (Pal.minimal) 18.dp else 14.dp)) {
                itemsIndexed(shelf.items, key = { i, it -> "${i}:${it.key}" }) { i, item -> ItemCard(item, { actions.open(item, shelf.items) }, { actions.menu(item) }, if (Pal.minimal && item is ArtistItem) 164.dp else Look.card, place = "${shelf.id ?: shelf.title}:${i}") }
            }
        }
        ShelfStyle.NAV_GRID -> {
            ShelfHeader(shelf.title, shelf.strapline, onMore)
            // Many: rows that scroll sideways; a few: a plain two-column grid.
            val items = shelf.items.filterIsInstance<NavItem>()
            if (items.size <= 8) items.chunked(2).forEach { row ->
                Row(Modifier.padding(horizontal = Look.side, vertical = 5.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    row.forEach { NavButton(it, { actions.open(it, shelf.items) }, Modifier.weight(1f)) }
                    if (row.size == 1) Spacer(Modifier.weight(1f))
                }
            } else LazyHorizontalGrid(GridCells.Fixed(3), Modifier.height((3 * (if (Pal.minimal) 104 else 78) + 20).dp), contentPadding = PaddingValues(horizontal = Look.side),
                horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                itemsIndexed(items, key = { i, it -> "${i}:${it.key}" }) { _, item -> NavButton(item, { actions.open(item, shelf.items) }, Modifier.width(166.dp)) }
            }
        }
        ShelfStyle.GRID -> {
            ShelfHeader(shelf.title, shelf.strapline, onMore)
            shelf.items.chunked(2).forEach { row ->
                Row(Modifier.padding(horizontal = Look.side, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    row.forEach { item -> Box(Modifier.weight(1f)) { ItemCard(item, { actions.open(item, shelf.items) }, { actions.menu(item) }, width = 400.dp, place = "grid") } }
                    if (row.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
        ShelfStyle.TOP_RESULT -> {
            ShelfHeader(shelf.title ?: T("Найкращий результат"))
            val main = shelf.items.firstOrNull() ?: return
            Column(Modifier.fillMaxWidth().padding(horizontal = Look.side).drop(RoundedCornerShape(24.dp))) {
                Row(Modifier.fillMaxWidth().clickable { actions.open(main, shelf.items) }.padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Thumb(main.thumbnail, Modifier.size(84.dp), 300, if (main is ArtistItem) CircleShape else RoundedCornerShape(16.dp))
                    Column(Modifier.padding(start = 16.dp).weight(1f)) {
                        Text(main.title, style = title(20), maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(main.subtitleText(), Modifier.padding(top = 4.dp), color = Dim, fontSize = 13.sp, maxLines = 2)
                    }
                    RoundButton({ actions.menu(main) }, Modifier.size(44.dp)) { Icon(Icons.Rounded.MoreVert, T("Більше"), tint = Dim) }
                }
                Row(Modifier.padding(start = 14.dp, end = 14.dp, bottom = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton(Icons.Rounded.PlayArrow, if (main is ArtistItem) T("Відкрити") else T("Відтворити"), Modifier.weight(1f), main = true) {
                        when (main) {
                            is Song -> Playback.playSong(main)
                            is ArtistItem -> actions.open(main, emptyList())
                            is AlbumItem -> main.playlistId?.let { Playback.playEndpoint(WatchEndpoint(playlistId = it), main.title) } ?: actions.open(main, emptyList())
                            is PlaylistItem -> main.playlistId?.let { Playback.playEndpoint(WatchEndpoint(playlistId = it), main.title) } ?: actions.open(main, emptyList())
                            else -> actions.open(main, emptyList())
                        }
                    }
                    if (main is Song) PillButton(Icons.Rounded.Sensors, T("Радіо"), Modifier.weight(1f)) { Playback.startRadio(main) }
                }
            }
            shelf.items.drop(1).forEach { item -> ItemRow(item, { actions.open(item, shelf.items) }, { actions.menu(item) }) }
        }
        ShelfStyle.DESCRIPTION -> {
            ShelfHeader(shelf.title)
            ExpandableText(shelf.text.orEmpty(), Modifier.padding(horizontal = Look.side))
        }
        ShelfStyle.LIST -> {
            ShelfHeader(shelf.title, shelf.strapline, onMore, onPlay)
            shelf.items.forEachIndexed { i, item ->
                ItemRow(item, { actions.open(item, shelf.items) }, { actions.menu(item) }, index = if (numbered) startIndex + i + 1 else null)
            }
        }
    }
}

@Composable
fun ExpandableText(text: String, modifier: Modifier = Modifier, collapsedLines: Int = 3) {
    var expanded by remember { mutableStateOf(false) }
    Text(text, modifier.clickable { expanded = !expanded }.animateContentSize(), color = Dim, fontSize = 14.sp,
        maxLines = if (expanded) Int.MAX_VALUE else collapsedLines, overflow = TextOverflow.Ellipsis)
}

@Composable
fun ChipsRow(chips: List<Pair<String, Boolean>>, onClick: (Int) -> Unit, modifier: Modifier = Modifier) {
    val list = androidx.compose.foundation.lazy.rememberLazyListState()
    val on = chips.indexOfFirst { it.second }
    // The chosen one is brought to the middle, so its neighbours can be reached.
    LaunchedEffect(on) { if (on >= 0) list.layoutInfo.let { l -> l.visibleItemsInfo.firstOrNull { it.index == on }?.let { list.animateScrollBy(it.offset + it.size / 2f - (l.viewportEndOffset + l.viewportStartOffset) / 2f, glide()) } ?: list.animateScrollToItem(on) } }
    LazyRow(modifier, state = list, contentPadding = PaddingValues(horizontal = Look.side), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(chips.size) { i -> Chip(chips[i].first, chips[i].second) { onClick(i) } }
    }
}

@Composable
fun Chip(label: String, selected: Boolean, trailing: @Composable (() -> Unit)? = null, onClick: () -> Unit) {
    val on by androidx.compose.animation.core.animateFloatAsState(if (selected) 1f else 0f, androidx.compose.animation.core.tween(180), label = "chip")
    Row(Modifier.height(38.dp).press(.93f, onClick = onClick).drop(CircleShape).drawBehind { if (on > 0f) drawRect(Color.White.copy(alpha = on)) }.padding(start = 16.dp, end = if (trailing != null) 10.dp else 16.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = if (selected) Color(0xff14141a) else Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
        if (trailing != null) CompositionLocalProvider(LocalContentColor provides if (selected) Color(0xff14141a) else Color.White) { trailing() }
    }
}

@Composable
fun Loading(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Pal.accent, strokeWidth = 3.dp, trackColor = Pal.chip) }
}

/** Quiet shapes of what is still loading, with light passing over them. */
internal fun Modifier.shine(shape: androidx.compose.ui.graphics.Shape): Modifier = composed {
    val x by androidx.compose.animation.core.rememberInfiniteTransition(label = "shine").animateFloat(-1f, 2f, androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.tween(1400)), label = "x")
    clip(shape).background(Color.White.copy(alpha = .08f)).drawBehind {
        val w = size.width.coerceAtLeast(120.dp.toPx())
        drawRect(Brush.linearGradient(listOf(Color.Transparent, Color.White.copy(alpha = .08f), Color.Transparent), androidx.compose.ui.geometry.Offset(x * w, 0f), androidx.compose.ui.geometry.Offset(x * w + w * .7f, size.height)))
    }
}
@Composable
fun SkeletonRows(n: Int, modifier: Modifier = Modifier) {
    Column(modifier) {
        repeat(n) { i ->
            Row(Modifier.fillMaxWidth().padding(horizontal = Look.side, vertical = Look.row), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(Look.cover).shine(RoundedCornerShape(Pal.corner)))
                Column(Modifier.padding(start = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(Modifier.fillMaxWidth(.42f + (i * 17 % 30) / 100f).height(13.dp).shine(CircleShape)); Box(Modifier.fillMaxWidth(.26f + (i * 11 % 20) / 100f).height(11.dp).shine(CircleShape))
                }
            }
        }
    }
}
@Composable
fun SkeletonShelf() {
    Column {
        Box(Modifier.padding(start = Look.side, top = 28.dp, bottom = 14.dp).size(190.dp, 22.dp).shine(CircleShape))
        Row(Modifier.padding(start = Look.side).wrapContentWidth(Alignment.Start, unbounded = true), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            repeat(3) { Column { Box(Modifier.size(Look.card).shine(RoundedCornerShape(Pal.corner + 6.dp))); Box(Modifier.padding(top = 10.dp).size(110.dp, 13.dp).shine(CircleShape)) } }
        }
    }
}

@Composable
fun ErrorBox(message: String, retry: (() -> Unit)?, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(76.dp).drop(CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.CloudOff, null, Modifier.size(34.dp), tint = Dim) }
        Spacer(Modifier.height(16.dp))
        Text(message, color = Dim, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        if (retry != null) PillButton(Icons.Rounded.Refresh, T("Повторити"), Modifier.padding(top = 16.dp), onClick = retry)
    }
}

@Composable
fun EmptyState(icon: ImageVector, title: String, text: String, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxWidth().padding(40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(84.dp).drop(CircleShape), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(38.dp), tint = Pal.accent) }
        Spacer(Modifier.height(18.dp))
        Text(title, style = title(19), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        Spacer(Modifier.height(6.dp))
        Text(text, color = Dim, textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontSize = 14.sp)
    }
}
