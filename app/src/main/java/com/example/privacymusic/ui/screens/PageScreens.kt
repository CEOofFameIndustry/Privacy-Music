package com.example.privacymusic.ui.screens

import com.example.privacymusic.i18n.T

import com.example.privacymusic.ui.theme.Pal

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import coil3.compose.AsyncImage
import com.example.privacymusic.account.AccountStore
import com.example.privacymusic.data.*
import com.example.privacymusic.net.Parser
import com.example.privacymusic.net.YouTubeMusic
import com.example.privacymusic.playback.Downloads
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.PlayContext
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.*
import com.example.privacymusic.ui.dockPadding
import com.example.privacymusic.ui.flies
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.graphicsLayer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/** Loads a YouTube Music page and its "load more" continuations. Survives navigation while on the back stack. */
class PageModel(
    initialParams: String?,
    private val load: suspend (String?) -> Page,
    private val more: suspend (String) -> Parser.Continued = { YouTubeMusic.continuation(it) },
) : ViewModel() {
    var params by mutableStateOf(initialParams); private set
    var page by mutableStateOf<Page?>(null); private set
    var loading by mutableStateOf(true); private set
    var error by mutableStateOf<String?>(null); private set
    var loadingMore by mutableStateOf(false); private set

    init { refresh() }

    fun refresh(newParams: String? = params) {
        params = newParams
        viewModelScope.launch {
            loading = true; error = null
            try { page = load(params) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { Diag.log("Сторінка: ${e.javaClass.simpleName} ${e.message?.take(80)}"); error = if (Settings.offline.value) T("Офлайн-режим: мережу вимкнено в налаштуваннях приватності") else T("Не вдалося завантажити. Перевірте з'єднання з мережею.") }
            finally { loading = false }
        }
    }

    val canLoadMore get() = page?.let { it.shelves.lastOrNull()?.continuation != null || it.continuation != null } == true

    fun loadMore() {
        val p = page ?: return
        if (loadingMore) return
        val shelfToken = p.shelves.lastOrNull()?.continuation
        val token = shelfToken ?: p.continuation ?: return
        viewModelScope.launch {
            loadingMore = true
            try {
                val c = more(token)
                page = if (shelfToken != null) {
                    val last = p.shelves.last()
                    p.copy(shelves = p.shelves.dropLast(1) + last.copy(items = (last.items + c.items).distinctBy { it.key }, continuation = c.next) + c.shelves)
                } else p.copy(shelves = p.shelves + c.shelves, continuation = c.next)
            } catch (e: CancellationException) { throw e } catch (_: Exception) {
                page = if (shelfToken != null) p.copy(shelves = p.shelves.dropLast(1) + p.shelves.last().copy(continuation = null)) else p.copy(continuation = null)
            } finally { loadingMore = false }
        }
    }
}

/** Renders shelves lazily; long song lists become individual lazy rows. */
fun LazyListScope.shelves(model: PageModel, actions: ItemActions, numbered: Boolean = false, arrange: ((List<Shelf>) -> List<Shelf>)? = null) {
    val page = model.page ?: return
    (arrange?.invoke(page.shelves) ?: page.shelves).forEachIndexed { si, shelf ->
        if (shelf.style == ShelfStyle.LIST && shelf.items.size > 6) {
            item(key = "h${si}") { ShelfHeader(shelf.title, shelf.strapline, shelf.more?.let { e -> { actions.endpoint(e, shelf.title) } }) }
            itemsIndexed(shelf.items, key = { i, it -> "${si}:${i}:${it.key}" }) { i, item ->
                ItemRow(item, { actions.open(item, shelf.items) }, { actions.menu(item) }, index = if (numbered) i + 1 else null)
            }
        } else item(key = "s${si}") { ShelfView(shelf, actions, numbered = numbered) }
    }
    if (model.canLoadMore) item(key = "more") {
        LaunchedEffect(page) { model.loadMore() }
        Loading()
    }
}

/** The row above a page: Back in a round button (inner pages), the title, the page's own actions. */
@Composable
fun TopBar(title: String?, onBack: (() -> Unit)? = null, globalActions: Boolean = onBack == null, actions: @Composable RowScope.() -> Unit = {}) {
    val app = LocalApp.current
    val signedIn by AccountStore.signedIn.collectAsState()
    Row(Modifier.fillMaxWidth().statusBarsPadding().height(if (onBack != null) 60.dp else if (Pal.minimal) 86.dp else 68.dp).padding(start = if (onBack == null) Look.side else 10.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) { BackButton(onBack); Spacer(Modifier.width(12.dp)) }
        val big = if (onBack != null) 21 else if (Pal.minimal) 37 else 29
        // On a narrow screen a long title gets smaller instead of losing its end.
        Text(title.orEmpty(), Modifier.weight(1f).padding(end = 12.dp), style = title(big), maxLines = 1, overflow = TextOverflow.Ellipsis, autoSize = androidx.compose.foundation.text.TextAutoSize.StepBased((big * .62f).sp, big.sp, .5.sp))
        BarGroup {
            actions()
            // Settings only on the main tabs (search has its own tab right below); inner screens just have Back.
            if (globalActions) RoundButton({ app.nav.navigate("settings") { launchSingleTop = true } }, Modifier.size(44.dp)) {
                Icon(if (signedIn) Icons.Rounded.AccountCircle else Icons.Rounded.Settings, T("Налаштування"))
            }
        }
    }
}

/** The actions in the row above a page lie together on one piece of glass (nothing is drawn if there are none). */
@Composable
fun BarGroup(content: @Composable RowScope.() -> Unit) {
    val shape = RoundedCornerShape(22.dp)
    Row(Modifier.then(if (liquid) Modifier.padding(end = 8.dp).floating(shape) else Modifier), verticalAlignment = Alignment.CenterVertically, content = content)
}

@Composable
fun BackButton(onBack: () -> Unit) = RoundButton(onBack, Modifier.size(44.dp), color = Color.White.copy(alpha = .13f), glass = liquid) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, T("Назад"), Modifier.size(23.dp)) }

