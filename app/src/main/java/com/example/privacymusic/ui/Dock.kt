package com.example.privacymusic.ui

import androidx.compose.animation.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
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
/** A window lower than this (a phone on its side) has the song and the tabs in one row. */
const val LOW = 480
val DockShape = RoundedCornerShape(28.dp)

/**
 * One sheet of glass over the page: the song that plays, and the tabs under it. The tabs fold away while a page is
 * scrolled down (the song stays), and come back with the first move up.
 */
@Composable
fun BoxScope.Dock(glass: Glass, currentTab: String, playing: Boolean, remote: Link.Device?, onTab: (String) -> Unit) {
    val app = LocalApp.current
    val layout by Settings.layoutTabs.state.collectAsState()
    // Tab order is the user's (pencil on a main page).
    val order = Layouts.arrange(layout, defaultTabs()).mapNotNull { (id, _) -> tabs.firstOrNull { it.route == id } }
    // The page fades away under the dock and the system's buttons.
    Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(LocalDock.current + 20.dp)
        .background(Brush.verticalGradient(0f to Color.Transparent, .55f to Pal.bg.copy(alpha = .72f), 1f to Pal.bg)))
    val low = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < LOW
    val song = playing || remote != null
    val frame = Modifier.align(Alignment.BottomCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)).navigationBarsPadding().padding(start = 10.dp, end = 10.dp, bottom = 8.dp).widthIn(max = if (low) 860.dp else 560.dp)
        // While the player grows out of the dock, the player draws this place.
        .graphicsLayer { alpha = 1f - (app.sheet.value * 5f).coerceIn(0f, 1f) }
        .onGloballyPositioned { app.dock = it.boundsInRoot() }
        .glass(glass, DockShape).clip(DockShape)
    val mini: @Composable () -> Unit = { if (remote != null) RemoteMiniPlayer(remote) else MiniPlayer(onOpen = { app.playerOpen = true }) }
    val strip: @Composable (Modifier) -> Unit = { m ->
        Row(m.height(TABS.dp).padding(horizontal = 7.dp, vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            order.forEach { tab -> key(tab.route) { TabButton(tab, tab.route == currentTab) { onTab(tab.route) } } }
        }
    }
    if (low) Row(frame.height(MINI.dp), verticalAlignment = Alignment.CenterVertically) {
        if (song) Box(Modifier.weight(1f)) { mini() }
        strip(Modifier.width(300.dp))
    } else Column(frame) {
        AnimatedVisibility(song, enter = expandVertically(glide()) + fadeIn(), exit = shrinkVertically(glide()) + fadeOut(tween(120))) { mini() }
        AnimatedVisibility(!app.tabsFolded || !song, enter = expandVertically(glide()) + fadeIn(tween(200, 60)), exit = shrinkVertically(glide()) + fadeOut(tween(110))) { strip(Modifier.fillMaxWidth()) }
    }
}

/** A tab: the open one is wider and says its name. */
@Composable
private fun RowScope.TabButton(tab: Tab, on: Boolean, onClick: () -> Unit) {
    val open by animateFloatAsState(if (on) 1f else 0f, glide(), label = "tab")
    val source = remember { MutableInteractionSource() }
    Row(Modifier.weight(1f + .75f * open).fillMaxHeight().gives(source, .93f).clip(RoundedCornerShape(21.dp)).background(Color.White.copy(alpha = .13f * open.coerceIn(0f, 1f)))
        .clickable(source, null, role = Role.Tab, onClick = onClick).semantics { selected = on }, horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        Icon(if (on) tab.selectedIcon else tab.icon, T(tab.label), Modifier.size(25.dp), tint = if (on) Pal.accent else Color.White.copy(alpha = .72f))
        AnimatedVisibility(on, enter = expandHorizontally(glide()) + fadeIn(tween(220, 80)), exit = shrinkHorizontally(glide()) + fadeOut(tween(80))) {
            Text(T(tab.label), Modifier.padding(start = 9.dp), fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
        }
    }
}
