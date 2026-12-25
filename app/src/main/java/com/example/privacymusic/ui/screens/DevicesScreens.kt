package com.example.privacymusic.ui.screens

import androidx.compose.material.icons.automirrored.rounded.VolumeDown
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawBehind
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.RoundButton
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.bounce
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.Settings
import com.example.privacymusic.i18n.T
import com.example.privacymusic.net.Link
import com.example.privacymusic.playback.Playback
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.components.Thumb
import com.example.privacymusic.ui.theme.Dim
import com.example.privacymusic.ui.theme.Pal
import kotlinx.coroutines.delay

/** Settings → Devices nearby: turn it on, pair the computer, choose what is shared. */
@Composable
fun DevicesScreen() {
    val app = LocalApp.current
    val enabled by Settings.link.state.collectAsState()
    val devices by Link.devices.collectAsState()
    val pairing by Link.pairing.collectAsState()
    val found by Link.pairable.collectAsState()
    val sync by Settings.linkSync.state.collectAsState()
    var denied by remember { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) { Settings.link.set(true); Link.apply() } else denied = true
    }
    fun enable(on: Boolean) {
        if (on && Link.needsPermission() && !Link.hasPermission()) { permission.launch(Link.PERMISSION); return }
        Settings.link.set(on); Link.apply()
    }
    DisposableEffect(Unit) { onDispose { if (Link.pairing.value !is Link.Pairing.Confirm) Link.cancelPairing() } }
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Пристрої поруч"), onBack = { app.nav.popBackStack() })
        PageList {
            item {
                Text(T("Телефон і комп'ютер знаходять одне одного лише у вашій мережі Wi‑Fi і спілкуються напряму, з наскрізним шифруванням. Жодних серверів чи акаунтів; якщо вимкнено, застосунок нічого не надсилає й не слухає."),
                    Modifier.padding(16.dp), color = Dim, fontSize = 13.sp)
            }
            item { Group(T("Зв'язок")) {
            SettingRow(Icons.Rounded.Devices, T("Пристрої поруч"), T("Перемикати, де грає музика, керувати з телефона, синхронізувати медіатеку"), { enable(!enabled) }) {
                Knob(enabled) { enable(it) }
            }
            if (denied) { SettingRow(Icons.Rounded.Info, T("Немає доступу до локальної мережі"), T("Дозвольте «Пристрої поблизу» для Privacy Music у налаштуваннях Android")) }
            } }
            if (enabled) {
                item { Group(T("Під'єднані пристрої")) {
                devices.forEach { d ->
                    SettingRow(Icons.Rounded.Computer, d.name, if (d.online) T("У мережі") else T("Не в мережі")) {
                        SmallButton(T("Забути")) { Link.forget(d.id); app.toast(T("Пристрій забуто")) }
                    }
                }
                PairingBlock(pairing, found)
                } }
                item { Group(T("Що спільне")) {
                Toggle(Icons.Rounded.Sync, T("Синхронізація"), T("Телефон і комп'ютер обмінюються даними, щойно бачать одне одного. Нижче — що саме і в який бік."), Settings.linkSync) { if (it) Link.syncNow() }
                if (sync) {
                    SyncDirections()
                    val last by Link.lastSync.collectAsState()
                    SettingRow(Icons.Rounded.SyncAlt, T("Синхронізувати зараз"), last?.let { T("Останній обмін: {0}", java.text.SimpleDateFormat("HH:mm").format(java.util.Date(it))) },
                        { Link.syncNow(); app.toast(T("Надіслано на комп'ютер")) })
                }
                Toggle(Icons.Rounded.Tune, T("Керування з інших пристроїв"), T("Комп'ютер може ставити на паузу, перемикати пісні, змінювати гучність і забирати музику на себе"), Settings.linkControl)
                Toggle(Icons.Rounded.Devices, T("Грати лише на одному пристрої"), T("Коли музика вмикається тут, вона ставиться на паузу на іншому пристрої (як у Spotify)"), Settings.linkSingle)
                } }
            }
        }
    }
}

