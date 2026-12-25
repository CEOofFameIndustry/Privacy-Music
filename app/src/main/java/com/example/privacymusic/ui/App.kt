package com.example.privacymusic.ui

import com.example.privacymusic.i18n.T


import android.net.Uri
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.FastOutLinearInEasing
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.navigation.NavBackStackEntry
import com.example.privacymusic.ui.theme.*
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.*
import androidx.navigation.navArgument
import com.example.privacymusic.data.*
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.components.ItemActions
import com.example.privacymusic.ui.screens.*
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** How songs tapped in a list should be queued. */
sealed interface PlayContext {
    /** Online list that YouTube Music can continue (album, playlist). */
    data class Remote(val playlistId: String, val title: String?) : PlayContext
    /** Local list (likes, history, downloads, local playlist): play exactly these songs. */
    data class Local(val songs: List<Song>, val title: String?) : PlayContext
}

/** Where a finger went down and where it is, whatever the gesture under it was told. */
class Finger {
    private var y0 = 0f; private var t0 = 0L; private var y = 0f; private var t = 0L
    fun down(at: Float, time: Long) { y0 = at; t0 = time; y = at; t = time }
    fun at(at: Float, time: Long) { y = at; t = time }
    /** Pixels, positive = down. */
    val way get() = y - y0
    val seconds get() = ((t - t0) / 1000f).coerceAtLeast(.05f)
}

class AppController(val nav: NavHostController, val scope: CoroutineScope, val snackbar: SnackbarHostState, opened: Boolean = false) {
    var menu by mutableStateOf<MenuRequest?>(null)
    var addToPlaylist by mutableStateOf<List<Song>?>(null)
    /** A playlist being shared (the share sheet is open). */
    var sharePlaylist by mutableStateOf<com.example.privacymusic.data.SharedPlaylist?>(null)
    /** Player sheet position: 0 = collapsed into the mini player, 1 = full screen. Follows the finger while dragging. */
    val sheet = Animatable(if (opened) 1f else 0f)
    var sheetHeight = 2000f
    /** Where the dock, its small cover and the player's big cover lie (px, in the window): the player grows from one to the other. */
    var dock by mutableStateOf(androidx.compose.ui.geometry.Rect.Zero)
    /** The radius of that place (dp). */
    var dockRound = 28f
    var smallCover by mutableStateOf(androidx.compose.ui.geometry.Rect.Zero)
    var bigCover by mutableStateOf(androidx.compose.ui.geometry.Rect.Zero)
    /** The small cover in the player's corner (its left and top, px), and the screen's density. */
    var cornerX by mutableFloatStateOf(0f)
    var cornerY by mutableFloatStateOf(0f)
    var scale = 1f
    /** Likes a song (or takes the like back) here and, if asked for in Settings, in the account. */
    fun like(s: Song, liked: Boolean) {
        scope.launch(kotlinx.coroutines.Dispatchers.IO) { Library.setLiked(s, !liked) }
        account(s, if (liked) null else true)
    }
    fun dislike(s: Song, disliked: Boolean) {
        scope.launch(kotlinx.coroutines.Dispatchers.IO) { Library.setDisliked(s, !disliked) }
        if (!disliked) next()
        account(s, if (disliked) null else false)
    }
    private fun account(s: Song, like: Boolean?) {
        if (Settings.accountSync.value && com.example.privacymusic.account.AccountStore.signedIn.value && !s.isLocal) scope.launch { runCatching { com.example.privacymusic.net.YouTubeMusic.like(s.id, like) } }
    }
    /** The tabs of the dock are folded away (the page is being scrolled down). */
    var tabsFolded by mutableStateOf(false)
    /** The dock and the player show the music of a computer. */
    var remote = false
    /** Which way the last skip went (1 = next, −1 = previous): titles and covers move that way. */
    var skip by mutableIntStateOf(1)
    fun next() { skip = 1; Playback.next() }
    fun previous() { skip = -1; Playback.previous() }
    /** The card or row whose cover flies to the page it opens (and back), see [flies]. */
    var flight by mutableStateOf<String?>(null)
    /** What is known about the page being opened: its cover and name are shown at once while the rest loads. */
    var preview: YTItem? = null
    private var open by mutableStateOf(opened)
    var playerOpen: Boolean
        get() = open
        set(v) = settle(v)

    /** Set when the bottom bar switches tabs, so that switch uses a fade-through instead of a slide. */
    var tabSwitchAt = 0L

