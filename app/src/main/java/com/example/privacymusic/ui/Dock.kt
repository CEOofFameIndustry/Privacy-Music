package com.example.privacymusic.ui

import androidx.compose.animation.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.LibraryMusic
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.boundsInParent
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.Settings
import com.example.privacymusic.i18n.T
import com.example.privacymusic.net.Link
import com.example.privacymusic.ui.components.Layouts
import com.example.privacymusic.ui.components.defaultTabs
import com.example.privacymusic.ui.screens.MiniPlayer
import com.example.privacymusic.ui.screens.RemoteMiniPlayer
import com.example.privacymusic.ui.theme.*

internal data class Tab(val route: String, val label: String, val icon: ImageVector, val selectedIcon: ImageVector)
internal val tabs = listOf(
    Tab("home", "Головна", Icons.Outlined.Home, Icons.Rounded.Home),
    Tab("search", "Пошук", Icons.Outlined.Search, Icons.Rounded.Search),
    Tab("library", "Медіатека", Icons.Outlined.LibraryMusic, Icons.Rounded.LibraryMusic),
)

/** Room a page leaves at its end, so its last row can be scrolled out from under the dock. */
val LocalDock = compositionLocalOf { 0.dp }
@Composable fun dockPadding(horizontal: Dp = 0.dp, top: Dp = 0.dp, extra: Dp = 24.dp) = PaddingValues(horizontal, top, horizontal, LocalDock.current + extra)

const val MINI = 62
const val TABS = 58
/** Between the floating parts of the airy style's dock. */
const val GAP = 9
/** A window lower than this (a phone on its side) has the song and the tabs in one row. */
const val LOW = 480
val DockShape = RoundedCornerShape(28.dp)

/** The room the dock takes above the system's buttons. */
@Composable
fun dockSize(song: Boolean, low: Boolean): Dp = 8.dp + when { low -> MINI.dp; !song -> TABS.dp; Pal.minimal -> (TABS + GAP + MINI).dp; else -> (TABS + MINI).dp }

/** The page fades away under the dock and the system's buttons. (It is part of the page: the glass sees it too.) */
@Composable
fun BoxScope.DockShade() = Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(LocalDock.current + 20.dp)
    .background(if (liquid) Brush.verticalGradient(0f to Color.Transparent, .5f to Pal.bg.copy(alpha = .26f), .8f to Pal.bg.copy(alpha = .62f), 1f to Pal.bg) else Brush.verticalGradient(0f to Color.Transparent, .55f to Pal.bg.copy(alpha = .72f), 1f to Pal.bg)))

/**
 * Glass over the page: the song that plays, and the tabs under it. The dense style has both on one sheet, and the tabs
 * fold away while a page is scrolled down (the song stays). The airy one has them floating apart (see [Floating]).
 */
@Composable
fun BoxScope.Dock(glass: Glass, currentTab: String, playing: Boolean, remote: Link.Device?, onTab: (String) -> Unit) {
    val app = LocalApp.current
    val layout by Settings.layoutTabs.state.collectAsState()
    // Tab order is the user's (pencil on a main page).
    val order = Layouts.arrange(layout, defaultTabs()).mapNotNull { (id, _) -> tabs.firstOrNull { it.route == id } }
    val low = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < LOW
    val song = playing || remote != null
    val place = Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).navigationBarsPadding().padding(start = 10.dp, end = 10.dp, bottom = 8.dp).widthIn(max = if (low) 860.dp else 560.dp)
        // While the player grows out of the dock, the player draws this place.
        .graphicsLayer { alpha = 1f - (app.sheet.value * 5f).coerceIn(0f, 1f) }
    val mini: @Composable (Boolean) -> Unit = { small -> if (remote != null) RemoteMiniPlayer(remote, small) else MiniPlayer(small) { app.playerOpen = true } }
    if (Pal.minimal && !low) { Floating(glass, order, currentTab, song, place, onTab, mini); return }
    SideEffect { app.dockRound = 28f }
    val touch = rememberTouch()
    val frame = place.onGloballyPositioned { app.dock = it.boundsInRoot() }.touched(touch).glass(glass, DockShape, touch = touch).clip(DockShape)
    if (low) Row(frame.height(MINI.dp), verticalAlignment = Alignment.CenterVertically) {
        if (song) Box(Modifier.weight(1f)) { mini(false) }
        TabStrip(order, currentTab, Modifier.width(300.dp), onTab)
    } else Column(frame) {
        AnimatedVisibility(song, enter = expandVertically(glide()) + fadeIn(), exit = shrinkVertically(glide()) + fadeOut(tween(120))) { mini(false) }
        AnimatedVisibility(!app.tabsFolded || !song, enter = expandVertically(glide()) + fadeIn(tween(200, 60)), exit = shrinkVertically(glide()) + fadeOut(tween(110))) { TabStrip(order, currentTab, Modifier.fillMaxWidth(), onTab) }
    }
}

/**
 * The airy style's dock: the song in a capsule of its own over the tabs, the search in a round button next to them. While
 * a page is scrolled down, the tabs draw together into one round button and the song comes down between the two.
 */