/** One row per kind of data with four choices: phone → computer, both ways, computer → phone, off. */
@Composable
private fun SyncDirections() {
    val raw by Settings.linkDirs.state.collectAsState()
    val dirs = remember(raw) { com.example.privacymusic.net.SyncDirs.get() }
    val labels = mapOf(
        "likes" to (T("Вподобані пісні") to Icons.Rounded.Favorite), "playlists" to (T("Плейлисти") to Icons.AutoMirrored.Rounded.QueueMusic),
        "saved" to (T("Збережені альбоми й виконавці") to Icons.Rounded.LibraryMusic), "stats" to (T("Статистика й історія прослуховувань") to Icons.Rounded.BarChart),
        "eq" to (T("Пресети еквалайзера") to Icons.Rounded.Equalizer))
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp)) {
        com.example.privacymusic.net.SyncDirs.CATS.forEach { cat ->
            val (title, icon) = labels.getValue(cat)
            val dir = dirs.getValue(cat)
            Column(Modifier.padding(vertical = 8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(icon, null, Modifier.size(21.dp), tint = Pal.accent)
                    Text(title, Modifier.padding(start = 12.dp).weight(1f), fontSize = 15.sp, fontWeight = FontWeight.Medium)
                    Text(when (dir) { "to_pc" -> T("Телефон → комп'ютер"); "to_phone" -> T("Комп'ютер → телефон"); "off" -> T("Не синхронізується"); else -> T("В обидва боки") },
                        color = Dim, fontSize = 12.sp)
                }
                val all = com.example.privacymusic.net.SyncDirs.DIRS
                Segments(all.size, all.indexOf(dir), { com.example.privacymusic.net.SyncDirs.set(cat, all[it]); Link.dirsChanged() }, Modifier.padding(top = 9.dp).fillMaxWidth(), 42.dp, Pal.accent) { i, on ->
                    val tint = if (on) Pal.onAccent else Color.White.copy(alpha = .8f)
                    val d = all[i]
                    if (d == "off") Icon(Icons.Rounded.SyncDisabled, T("Не синхронізувати"), Modifier.size(20.dp), tint = tint)
                    else Row(verticalAlignment = Alignment.CenterVertically) {
                        val (a, b) = if (d == "to_phone") Icons.Rounded.Computer to Icons.Rounded.Smartphone else Icons.Rounded.Smartphone to Icons.Rounded.Computer
                        Icon(a, null, Modifier.size(18.dp), tint = tint)
                        Icon(if (d == "both") Icons.Rounded.SyncAlt else Icons.AutoMirrored.Rounded.ArrowForward,
                            when (d) { "to_pc" -> T("Телефон → комп'ютер"); "to_phone" -> T("Комп'ютер → телефон"); else -> T("В обидва боки") }, Modifier.padding(horizontal = 3.dp).size(15.dp), tint = tint)
                        Icon(b, null, Modifier.size(18.dp), tint = tint)
                    }
                }
            }
        }
        Text(T("Вибір однаковий на обох пристроях: змінили тут — зміниться й на комп'ютері. Файли, що є лише на телефоні, не передаються."),
            Modifier.padding(top = 4.dp), color = Dim, fontSize = 12.sp)
    }
}