    /** Switch to a bottom-bar tab (keeps each tab's own back stack, like YouTube Music). */
    /** Set when the user taps a search icon: the search field takes focus and the keyboard opens right away. */
    var focusSearch by mutableStateOf(false)

    fun tab(route: String) {
        if (route == "search") focusSearch = true
        tabSwitchAt = System.currentTimeMillis()
        nav.navigate(route) {
            popUpTo(nav.graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true; restoreState = true
        }
    }

    fun settle(expand: Boolean, velocity: Float = 0f) {
        open = expand
        scope.launch { sheet.animateTo(if (expand) 1f else 0f, if (expand) glideFar() else glide(), initialVelocity = velocity) }
    }
    // Position is tracked synchronously with the finger (the Animatable is only told about it), so a release
    // always sees exactly where the finger was.
    private var dragPos = 0f
    private var dragFrom = 0f
    /** Back gesture in progress: lower the player a little with the finger. */
    fun previewClose(progress: Float) { scope.launch { sheet.snapTo(1f - progress * 0.3f) } }
    fun startSheetDrag() { dragPos = sheet.value; dragFrom = dragPos }
    /** Finger moved by [dy] px (positive = down). */
    fun dragSheet(dy: Float) {
        dragPos = (dragPos - dy / sheetHeight).coerceIn(0f, 1f)
        val target = dragPos
        scope.launch { sheet.snapTo(target) }
    }
    /** Finger lifted with [velocity] px/s (positive = down). A fling decides; otherwise moving a quarter of the
     *  screen away from where the drag started is enough (direction-aware, like YouTube Music). */
    fun releaseSheet(velocity: Float, finger: Finger) {
        var v = -velocity / sheetHeight
        // A frame that takes too long (the very first opening) swallows the moves under it: what counts is where the finger came up.
        val went = -finger.way / sheetHeight
        if (kotlin.math.abs(dragFrom + went - dragPos) > .06f) { dragPos = (dragFrom + went).coerceIn(0f, 1f); if (kotlin.math.abs(v) < .3f) v = went / finger.seconds }
        val open = when {
            v > 1.0f -> true
            v < -1.0f -> false
            dragFrom < 0.5f -> dragPos > 0.25f
            else -> dragPos > 0.75f
        }
        settle(open, v)
    }
    /** Set by the playlist menu's "Edit"; the local playlist screen switches into edit mode when it sees its id. */
    var editPlaylist by mutableStateOf<Long?>(null)

    data class MenuRequest(val item: YTItem, val localPlaylist: Long? = null, val index: Int? = null, val historyAt: Long? = null, val queueIndex: Int? = null)

    fun toast(text: String) { scope.launch { snackbar.currentSnackbarData?.dismiss(); snackbar.showSnackbar(text) } }
    /** A message with one button (e.g. "Try again"), shown a little longer. */
    fun toast(text: String, action: String, onAction: () -> Unit) {
        scope.launch {
            snackbar.currentSnackbarData?.dismiss()
            if (snackbar.showSnackbar(text, actionLabel = action, duration = SnackbarDuration.Long) == SnackbarResult.ActionPerformed) onAction()
        }
    }

    fun browse(id: String, params: String? = null) =
        nav.navigate("browse/${Uri.encode(id)}" + (params?.let { "?p=${Uri.encode(it)}" } ?: "")) { launchSingleTop = true }

    fun search(query: String, params: String? = null) =
        nav.navigate("results?q=${Uri.encode(query)}" + (params?.let { "&p=${Uri.encode(it)}" } ?: "")) { launchSingleTop = true }

    fun endpoint(e: Endpoint, title: String? = null) {
        when (e) {
            is BrowseEndpoint -> browse(e.browseId, e.params)
            is SearchEndpoint -> search(e.query, e.params)
            is WatchEndpoint -> { Playback.playEndpoint(e, title); playerOpen = false }
        }
    }

    fun open(item: YTItem, context: PlayContext? = null) {
        if (item is AlbumItem || item is ArtistItem || item is PlaylistItem) preview = item
        when (item) {
            is Song -> when (context) {
                is PlayContext.Remote -> Playback.playEndpoint(WatchEndpoint(item.id, context.playlistId), context.title)
                is PlayContext.Local -> Playback.playQueue(context.songs, context.songs.indexOfFirst { it.id == item.id }.coerceAtLeast(0), title = context.title)
                null -> Playback.playSong(item)
            }
            is AlbumItem -> browse(item.browseId)
            is ArtistItem -> browse(item.browseId)
            is PlaylistItem -> if (item.watch != null && !item.browseId.startsWith("VL")) Playback.playEndpoint(item.watch, item.title) else browse(item.browseId)
            is NavItem -> endpoint(item.endpoint, item.title)
            is LocalPlaylistItem -> { playerOpen = false; nav.navigate("local/${item.id}") { launchSingleTop = true } }
        }
    }

    fun actions(context: PlayContext? = null) = ItemActions(
        open = { item, _ -> open(item, context) },
        menu = { menu = MenuRequest(it) },
        endpoint = { e, t -> endpoint(e, t) },
    )
}

val LocalApp = staticCompositionLocalOf<AppController> { error("no app") }

private val tabRoutes = setOf("home", "search", "library")

// ---------- covers that fly between pages ----------
val LocalShared = staticCompositionLocalOf<SharedTransitionScope?> { null }
val LocalPage = compositionLocalOf<AnimatedVisibilityScope?> { null }
/** The same cover on two pages: it flies from one place to the other while the pages change. [key] null = stays put. */
@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
fun Modifier.flies(key: String?, shape: androidx.compose.ui.graphics.Shape): Modifier {
    val shared = LocalShared.current; val page = LocalPage.current
    if (key == null || shared == null || page == null) return this
    return with(shared) { this@flies.sharedElement(rememberSharedContentState(key), page, boundsTransform = { _, _ -> com.example.privacymusic.ui.theme.glide() }, clipInOverlayDuringTransition = OverlayClip(shape)) }
}

@Composable
fun MusicApp(pendingLink: Endpoint?, consumeLink: () -> Unit) {
    val nav = rememberNavController()
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    // A turn of the phone rebuilds the interface: the open player stays open.
    var kept by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    val app = remember { AppController(nav, scope, snackbar, kept) }
    LaunchedEffect(app.playerOpen) { kept = app.playerOpen }
    val current by Playback.current.collectAsState()
    val error by Playback.error.collectAsState()
    val backStack by nav.currentBackStackEntryAsState()
    val stack by nav.currentBackStack.collectAsState()
    val currentTab = stack.lastOrNull { it.destination.route in tabRoutes }?.destination?.route ?: "home"

    LaunchedEffect(pendingLink) { pendingLink?.let { app.endpoint(it); consumeLink() } }
    LaunchedEffect(error) { error?.let { if (Playback.failed.value != null) app.toast(it, T("Спробувати ще")) { Playback.retryFailed() } else app.toast(it) } }
    LaunchedEffect(Unit) { com.example.privacymusic.net.Link.events.collect { app.toast(it) } }
    val ctx = androidx.compose.ui.platform.LocalContext.current
    // Once a day (Settings → About → "Notify about updates"): a note when a new version is out.
    LaunchedEffect(Unit) { com.example.privacymusic.net.Updater.autoCheck(ctx)?.let { app.toast(T("Доступна версія {0} — Налаштування → Перевірити оновлення", it.version)) } }
    // Music playing on the paired computer replaces the mini player (with remote controls), like Spotify Connect.
    val remoteDevice = com.example.privacymusic.ui.screens.rememberRemoteDevice()

    // The light comes from the cover of what plays, here or on the computer.
    val cover = remoteDevice?.remote?.song?.thumbnail ?: current?.thumbnail
    LaunchedEffect(cover) { com.example.privacymusic.ui.theme.Aura.follow(ctx, cover) }
    // The computer has gone (and its music was not taken over here), or there is nothing to play: its player goes back into the dock.
    LaunchedEffect(remoteDevice?.id, current == null) { if (app.playerOpen && remoteDevice == null && (current == null || app.remote && !Playback.isPlaying.value)) app.playerOpen = false; app.remote = remoteDevice != null }

    // Screens are transparent over one shared background, so two pages must never be seen on top of each other: the old
    // one is gone (90 ms) before the new one is more than a hint. Deeper pages come from the right, back from the left,
    // tabs from the front.
    val tabSwitch = { System.currentTimeMillis() - app.tabSwitchAt < 600 }
    val enter: AnimatedContentTransitionScope<NavBackStackEntry>.() -> EnterTransition = {
        fadeIn(tween(280, delayMillis = 60, easing = Gentle)) + if (tabSwitch()) scaleIn(glide(), initialScale = .965f) else slideInHorizontally(glide()) { it / 7 }
    }
    val exit: AnimatedContentTransitionScope<NavBackStackEntry>.() -> ExitTransition = {
        fadeOut(tween(90, easing = FastOutLinearInEasing)) + if (tabSwitch()) ExitTransition.None else slideOutHorizontally(tween(180)) { -it / 14 }
    }
    val popEnter: AnimatedContentTransitionScope<NavBackStackEntry>.() -> EnterTransition = {
        fadeIn(tween(280, delayMillis = 60, easing = Gentle)) + if (tabSwitch()) scaleIn(glide(), initialScale = .965f) else slideInHorizontally(glide()) { -it / 7 }
    }
    val popExit: AnimatedContentTransitionScope<NavBackStackEntry>.() -> ExitTransition = {
        fadeOut(tween(90, easing = FastOutLinearInEasing)) + if (tabSwitch()) ExitTransition.None else slideOutHorizontally(tween(180)) { it / 14 }
    }
    // Edge-swipe (predictive) back. NavHost's default here shrinks the page in place, and since screens are transparent
    // over one shared background the two pages showed through each other. Instead the page follows the finger and the
    // previous one comes in right next to it: same duration + linear easing keeps them edge to edge at every seek point.
    // When the finger lets go, the rest of the slide runs for the part of this duration that is left — so it is shorter
    // than the button's 340 ms (linear motion at 340 ms looked slower than the eased slide of the back arrow).
    val predictivePopEnter: AnimatedContentTransitionScope<NavBackStackEntry>.(Int) -> EnterTransition = {
        slideInHorizontally(tween(200, easing = LinearEasing)) { -it }
    }
    val predictivePopExit: AnimatedContentTransitionScope<NavBackStackEntry>.(Int) -> ExitTransition = {
        slideOutHorizontally(tween(200, easing = LinearEasing)) { it }
    }

    val glass = rememberGlass()
    val density = androidx.compose.ui.platform.LocalDensity.current
    app.scale = density.density
    val songOn = current != null || remoteDevice != null
    val low = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp < LOW
    val dockHeight = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding() + dockSize(songOn, low)
    // Scrolling down folds the tabs of the dock away, scrolling up brings them back.
    val folding = remember {
        object : androidx.compose.ui.input.nestedscroll.NestedScrollConnection {
            var way = 0f
            override fun onPostScroll(consumed: androidx.compose.ui.geometry.Offset, available: androidx.compose.ui.geometry.Offset, source: androidx.compose.ui.input.nestedscroll.NestedScrollSource): androidx.compose.ui.geometry.Offset {
                val dy = consumed.y
                if (dy != 0f) {
                    way = if (way * dy < 0) dy else way + dy
                    if (way < -with(density) { 56.dp.toPx() }) app.tabsFolded = true else if (way > with(density) { 24.dp.toPx() }) app.tabsFolded = false
                }
                return androidx.compose.ui.geometry.Offset.Zero
            }
        }
    }
    LaunchedEffect(backStack?.id) { app.tabsFolded = false; folding.way = 0f }

    CompositionLocalProvider(LocalApp provides app, LocalDock provides dockHeight) {
        Surface(Modifier.fillMaxSize(), color = Pal.bg, contentColor = Color.White) { Box(Modifier.fillMaxSize().onSizeChanged { app.sheetHeight = it.height.toFloat().coerceAtLeast(1f) }) {
            Box(Modifier.fillMaxSize().underGlass(glass).graphicsLayer { val k = 1f - .05f * app.sheet.value.coerceIn(0f, 1f); scaleX = k; scaleY = k }) {
                AppBackground()
                SharedTransitionLayout(Modifier.nestedScroll(folding)) { CompositionLocalProvider(LocalShared provides this) {
                  NavHost(nav, startDestination = "home",
                    enterTransition = enter, exitTransition = exit, popEnterTransition = popEnter, popExitTransition = popExit,
                    predictivePopEnterTransition = predictivePopEnter, predictivePopExitTransition = predictivePopExit) {
                      composable("home") { Page { HomeScreen() } }
                      composable("search") { Page { SearchScreen() } }
                      composable("library") { Page { LibraryScreen() } }
                      composable("results?q={q}&p={p}", listOf(navArgument("q") { type = NavType.StringType; defaultValue = "" },
                          navArgument("p") { type = NavType.StringType; nullable = true; defaultValue = null })) {
                          Page { SearchResultsScreen(it.arguments?.getString("q").orEmpty(), it.arguments?.getString("p")) }
                      }
                      composable("browse/{id}?p={p}", listOf(navArgument("id") { type = NavType.StringType },
                          navArgument("p") { type = NavType.StringType; nullable = true; defaultValue = null })) {
                          Page { BrowseScreen(it.arguments?.getString("id").orEmpty(), it.arguments?.getString("p")) }
                      }
                      composable("local/{id}?edit={edit}", listOf(navArgument("id") { type = NavType.LongType },
                          navArgument("edit") { type = NavType.BoolType; defaultValue = false })) {
                          Page { LocalPlaylistScreen(it.arguments?.getLong("id") ?: 0, it.arguments?.getBoolean("edit") ?: false) }
                      }
                      composable("liked") { Page { LikedSongsScreen() } }
                      composable("downloads") { Page { DownloadedScreen() } }
                      composable("settings") { Page { SettingsScreen() } }
                      composable("devices") { Page { com.example.privacymusic.ui.screens.DevicesScreen() } }
                      composable("privacy") { Page { PrivacyScreen() } }
                      composable("import") { Page { ImportScreen() } }
                      composable("stats") { Page { StatsScreen() } }
                      composable("backup") { Page { BackupScreen() } }
                      composable("appearance") { Page { AppearanceScreen() } }
                      composable("support") { Page { SupportScreen() } }
                      composable("report?kind={kind}", listOf(navArgument("kind") { type = NavType.StringType; defaultValue = "bug" })) {
                          Page { ReportScreen(it.arguments?.getString("kind") ?: "bug") }
                      }
  }
                } }
            }
            fun onTab(route: String) {
                // A screen belongs to the tab whose root is below it in the back stack (Settings opened from
                // Library is still "Library"); tapping the current tab again goes back to its root.
                if (route == "search") app.focusSearch = true
                if (route != currentTab) app.tab(route)
                else if (backStack?.destination?.route != route) { app.tabSwitchAt = 0; nav.popBackStack(route, false) }
            }
            Dock(glass, currentTab, current != null, remoteDevice, ::onTab)
            // The player is one sheet driven by app.sheet: it grows out of the dock and tracks the finger both ways.
            if (remoteDevice != null) com.example.privacymusic.ui.screens.RemotePlayer(remoteDevice) else PlayerSheet()
            // Messages: over the dock, or under the player's top row while it is open (its buttons are at the bottom).
            SnackbarHost(snackbar, if (app.playerOpen) Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 68.dp, start = 14.dp, end = 14.dp)
                else Modifier.align(Alignment.BottomCenter).padding(bottom = dockHeight + 10.dp, start = 14.dp, end = 14.dp)) { Note(it) }
            // Registered AFTER the NavHost, so Back / the back gesture closes the player instead of popping the page
            // underneath it. With predictive back the player follows the gesture down.
            // Composed only while the player is open, so its callback is added at that moment and is always the newest
            // (= highest priority) one, even after the system re-registers callbacks on resume.
            if (app.playerOpen) PredictiveBackHandler { progress ->
                try {
                    progress.collect { e -> app.previewClose(e.progress) }
                    app.settle(false)
                } catch (e: kotlinx.coroutines.CancellationException) {
                    app.settle(true); throw e
                }
            }
            app.menu?.let { ItemMenu(it, onDismiss = { app.menu = null }) }
            app.addToPlaylist?.let { AddToPlaylistDialog(it, onDismiss = { app.addToPlaylist = null }) }
            app.sharePlaylist?.let { SharePlaylistSheet(it) { app.sharePlaylist = null } }
            val incoming by com.example.privacymusic.data.PlaylistShare.incoming.collectAsState()
            incoming?.let { IncomingPlaylistDialog(it) { com.example.privacymusic.data.PlaylistShare.incoming.value = null } }
        } }
    }
}

/** One page of the app; covers can fly between pages (see [flies]). */
@Composable
private fun AnimatedVisibilityScope.Page(content: @Composable () -> Unit) { CompositionLocalProvider(LocalPage provides this) { ScreenBackground(Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))) { content() } } }

/** A short message over the dock. */
@Composable
private fun Note(data: SnackbarData) {
    val shape = RoundedCornerShape(24.dp)
    Row(Modifier.shadow(18.dp, shape).clip(shape).background(Color.White).padding(start = 20.dp, end = if (data.visuals.actionLabel != null) 8.dp else 20.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(data.visuals.message, Modifier.weight(1f, fill = false).padding(vertical = 13.dp), color = Color(0xff14141a), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        data.visuals.actionLabel?.let { TextButton(onClick = data::performAction) { Text(it, color = Color(0xffc03028), fontWeight = FontWeight.Bold) } }
    }
}
