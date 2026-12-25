package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.components.AlertDialog
import com.example.privacymusic.ui.theme.drop
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.background
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.press
import com.example.privacymusic.i18n.T
import com.example.privacymusic.ui.theme.Pal
import com.example.privacymusic.ui.theme.Dim

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.Library
import com.example.privacymusic.data.PlaylistShare
import com.example.privacymusic.data.SharedPlaylist
import com.example.privacymusic.data.Song
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.LocalApp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** "Share playlist": a link that opens as a playlist (YouTube or Privacy Music), a playlist file, or plain text. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SharePlaylistSheet(p: SharedPlaylist, onDismiss: () -> Unit) {
    val app = LocalApp.current
    val context = LocalContext.current
    val link = remember(p) { PlaylistShare.link(p.name, p.songs) }
    val online = p.songs.count { !it.isLocal }
    Sheet(onDismiss) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 20.dp)) {
            Text(T("Поділитися плейлистом"), Modifier.padding(top = 4.dp, bottom = 4.dp), style = title(22))
            Text("${p.name} · " + T("{0} пісень", online), color = Dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (p.songs.size > online) Text(T("Файли з цього телефона не передаються — лише пісні з YouTube Music."), Modifier.padding(top = 4.dp), color = Dim, fontSize = 12.sp)
            Spacer(Modifier.height(10.dp))
            val inLink = remember(p) { PlaylistShare.linkCount(p.songs) }
            ShareOption(Icons.Rounded.Link, T("Посилання"),
                T("Відкриває сторінку зі списком пісень і кнопкою «Відкрити в Privacy Music» (телефон і комп'ютер). Без Privacy Music пісні можна слухати в YouTube Music.") +
                    if (online > inLink) " " + T("У посиланні — перші {0} пісень; усі пісні — у файлі плейлиста.", inLink) else "", enabled = link != null) {
                shareText(context, link!!); onDismiss()
            }
            ShareOption(Icons.Rounded.ContentCopy, T("Скопіювати посилання"), null, enabled = link != null) {
                (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText(p.name, link))
                app.toast(T("Посилання скопійовано")); onDismiss()
            }
            ShareOption(Icons.Rounded.AudioFile, T("Файл плейлиста"),
                T("Усі пісні з назвами — відкривається в Privacy Music, навіть без інтернету"), enabled = online > 0) {
                PlaylistShare.shareFile(context, p.name, p.description, p.songs); onDismiss()
            }
            ShareOption(Icons.Rounded.Notes, T("Текстом"), T("Список «виконавець — назва» з посиланнями")) {
                shareText(context, playlistAsText(p.name, p.songs)); onDismiss()
            }
        }
    }
}

@Composable
private fun ShareOption(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, sub: String?, enabled: Boolean = true, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 5.dp).press(.97f, enabled, onClick = onClick).drop(RoundedCornerShape(22.dp)).padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = if (enabled) Pal.accent else Dim)
        Column(Modifier.padding(start = 15.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold, color = if (enabled) androidx.compose.ui.graphics.Color.White else Dim)
            if (sub != null) Text(sub, Modifier.padding(top = 2.dp), color = Dim, fontSize = 12.5.sp)
        }
    }
}

/** Someone sent a playlist (link or file): show it and offer to save it to the library or play it. */
@Composable
fun IncomingPlaylistDialog(p: SharedPlaylist, onDismiss: () -> Unit) {
    val app = LocalApp.current
    var songs by remember(p) { mutableStateOf(p.songs.takeIf { it.isNotEmpty() }) }
    var failed by remember(p) { mutableStateOf(false) }
    LaunchedEffect(p) {
        if (songs == null) {
            val found = try { PlaylistShare.resolve(p.ids) } catch (e: CancellationException) { throw e } catch (_: Exception) { emptyList() }
            // Songs YouTube didn't describe keep the title the link carries.
            songs = p.ids.mapNotNull { id -> found.firstOrNull { it.id == id } ?: p.fromLink.firstOrNull { it.id == id } }.ifEmpty { null }
            if (songs == null) failed = true
        }
    }
    val name = p.name.ifBlank { T("Плейлист від друга") }
    AlertDialog(onDismissRequest = onDismiss,
        icon = { Icon(Icons.Rounded.QueueMusic, null, tint = Pal.accent) },
        title = { Text(name, maxLines = 2, overflow = TextOverflow.Ellipsis) },
        text = {
            Column {
                val list = songs
                when {
                    list != null -> {
                        Text(T("{0} пісень", list.size), color = Dim)
                        list.take(6).forEach { s -> Text("${s.artistText} — ${s.title}", Modifier.padding(top = 4.dp), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                        if (list.size > 6) Text("…", color = Dim)
                    }
                    failed -> Text(T("Не вдалося отримати пісні. Перевірте з'єднання."), color = Dim)
                    else -> Row(verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp); Spacer(Modifier.width(10.dp)); Text(T("Завантаження…"), color = Dim)
                    }
                }
            }
        },
        confirmButton = {
            TextButton(enabled = songs != null, onClick = {
                val list = songs ?: return@TextButton
                app.scope.launch {
                    val id = withContext(Dispatchers.IO) {
                        Library.createPlaylist(name, list).also { if (p.description.isNotBlank()) Library.setPlaylistDescription(it, p.description) }
                    }
                    app.toast(T("Плейлист «{0}» збережено", name)); app.nav.navigate("local/$id")
                }
                onDismiss()
            }) { Text(T("Зберегти в медіатеку")) }
        },
        dismissButton = {
            Row {
                TextButton(onClick = onDismiss) { Text(T("Скасувати")) }
                TextButton(enabled = songs != null, onClick = { songs?.let { Playback.playQueue(it, title = name) }; onDismiss() }) { Text(T("Відтворити")) }
            }
        })
}

/** Songs of a local playlist, ready for [SharePlaylistSheet]. */
suspend fun sharedOf(id: Long, title: String): SharedPlaylist = withContext(Dispatchers.IO) {
    SharedPlaylist(title, Library.playlist(id)?.description.orEmpty(), Library.playlistSongs(id))
}

@Suppress("unused") private fun Song.wire() = toJson()