@Composable
private fun PairingBlock(pairing: Link.Pairing, found: List<Link.Pairable>) {
    when (pairing) {
        is Link.Pairing.Searching -> {
            SettingRow(null, T("Пошук комп'ютера…"), T("На комп'ютері в Privacy Music натисніть кнопку пристроїв біля гучності й увімкніть «Пристрої поруч». Якщо там уже є телефон, натисніть «Під'єднати телефон». Обидва пристрої — в одній мережі Wi‑Fi.")) {
                CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = Pal.accent)
            }
            found.forEach { p -> SettingRow(Icons.Rounded.Computer, p.name, T("Натисніть, щоб під'єднати"), { Link.pairWith(p) }) }
            // A VPN usually sends even the home network into its tunnel: the computer is then never reached.
            if (remember { Link.vpnOn() }) SettingRow(Icons.Rounded.VpnKey, T("На телефоні увімкнено VPN"),
                T("Він може не пускати телефон до комп'ютера в домашній мережі. Дозвольте у VPN доступ до локальної мережі (LAN) або вимкніть його на час під'єднання."))
            var manual by remember { mutableStateOf<String?>(null) }
            SettingRow(Icons.Rounded.Edit, T("Ввести адресу вручну"), T("Якщо роутер не пропускає пошук пристроїв"), { manual = "" })
            SettingRow(null, T("Скасувати"), null, { Link.cancelPairing() })
            manual?.let { text ->
                AlertDialog(onDismissRequest = { manual = null }, title = { Text(T("Адреса комп'ютера")) },
                    text = {
                        Column {
                            Text(T("Її показано на комп'ютері під час під'єднання, наприклад 192.168.1.20"), color = Dim, fontSize = 13.sp)
                            Field(text, { manual = it.trim() }, "192.168.1.20", Modifier.padding(top = 14.dp))
                        }
                    },
                    confirmButton = { TextButton(onClick = { val a = text; manual = null; Link.pairWithAddress(a) }, enabled = text.isNotBlank()) { Text(T("Під'єднати")) } },
                    dismissButton = { TextButton(onClick = { manual = null }) { Text(T("Скасувати")) } })
            }
        }
        is Link.Pairing.Connecting -> SettingRow(null, T("З'єднання з «{0}»…", pairing.name), null) { CircularProgressIndicator(Modifier.size(22.dp), strokeWidth = 2.dp, color = Pal.accent) }
        is Link.Pairing.Confirm -> Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp)) {
            Text(T("Перевірте, що на «{0}» показано той самий код:", pairing.name))
            // The digits come one after another.
            Row(Modifier.padding(vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                pairing.code.forEachIndexed { i, c ->
                    val up = remember(pairing.code) { androidx.compose.animation.core.Animatable(0f) }
                    LaunchedEffect(pairing.code) { delay(i * 45L); up.animateTo(1f, bounce()) }
                    if (i == pairing.code.length / 2) Spacer(Modifier.width(6.dp))
                    Box(Modifier.weight(1f).height(58.dp).graphicsLayer { scaleX = up.value; scaleY = up.value; alpha = up.value.coerceIn(0f, 1f) }.clip(RoundedCornerShape(15.dp)).background(Color.White.copy(alpha = .1f)), contentAlignment = Alignment.Center) { Text(c.toString(), style = title(27)) }
                }
            }
            Text(T("Якщо коди відрізняються, хтось у мережі намагається втрутитися — скасуйте."), color = Dim, fontSize = 13.sp)
            Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                PillButton(Icons.Rounded.Check, if (pairing.said) T("Підтвердьте на комп'ютері") else T("Код збігається"), Modifier.weight(1.4f), main = true) { Link.confirmPairing(true) }
                PillButton(Icons.Rounded.Close, T("Скасувати"), Modifier.weight(1f)) { Link.confirmPairing(false) }
            }
        }
        else -> {
            if (pairing is Link.Pairing.Done) SettingRow(Icons.Rounded.Check, T("«{0}» під'єднано", pairing.name), null)
            if (pairing is Link.Pairing.Failed) SettingRow(Icons.Rounded.Info, pairing.message, null)
            SettingRow(Icons.Rounded.Add, T("Під'єднати комп'ютер"), T("Потрібен Privacy Music на комп'ютері в тій самій мережі Wi‑Fi"), { Link.startPairing() })
        }
    }
}

