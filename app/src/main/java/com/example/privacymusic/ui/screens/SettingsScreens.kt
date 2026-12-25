package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.components.AlertDialog
import com.example.privacymusic.ui.theme.*
import com.example.privacymusic.ui.components.PageList
import kotlinx.coroutines.withContext
import androidx.compose.animation.animateContentSize
import com.example.privacymusic.ui.components.SmallButton
import com.example.privacymusic.i18n.T
import com.example.privacymusic.i18n.I18n



import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.account.AccountStore
import com.example.privacymusic.account.LoginActivity
import com.example.privacymusic.data.*
import com.example.privacymusic.net.Firewall
import com.example.privacymusic.net.YouTubeMusic
import com.example.privacymusic.playback.Downloads
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.LocalApp
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/** A group of settings: its name, and the card its rows lie on. Rows that come and go push the others apart softly. */
@Composable
internal fun Group(title: String?, content: @Composable ColumnScope.() -> Unit) = Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
    if (title != null) Text(title, Modifier.padding(start = 16.dp, top = 26.dp, bottom = 10.dp), color = Dim, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
    Column(Modifier.fillMaxWidth().drop(RoundedCornerShape(26.dp), .6f).animateContentSize(glide()).padding(vertical = 6.dp), content = content)
}

@Composable
internal fun SettingRow(icon: ImageVector?, title: String, subtitle: String? = null, onClick: (() -> Unit)? = null, trailing: @Composable (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(horizontal = 18.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) { Icon(icon, null, Modifier.size(23.dp), tint = Pal.accent); Spacer(Modifier.width(17.dp)) }
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 15.5.sp, fontWeight = FontWeight.Medium)
            if (subtitle != null) Text(subtitle, Modifier.padding(top = 2.dp), color = Dim, fontSize = 13.sp)
        }
        if (trailing != null) { Spacer(Modifier.width(12.dp)); trailing() } else if (onClick != null) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.padding(start = 6.dp).size(22.dp), tint = Dim)
    }
}

/** A quiet button whose words may take two lines. */
@Composable
private fun WideButton(text: String, onClick: () -> Unit) = Box(Modifier.fillMaxWidth().press(.97f, onClick = onClick).drop(RoundedCornerShape(22.dp), .9f).padding(horizontal = 18.dp, vertical = 13.dp), contentAlignment = Alignment.Center) {
    Text(text, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
}

/** The app's switch: the knob stretches under the finger and swings into its place. */
@Composable
fun Knob(on: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    val source = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
    val held by source.collectIsPressedAsState()
    val at by androidx.compose.animation.core.animateFloatAsState(if (on) 1f else 0f, bounce(), label = "knob")
    val clear = liquid
    val wide by androidx.compose.animation.core.animateDpAsState(if (clear) (if (held) 34.dp else 28.dp) else if (held) 26.dp else 22.dp, bounce(), label = "wide")
    val drop by androidx.compose.animation.core.animateFloatAsState(if (held && clear) 1f else 0f, androidx.compose.animation.core.tween(if (held) 90 else 260), label = "drop")
    val back by androidx.compose.animation.animateColorAsState(if (on) Pal.accent else Color.White.copy(alpha = .2f), label = "back")
    val dot by androidx.compose.animation.animateColorAsState(if (on) Pal.onAccent else Color.White, label = "dot")
    Box(Modifier.size(if (clear) 54.dp else 48.dp, 29.dp).clip(RoundedCornerShape(15.dp)).background(back).toggleable(on, source, null, enabled, androidx.compose.ui.semantics.Role.Switch, onChange).drawBehind {
        val w = wide.toPx(); val h = 22.dp.toPx(); val pad = 3.5.dp.toPx()
        val box = androidx.compose.ui.geometry.Rect(androidx.compose.ui.geometry.Offset(pad + (size.width - pad * 2 - w) * at, (size.height - h) / 2), androidx.compose.ui.geometry.Size(w, h)); val r = androidx.compose.ui.geometry.CornerRadius(h / 2)
        drawRoundRect(dot.copy(alpha = 1f - .7f * drop), box.topLeft, box.size, r)
        // Under the finger it is a drop of clear glass.
        if (drop > 0f) dropOf(androidx.compose.ui.graphics.Outline.Rounded(androidx.compose.ui.geometry.RoundRect(box, r)), 2f * drop)
    })
}

@Composable
internal fun Toggle(icon: ImageVector?, title: String, subtitle: String?, pref: Settings.Pref<Boolean>, onChange: (Boolean) -> Unit = {}) {
    val value by pref.state.collectAsState()
    SettingRow(icon, title, subtitle, { pref.set(!value); onChange(!value) }) { Knob(value) { pref.set(it); onChange(it) } }
}

@Composable
private fun <T> ChoiceDialog(title: String, options: List<Pair<T, String>>, selected: T, onPick: (T) -> Unit, onDismiss: () -> Unit) {
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        LazyColumn(Modifier.heightIn(max = 420.dp)) {
            items(options) { (v, label) ->
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).clickable { onPick(v); onDismiss() }.background(if (v == selected) Pal.accent.copy(alpha = .16f) else Color.Transparent).padding(horizontal = 14.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(label, Modifier.weight(1f), color = if (v == selected) Pal.accent else Color.White, fontWeight = if (v == selected) FontWeight.SemiBold else FontWeight.Normal)
                    if (v == selected) Icon(Icons.Rounded.Check, null, tint = Pal.accent)
                }
            }
        }
    }, confirmButton = { TextButton(onClick = onDismiss) { Text(T("Закрити")) } })
}

