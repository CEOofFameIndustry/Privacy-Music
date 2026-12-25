package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.components.AlertDialog
import com.example.privacymusic.i18n.T

import com.example.privacymusic.ui.theme.Pal

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.text.format.DateUtils
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.clickable
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.LocalAudioFiles
import com.example.privacymusic.account.AccountStore
import com.example.privacymusic.data.*
import com.example.privacymusic.playback.Downloads
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.AppController
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.PlayContext
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.*
import com.example.privacymusic.ui.flies
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class LibTab(private val raw: String) { PLAYLISTS("Плейлисти"), SONGS("Сподобалися"), ALBUMS("Альбоми"), ARTISTS("Виконавці"), DOWNLOADS("Завантаження"), HISTORY("Історія"), DEVICE("На пристрої"), ACCOUNT("YouTube Music") ; val label: String get() = T(raw) }

@Composable
fun LibraryScreen() {
    val app = LocalApp.current
    val signedIn by AccountStore.signedIn.collectAsState()
    val accountLibrary by Settings.accountLibrary.state.collectAsState()
    var tab by rememberSaveable { mutableStateOf(LibTab.PLAYLISTS) }
    var creating by remember { mutableStateOf(false) }
    val all = LibTab.entries.filter { it != LibTab.ACCOUNT || (signedIn && accountLibrary) }
    val layout by Settings.layoutLibrary.state.collectAsState()
    var editing by remember { mutableStateOf(false) }
    if (editing) {
        LayoutEditor(T("Медіатека"), Settings.layoutLibrary, all.map { it.name to it.label } + ("RECENT" to T("Нещодавно додане")), onDone = { editing = false })
        return
    }
    // The user's order; hidden sections disappear (Playlists stays reachable if everything is hidden).
    val order = Layouts.visible(layout, all.map { it.name } + "RECENT")
    val available = order.mapNotNull { id -> all.firstOrNull { it.name == id } }.ifEmpty { listOf(LibTab.PLAYLISTS) }
    val current = if (tab in available) tab else available.first()
    if (Pal.minimal) {
        MinimalLibrary(available, "RECENT" in order, onEdit = { editing = true }, onCreate = { creating = true })
        if (creating) NewPlaylistDialog(onDismiss = { creating = false }) { name ->
            app.scope.launch { val id = withContext(Dispatchers.IO) { Library.createPlaylist(name) }; app.nav.navigate("local/${id}") }
        }
        return
    }
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Медіатека")) {
            BarAction(Icons.Rounded.Edit, T("Налаштувати сторінку")) { editing = true }
            BarAction(Icons.Rounded.BarChart, T("Статистика")) { app.nav.navigate("stats") { launchSingleTop = true } }
        }
        ChipsRow(available.map { it.label to (it == current) }, { tab = available[it] }, Modifier.padding(bottom = 8.dp))
        // The next section comes from the side its chip is on.
        androidx.compose.animation.AnimatedContent(current, transitionSpec = {
            val way = if (available.indexOf(targetState) > available.indexOf(initialState)) 1 else -1
            pageIn(way) togetherWith pageOut(way)
        }, label = "tab") { shown -> when (shown) {
            LibTab.PLAYLISTS -> PlaylistsTab({ creating = true }, { app.nav.navigate("downloads") { launchSingleTop = true } })
            LibTab.SONGS -> SongsTab()
            LibTab.ALBUMS -> SavedTab("album", Icons.Rounded.Album, T("Альбомів поки немає"), T("Натисніть «Додати в медіатеку» на сторінці альбому."))
            LibTab.ARTISTS -> SavedTab("artist", Icons.Rounded.Person, T("Підписок поки немає"), T("Натисніть «Підписатися» на сторінці виконавця. Підписки зберігаються тільки на цьому пристрої."))
            LibTab.DOWNLOADS -> DownloadsTab()
            LibTab.HISTORY -> HistoryTab()
            LibTab.DEVICE -> DeviceTab()
            LibTab.ACCOUNT -> AccountTab()
        } }
    }
    if (creating) NewPlaylistDialog(onDismiss = { creating = false }) { name ->
        app.scope.launch { val id = withContext(Dispatchers.IO) { Library.createPlaylist(name) }; app.nav.navigate("local/${id}") }
    }
}

private val LibTab.icon: ImageVector get() = when (this) {
    LibTab.PLAYLISTS -> Icons.AutoMirrored.Rounded.QueueMusic; LibTab.SONGS -> Icons.Rounded.Favorite; LibTab.ALBUMS -> Icons.Rounded.Album
    LibTab.ARTISTS -> Icons.Rounded.Mic; LibTab.DOWNLOADS -> Icons.Rounded.DownloadForOffline; LibTab.HISTORY -> Icons.Rounded.History
    LibTab.DEVICE -> Icons.Rounded.PhoneAndroid; LibTab.ACCOUNT -> Icons.Rounded.AccountCircle
}