/** Where the music plays: this phone or the paired computer (switch with one tap), like Spotify's device picker. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DevicesSheet(onDismiss: () -> Unit) {
    val app = LocalApp.current
    val enabled by Settings.link.state.collectAsState()
    val devices by Link.devices.collectAsState()
    val controlling by Link.controlling.collectAsState()
    val playing by Playback.isPlaying.collectAsState()
    val current by Playback.current.collectAsState()
    Sheet(onDismiss) {
        Column(Modifier.fillMaxWidth().padding(bottom = 20.dp)) {
            Text(T("Пристрої поруч"), Modifier.padding(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 12.dp), style = title(22))
            // Everything happens right here: switch on, find the computer, compare the code.
            var denied by remember { mutableStateOf(false) }
            val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
                if (ok) { Settings.link.set(true); Link.apply(); Link.startPairing() } else denied = true
            }
            if (!enabled) {
                Text(T("Перемикайте, де грає музика, керуйте комп'ютером з телефона й синхронізуйте медіатеку. Лише у вашій локальній мережі, із наскрізним шифруванням."),
                    Modifier.padding(horizontal = 20.dp, vertical = 6.dp), color = Dim, fontSize = 14.sp)
                if (denied) Text(T("Дозвольте «Пристрої поблизу» для Privacy Music у налаштуваннях Android"), Modifier.padding(horizontal = 20.dp), color = Dim, fontSize = 13.sp)
                PillButton(Icons.Rounded.Devices, T("Увімкнути й під'єднати комп'ютер"), Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), main = true) {
                    if (Link.needsPermission() && !Link.hasPermission()) permission.launch(Link.PERMISSION)
                    else { Settings.link.set(true); Link.apply(); Link.startPairing() }
                }
                return@Column
            }
            val here = playing || controlling == null
            DeviceLine(Icons.Rounded.Smartphone, T("Цей телефон"), if (playing) T("Грає зараз") else T("Тут"), here) {}
            devices.forEach { d ->
                val r = d.remote
                val status = when { !d.online -> T("Не в мережі"); r?.playing == true && r.song != null -> T("Грає: {0}", r.song.title); else -> T("У мережі") }
                DeviceLine(Icons.Rounded.Computer, d.name, status, controlling == d.id && !playing, enabled = d.online) {
                    if (d.online && current != null && (playing || r?.playing != true)) SmallButton(T("Грати там")) { Link.handOff(d.id); onDismiss() }
                    if (d.online && r?.playing == true) SmallButton(T("Слухати тут"), main = true) { Link.pull(d.id); onDismiss() }
                }
            }
            // No computer yet: start looking at once and show what was found, the code, the manual address.
            val pairing by Link.pairing.collectAsState()
            val found by Link.pairable.collectAsState()
            LaunchedEffect(devices.isEmpty()) { if (devices.isEmpty() && pairing !is Link.Pairing.Searching && pairing !is Link.Pairing.Confirm) Link.startPairing() }
            if (devices.isEmpty() || pairing !is Link.Pairing.Idle) PairingBlock(pairing, found)
            PillButton(Icons.Rounded.Settings, T("Налаштування пристроїв"), Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 12.dp)) { onDismiss(); app.nav.navigate("devices") }
        }
    }
}

@Composable
private fun DeviceLine(icon: androidx.compose.ui.graphics.vector.ImageVector, name: String, status: String, active: Boolean, enabled: Boolean = true, actions: @Composable RowScope.() -> Unit) {
    val back by androidx.compose.animation.animateColorAsState(if (active) Pal.accent.copy(alpha = .17f) else Pal.chip, label = "device")
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 5.dp).clip(RoundedCornerShape(24.dp)).background(back).padding(13.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(46.dp).clip(CircleShape).background(if (active) Pal.accent else Color.White.copy(alpha = .1f)), contentAlignment = Alignment.Center) { Icon(icon, null, tint = if (active) Pal.onAccent else if (enabled) Color.White else Dim) }
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(name, color = if (enabled) Color.White else Dim, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(status, color = if (active) Pal.accent else Dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        actions()
    }
}

/** Small "devices" button for the players (lit when a paired computer is online). */
@Composable
fun DevicesButton(tint: Color = Color.White) {
    val enabled by Settings.link.state.collectAsState()
    val devices by Link.devices.collectAsState()
    var open by remember { mutableStateOf(false) }
    val online = enabled && devices.any { it.online }
    RoundButton({ open = true }, Modifier.size(48.dp)) { Icon(Icons.Rounded.Devices, T("Пристрої поруч"), tint = if (online) Pal.accent else tint) }
    if (open) DevicesSheet { open = false }
}

/** The paired computer that plays while nothing plays here (shown instead of the mini player, with its controls). */
@Composable
fun rememberRemoteDevice(): Link.Device? {
    val playing by Playback.isPlaying.collectAsState()
    val devices by Link.devices.collectAsState()
    val controlling by Link.controlling.collectAsState()
    if (playing) return null
    return devices.firstOrNull { d -> d.online && d.remote?.song != null && (d.remote.playing || controlling == d.id) }
}