@Composable
private fun Floating(glass: Glass, order: List<Tab>, currentTab: String, song: Boolean, modifier: Modifier, onTab: (String) -> Unit, mini: @Composable (Boolean) -> Unit) {
    val app = LocalApp.current
    val folded = app.tabsFolded && song
    val fold by animateFloatAsState(if (folded) 1f else 0f, glide(), label = "fold")
    val there by animateFloatAsState(if (song) 1f else 0f, glide(), label = "song")
    SideEffect { app.dockRound = MINI / 2f }
    val round = CircleShape
    val main = order.filter { it.route != "search" }; val search = tabs.first { it.route == "search" }
    val touch = rememberTouch(); val onSong = rememberTouch()
    androidx.compose.ui.layout.Layout(modifier = modifier, content = {
        Box(Modifier.graphicsLayer { alpha = there.coerceIn(0f, 1f) }.then(if (song) Modifier.onGloballyPositioned { app.dock = it.boundsInRoot() } else Modifier).touched(onSong).glass(glass, round, touch = onSong).clip(round)) { if (song || there > .01f) mini(folded) }
        Box(Modifier.touched(touch).glass(glass, round, touch = touch).clip(round)) {
            // Folded, the button brings the tabs back.
            val shown = main.firstOrNull { it.route == currentTab } ?: main.first()
            if (fold < .98f) TabStrip(main, currentTab, Modifier.fillMaxSize().graphicsLayer { alpha = 1f - (fold * 2f).coerceIn(0f, 1f) }, onTab)
            if (fold > .5f) Box(Modifier.fillMaxSize().graphicsLayer { alpha = (fold * 2f - 1f).coerceIn(0f, 1f) }.press(.9f) { app.tabsFolded = false }, contentAlignment = Alignment.Center) { Icon(if (shown.route == currentTab) shown.selectedIcon else shown.icon, T(shown.label), Modifier.size(26.dp), tint = if (shown.route == currentTab) Pal.accent else Color.White) }
        }
        val on = currentTab == "search"
        Box(Modifier.glass(glass, round).clip(round).press(.88f) { onTab("search") }.semantics { selected = on }, contentAlignment = Alignment.Center) { Icon(if (on) search.selectedIcon else search.icon, T(search.label), Modifier.size(26.dp), tint = if (on) Pal.accent else Color.White) }
    }) { parts, c ->
        val w = c.maxWidth; val h = TABS.dp.roundToPx(); val gap = GAP.dp.roundToPx(); val tall = MINI.dp.roundToPx()
        fun mix(a: Int, b: Int, k: Float) = (a + (b - a) * k).toInt()
        val f = fold.coerceIn(0f, 1f); val k = there.coerceIn(0f, 1f)
        val songW = mix(w, w - 2 * (h + gap), f); val tabsW = mix(w - h - gap, h, f)
        val total = mix(h + ((tall + gap) * k).toInt(), tall, f)
        val one = parts[0].measure(androidx.compose.ui.unit.Constraints.fixed(songW, tall)); val two = parts[1].measure(androidx.compose.ui.unit.Constraints.fixed(tabsW, h)); val three = parts[2].measure(androidx.compose.ui.unit.Constraints.fixed(h, h))
        layout(w, total) {
            val low = total - h - ((tall - h) / 2f * f).toInt()
            two.place(0, low); three.place(w - h, low); one.place(mix(0, h + gap, f), 0)
        }
    }
}

/** The tabs of a dock. One drop of glass flows to the open one. */
@Composable
private fun TabStrip(order: List<Tab>, current: String, modifier: Modifier, onTab: (String) -> Unit) {
    val at = remember { mutableStateMapOf<String, androidx.compose.ui.geometry.Rect>() }
    val here = order.indexOfFirst { it.route == current }
    val drop = at[current]?.takeIf { here >= 0 }?.let { flowing(it.left, it.right, here) }
    Row(modifier.height(TABS.dp).padding(7.dp).drawBehind {
        val (l, r) = drop ?: return@drawBehind
        val o = androidx.compose.ui.graphics.Outline.Rounded(androidx.compose.ui.geometry.RoundRect(l.value, 0f, r.value.coerceAtLeast(l.value + 1f), size.height, androidx.compose.ui.geometry.CornerRadius(size.height / 2)))
        dropOf(o, if (liquid) 1.25f else 1.18f)
    }, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        order.forEach { tab -> key(tab.route) { TabButton(tab, tab.route == current, Modifier.onGloballyPositioned { at[tab.route] = it.boundsInParent() }) { onTab(tab.route) } } }
    }
}

/** A tab: the open one is wider and says its name. */
@Composable
private fun RowScope.TabButton(tab: Tab, on: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val open by animateFloatAsState(if (on) 1f else 0f, glide(), label = "tab")
    val source = remember { MutableInteractionSource() }
    Row(Modifier.weight(1f + .75f * open).fillMaxHeight().then(modifier).gives(source, .93f).clip(CircleShape)
        .clickable(source, null, role = Role.Tab, onClick = onClick).semantics { selected = on }, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(if (on) tab.selectedIcon else tab.icon, T(tab.label), Modifier.size(25.dp), tint = if (on) Pal.accent else Color.White.copy(alpha = .8f))
        AnimatedVisibility(on, enter = expandHorizontally(glide()) + fadeIn(tween(220, 80)), exit = shrinkHorizontally(glide()) + fadeOut(tween(80))) {
            Text(T(tab.label), Modifier.padding(start = 9.dp), fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
        }
    }
}