private val languages get() = listOf("uk" to T("Українська"), "en" to "English", "pl" to "Polski", "de" to "Deutsch", "fr" to "Français", "es" to "Español", "it" to "Italiano", "pt" to "Português", "cs" to "Čeština", "ja" to "日本語")
private val regions get() = listOf("UA" to T("Україна"), "PL" to T("Польща"), "DE" to T("Німеччина"), "US" to T("США"), "GB" to T("Велика Британія"), "FR" to T("Франція"), "CZ" to T("Чехія"), "CA" to T("Канада"), "ES" to T("Іспанія"), "IT" to T("Італія"), "JP" to T("Японія"))

@Composable
fun SettingsScreen() {
    val app = LocalApp.current
    val context = LocalContext.current
    val signedIn by AccountStore.signedIn.collectAsState()
    val quality by Settings.quality.state.collectAsState()
    val hl by Settings.language.state.collectAsState()
    val gl by Settings.region.state.collectAsState()
    val cacheMb by Settings.cacheMb.state.collectAsState()
    var dialog by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Налаштування"), onBack = { app.nav.popBackStack() })
        PageList {
            item {
                Column(Modifier.fillMaxWidth().padding(16.dp).drop(RoundedCornerShape(24.dp))) {
                    Column(Modifier.padding(18.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(if (signedIn) Icons.Rounded.AccountCircle else Icons.Rounded.Shield, null, Modifier.size(36.dp), tint = if (signedIn) Color.White else Pal.accent)
                            Column(Modifier.padding(start = 12.dp)) {
                                Text(if (signedIn) T("Акаунт YouTube Music підключено") else T("Гостьовий режим"), style = title(18))
                                Text(if (signedIn) T("Пошук, потоки й рекомендації за замовчуванням ідуть без акаунта") else T("Без акаунта, без cookie, без ідентифікаторів пристрою"),
                                    color = Dim, fontSize = 13.sp)
                            }
                        }
                        Spacer(Modifier.height(12.dp))
                        if (!signedIn) {
                            WideButton(T("Увійти — лише якщо є YouTube Music Premium")) { dialog = "login" }
                            Text(T("Необов'язково. Після входу YouTube бачитиме більше про вас. Якість звуку від входу не змінюється."),
                                Modifier.padding(top = 8.dp), color = Dim, fontSize = 12.sp)
                        } else WideButton(T("Вийти з акаунта")) { dialog = "logout" }
                    }
                }
            }
            if (signedIn) {
                item { Group(T("Що можна брати з акаунта")) {
                Toggle(Icons.Rounded.LibraryMusic, T("Медіатека акаунта"), T("Показувати ваші плейлисти, лайки й альбоми з YouTube Music у Медіатеці"), Settings.accountLibrary)
                Toggle(Icons.Rounded.Home, T("Персональна головна"), T("Головна й огляд з вашими рекомендаціями (Google бачитиме, що ви відкриваєте застосунок)"), Settings.accountHome)
                Toggle(Icons.Rounded.Sync, T("Надсилати дії в акаунт"), T("Лайки, підписки й збережені альбоми також записуються у ваш акаунт"), Settings.accountSync)
                } }
            }
            item { Group(T("Мова")) {
            val ui = Settings.uiLanguage.value
            val name = I18n.languages.firstOrNull { it.first == ui }?.second ?: T("Як у системі")
            SettingRow(Icons.Rounded.Translate, T("Мова інтерфейсу"), name, { dialog = "ui" })
            } }
            item { Group(T("Оформлення")) {
            SettingRow(Icons.Rounded.Palette, T("Кольори, фон і обкладинки"), T("Стиль інтерфейсу, кольори, фон, розмір тексту"), { app.nav.navigate("appearance") })
            } }
            item { Group(T("Відтворення")) {
            SettingRow(Icons.Rounded.HighQuality, T("Якість звуку"), Settings.audioQuality.label, { dialog = "quality" })
            Toggle(Icons.Rounded.AllInclusive, T("Автовідтворення"), T("Коли черга закінчується, продовжувати схожими піснями (як у YouTube Music)"), Settings.autoplay)
            Toggle(Icons.Rounded.PlayCircle, T("Грати після закриття застосунку"), T("Вимкнено: коли ви змахуєте застосунок зі списку недавніх, музика зупиняється"), Settings.playAfterClose)
            Toggle(Icons.Rounded.GraphicEq, T("Пропускати тишу"), null, Settings.skipSilence) { Playback.setSkipSilence(it) }
            val secs = Settings.crossfade.value
            SettingRow(Icons.Rounded.Tune, T("Плавний перехід між піснями"), if (secs <= 0) T("Вимкнено") else T("{0} с", secs), { dialog = "crossfade" })
            if (Settings.crossfade.value > 0) {
                Toggle(Icons.Rounded.Album, T("Альбоми без переходу"), T("Пісні одного альбому йдуть одна за одною без накладання, як задумав виконавець. Вимкніть, щоб плавний перехід був і в альбомах (наприклад, у збірках і саундтреках)"), Settings.albumGapless)
            }
            val eq by com.example.privacymusic.playback.Eq.state.collectAsState()
            SettingRow(Icons.Rounded.Equalizer, T("Еквалайзер"), if (eq.on) T("Увімкнено") else T("Вимкнено"), { dialog = "eq" })
            Toggle(Icons.Rounded.Restore, T("Пам'ятати чергу"), T("Зберігати поточну чергу на пристрої між запусками"), Settings.persistQueue) { if (!it) Playback.forgetQueueFile() }
            } }
            item { Group(T("Пристрої поруч")) {
            SettingRow(Icons.Rounded.Devices, T("Пристрої поруч"), T("Комп'ютер у вашій мережі: перемикати, де грає музика, керувати й синхронізувати медіатеку"), { app.nav.navigate("devices") })
            } }
            item { Group(T("Вміст")) {
            SettingRow(Icons.Rounded.Language, T("Мова вмісту YouTube"), languages.firstOrNull { it.first == hl }?.second ?: hl, { dialog = "hl" })
            SettingRow(Icons.Rounded.Public, T("Регіон вмісту"), regions.firstOrNull { it.first == gl }?.second ?: gl, { dialog = "gl" })
            } }
            item { Group(T("Приватність")) {
            SettingRow(Icons.Rounded.Security, T("Що бачить YouTube"), T("Що він отримує, а що ні • журнал мережі"), { app.nav.navigate("privacy") })
            SettingRow(Icons.Rounded.Shield, T("Максимальна приватність"), T("Вимкнути все необов'язкове одним натиском"), { dialog = "max_privacy" })
            Toggle(Icons.Rounded.CloudOff, T("Офлайн-режим"), T("Застосунок не виходить у мережу взагалі: грають лише завантажені пісні й файли з пристрою"), Settings.offline)
            Toggle(Icons.Rounded.Search, T("Підказки під час пошуку"), T("Вимкнено: YouTube отримує запит лише після натискання «Шукати», а не кожну набрану літеру"), Settings.searchSuggestions)
            Toggle(Icons.Rounded.History, T("Історія прослуховування"), T("Записується тільки на цьому пристрої"), Settings.history)
            Toggle(Icons.Rounded.ManageSearch, T("Історія пошуку"), T("Записується тільки на цьому пристрої"), Settings.searchHistory)
            Toggle(Icons.Rounded.Lyrics, T("Синхронізовані тексти (LRCLIB)"), T("Вимкнено: тексти лише з YouTube Music. Увімкнено: назва й виконавець надсилаються на lrclib.net"), Settings.lrclib)
            Toggle(Icons.Rounded.Lyrics, T("Текст слово в слово (Better Lyrics, NetEase)"), T("Час кожного слова, як в Apple Music. Увімкнено: назва, виконавець, альбом і тривалість пісні надсилаються на api.betterlyrics.org і music.163.com"), Settings.wordLyrics)
            Toggle(Icons.Rounded.Lyrics, T("Поступове заповнення тексту"), T("Увімкнено: рядок заповнюється так, як його співають. Вимкнено: рядок підсвічується цілком"), Settings.lyricsFlow)
            SettingRow(Icons.Rounded.DeleteSweep, T("Очистити історію прослуховування"), null, { dialog = "clear_history" })
            SettingRow(Icons.Rounded.SearchOff, T("Очистити історію пошуку"), null, { app.scope.launch(Dispatchers.IO) { Library.clearSearches() }; app.toast(T("Історію пошуку очищено")) })
            } }
            item { Group(T("Статистика")) {
            Toggle(Icons.Rounded.BarChart, T("Збирати статистику прослуховування"), T("Хвилини, топ пісень і виконавців, години — лише на цьому пристрої"), Settings.stats)
            SettingRow(Icons.Rounded.Insights, T("Відкрити статистику"), null, { app.nav.navigate("stats") })
            } }
            item { Group(T("Резервні копії")) {
            SettingRow(Icons.Rounded.CloudUpload, T("Резервна копія"), if (Settings.backupEncrypt.value) T("Google Drive, Proton Drive або файл • ключ зберігаєте ви") else T("Google Drive, Proton Drive або файл • шифрування — за бажанням"), { app.nav.navigate("backup") })
            } }
            item { Group(T("Сховище")) {
            SettingRow(Icons.Rounded.Storage, T("Кеш аудіо"), T("{0} МБ • зміни застосуються після перезапуску", cacheMb), { dialog = "cache" })
            SettingRow(Icons.Rounded.CleaningServices, T("Очистити кеш"), T("Аудіо й обкладинки, які зберігалися для швидкого відтворення"), {
                app.scope.launch(Dispatchers.IO) {
                    Playback.cache.keys.toList().forEach { runCatching { Playback.cache.removeResource(it) } }
                    context.cacheDir.resolve("artwork").deleteRecursively()
                }
                app.toast(T("Кеш очищено"))
            })
            SettingRow(Icons.Rounded.DeleteForever, T("Стерти всі дані"), T("Медіатека, історія, плейлисти, завантаження, кеш і акаунт"), { dialog = "wipe" })
            } }
            item { Group(T("Підтримка")) {
            SettingRow(Icons.Rounded.Favorite, T("Підтримати автора"), null, { app.nav.navigate("support") })
            SettingRow(Icons.Rounded.BugReport, T("Повідомити про помилку"), T("Або запропонувати ідею"), { app.nav.navigate("report?kind=bug") })
            } }
            item { Group(T("Про застосунок")) {
            SettingRow(Icons.Rounded.Info, "Privacy Music " + remember { runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull().orEmpty() }, T("Без Google SDK, без Play Services, без OAuth, без аналітики. Каталог — YouTube Music, потоки — NewPipe Extractor."))
            UpdateRow()
            Toggle(Icons.Rounded.NewReleases, T("Повідомляти про оновлення"), T("Раз на день запитувати в GitHub номер нової версії. GitHub бачить лише IP-адресу"), Settings.updateCheck)
            } }
        }
    }
    when (dialog) {
        "ui" -> ChoiceDialog(T("Мова інтерфейсу"), listOf("system" to T("Як у системі")) + I18n.languages, Settings.uiLanguage.value,
            { Settings.uiLanguage.set(it) }, { dialog = null })

        "eq" -> EqualizerSheet(com.example.privacymusic.playback.Playback.current.collectAsState().value) { dialog = null }
        "crossfade" -> ChoiceDialog(T("Плавний перехід між піснями"), listOf(0, 2, 4, 6, 8, 10, 12).map { it to (if (it == 0) T("Вимкнено") else T("{0} с", it)) },
            Settings.crossfade.value, { Settings.crossfade.set(it) }, { dialog = null })
        "quality" -> ChoiceDialog(T("Якість звуку"), AudioQuality.entries.map { it.name to it.label }, quality, { Settings.quality.set(it) }, { dialog = null })
        "hl" -> ChoiceDialog(T("Мова вмісту YouTube"), languages, hl, { Settings.language.set(it); YouTubeMusic.resetSession() }, { dialog = null })
        "gl" -> ChoiceDialog(T("Регіон вмісту"), regions, gl, { Settings.region.set(it); YouTubeMusic.resetSession() }, { dialog = null })
        "cache" -> ChoiceDialog(T("Кеш аудіо"), listOf(128, 256, 512, 1024, 2048, 4096).map { it to T("{0} МБ", it) }, cacheMb, { Settings.cacheMb.set(it) }, { dialog = null })
        "clear_history" -> AlertDialog(onDismissRequest = { dialog = null }, title = { Text(T("Очистити історію?")) },
            text = { Text(T("Історію прослуховування буде видалено з пристрою. Лайки й плейлисти залишаться.")) },
            confirmButton = { TextButton(onClick = { app.scope.launch(Dispatchers.IO) { Library.clearHistory() }; dialog = null }) { Text(T("Очистити")) } },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text(T("Скасувати")) } })
        "wipe" -> AlertDialog(onDismissRequest = { dialog = null }, title = { Text(T("Стерти всі дані?")) },
            text = { Text(T("Буде видалено всю медіатеку, історію, пошуки, плейлисти, завантаження, кеш, чергу та вихід з акаунта. Це не можна скасувати.")) },
            confirmButton = { TextButton(onClick = {
                dialog = null
                Playback.clearQueue(); Playback.forgetQueueFile(); AccountStore.signOut(); YouTubeMusic.resetSession()
                app.scope.launch(Dispatchers.IO) {
                    Downloads.deleteAll(); Library.wipeAll(); withContext(Dispatchers.Main) { com.example.privacymusic.ui.components.Seen.forget() }
                    Playback.cache.keys.toList().forEach { runCatching { Playback.cache.removeResource(it) } }
                    context.cacheDir.resolve("artwork").deleteRecursively()
                }
                app.toast(T("Усі дані стерто"))
            }) { Text(T("Стерти"), color = Danger) } },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text(T("Скасувати")) } })
        "max_privacy" -> AlertDialog(onDismissRequest = { dialog = null }, title = { Text(T("Максимальна приватність")) }, text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Text(T("Буде вимкнено:\n• тексти в такт (LRCLIB, Better Lyrics, NetEase)\n• підказки під час пошуку\n• історію прослуховування й пошуку\n• статистику\n• збереження черги між запусками\n• персональну головну й надсилання дій в акаунт (якщо ви увійшли)\n\n") +
                    T("Після цього в мережу йдуть лише запити, без яких музика не грає: пошук, сторінки й аудіопотік. Ви завжди можете ввімкнути будь-що назад.\n\n") +
                    T("Ще більше: офлайн-режим (нуль запитів, грають лише завантаження), не входити в акаунт і VPN, щоб YouTube не бачив вашу IP-адресу."), fontSize = 14.sp)
            }
        }, confirmButton = { TextButton(onClick = {
            dialog = null
            Settings.lrclib.set(false); Settings.wordLyrics.set(false); Settings.searchSuggestions.set(false); Settings.history.set(false); Settings.searchHistory.set(false)
            Settings.stats.set(false); Settings.persistQueue.set(false); Playback.forgetQueueFile()
            Settings.accountHome.set(false); Settings.accountSync.set(false); YouTubeMusic.resetSession()
            app.toast(T("Максимальну приватність увімкнено"))
        }) { Text(T("Увімкнути")) } }, dismissButton = { TextButton(onClick = { dialog = null }) { Text(T("Скасувати")) } })
        "login" -> AlertDialog(onDismissRequest = { dialog = null }, title = { Text(T("Вхід лише для YouTube Music Premium")) }, text = {
            Column(Modifier.verticalScroll(rememberScrollState())) { Text(
            T("Вхід потрібен, тільки якщо у вас є підписка YouTube Music Premium і ви хочете бачити свою медіатеку, лайки, плейлисти й рекомендації з акаунта. Без підписки він нічого не додає: фонове відтворення, завантаження й відсутність реклами працюють і так.\n\n") +
                T("Що зміниться для приватності: YouTube знатиме, хто ви, і бачитиме, коли ви відкриваєте свою медіатеку чи персональну головну, а також лайки й підписки, якщо ввімкнете їх надсилання. Без входу він не знає, хто ви.\n\n") +
                T("Якість звуку від входу не змінюється: застосунок завжди бере найкращий доступний потік (Opus до ~160 кбіт/с). Режим 256 кбіт/с Premium працює лише в офіційному клієнті Google.\n\n") +
                T("Як це зроблено:\n• Ви входите на сторінці Google в одноразовому WebView — без OAuth, без Google SDK і Play Services.\n") +
                T("• Ми зберігаємо лише cookie сесії, зашифровані ключем Android Keystore; усе інше з WebView стирається.\n") +
                T("• Сторінку music.youtube.com не завантажуємо, трекери в WebView заблоковано.\n") +
                T("• Пошук і потоки й далі йдуть без акаунта; відтворення не повідомляється Google, тож не потрапляє в історію YouTube.\n\n") +
                T("Google побачить сам факт входу і ті розділи акаунта, які ви відкриєте."), fontSize = 14.sp) }
        }, confirmButton = { TextButton(onClick = { dialog = null; context.startActivity(Intent(context, LoginActivity::class.java)) }) { Text(T("Продовжити")) } },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text(T("Скасувати")) } })
        "logout" -> AlertDialog(onDismissRequest = { dialog = null }, title = { Text(T("Вийти з акаунта?")) },
            text = { Text(T("Cookie сесії буде видалено з пристрою разом із ключем шифрування. Локальна медіатека залишиться.")) },
            confirmButton = { TextButton(onClick = { AccountStore.signOut(); dialog = null }) { Text(T("Вийти")) } },
            dismissButton = { TextButton(onClick = { dialog = null }) { Text(T("Скасувати")) } })
    }
}

