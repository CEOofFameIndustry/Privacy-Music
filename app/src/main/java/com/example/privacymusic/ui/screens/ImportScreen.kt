package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.theme.drop
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.glide
import com.example.privacymusic.ui.theme.Danger
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import com.example.privacymusic.i18n.T

import com.example.privacymusic.ui.theme.Pal

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.Library
import com.example.privacymusic.net.Importer
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.components.ItemRow
import com.example.privacymusic.ui.theme.Dim
import kotlinx.coroutines.*

@Composable
fun ImportScreen() {
    val app = LocalApp.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var link by remember { mutableStateOf("") }
    var progress by remember { mutableStateOf<Importer.Progress?>(null) }
    var result by remember { mutableStateOf<Importer.Result?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var name by remember { mutableStateOf("") }
    var source by remember { mutableStateOf<String?>(null) }
    var job by remember { mutableStateOf<Job?>(null) }

    fun run(src: String?, block: suspend ((Importer.Progress) -> Unit) -> Importer.Result) {
        error = null; result = null; source = src
        job = scope.launch {
            try {
                val r = block { p -> scope.launch(Dispatchers.Main) { if (job?.isActive == true && result == null) progress = p } }
                result = r; name = r.name
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                error = e.message ?: T("Не вдалося імпортувати")
            } finally { progress = null }
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) run(null) { p -> Importer.fromTable(context, uri, p) }
    }
    val pickTelegram = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) run(null) { p -> Importer.fromTelegramFolder(context, uri, p) }
    }

    Column(Modifier.fillMaxSize()) {
        TopBar(T("Імпорт плейлиста"), onBack = { job?.cancel(); app.nav.popBackStack() })
        val r = result
        when {
            progress != null || job?.isActive == true && r == null && error == null -> Column(Modifier.fillMaxSize().padding(horizontal = 40.dp).padding(bottom = 160.dp), Arrangement.Center, Alignment.CenterHorizontally) {
                val p = progress
                val part by androidx.compose.animation.core.animateFloatAsState(if (p != null && p.total > 0) p.done.toFloat() / p.total else 0f, glide(), label = "part")
                Box(contentAlignment = Alignment.Center) {
                    if (p != null && p.total > 0) { CircularProgressIndicator({ part }, Modifier.size(150.dp), Pal.accent, 9.dp, Pal.chip, gapSize = 0.dp); Text("${p.done}", style = title(38)) }
                    else CircularProgressIndicator(Modifier.size(150.dp), Pal.accent, 9.dp, Pal.chip)
                }
                Text(p?.stage ?: T("Підготовка…"), Modifier.padding(top = 26.dp, bottom = 18.dp), color = Dim, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                SmallButton(T("Скасувати")) { job?.cancel(); progress = null }
            }
            r != null -> PageList {
                item {
                    Column(Modifier.padding(16.dp)) {
                        Field(name, { name = it }, T("Назва плейлиста"), Modifier.fillMaxWidth())
                        Spacer(Modifier.height(14.dp))
                        Text(T("Знайдено {0} треків", r.songs.size) + if (r.missed.isNotEmpty()) T(" • не знайдено {0}", r.missed.size) else "", Modifier.padding(start = 4.dp), style = title(17))
                        r.note?.let { Text(it, color = Color(0xffffc46b), fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp)) }
                        Row(Modifier.padding(top = 14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            PillButton(Icons.Rounded.Check, T("Зберегти плейлист"), Modifier.weight(1.5f), r.songs.isNotEmpty(), main = true) {
                                val songs = r.songs; val title = name.ifBlank { r.name }
                                app.scope.launch {
                                    val id = withContext(Dispatchers.IO) { Library.createPlaylist(title, songs, source) }
                                    app.toast(T("Плейлист «{0}» збережено на пристрої", title))
                                    app.nav.popBackStack(); app.nav.navigate("local/${id}")
                                }
                            }
                            PillButton(Icons.Rounded.Close, T("Скасувати"), Modifier.weight(1f)) { result = null }
                        }
                    }
                }
                if (r.missed.isNotEmpty()) {
                    item { Text(T("Не знайдено на YouTube Music:"), Modifier.padding(horizontal = 16.dp, vertical = 6.dp), color = Dim, fontSize = 13.sp) }
                    items(r.missed) { Text("• ${it}", Modifier.padding(horizontal = 16.dp, vertical = 2.dp), color = Dim, fontSize = 13.sp) }
                    item { Spacer(Modifier.height(14.dp)) }
                }
                items(r.songs, key = { it.id }) { s -> ItemRow(s, { app.open(s) }, null) }
            }
            else -> PageList(sides = 16.dp, gap = 12.dp) {
                item { Way(Icons.Rounded.Link, T("За посиланням"), T("Плейлист або альбом YouTube Music (music.youtube.com, youtube.com) чи Spotify (open.spotify.com).")) {
                    Field(link, { link = it }, "https://…", Modifier.fillMaxWidth())
                    PillButton(Icons.Rounded.Download, T("Імпортувати"), Modifier.fillMaxWidth().padding(top = 10.dp), link.isNotBlank(), main = true) { val l = link.trim(); run(l) { p -> Importer.fromLink(l, p) } }
                    error?.let { Text(it, color = Danger, modifier = Modifier.padding(top = 10.dp)) }
                } }
                item { Way(Icons.Rounded.Restore, T("З резервної копії"), T("Виберіть файл .pmbackup (з Google Drive, Proton Drive чи завантажень). Для зашифрованої копії знадобиться ключ. Поточна медіатека буде замінена.")) { RestoreBackupButton() } }
                item { Way(Icons.AutoMirrored.Rounded.Send, T("З Telegram"), T("У Telegram Desktop: Налаштування → Додатково → Експорт даних (або ⋮ у чаті → Експорт історії чату), формат JSON, з аудіофайлами. ") +
                    T("Перенесіть папку експорту на телефон і виберіть її: пісні з файлами гратимуть без інтернету, решту знайдемо на YouTube Music. ") +
                    T("Можна вибрати й лише result.json через «Вибрати файл» нижче. Застосунок не входить у ваш Telegram — він лише читає експорт.")) {
                    PillButton(Icons.Rounded.FolderOpen, T("Вибрати папку експорту"), Modifier.fillMaxWidth()) { pickTelegram.launch(null) }
                } }
                item { Way(Icons.Rounded.TableView, T("З таблиці"), T("CSV, TSV або Excel (.xlsx). Підходять експорти Exportify (Spotify), Google Takeout (YouTube Music), TuneMyMusic, ") +
                    T("Soundiiz або будь-яка таблиця зі стовпцями «назва» і «виконавець» (або «Video ID»).")) {
                    PillButton(Icons.Rounded.UploadFile, T("Вибрати файл"), Modifier.fillMaxWidth()) { pick.launch(arrayOf("text/*", "application/json", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "application/vnd.ms-excel", "application/octet-stream")) }
                } }
                item {
                    Text(T("Як це працює"), Modifier.padding(start = 6.dp, top = 14.dp, bottom = 8.dp), style = title(18))
                    Text(T("• YouTube Music: треки беруться напряму, повністю.\n") +
                        T("• Spotify: список читається з публічної сторінки плейлиста без входу (до 100 треків), потім кожен трек шукається в YouTube Music за назвою, виконавцем і тривалістю.\n") +
                        T("• Таблиця читається лише на пристрої; у YouTube надсилаються тільки пошукові запити «назва + виконавець».\n") +
                        T("• Результат зберігається як локальний плейлист — нікуди не синхронізується."), Modifier.padding(horizontal = 6.dp), color = Dim, fontSize = 13.5.sp)
                }
            }
        }
    }
}

/** One way to bring music in: what it takes, and what to press. */
@Composable
internal fun Way(icon: androidx.compose.ui.graphics.vector.ImageVector, name: String, text: String, content: @Composable ColumnScope.() -> Unit) = Column(Modifier.fillMaxWidth().drop(RoundedCornerShape(26.dp)).padding(18.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically) { Icon(icon, null, tint = Pal.accent); Text(name, Modifier.padding(start = 12.dp), style = title(18)) }
    Text(text, Modifier.padding(top = 8.dp, bottom = 16.dp), color = Color.White.copy(alpha = .66f), fontSize = 13.5.sp)
    content()
}