/** An action in the row above a page. */
@Composable
fun BarAction(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, enabled: Boolean = true, tint: Color = Color.White, onClick: () -> Unit) =
    RoundButton(onClick, Modifier.size(44.dp), enabled = enabled) { Icon(icon, label, tint = if (enabled) tint else Dim) }

/** The light of a cover (null until it is worked out; at once if it is known already). */
@Composable
fun rememberLight(url: String?): CoverLight? {
    val context = LocalContext.current
    return produceState(Aura.ready(url), url) { value = url?.let { Aura.of(context, it) } }.value
}

/**
 * A page with a header of its own (album, playlist, artist): the list runs under the status bar, the window is lit by
 * the page's own cover, and once the header has scrolled away its name appears in the row at the top.
 */
@Composable
fun HeadedPage(title: String?, light: CoverLight?, list: androidx.compose.foundation.lazy.LazyListState, actions: @Composable RowScope.() -> Unit, content: LazyListScope.() -> Unit) {
    val app = LocalApp.current
    val past by remember { derivedStateOf { list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > 330 * app.scale } }
    val bar by androidx.compose.animation.core.animateFloatAsState(if (past) 1f else 0f, androidx.compose.animation.core.tween(220), label = "bar")
    val under = rememberGlass()
    Box(Modifier.fillMaxSize()) { Box(Modifier.fillMaxSize().then(if (liquid) Modifier.underGlass(under) else Modifier)) {
        if (Settings.themeAura.value) androidx.compose.animation.Crossfade(light, Modifier.fillMaxWidth().height(520.dp).graphicsLayer {
            // It goes up with the page and fades out downwards.
            translationY = -(if (list.firstVisibleItemIndex > 0) size.height else list.firstVisibleItemScrollOffset.toFloat()); compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen
        }.drawWithContent { drawContent(); drawRect(Brush.verticalGradient(0f to Color.Black.copy(alpha = .82f), .45f to Color.Black.copy(alpha = .5f), 1f to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn) },
            animationSpec = androidx.compose.animation.core.tween(600), label = "page light") { l ->
            if (l != null) androidx.compose.foundation.Image(l.picture, null, Modifier.fillMaxSize(), contentScale = androidx.compose.ui.layout.ContentScale.FillBounds, filterQuality = androidx.compose.ui.graphics.FilterQuality.Medium)
        }
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = dockPadding(), content = content)
        }
        CompositionLocalProvider(LocalPageGlass provides under.takeIf { liquid }) { Row(Modifier.fillMaxWidth().drawBehind { if (bar > 0f) drawRect(Brush.verticalGradient(0f to Pal.bg.copy(alpha = .98f * bar), .7f to Pal.bg.copy(alpha = (if (liquid) .84f else .96f) * bar), .84f to Pal.bg.copy(alpha = .62f * bar), 1f to Color.Transparent), size = size.copy(height = size.height + 30.dp.toPx())) }
            .statusBarsPadding().height(60.dp).padding(start = 10.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            BackButton { app.nav.popBackStack() }
            Text(title.orEmpty(), Modifier.weight(1f).padding(horizontal = 12.dp).graphicsLayer { alpha = bar; translationY = (1 - bar) * 14.dp.toPx() }, style = title(18), maxLines = 1, overflow = TextOverflow.Ellipsis)
            BarGroup(actions)
        } }
    }
}

/** The big cover of a page. It is the same cover as on the card that was tapped, so it flies here from there. */
@Composable
fun HeadCover(url: String?, fallback: androidx.compose.ui.graphics.vector.ImageVector = Icons.Rounded.Album, modifier: Modifier = Modifier, overlay: @Composable BoxScope.() -> Unit = {}) {
    val app = LocalApp.current
    // Only the page the flight was started for takes part in it.
    val flown = androidx.compose.runtime.saveable.rememberSaveable { app.flight != null }
    val shape = RoundedCornerShape(if (Pal.minimal) 32.dp else 24.dp)
    // The shadow waits for the cover to land.
    var landed by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(!flown) }
    LaunchedEffect(Unit) { if (!landed) { kotlinx.coroutines.delay(380); landed = true } }
    val rise by androidx.compose.animation.core.animateDpAsState(if (landed) 26.dp else 0.dp, androidx.compose.animation.core.tween(320), label = "shadow")
    Box(modifier.fillMaxWidth(if (Pal.minimal) .78f else .6f).aspectRatio(1f).shadow(rise, shape, ambientColor = Pal.accent, spotColor = Color.Black)) {
        Thumb(url, Modifier.flies(if (flown && app.flight != null) "cover" else null, shape).fillMaxSize(), 720, shape, fallback, small = 400)
        overlay()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen() {
    val app = LocalApp.current
    val accountHome by Settings.accountHome.state.collectAsState()
    val model = viewModel(key = "home${accountHome}") { PageModel(null, { p -> YouTubeMusic.browse("FEmusic_home", p) }) }
    // Rebuilt when the app language changes, so the shelf titles follow it.
    val personal = viewModel(key = "personal-" + com.example.privacymusic.i18n.I18n.current()) { PersonalHomeModel() }
    val actions = remember { app.actions() }
    val pins by kept("pins", emptyList()) { Library.observe { Library.pins() } }
    val layout by Settings.layoutHome.state.collectAsState()
    var editing by remember { mutableStateOf(false) }
    if (editing) {
        LayoutEditor(T("Головна"), Settings.layoutHome, homeBlocks(), onDone = { editing = false })
        return
    }
    val order = Layouts.visible(layout, homeBlocks().map { it.first })
    // Turning only when it was pulled: the page also refreshes by itself, quietly.
    var pulled by remember { mutableStateOf(false) }
    LaunchedEffect(personal.refreshing) { if (!personal.refreshing) pulled = false }
    val pull = androidx.compose.material3.pulltorefresh.rememberPullToRefreshState()
    PullToRefreshBox(isRefreshing = pulled, onRefresh = { pulled = true; personal.refresh(); model.refresh() }, state = pull, indicator = {
        androidx.compose.material3.pulltorefresh.PullToRefreshDefaults.Indicator(pull, pulled, Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp), containerColor = Pal.sheet, color = Pal.accent)
    }) {
        // The greeting is the page's title (hide it with the pencil, and the plain name of the page takes its place).
        PageScaffold(model, { TopBar(if ("greeting" in order) greeting() else T("Головна")) {
            BarAction(Icons.Rounded.Edit, T("Налаштувати сторінку")) { editing = true }
            BarAction(Icons.Rounded.BarChart, T("Статистика")) { app.nav.navigate("stats") { launchSingleTop = true } }
        } }) {
            // Blocks in the user's order (pencil icon → drag to reorder, eye to hide).
            order.forEach { block ->
                when (block) {
                    "greeting" -> {
                        if (personal.empty) item("welcome") {
                            Column(Modifier.fillMaxWidth().padding(horizontal = Look.side, vertical = 16.dp).drop(RoundedCornerShape(24.dp))) {
                                Column(Modifier.padding(20.dp)) {
                                    Text(T("Ваші добірки з'являться тут"), Modifier.padding(bottom = 6.dp), style = title(18))
                                    Text(T("Слухайте й ставте лайки — і тут з'являться «Швидкий вибір», мікси й новинки ваших виконавців. ") +
                                        T("Рекомендації рахуються на цьому пристрої, ваші смаки нікуди не надсилаються."), color = Dim, fontSize = 13.sp)
                                }
                            }
                        }
                    }
                    // The airy style: large covers to walk along instead of small tiles.
                    "pins" -> if (pins.isNotEmpty() && Pal.minimal) item("pins") {
                        LazyRow(Modifier.padding(top = 10.dp), contentPadding = PaddingValues(horizontal = Look.side), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            items(pins, key = { it.key }) { Poster(it, { actions.open(it, pins) }, { actions.menu(it) }, Modifier.animateItem()) }
                        }
                    } else if (pins.isNotEmpty()) item("pins") {
                        Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                            pins.chunked(2).forEach { row -> Row(Modifier.padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                                row.forEach { ItemTile(it, { actions.open(it, pins) }, { actions.menu(it) }, Modifier.weight(1f)) }
                                if (row.size == 1) Spacer(Modifier.weight(1f))
                            } }
                        }
                    }
                    "yt" -> {
                        val page = model.page
                        item("yt") { ShelfHeader(T("Від YouTube Music"), T("ДЛЯ ВСІХ СЛУХАЧІВ У ВАШОМУ РЕГІОНІ")) }
                        if (page != null && page.chips.isNotEmpty()) item("chips") {
                            ChipsRow(page.chips.map { it.title to it.selected }, { i ->
                                val chip = page.chips[i]
                                model.refresh(if (chip.selected) null else (chip.endpoint as? BrowseEndpoint)?.params)
                            }, Modifier.padding(vertical = 6.dp))
                        }
                        shelves(model, actions)
                    }
                    // The first look at the page: shapes of the picks that are being put together.
                    "quick" -> if (personal.shelves.none { it.id == "quick" } && personal.refreshing && !personal.empty) item("quick-soon") { SkeletonShelfRows() }
                        else personal.shelves.firstOrNull { it.id == block }?.let { shelf -> item("quick") { ShelfView(shelf, actions, onRefresh = personal::reshuffle) } }
                    else -> personal.shelves.forEachIndexed { i, shelf ->
                        if (shelf.id == block) item("p${i}:${shelf.title}") {
                            ShelfView(shelf, actions, onRefresh = if (shelf.id in setOf("quick", "mixes", "forgotten")) personal::reshuffle else null)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SkeletonShelfRows() { Column { ShelfHeader(T("Швидкий вибір")); SkeletonRows(4) } }

/** Home page blocks a user can reorder / hide. */
private fun homeBlocks(): List<Pair<String, String>> = listOf(
    "greeting" to T("Привітання"), "pins" to T("Закріплене"), "quick" to T("Швидкий вибір"), "again" to T("Слухати знову"),
    "mixes" to T("Мікси для вас"), "fresh" to T("Нове від ваших виконавців"), "similar" to T("Схожі виконавці"),
    "forgotten" to T("Давно не слухали"), "yt" to T("Від YouTube Music"),
)

@Composable
fun PageScaffold(model: PageModel, top: @Composable () -> Unit, content: LazyListScope.() -> Unit) {
    Column(Modifier.fillMaxSize()) {
        top()
        val phase = when { model.loading && model.page == null -> 0; model.error != null && model.page == null -> 1; else -> 2 }
        androidx.compose.animation.Crossfade(phase, animationSpec = androidx.compose.animation.core.tween(260), label = "page") { ph ->
            when (ph) {
                0 -> Column(Modifier.fillMaxSize()) { SkeletonRows(4); SkeletonShelf(); SkeletonShelf() }
                1 -> ErrorBox(model.error ?: "", { model.refresh() })
                else -> PageList {
                    content()
                    if (model.loading) item { Loading() }
                }
            }
        }
    }
}

// ---------------- generic browse page: album / playlist / artist / mood / "more" ----------------

@Composable
fun BrowseScreen(browseId: String, params: String?) {
    val app = LocalApp.current
    val context = LocalContext.current
    val model = viewModel(key = "browse:${browseId}:${params}") { PageModel(params, { p -> YouTubeMusic.browse(browseId, p) }) }
    val page = model.page
    val header = page?.header
    val playlistId = header?.playlistId ?: browseId.removePrefix("VL").takeIf { browseId.startsWith("VL") }
    val playContext = remember(playlistId, header?.title) { playlistId?.let { PlayContext.Remote(it, header?.title) } }
    val actions = remember(playContext) { app.actions(playContext) }
    val songs = page?.shelves?.filter { it.style == ShelfStyle.LIST }?.flatMap { it.items }?.filterIsInstance<Song>().orEmpty()

    // Until the page has loaded, the cover and the name come from the card that was tapped.
    val seen = remember { app.preview?.takeIf { (it is AlbumItem && it.browseId == browseId) || (it is ArtistItem && it.browseId == browseId) || (it is PlaylistItem && it.browseId == browseId) } }
    val top = header ?: seen?.let {
        Header(it.title, if (it is ArtistItem) "" else it.subtitleText(), thumbnail = it.thumbnail, type = when (it) { is ArtistItem -> PageType.ARTIST; is AlbumItem -> PageType.ALBUM; else -> PageType.PLAYLIST })
    }
    val headed = top?.type == PageType.ARTIST || top?.type == PageType.ALBUM || top?.type == PageType.PLAYLIST
    val list = androidx.compose.foundation.lazy.rememberLazyListState()
    val body: LazyListScope.() -> Unit = {
        if (top != null && headed) item("header") {
            if (top.type == PageType.ARTIST) ArtistHeader(top, browseId) else CollectionHeader(top, songs, page != null)
        }
        if (model.loading && page == null) item("soon") { Column(Modifier.padding(top = 12.dp)) { if (top?.type == PageType.ARTIST) SkeletonShelf(); SkeletonRows(8) } }
        if (model.error != null && page == null) item("error") { ErrorBox(model.error!!, { model.refresh() }) }
        if (page != null && page.chips.isNotEmpty()) item("chips") {
            ChipsRow(page.chips.map { it.title to it.selected }, { i ->
                val chip = page.chips[i]
                model.refresh(if (chip.selected) null else (chip.endpoint as? BrowseEndpoint)?.params)
            }, Modifier.padding(vertical = 8.dp))
        }
        shelves(model, actions, numbered = header?.type == PageType.ALBUM)
        if (header?.type == PageType.ARTIST && header.description != null) item("about") {
            ShelfHeader(T("Про виконавця"))
            ExpandableText(header.description, Modifier.padding(horizontal = Look.side), 5)
        }
        if (header?.type == PageType.ALBUM || header?.type == PageType.PLAYLIST) item("footer") {
            if (header.secondSubtitle.isNotBlank()) Text(header.secondSubtitle, Modifier.padding(horizontal = Look.side, vertical = 16.dp), color = Dim, fontSize = 13.sp)
        }
    }
    if (headed) HeadedPage(top.title, if (top.type == PageType.ARTIST) null else rememberLight(top.thumbnail), list, {
        if (top.type != PageType.ARTIST && page != null) {
            val scope = rememberCoroutineScope()
            val kind = if (top.type == PageType.ALBUM) "album" else "playlist"
            val saved by kept("$kind:$browseId", false) { Library.observe { Library.isSaved(kind, browseId) } }
            BarAction(if (saved) Icons.Rounded.LibraryAddCheck else Icons.Rounded.LibraryAdd, if (saved) T("У медіатеці") else T("Додати в медіатеку"), tint = if (saved) Pal.accent else Color.White) {
                val item: YTItem = if (top.type == PageType.ALBUM) AlbumItem(browseId, top.playlistId, top.title, top.artists, null, top.subtitle, top.thumbnail)
                    else PlaylistItem(browseId, top.title, listOf(top.subtitle, top.artists.joinToString(", ") { it.name }).filter { it.isNotBlank() }.joinToString(" • "), top.thumbnail, top.playlistId)
                scope.launch(Dispatchers.IO) { Library.save(item, !saved) }
                if (Settings.accountSync.value && AccountStore.signedIn.value && top.playlistId != null) scope.launch { runCatching { YouTubeMusic.savePlaylist(top.playlistId, !saved) } }
                app.toast(if (saved) T("Видалено з медіатеки") else T("Додано в медіатеку"))
            }
            BarAction(Icons.Rounded.Download, T("Завантажити")) { Downloads.download(songs); app.toast(T("Завантаження: {0} треків", songs.size)) }
            BarAction(Icons.Rounded.Share, T("Поділитися")) {
                val url = if (top.type == PageType.ALBUM && playlistId != null) "https://music.youtube.com/playlist?list=${playlistId}" else "https://music.youtube.com/browse/${browseId}"
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url), null))
            }
        }
    }, body)
    else Column(Modifier.fillMaxSize()) {
        TopBar(header?.title, onBack = { app.nav.popBackStack() })
        PageList(list, content = body)
    }
}

/** Play and Shuffle under a header: two equal buttons, or, in the airy style, one large round one with the other beside it. */
@Composable
fun PlayRow(ready: Boolean, onPlay: () -> Unit, onShuffle: () -> Unit) {
    if (!Pal.minimal) Row(Modifier.fillMaxWidth().padding(top = 20.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        PillButton(Icons.Rounded.PlayArrow, T("Відтворити"), Modifier.weight(1f), ready, main = true, onClick = onPlay)
        PillButton(Icons.Rounded.Shuffle, T("Перемішати"), Modifier.weight(1f), ready, onClick = onShuffle)
    } else Row(Modifier.fillMaxWidth().padding(top = 24.dp).graphicsLayer { alpha = if (ready) 1f else .4f }, horizontalArrangement = Arrangement.spacedBy(18.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        // As wide as the button on the other side, so the large one stays in the middle.
        Spacer(Modifier.size(56.dp))
        Box(Modifier.size(78.dp).press(.9f, ready, onClick = onPlay).drop(androidx.compose.foundation.shape.CircleShape, color = Pal.accent), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.PlayArrow, T("Відтворити"), Modifier.size(46.dp), tint = Pal.onAccent) }
        Box(Modifier.size(56.dp).press(.9f, ready, onClick = onShuffle).drop(androidx.compose.foundation.shape.CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Shuffle, T("Перемішати"), Modifier.size(26.dp)) }
    }
}

/** Cover, name, artists and the two big buttons of an album or playlist. [ready]: the page has loaded (before that only the name is known). */
@Composable
private fun CollectionHeader(h: Header, songs: List<Song>, ready: Boolean) {
    val app = LocalApp.current
    Column(Modifier.fillMaxWidth().statusBarsPadding().padding(start = Look.side, end = Look.side, top = 58.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        HeadCover(h.thumbnail)
        Text(h.title, Modifier.padding(top = 20.dp), style = title(27), textAlign = TextAlign.Center)
        if (h.artists.isNotEmpty()) Row(Modifier.padding(top = 7.dp)) {
            h.artists.forEachIndexed { i, a -> Text((if (i > 0) ", " else "") + a.name, Modifier.clickable(enabled = a.id != null) { a.id?.let { app.browse(it) } }, fontWeight = FontWeight.SemiBold, fontSize = 16.5.sp) }
        }
        if (h.subtitle.isNotBlank()) Text(h.subtitle, Modifier.padding(top = 4.dp), color = Color.White.copy(alpha = .66f), fontSize = 13.5.sp, textAlign = TextAlign.Center)
        PlayRow(ready, { h.play?.let { Playback.playEndpoint(it, h.title) } ?: if (songs.isNotEmpty()) Playback.playQueue(songs, title = h.title) else Unit }) {
            h.play?.let { Playback.playEndpoint(it, h.title, shuffled = true) } ?: Playback.playQueue(songs, title = h.title, shuffled = true)
        }
        if (h.description != null) ExpandableText(h.description, Modifier.fillMaxWidth().padding(top = 16.dp), 2)
    }
}

/** The artist's photo from edge to edge under the status bar, the name over it. */
@Composable
private fun ArtistHeader(h: Header, browseId: String) {
    val scope = rememberCoroutineScope()
    val subscribed by kept("artist:$browseId", false) { Library.observe { Library.isSaved("artist", browseId) } }
    Column {
        Box(Modifier.fillMaxWidth().aspectRatio(if (Pal.minimal) .94f else 1.08f)) {
            // Fades into the light behind the page instead of ending in a line; the shade under the name fades with it.
            AsyncImage(remember(h.thumbnail) { h.thumbnail?.let { Parser.resize(it, 1080) } }, null, Modifier.fillMaxSize().graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }.drawWithContent {
                drawContent()
                drawRect(Brush.verticalGradient(0f to Color.Black.copy(alpha = .34f), .28f to Color.Transparent, .5f to Color.Transparent, .86f to Color.Black.copy(alpha = .5f), 1f to Color.Black.copy(alpha = .5f)))
                drawRect(Brush.verticalGradient(0f to Color.Black, .5f to Color.Black, .8f to Color.Black.copy(alpha = .5f), 1f to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
            }, contentScale = androidx.compose.ui.layout.ContentScale.Crop)
            Row(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(start = Look.side, end = Look.side, bottom = 6.dp), verticalAlignment = Alignment.Bottom) {
                Column(Modifier.weight(1f)) {
                    Text(h.title, style = title(if (h.title.length > 16) 34 else 42))
                    val about = h.secondSubtitle.ifBlank { h.subtitle }
                    if (about.isNotBlank()) Text(about, Modifier.padding(top = 4.dp), color = Color.White.copy(alpha = .7f), fontSize = 13.5.sp)
                }
                h.play?.let { p -> RoundButton({ Playback.playEndpoint(p, h.title, shuffled = true) }, Modifier.size(60.dp), color = Pal.accent) { Icon(Icons.Rounded.PlayArrow, T("Відтворити"), Modifier.size(36.dp), tint = Pal.onAccent) } }
            }
        }
        Row(Modifier.padding(horizontal = Look.side, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PillButton(if (subscribed) Icons.Rounded.Star else Icons.Rounded.StarBorder, if (subscribed) T("Ви підписані") else T("Підписатися"), Modifier.weight(1f)) {
                scope.launch(Dispatchers.IO) { Library.save(ArtistItem(browseId, h.title, h.subtitle, h.thumbnail), !subscribed) }
                if (Settings.accountSync.value && AccountStore.signedIn.value) scope.launch { runCatching { YouTubeMusic.subscribe(browseId, !subscribed) } }
            }
            h.radio?.let { r -> PillButton(Icons.Rounded.Sensors, T("Радіо"), Modifier.weight(1f)) { Playback.playEndpoint(r, T("Радіо: {0}", h.title)) } }
        }
    }
}