/** A part of the library as a tile of coloured glass. */
@Composable
private fun Section(t: LibTab, modifier: Modifier, onClick: () -> Unit) {
    val own = when (t) {
        LibTab.PLAYLISTS -> Color(0xff8b6cff); LibTab.SONGS -> Color(0xfff0476f); LibTab.ALBUMS -> Color(0xff3f8cff); LibTab.ARTISTS -> Color(0xfff2912f)
        LibTab.DOWNLOADS -> Color(0xff21a897); LibTab.HISTORY -> Color(0xff5f6bf0); LibTab.DEVICE -> Color(0xff4aa84f); LibTab.ACCOUNT -> Color(0xff8a8a99)
    }
    val shape = RoundedCornerShape(28.dp)
    Box(modifier.height(112.dp).press(.95f, onClick = onClick).drop(shape, 1f).background(Brush.linearGradient(listOf(own.copy(alpha = .62f), own.copy(alpha = .26f))))) {
        Icon(t.icon, null, Modifier.padding(16.dp).size(30.dp), tint = Color.White)
        Text(t.label, Modifier.align(Alignment.BottomStart).padding(horizontal = 16.dp, vertical = 14.dp), style = title(17), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** The airy library: its parts as tiles (tap one to open it), then what was added last. */
@Composable
private fun MinimalLibrary(available: List<LibTab>, showRecent: Boolean, onEdit: () -> Unit, onCreate: () -> Unit) {
    val app = LocalApp.current
    var open by rememberSaveable { mutableStateOf<LibTab?>(null) }
    androidx.activity.compose.BackHandler(open != null) { open = null }
    val saved by kept("recent", emptyList()) { Library.observe { (Library.saved("album") + Library.saved("playlist")).sortedByDescending { it.savedAt } } }
    val playlists by kept("playlists", emptyList()) { Library.observe { Library.playlists() } }
    androidx.compose.animation.AnimatedContent(open, transitionSpec = { val way = if (targetState != null) 1 else -1; pageIn(way) togetherWith pageOut(way) }, label = "lib") { tab ->
        Column(Modifier.fillMaxSize()) {
            if (tab == null) {
                TopBar(T("Медіатека")) {
                    BarAction(Icons.Rounded.Edit, T("Налаштувати сторінку"), onClick = onEdit)
                    BarAction(Icons.Rounded.BarChart, T("Статистика")) { app.nav.navigate("stats") { launchSingleTop = true } }
                }
                val recent: List<YTItem> = remember(saved, playlists) {
                    saved.map { s -> if (s.kind == "album") AlbumItem(s.id, s.playlistId, s.title, emptyList(), null, s.subtitle, s.thumbnail)
                        else PlaylistItem(s.id, s.title, s.subtitle, s.thumbnail, s.playlistId) } +
                        playlists.map { LocalPlaylistItem(it.id, it.name, it.count, it.thumbnail) }
                }
                PageList {
                    items(available.chunked(2), key = { it.first().name }) { row ->
                        Row(Modifier.padding(horizontal = Look.side, vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                            row.forEach { t -> Section(t, Modifier.weight(1f)) { open = t } }
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                    if (showRecent) item {
                        Text(T("Нещодавно додане"), Modifier.padding(start = Look.side, top = 40.dp, bottom = 12.dp), style = title(Look.shelf))
                        if (recent.isEmpty()) Text(T("Тут з'являться альбоми й плейлисти, які ви додасте в медіатеку."), Modifier.padding(horizontal = Look.side), color = Dim, fontSize = 14.sp)
                    }
                    if (showRecent) items(recent.chunked(2)) { row ->
                        Row(Modifier.padding(horizontal = Look.side, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            row.forEach { item -> Box(Modifier.weight(1f)) { ItemCard(item, { app.open(item) }, { app.menu = AppController.MenuRequest(item) }, width = 400.dp, place = "recent") } }
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                    item { Spacer(Modifier.height(24.dp)) }
                }
            } else {
                TopBar(tab.label, onBack = { open = null })
                when (tab) {
                    LibTab.PLAYLISTS -> PlaylistsTab(onCreate, { app.nav.navigate("downloads") { launchSingleTop = true } })
                    LibTab.SONGS -> SongsTab()
                    LibTab.ALBUMS -> SavedTab("album", Icons.Rounded.Album, T("Альбомів поки немає"), T("Натисніть «Додати в медіатеку» на сторінці альбому."))
                    LibTab.ARTISTS -> SavedTab("artist", Icons.Rounded.Person, T("Підписок поки немає"), T("Натисніть «Підписатися» на сторінці виконавця. Підписки зберігаються тільки на цьому пристрої."))
                    LibTab.DOWNLOADS -> DownloadsTab()
                    LibTab.HISTORY -> HistoryTab()
                    LibTab.DEVICE -> DeviceTab()
                    LibTab.ACCOUNT -> AccountTab()
                }
            }
        }
    }
}

@Composable
fun NewPlaylistDialog(initial: String = "", title: String = T("Новий плейлист"), onDismiss: () -> Unit, onCreate: (String) -> Unit) {
    var name by remember { mutableStateOf(initial) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) },
        containerColor = Pal.sheet,
        text = { Field(name, { name = it }, T("Назва"), Modifier.fillMaxWidth()) },
        confirmButton = { TextButton(enabled = name.isNotBlank(), onClick = { onCreate(name.trim()); onDismiss() }) { Text(T("Зберегти")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(T("Скасувати")) } })
}

/** A playlist, or one of the app's own lists with a tile of its own colours. [flight]: its cover flies to the page it opens. */
@Composable
private fun CollectionRow(title: String, subtitle: String, icon: ImageVector, thumbnail: String? = null, gradient: List<Color>? = null, onMenu: (() -> Unit)? = null, flight: String? = null, onClick: () -> Unit) {
    val app = LocalApp.current
    val shape = RoundedCornerShape(if (Pal.minimal) 20.dp else 14.dp)
    Row(Modifier.fillMaxWidth().combinedClickable(onClick = { if (flight != null) app.flight = flight; onClick() }, onLongClick = onMenu).padding(start = Look.side, end = 4.dp, top = Look.row, bottom = Look.row), verticalAlignment = Alignment.CenterVertically) {
        val art = Modifier.flies(if (flight != null && app.flight == flight) "cover" else null, shape).size(if (Pal.minimal) 74.dp else 58.dp)
        if (gradient != null) Tile(icon, gradient, art.clip(shape), 27.dp) else Thumb(thumbnail, art, 160, shape, fallback = icon)
        Column(Modifier.padding(start = 14.dp).weight(1f)) {
            Text(title, fontWeight = if (Pal.minimal) FontWeight.SemiBold else FontWeight.Medium, fontSize = if (Pal.minimal) 18.sp else 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, Modifier.padding(top = if (Pal.minimal) 3.dp else 1.dp), color = Dim, fontSize = Look.note, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (onMenu != null) RoundButton(onMenu, Modifier.size(46.dp)) { Icon(Icons.Rounded.MoreVert, T("Більше"), Modifier.size(22.dp), tint = Dim) }
        else Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.padding(end = 12.dp), tint = Dim)
    }
}

/** The tile of the app's own lists (liked, downloaded…): their colours are the same on the computer. */
@Composable
private fun Tile(icon: ImageVector, colors: List<Color>, modifier: Modifier, size: androidx.compose.ui.unit.Dp) =
    Box(modifier.background(Brush.linearGradient(colors)), contentAlignment = Alignment.Center) { Icon(icon, null, Modifier.size(size), tint = Color.White) }
private val LIKED = listOf(Color(0xffff7a5c), Color(0xffe0245e), Color(0xffa1156b))
private val SAVED = listOf(Color(0xff35d0ba), Color(0xff1682a8), Color(0xff1b4f8f))

/** Pages that lie over one shared background: the old one is gone before the new one is more than a hint. */
internal fun pageIn(way: Int) = androidx.compose.animation.fadeIn(androidx.compose.animation.core.tween(240, 70)) + androidx.compose.animation.slideInHorizontally(glide(androidx.compose.ui.unit.IntOffset(1, 1))) { it / 7 * way }
internal fun pageOut(way: Int) = androidx.compose.animation.fadeOut(androidx.compose.animation.core.tween(90)) + androidx.compose.animation.slideOutHorizontally(androidx.compose.animation.core.tween(170)) { -it / 14 * way }

@Composable
private fun PlaylistsTab(onCreate: () -> Unit, onDownloads: () -> Unit) {
    val app = LocalApp.current
    val playlists by kept("playlists", emptyList()) { Library.observe { Library.playlists() } }
    val liked by kept("likedCount", 0) { Library.observe { Library.likedCount() } }
    val downloads by kept("downloadsCount", 0) { Library.observe { Library.downloadsCount() } }
    val saved by kept("saved:playlist", emptyList()) { Library.observe { Library.saved("playlist") } }
    PageList {
        item { CollectionRow(T("Створити плейлист"), T("Зберігається лише на пристрої"), Icons.Rounded.Add, gradient = listOf(Color.White.copy(alpha = .16f), Color.White.copy(alpha = .08f)), onClick = onCreate) }
        item { CollectionRow(T("Імпортувати плейлист"), T("YouTube Music, Spotify або таблиця CSV / XLSX"), Icons.Rounded.Input, gradient = listOf(Color.White.copy(alpha = .16f), Color.White.copy(alpha = .08f))) { app.nav.navigate("import") } }
        item { CollectionRow(T("Сподобалися"), T("Автоплейлист • {0}", liked), Icons.Rounded.Favorite, gradient = LIKED, flight = "liked") { app.nav.navigate("liked") } }
        item { CollectionRow(T("Завантажено"), T("Автоплейлист • {0}", downloads), Icons.Rounded.DownloadDone, gradient = SAVED, flight = "saved", onClick = onDownloads) }
        items(playlists, key = { "l${it.id}" }) { p ->
            CollectionRow(p.name, T("Плейлист • {0}", p.count), Icons.AutoMirrored.Rounded.QueueMusic, p.thumbnail,
                onMenu = { app.menu = AppController.MenuRequest(LocalPlaylistItem(p.id, p.name, p.count, p.thumbnail)) }, flight = "local:${p.id}") { app.nav.navigate("local/${p.id}") }
        }
        items(saved, key = { "s${it.id}" }) { p ->
            CollectionRow(p.title, p.subtitle.ifBlank { T("Плейлист YouTube Music") }, Icons.AutoMirrored.Rounded.QueueMusic, p.thumbnail,
                onMenu = { app.menu = AppController.MenuRequest(PlaylistItem(p.id, p.title, p.subtitle, p.thumbnail, p.playlistId)) }, flight = "saved:${p.id}") { app.open(PlaylistItem(p.id, p.title, p.subtitle, p.thumbnail, null)) }
        }
    }
}

@Composable
private fun PlayAllRow(songs: List<Song>, title: String) = Row(Modifier.padding(horizontal = Look.side, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
    PillButton(Icons.Rounded.PlayArrow, T("Відтворити"), Modifier.weight(1f), songs.isNotEmpty(), main = true) { Playback.playQueue(songs, title = title) }
    PillButton(Icons.Rounded.Shuffle, T("Перемішати"), Modifier.weight(1f), songs.isNotEmpty()) { Playback.playQueue(songs, title = title, shuffled = true) }
}

/** The head of one of the app's own lists, like the head of a playlist: its tile, name and the two big buttons. */
@Composable
private fun OwnHeader(name: String, about: String, icon: ImageVector, colors: List<Color>, songs: List<Song>) {
    val app = LocalApp.current
    val flown = rememberSaveable { app.flight != null }
    val shape = RoundedCornerShape(24.dp)
    Column(Modifier.fillMaxWidth().statusBarsPadding().padding(start = Look.side, end = Look.side, top = 58.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Tile(icon, colors, Modifier.fillMaxWidth(.5f).aspectRatio(1f).flies(if (flown && app.flight != null) "cover" else null, shape).clip(shape), 84.dp)
        Text(name, Modifier.padding(top = 18.dp), style = title(27))
        Text(about, Modifier.padding(top = 4.dp), color = Color.White.copy(alpha = .66f), fontSize = 13.5.sp)
        PlayRow(songs.isNotEmpty(), { Playback.playQueue(songs, title = name) }) { Playback.playQueue(songs, title = name, shuffled = true) }
    }
}
/** The light of a list that has no cover: its own two colours. */
@Composable
private fun rememberTint(colors: List<Color>): CoverLight = remember(colors) {
    val c = colors.map { android.graphics.Color.argb(255, (it.red * 255).toInt(), (it.green * 255).toInt(), (it.blue * 255).toInt()) }
    val b = android.graphics.Bitmap.createBitmap(64, 64, android.graphics.Bitmap.Config.ARGB_8888)
    android.graphics.Canvas(b).drawPaint(android.graphics.Paint().apply { shader = android.graphics.LinearGradient(0f, 0f, 64f, 40f, c.reversed().toIntArray(), null, android.graphics.Shader.TileMode.CLAMP) })
    CoverLight(b.asImageBitmap(), colors[0])
}

@Composable
private fun SongsTab() {
    val app = LocalApp.current
    val songs by kept("liked", emptyList()) { Library.observe { Library.likedSongs() } }
    PageList {
        if (songs.isEmpty()) item { EmptyState(Icons.Rounded.Favorite, T("Тут будуть пісні, що сподобалися"), T("Натисніть ♥ у плеєрі або в меню пісні. Лайки зберігаються лише на цьому пристрої.")) }
        else item { PlayAllRow(songs, T("Сподобалися")) }
        items(songs, key = { it.id }) { s -> ItemRow(s, { app.open(s, PlayContext.Local(songs, T("Сподобалися"))) }, { app.menu = AppController.MenuRequest(s) }) }
    }
}

@Composable
fun LikedSongsScreen() {
    val app = LocalApp.current
    val songs by kept("liked", emptyList()) { Library.observe { Library.likedSongs() } }
    val name = T("Сподобалися")
    HeadedPage(name, rememberTint(LIKED), androidx.compose.foundation.lazy.rememberLazyListState(), {
        if (songs.isNotEmpty()) BarAction(Icons.Rounded.Download, T("Завантажити")) { Downloads.download(songs); app.toast(T("Завантаження: {0} треків", songs.size)) }
    }) {
        item { OwnHeader(name, T("{0} пісень", songs.size), Icons.Rounded.Favorite, LIKED, songs) }
        if (songs.isEmpty()) item { EmptyState(Icons.Rounded.Favorite, T("Тут будуть пісні, що сподобалися"), T("Натисніть ♥ у плеєрі або в меню пісні. Лайки зберігаються лише на цьому пристрої.")) }
        items(songs, key = { it.id }) { s -> ItemRow(s, { app.open(s, PlayContext.Local(songs, name)) }, { app.menu = AppController.MenuRequest(s) }, Modifier.animateItem()) }
    }
}

@Composable
fun DownloadedScreen() {
    val app = LocalApp.current
    val downloads by kept("downloads", emptyList()) { Library.observe { Library.downloads() } }
    val progress by Downloads.progress.collectAsState()
    val busy by remember { derivedStateOf { progress.isNotEmpty() } }
    val songs = remember(downloads) { downloads.filter { it.done }.map { it.song } }
    val name = T("Завантажено")
    HeadedPage(name, rememberTint(SAVED), androidx.compose.foundation.lazy.rememberLazyListState(), {}) {
        item { OwnHeader(name, T("{0} пісень", songs.size) + " • " + T("{0} МБ на пристрої", downloads.sumOf { it.size } / (1024 * 1024)), Icons.Rounded.DownloadDone, SAVED, songs) }
        if (downloads.isEmpty() && !busy) item { EmptyState(Icons.Rounded.DownloadForOffline, T("Немає завантажень"), T("Завантажені треки зберігаються в приватній пам'яті застосунку й грають без мережі.")) }
        downloadRows(app, downloads, songs) { progress[it] }
    }
}

/** Downloaded songs; the ones on their way have a ring of their progress. */
private fun androidx.compose.foundation.lazy.LazyListScope.downloadRows(app: AppController, downloads: List<Download>, songs: List<Song>, progress: (String) -> Float?) =
    items(downloads, key = { it.song.id }) { d ->
        ItemRow(d.song, { app.open(d.song, PlayContext.Local(songs, T("Завантажено"))) }, { app.menu = AppController.MenuRequest(d.song) }, Modifier.animateItem(),
            trailing = { progress(d.song.id)?.let { p -> CircularProgressIndicator({ p }, Modifier.size(24.dp), color = Pal.accent, trackColor = Pal.chip, strokeWidth = 3.dp) } })
    }

@Composable
private fun SavedTab(kind: String, icon: ImageVector, emptyTitle: String, emptyText: String) {
    val app = LocalApp.current
    val items by kept("saved:$kind", emptyList()) { Library.observe { Library.saved(kind) } }
    val all: List<YTItem> = remember(items) { items.map { s ->
        when (kind) {
            "album" -> AlbumItem(s.id, s.playlistId, s.title, subtitle = s.subtitle, thumbnail = s.thumbnail)
            "artist" -> ArtistItem(s.id, s.title, s.subtitle, s.thumbnail)
            else -> PlaylistItem(s.id, s.title, s.subtitle, s.thumbnail, s.playlistId)
        }
    } }
    PageList {
        if (items.isEmpty()) item { EmptyState(icon, emptyTitle, emptyText) }
        // The airy interface shows covers and faces, the dense one rows.
        if (Pal.minimal) {
            val n = if (kind == "artist") 3 else 2
            items(all.chunked(n), key = { it.first().key }) { row ->
                Row(Modifier.animateItem().padding(horizontal = Look.side, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    row.forEach { item -> Box(Modifier.weight(1f)) { ItemCard(item, { app.open(item) }, { app.menu = AppController.MenuRequest(item) }, width = 400.dp, place = "saved") } }
                    repeat(n - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        } else items(all, key = { it.key }) { item -> ItemRow(item, { app.open(item) }, { app.menu = AppController.MenuRequest(item) }, Modifier.animateItem()) }
    }
}

@Composable
private fun DownloadsTab() {
    val app = LocalApp.current
    val downloads by kept("downloads", emptyList()) { Library.observe { Library.downloads() } }
    // Read by the rows' own progress rings: a downloading song does not redraw the list several times a second.
    val progress by Downloads.progress.collectAsState()
    val busy by remember { derivedStateOf { progress.isNotEmpty() } }
    val songs = remember(downloads) { downloads.filter { it.done }.map { it.song } }
    PageList {
        if (downloads.isEmpty() && !busy) item {
            EmptyState(Icons.Rounded.DownloadForOffline, T("Немає завантажень"), T("Завантажені треки зберігаються в приватній пам'яті застосунку й грають без мережі."))
        } else item {
            PlayAllRow(songs, T("Завантажено"))
            Text(T("{0} МБ на пристрої", downloads.sumOf { it.size } / (1024 * 1024)), Modifier.padding(horizontal = Look.side), color = Dim, fontSize = 13.sp)
        }
        downloadRows(app, downloads, songs) { progress[it] }
    }
}

@Composable
private fun HistoryTab() {
    val app = LocalApp.current
    val enabled by Settings.history.state.collectAsState()
    val history by kept("history", emptyList()) { Library.observeListening { Library.history() } }
    val groups = remember(history, com.example.privacymusic.i18n.I18n.current()) {
        val month = java.text.SimpleDateFormat("LLLL yyyy", com.example.privacymusic.i18n.I18n.locale())
        history.groupBy { dayLabel(it.playedAt, month) }
    }
    PageList {
        if (!enabled) item {
            Column(Modifier.fillMaxWidth().padding(horizontal = Look.side, vertical = 8.dp).drop(RoundedCornerShape(24.dp)).padding(18.dp)) {
                Text(T("Історію прослуховування вимкнено"), style = title(16))
                Text(T("Нові прослуховування не записуються. Увімкнути можна в налаштуваннях приватності."), Modifier.padding(top = 4.dp), color = Dim, fontSize = 13.sp)
            }
        }
        if (history.isEmpty()) item { EmptyState(Icons.Rounded.History, T("Історія порожня"), T("Тут з'являтимуться пісні, які ви слухали. Історія зберігається тільки на цьому пристрої і нікуди не надсилається.")) }
        groups.forEach { (label, entries) ->
            item(key = "g${label}") { ShelfHeader(label) }
            items(entries, key = { "${it.song.id}@${it.playedAt}" }) { e ->
                ItemRow(e.song, { app.open(e.song) }, { app.menu = AppController.MenuRequest(e.song, historyAt = e.playedAt) })
            }
        }
    }
}

private fun dayLabel(t: Long, month: java.text.SimpleDateFormat): String = when {
    DateUtils.isToday(t) -> T("Сьогодні")
    DateUtils.isToday(t + DateUtils.DAY_IN_MILLIS) -> T("Учора")
    System.currentTimeMillis() - t < 7 * DateUtils.DAY_IN_MILLIS -> T("Цього тижня")
    else -> month.format(java.util.Date(t)).replaceFirstChar { it.uppercase() }
}

@Composable
private fun DeviceTab() {
    val app = LocalApp.current
    val context = LocalContext.current
    val songs by kept("device", emptyList()) { Library.observe { Library.deviceSongs() } }
    val permission = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_AUDIO else Manifest.permission.READ_EXTERNAL_STORAGE
    var granted by remember { mutableStateOf(context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) }
    val scan: () -> Unit = { app.scope.launch(Dispatchers.IO) { Library.replaceDeviceSongs(LocalAudioFiles.scan(context)) } }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it; if (it) scan() }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        app.scope.launch(Dispatchers.IO) {
            uris.forEach { runCatching { context.contentResolver.takePersistableUriPermission(it, Intent.FLAG_GRANT_READ_URI_PERMISSION) } }
            uris.mapNotNull { LocalAudioFiles.read(context, it) }.forEach(Library::upsert)
            Library.replaceDeviceSongs(Library.deviceSongs())
        }
    }
    LaunchedEffect(granted) { if (granted) scan() }
    PageList {
        item {
            Row(Modifier.padding(horizontal = Look.side, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (!granted) PillButton(Icons.Rounded.MusicNote, T("Дозволити доступ до музики"), Modifier.weight(1.5f), main = true) { request.launch(permission) }
                else PillButton(Icons.Rounded.Refresh, T("Оновити"), Modifier.weight(1f), onClick = scan)
                PillButton(Icons.Rounded.Add, T("Вибрати файли"), Modifier.weight(1f)) { pick.launch(arrayOf("audio/*")) }
            }
            if (songs.isNotEmpty()) PlayAllRow(songs, T("На пристрої"))
        }
        if (songs.isEmpty()) item { EmptyState(Icons.Rounded.PhoneAndroid, T("Немає аудіофайлів"), T("Музика, що вже є на телефоні, відтворюється повністю офлайн.")) }
        items(songs, key = { it.id }) { s -> ItemRow(s, { app.open(s, PlayContext.Local(songs, T("На пристрої"))) }, { app.menu = AppController.MenuRequest(s) }) }
    }
}

@Composable
private fun AccountTab() {
    val app = LocalApp.current
    PageList {
        item {
            Text(T("Ці розділи завантажуються з вашого акаунта YouTube Music лише тоді, коли ви їх відкриваєте."),
                Modifier.padding(horizontal = Look.side, vertical = 16.dp), color = Dim, fontSize = 13.sp)
        }
        val entries = listOf(
            Triple(T("Плейлисти акаунта"), "FEmusic_liked_playlists", Icons.AutoMirrored.Rounded.QueueMusic),
            Triple(T("Пісні, що сподобалися (акаунт)"), "VLLM", Icons.Rounded.ThumbUp),
            Triple(T("Альбоми акаунта"), "FEmusic_liked_albums", Icons.Rounded.Album),
            Triple(T("Пісні в медіатеці акаунта"), "FEmusic_liked_videos", Icons.Rounded.MusicNote),
            Triple(T("Виконавці акаунта"), "FEmusic_library_corpus_track_artists", Icons.Rounded.Person),
            Triple(T("Підписки акаунта"), "FEmusic_library_corpus_artists", Icons.Rounded.Subscriptions),
        )
        items(entries) { (title, id, icon) -> CollectionRow(title, "YouTube Music", icon, gradient = listOf(Color.White.copy(alpha = .16f), Color.White.copy(alpha = .08f))) { app.browse(id) } }
    }
}

// ---------------- local playlist ----------------

@Composable
fun LocalPlaylistScreen(id: Long, startEditing: Boolean) {
    val app = LocalApp.current
    val playlist by kept("playlist:$id", null) { Library.observe { Library.playlist(id) } }
    val songs by kept("songs:$id", emptyList()) { Library.observe { Library.playlistSongs(id) } }
    var editing by rememberSaveable { mutableStateOf(startEditing) }
    LaunchedEffect(app.editPlaylist) { if (app.editPlaylist == id) { editing = true; app.editPlaylist = null } }
    val p = playlist
    val item = p?.let { LocalPlaylistItem(it.id, it.name, it.count, it.thumbnail) }
    val context = LocalContext.current
    val pickCover = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) app.scope.launch { if (!Covers.set(context, id, uri)) app.toast(T("Не вдалося відкрити зображення")) }
    }
    val choose = { pickCover.launch(androidx.activity.result.PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
    if (editing && p != null) { EditPlaylist(p, songs, choose) { editing = false }; return }
    HeadedPage(p?.name, rememberLight(p?.thumbnail), androidx.compose.foundation.lazy.rememberLazyListState(), {
        BarAction(Icons.Rounded.Edit, T("Редагувати")) { editing = true }
        BarAction(Icons.Rounded.Share, T("Поділитися плейлистом"), songs.isNotEmpty()) { playlist?.let { app.sharePlaylist = com.example.privacymusic.data.SharedPlaylist(it.name, it.description, songs) } }
        BarAction(Icons.Rounded.MoreVert, T("Більше")) { item?.let { app.menu = AppController.MenuRequest(it) } }
    }) {
        item {
            Column(Modifier.fillMaxWidth().statusBarsPadding().padding(start = Look.side, end = Look.side, top = 58.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                HeadCover(p?.thumbnail, Icons.AutoMirrored.Rounded.QueueMusic, Modifier.press(.97f, onClick = choose)) {
                    if (p != null && !p.customCover) Box(Modifier.align(Alignment.BottomEnd).padding(10.dp).size(38.dp).clip(CircleShape).background(Color.Black.copy(alpha = .5f)), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.AddPhotoAlternate, T("Змінити обкладинку"), Modifier.size(20.dp))
                    }
                }
                Text(p?.name.orEmpty(), Modifier.padding(top = 20.dp), style = title(27), textAlign = TextAlign.Center)
                Text(T("Плейлист на пристрої • {0} треків • {1}", songs.size, formatDuration(songs.sumOf { it.duration ?: 0 })), Modifier.padding(top = 4.dp), color = Color.White.copy(alpha = .66f), fontSize = 13.5.sp, textAlign = TextAlign.Center)
                if (p?.source != null) Text(when {
                    p.source.contains("spotify") -> T("Імпортовано зі Spotify")
                    p.source.contains("youtube") -> T("Імпортовано з YouTube Music")
                    else -> T("Імпортовано з таблиці")
                }, color = Dim, fontSize = 12.5.sp, modifier = Modifier.padding(top = 2.dp))
                PlayRow(songs.isNotEmpty(), { Playback.playQueue(songs, title = p?.name) }) { Playback.playQueue(songs, title = p?.name, shuffled = true) }
                if (!p?.description.isNullOrBlank()) ExpandableText(p!!.description, Modifier.fillMaxWidth().padding(top = 14.dp), 3)
            }
        }
        if (songs.isEmpty()) item { EmptyState(Icons.Rounded.PlaylistAdd, T("Плейлист порожній"), T("Додавайте пісні через меню ⋮ → «Зберегти в плейлист».")) }
        itemsIndexed(songs, key = { i, s -> "${i}:${s.id}" }) { i, s ->
            ItemRow(s, { app.open(s, PlayContext.Local(songs, p?.name)) }, { app.menu = AppController.MenuRequest(s, localPlaylist = id, index = i) })
        }
    }
}

/** YouTube Music-style edit mode: title, description, drag handles to reorder, ✕ to remove. Saved with ✓. */
@Composable
private fun EditPlaylist(p: LocalPlaylist, original: List<Song>, chooseCover: () -> Unit, onDone: () -> Unit) {
    val app = LocalApp.current
    var name by remember { mutableStateOf(p.name) }
    var description by remember { mutableStateOf(p.description) }
    val list = remember { mutableStateListOf<Pair<Long, Song>>() }
    var loaded by remember { mutableStateOf(false) }
    LaunchedEffect(original) { if (!loaded && original.isNotEmpty()) { list.addAll(original.mapIndexed { i, s -> i.toLong() to s }); loaded = true } }
    val state = androidx.compose.foundation.lazy.rememberLazyListState()
    val order = rememberReorder(state, { list.map { it.first } }, { a, b -> list.add(b, list.removeAt(a)) })
    fun save() {
        if (!loaded && original.isNotEmpty()) { onDone(); return }
        val songs = list.map { it.second }; val n = name.trim().ifBlank { p.name }; val d = description
        app.scope.launch(Dispatchers.IO) {
            Library.renamePlaylist(p.id, n); Library.setPlaylistDescription(p.id, d); Library.replacePlaylistSongs(p.id, songs)
        }
        onDone()
    }
    androidx.activity.compose.BackHandler { save() }
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Редагувати плейлист"), onBack = onDone) { BarAction(Icons.Rounded.Check, T("Зберегти"), tint = Pal.accent) { save() } }
        PageList(state) {
            item {
                Column(Modifier.padding(16.dp)) {
                    val ctx = LocalContext.current
                    Row(Modifier.padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Thumb(p.thumbnail, Modifier.size(104.dp).press(.95f, onClick = chooseCover), 300, RoundedCornerShape(20.dp), Icons.AutoMirrored.Rounded.QueueMusic)
                        Column(Modifier.padding(start = 16.dp)) {
                            Text(T("Обкладинка"), fontWeight = FontWeight.Medium)
                            Text(if (p.customCover) T("Власне зображення") else T("З першої пісні"), color = Dim, fontSize = 13.sp)
                            Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                SmallButton(T("Змінити"), onClick = chooseCover)
                                if (p.customCover) SmallButton(T("Прибрати")) { app.scope.launch(Dispatchers.IO) { Covers.remove(ctx, p.id) } }
                            }
                        }
                    }
                    Field(name, { name = it }, T("Назва"), Modifier.fillMaxWidth())
                    Spacer(Modifier.height(10.dp))
                    Field(description, { description = it }, T("Опис"), Modifier.fillMaxWidth(), lines = 2)
                    Text(T("Перетягуйте ≡ щоб змінити порядок"), color = Dim, fontSize = 12.sp, modifier = Modifier.padding(top = 10.dp))
                }
            }
            items(list, key = { it.first }) { entry ->
                val (uid, s) = entry
                Row(movable(order, uid, 4.dp).fillMaxWidth().height(64.dp), verticalAlignment = Alignment.CenterVertically) {
                    DragMark(order, uid, Modifier.fillMaxHeight())
                    Thumb(s.thumbnail, Modifier.size(46.dp), 160)
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                        Text(s.title, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, fontSize = 15.sp)
                        Text(s.artistText, maxLines = 1, color = Dim, fontSize = 13.sp)
                    }
                    RoundButton({ list.remove(entry) }, Modifier.size(46.dp)) { Icon(Icons.Rounded.Close, T("Видалити з плейлиста"), Modifier.size(22.dp), tint = Dim) }
                }
            }
        }
    }
}