@Composable
private fun PrivacyBlock(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, points: List<String>) {
    Column(Modifier.drop(RoundedCornerShape(24.dp))) {
        Column(Modifier.fillMaxWidth().padding(18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, null, tint = Pal.accent); Text(title, Modifier.padding(start = 12.dp), style = title(18))
            }
            points.forEach { p ->
                Row(Modifier.padding(top = 8.dp)) { Text("•", color = Dim, modifier = Modifier.width(14.dp)); Text(p, color = Dim, fontSize = 14.sp, lineHeight = 20.sp) }
            }
        }
    }
}

@Composable
fun PrivacyScreen() {
    val app = LocalApp.current
    val blocked by Firewall.blocked.collectAsState()
    val allowed by Firewall.allowedCount.collectAsState()
    val signedIn by AccountStore.signedIn.collectAsState()
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Приватність"), onBack = { app.nav.popBackStack() })
        PageList(sides = 16.dp) {
            item {
                val lrclib by Settings.lrclib.state.collectAsState()
                val wordLyrics by Settings.wordLyrics.state.collectAsState()
                PrivacyBlock(T("Що бачить YouTube"), Icons.Rounded.Visibility, buildList {
                    add(T("IP-адресу пристрою — як і будь-який сайт. Щоб приховати її, використовуйте VPN або Tor (Orbot) на рівні системи."))
                    add(T("Те, що ви шукаєте й відкриваєте: пошуковий запит, сторінку альбому, виконавця чи плейлиста та ID пісні, яку вмикаєте. Без цього музику не отримати."))
                    add(T("Тимчасовий гостьовий токен сесії. Він живе лише в пам'яті й зникає, щойно ви закриваєте застосунок."))
                    if (Settings.searchSuggestions.value) add(T("Підказки пошуку: текст, який ви друкуєте, ще до натискання «Шукати». Це можна вимкнути в налаштуваннях."))
                    if (Settings.offline.value) add(T("Зараз нічого: увімкнено офлайн-режим, і фаєрвол блокує всі запити."))
                    if (signedIn) add(T("Cookie вашого акаунта, але тільки для розділів, які ви дозволили в налаштуваннях акаунта."))
                })
                Spacer(Modifier.height(14.dp))
                PrivacyBlock(T("Чого YouTube не отримує"), Icons.Rounded.VisibilityOff, buildList {
                    if (signedIn) add(T("Акаунта під час пошуку й відтворення: ці запити йдуть як гостьові."))
                    else add(T("Жодних cookie, входу в акаунт, ID пристрою чи рекламного ID."))
                    add(T("Звітів про відтворення (playback, watchtime, qoe, ptracking). Тому прослуховування не потрапляють в історію Google."))
                    add(T("Вашої медіатеки, лайків, плейлистів, історії й статистики: вони лише в базі на цьому пристрої."))
                    add(T("Аналітики та звітів про збої: у застосунку немає SDK Google, Firebase чи Play Services (збірка падає, якщо такий з'являється)."))
                    add(T("Резервних копій: вони потрапляють лише туди, куди ви самі їх відправите (і за бажанням шифруються вашим ключем)."))
                })
                Spacer(Modifier.height(14.dp))
                PrivacyBlock(T("Інші сервіси"), Icons.Rounded.Public, buildList {
                    add(if (lrclib) T("LRCLIB (тексти в такт): отримує назву, виконавця й тривалість пісні, текст якої ви відкриваєте.") else T("LRCLIB (тексти в такт) вимкнено, тож запитів туди немає."))
                    add(if (wordLyrics) T("Better Lyrics і NetEase (текст слово в слово): отримують назву, виконавця, альбом і тривалість пісні, текст якої ви відкриваєте.") else T("Текст слово в слово вимкнено, тож запитів до Better Lyrics і NetEase немає."))
                    add(T("Spotify: лише під час імпорту за посиланням — відкривається публічна сторінка плейлиста, без входу."))
                    add(T("Сервери обкладинок Google (i.ytimg.com, googleusercontent.com): бачать IP-адресу, коли завантажується картинка."))
                })
                Spacer(Modifier.height(16.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(T("Мережевий фаєрвол"), Modifier.weight(1f), style = title(20))
                    SmallButton(T("Очистити"), onClick = Firewall::clearLog)
                }
                Text(T("Дозволено запитів: {0} • заблоковано: {1}", allowed, blocked.size), color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(8.dp))
                if (blocked.isEmpty()) Text(T("За цю сесію нічого не довелося блокувати."), color = Dim, fontSize = 13.sp)
            }
            items(blocked) { b ->
                Column(Modifier.padding(vertical = 6.dp)) {
                    Text("${b.method} ${b.host}", fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Text(b.path + " • " + java.text.SimpleDateFormat("HH:mm:ss").format(java.util.Date(b.time)), color = Dim, fontSize = 12.sp)
                }
            }
        }
    }
}

/** "Check for updates": asks GitHub for the latest release; if it is newer, downloads the APK and opens Android's installer. */
@Composable
private fun UpdateRow() {
    val app = LocalApp.current
    val context = LocalContext.current
    var status by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    var found by remember { mutableStateOf<com.example.privacymusic.net.Updater.Release?>(null) }
    var progress by remember { mutableStateOf<Float?>(null) }
    val installed = remember { com.example.privacymusic.net.Updater.installedVersion(context) }
    SettingRow(Icons.Rounded.SystemUpdate, T("Перевірити оновлення"), status ?: T("Версія {0}", installed), {
        if (busy) return@SettingRow
        if (Settings.offline.value) { app.toast(T("Офлайн-режим: мережу вимкнено в налаштуваннях приватності")); return@SettingRow }
        busy = true; status = T("Перевіряю…")
        app.scope.launch {
            val r = runCatching { com.example.privacymusic.net.Updater.latest() }
            busy = false
            val rel = r.getOrNull()
            status = when {
                r.isFailure -> T("Не вдалося перевірити. Спробуйте пізніше.")
                rel == null || !com.example.privacymusic.net.Updater.newer(rel.version, installed) -> T("У вас найновіша версія")
                else -> { found = rel; T("Доступна версія {0}", rel.version) }
            }
        }
    }) { if (busy) CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp) }
    val rel = found ?: return
    AlertDialog(onDismissRequest = { if (progress == null) found = null },
        title = { Text(T("Оновлення до версії {0}", rel.version)) },
        text = {
            Column(Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) {
                if (rel.notes.isNotBlank()) Text(rel.notes, fontSize = 14.sp, color = Dim)
                progress?.let { Spacer(Modifier.height(12.dp)); LinearProgressIndicator(progress = { it }, Modifier.fillMaxWidth()) }
                if (rel.apkUrl == null) Text(T("У цьому випуску немає файлу для Android."), fontSize = 14.sp)
            }
        },
        confirmButton = {
            TextButton(enabled = progress == null && rel.apkUrl != null, onClick = {
                progress = 0f
                app.scope.launch {
                    val f = runCatching { com.example.privacymusic.net.Updater.download(context, rel) { p -> progress = p } }
                    progress = null
                    f.onSuccess { file ->
                        if (!com.example.privacymusic.net.Updater.install(context, file)) app.toast(T("Дозвольте встановлення з Privacy Music і натисніть «Оновити» ще раз"))
                        else found = null
                    }.onFailure { app.toast(T("Не вдалося завантажити оновлення")) }
                }
            }) { Text(T("Оновити")) }
        },
        dismissButton = { TextButton(enabled = progress == null, onClick = { found = null }) { Text(T("Пізніше")) } })
}