@Composable
fun RemoteMiniPlayer(device: Link.Device) {
    val r = device.remote ?: return
    val song = r.song ?: return
    var sheet by remember { mutableStateOf(false) }
    var tick by remember { mutableIntStateOf(0) }
    LaunchedEffect(r.playing) { while (r.playing) { delay(500); tick++ } }
    LaunchedEffect(device.id) { if (Link.controlling.value != device.id) Link.controlling.value = device.id }
    val pos = remember(tick, r) { r.position() }
    // The same row as the phone's own song in the dock, only it says where the music is.
    Row(Modifier.fillMaxWidth().height(com.example.privacymusic.ui.MINI.dp).clickable(remember { androidx.compose.foundation.interaction.MutableInteractionSource() }, null) { sheet = true }.padding(start = 9.dp, end = 5.dp), verticalAlignment = Alignment.CenterVertically) {
        Thumb(song.thumbnail, Modifier.size(45.dp), 160, RoundedCornerShape(13.dp))
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.SemiBold, fontSize = 14.5.sp)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Computer, null, Modifier.size(14.dp), tint = Pal.accent)
                Text(T("Відтворюється на «{0}»", device.name), Modifier.padding(start = 5.dp), maxLines = 1, overflow = TextOverflow.Ellipsis, color = Pal.accent, fontSize = 12.5.sp)
            }
        }
        val accent = Pal.accent; val part = if (r.dur > 0) (pos.toFloat() / r.dur).coerceIn(0f, 1f) else 0f
        RoundButton({ Link.remote(device.id, "toggle") }, Modifier.size(48.dp).drawBehind {
            val k = 19.dp.toPx(); val st = Stroke(2.6.dp.toPx(), cap = StrokeCap.Round); val box = Size(k * 2, k * 2); val at = center - Offset(k, k)
            drawArc(Color.White.copy(alpha = .16f), 0f, 360f, false, at, box, style = st); drawArc(accent, -90f, 360f * part, false, at, box, style = st)
        }) { PlayPause(r.playing, 24.dp) }
        RoundButton({ Link.remote(device.id, "next") }, Modifier.size(46.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(28.dp)) }
    }
    if (sheet) RemoteSheet(device) { sheet = false }
}

/** Full remote control for the computer: seek, previous / next, volume, continue on the phone. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun RemoteSheet(device: Link.Device, onDismiss: () -> Unit) {
    val live by Link.devices.collectAsState()
    val d = live.firstOrNull { it.id == device.id } ?: device
    val r = d.remote
    var tick by remember { mutableIntStateOf(0) }
    LaunchedEffect(r?.playing) { while (r?.playing == true) { delay(500); tick++ } }
    var vol by remember(d.id) { mutableStateOf<Float?>(null) }
    Sheet(onDismiss) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.clip(CircleShape).background(Pal.accent.copy(alpha = .16f)).padding(horizontal = 14.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Computer, null, Modifier.size(17.dp), tint = Pal.accent)
                Text(T("Відтворюється на «{0}»", d.name), Modifier.padding(start = 8.dp), color = Pal.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            val song = r?.song
            if (song != null) {
                val still by androidx.compose.animation.core.animateFloatAsState(if (r.playing) 1f else .86f, bounce(), label = "cover")
                Thumb(song.thumbnail, Modifier.padding(top = 18.dp).size(230.dp).graphicsLayer { scaleX = still; scaleY = still }, 544, RoundedCornerShape(24.dp))
                Text(song.title, Modifier.padding(top = 18.dp), style = title(23), maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(song.artistText, Modifier.padding(top = 3.dp), color = Color.White.copy(alpha = .7f), fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (r != null) {
                SeekLine({ tick; r.position() }, r.dur, r.playing, Modifier.padding(top = 14.dp)) { Link.remote(d.id, "seek", it) }
                Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(22.dp)) {
                    RoundButton({ Link.remote(d.id, "prev") }, Modifier.size(60.dp)) { Icon(Icons.Rounded.SkipPrevious, T("Попередня"), Modifier.size(42.dp)) }
                    RoundButton({ Link.remote(d.id, "toggle") }, Modifier.size(74.dp), color = Color.White) { PlayPause(r.playing, 44.dp, Color(0xff14141a)) }
                    RoundButton({ Link.remote(d.id, "next") }, Modifier.size(60.dp)) { Icon(Icons.Rounded.SkipNext, T("Наступна"), Modifier.size(42.dp)) }
                }
                Row(Modifier.padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.AutoMirrored.Rounded.VolumeDown, null, tint = Dim)
                    SoftSlider(vol ?: r.vol, { vol = it }, Modifier.weight(1f).padding(horizontal = 12.dp), color = Color.White) { vol?.let { Link.remote(d.id, "vol", it.toDouble()) } }
                    Icon(Icons.AutoMirrored.Rounded.VolumeUp, null, tint = Dim)
                }
                PillButton(Icons.Rounded.Smartphone, T("Слухати на телефоні"), Modifier.fillMaxWidth().padding(top = 12.dp), main = true) { Link.pull(d.id); onDismiss() }
            }
        }
    }
}
