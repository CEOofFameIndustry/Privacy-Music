package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.components.AlertDialog
import com.example.privacymusic.ui.theme.drop
import com.example.privacymusic.ui.components.PageList
import com.example.privacymusic.ui.components.PillButton
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.press
import androidx.compose.foundation.clickable
import com.example.privacymusic.data.Settings

import com.example.privacymusic.i18n.T

import com.example.privacymusic.ui.theme.Danger

import com.example.privacymusic.ui.theme.Pal

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.example.privacymusic.data.Backup
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.theme.Dim
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

private const val DRIVE = "com.google.android.apps.docs"
private const val PROTON = "me.proton.android.drive"

private fun installed(context: Context, pkg: String) = runCatching { context.packageManager.getPackageInfo(pkg, 0) }.isSuccess

private fun shareTo(context: Context, file: File, pkg: String?) {
    val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
    val send = Intent(Intent.ACTION_SEND).setType("application/octet-stream").putExtra(Intent.EXTRA_STREAM, uri)
        .putExtra(Intent.EXTRA_TITLE, file.name).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    if (pkg != null) send.setPackage(pkg)
    context.startActivity(if (pkg != null) send else Intent.createChooser(send, T("Зберегти резервну копію")))
}

@Composable
fun BackupScreen() {
    val app = LocalApp.current
    val context = LocalContext.current
    var hasKey by remember { mutableStateOf(Backup.hasKey(context)) }
    var showKey by remember { mutableStateOf<String?>(null) }
    var keyIsNew by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var confirmNewKey by remember { mutableStateOf(false) }
    var last by remember { mutableLongStateOf(Backup.lastBackup(context)) }

    val encrypt = Settings.backupEncrypt.value
    fun make(then: (File) -> Unit) {
        if (encrypt && !hasKey) { app.toast(T("Спочатку створіть ключ відновлення")); return }
        busy = true
        app.scope.launch {
            try { val f = withContext(Dispatchers.IO) { Backup.create(context) }; last = Backup.lastBackup(context); then(f) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { app.toast(e.message ?: T("Не вдалося створити копію")) }
            finally { busy = false }
        }
    }
    val unlock = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (it.resultCode == android.app.Activity.RESULT_OK) { showKey = Backup.currentKey(context); keyIsNew = false }
    }
    val saveAs = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri: Uri? ->
        if (uri != null) make { f -> context.contentResolver.openOutputStream(uri)?.use { it.write(f.readBytes()) }; app.toast(if (encrypt) T("Зашифровану копію збережено") else T("Резервну копію збережено")) }
    }

    Column(Modifier.fillMaxSize()) {
        TopBar(T("Резервні копії"), onBack = { app.nav.popBackStack() })
        PageList(sides = 16.dp) {
            item {
                Text(T("Медіатека, плейлисти, лайки, історія, статистика, закріплене й налаштування зберігаються в один файл, який відкриває телефон чи комп'ютер з Privacy Music."),
                    color = Dim, fontSize = 14.sp, lineHeight = 20.sp)
                Spacer(Modifier.height(6.dp))
                Text(T("Не входять: cookie акаунта YouTube (з міркувань безпеки) та самі завантажені аудіофайли."), color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(12.dp))
                Row(Modifier.fillMaxWidth().drop(RoundedCornerShape(26.dp)).clickable { Settings.backupEncrypt.set(!encrypt) }.padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Lock, null, tint = if (encrypt) Pal.accent else Dim)
                    Column(Modifier.weight(1f).padding(start = 15.dp, end = 12.dp)) {
                        Text(T("Шифрувати копії"), style = title(16))
                        Text(if (encrypt) T("Файл шифрується на телефоні (AES-256-GCM) ще до того, як потрапить у хмару: Google чи Proton бачать лише зашифрований файл. Відкрити його можна тільки ключем відновлення.")
                            else T("Вимкнено: файл не зашифрований і відкривається без ключа. Прочитати його може будь-хто, у кого він опиниться."), Modifier.padding(top = 4.dp), color = Dim, fontSize = 13.sp)
                    }
                    Knob(encrypt) { Settings.backupEncrypt.set(it) }
                }
                Spacer(Modifier.height(12.dp))
                androidx.compose.animation.AnimatedVisibility(encrypt) {
                    Column(Modifier.fillMaxWidth().drop(RoundedCornerShape(26.dp)).padding(18.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Rounded.Key, null, tint = if (hasKey) Pal.accent else Danger)
                            Text(if (hasKey) T("Ключ відновлення створено") else T("Ключа відновлення ще немає"), Modifier.padding(start = 15.dp), style = title(16))
                        }
                        Text(T("Збережіть ключ окремо від телефону: у менеджері паролів, на папері. Без нього копію не відкрити — ми теж не зможемо."),
                            color = Dim, fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp))
                        Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (!hasKey) PillButton(Icons.Rounded.Add, T("Створити ключ"), Modifier.fillMaxWidth(), main = true) { showKey = Backup.newKey(context); keyIsNew = true; hasKey = true }
                            else {
                                PillButton(Icons.Rounded.Visibility, T("Показати ключ"), Modifier.weight(1f)) {
                                    // Showing the key again requires the phone's screen lock, so someone holding an unlocked phone can't read it.
                                    val km = context.getSystemService(android.app.KeyguardManager::class.java)
                                    @Suppress("DEPRECATION")
                                    val intent = if (km?.isDeviceSecure == true) km.createConfirmDeviceCredentialIntent(T("Ключ відновлення"), T("Підтвердіть, що це ви")) else null
                                    if (intent != null) unlock.launch(intent) else { showKey = Backup.currentKey(context); keyIsNew = false }
                                }
                                PillButton(Icons.Rounded.Refresh, T("Новий ключ"), Modifier.weight(1f)) { confirmNewKey = true }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(20.dp))
                Text(T("Створити копію"), Modifier.padding(start = 6.dp, top = 6.dp), style = title(20))
                if (last > 0) Text(T("Остання: ") + java.text.SimpleDateFormat("d MMMM yyyy, HH:mm", com.example.privacymusic.i18n.I18n.locale()).format(java.util.Date(last)), Modifier.padding(start = 6.dp, top = 2.dp), color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(10.dp))
                if (busy) LinearProgressIndicator(Modifier.fillMaxWidth().padding(bottom = 10.dp), color = Pal.accent)
                CloudButton("Google Drive", if (installed(context, DRIVE)) T("Відкриється застосунок Google Drive — виберіть папку") else T("Застосунок Google Drive не знайдено — відкриється вибір місця"), Icons.Rounded.AddToDrive, enabled = !busy) {
                    if (installed(context, DRIVE)) make { shareTo(context, it, DRIVE) } else saveAs.launch("privacymusic.pmbackup")
                }
                CloudButton("Proton Drive", if (installed(context, PROTON)) T("Відкриється Proton Drive — файл додатково зашифрує і Proton") else T("Встановіть Proton Drive або збережіть файл і завантажте його туди вручну"), Icons.Rounded.Shield, enabled = !busy) {
                    if (installed(context, PROTON)) make { shareTo(context, it, PROTON) } else saveAs.launch("privacymusic.pmbackup")
                }
                CloudButton(T("Інше місце"), T("Будь-яка папка, флешка чи інший хмарний застосунок"), Icons.Rounded.FolderOpen, enabled = !busy) { saveAs.launch("privacymusic.pmbackup") }
                Spacer(Modifier.height(20.dp))
                Text(T("Відновити"), Modifier.padding(start = 6.dp, top = 6.dp, bottom = 4.dp), style = title(20))
                Text(T("Виберіть файл .pmbackup (з Google Drive, Proton Drive чи завантажень). Для зашифрованої копії знадобиться ключ. Поточна медіатека буде замінена."), Modifier.padding(horizontal = 6.dp), color = Dim, fontSize = 13.sp)
                Spacer(Modifier.height(10.dp))
                RestoreBackupButton { hasKey = true }
                Spacer(Modifier.height(20.dp))
                Text(T("Чому без входу в Google Drive / Proton Drive?"), Modifier.padding(start = 6.dp, top = 6.dp, bottom = 4.dp), style = title(17))
                Text(T("Застосунок не отримує доступу до ваших хмарних акаунтів: немає OAuth, немає Google SDK. Файл передається системним механізмом Android ") +
                    T("у вже встановлений застосунок хмари, і завантажує його саме він."), Modifier.padding(horizontal = 6.dp), color = Dim, fontSize = 13.5.sp)
            }
        }
    }

    showKey?.let { key ->
        val groups = remember(key) { key.split("-") }
        // A new key must be proven saved: the user types back one random group of it (4 characters).
        val ask = remember(key) { (1..groups.size).random() }
        var verifying by remember(key) { mutableStateOf(false) }
        var typed by remember(key) { mutableStateOf("") }
        var wrong by remember(key) { mutableStateOf(false) }
        if (!verifying) AlertDialog(onDismissRequest = { if (!keyIsNew) showKey = null }, title = { Text(T("Ключ відновлення")) }, text = {
            Column {
                Text(T("Запишіть або збережіть у менеджері паролів. Без цього ключа резервну копію неможливо розшифрувати."), fontSize = 14.sp)
                Spacer(Modifier.height(12.dp))
                SelectionContainer {
                    Text(key, Modifier.drop(RoundedCornerShape(8.dp)).padding(12.dp), fontFamily = FontFamily.Monospace, fontSize = 15.sp, lineHeight = 22.sp)
                }
                TextButton(onClick = {
                    val cm = context.getSystemService(ClipboardManager::class.java)
                    val clip = ClipData.newPlainText(T("Ключ відновлення"), key)
                    // Mark as sensitive so the keyboard / clipboard preview doesn't show it (Android 13+).
                    if (Build.VERSION.SDK_INT >= 33) clip.description.extras = PersistableBundle().apply { putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true) }
                    cm.setPrimaryClip(clip); app.toast(T("Скопійовано. Не забудьте очистити буфер обміну."))
                }) { Icon(Icons.Rounded.ContentCopy, null); Spacer(Modifier.width(6.dp)); Text(T("Копіювати")) }
            }
        }, confirmButton = {
            if (keyIsNew) TextButton(onClick = { verifying = true; typed = ""; wrong = false }) { Text(T("Я зберіг — перевірити")) }
            else TextButton(onClick = { showKey = null }) { Text(T("Готово")) }
        })
        else AlertDialog(onDismissRequest = {}, title = { Text(T("Перевірка ключа")) }, text = {
            Column {
                Text(T("Щоб переконатися, що ключ справді збережено, введіть з нього групу №{0} (4 символи).", ask), fontSize = 14.sp)
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(typed, { typed = it.uppercase().take(4); wrong = false }, singleLine = true, isError = wrong,
                    label = { Text(T("Група №{0}", ask)) }, textStyle = LocalTextStyle.current.copy(fontFamily = FontFamily.Monospace))
                if (wrong) Text(T("Не збігається. Подивіться на збережений ключ ще раз."), color = MaterialTheme.colorScheme.error, fontSize = 13.sp)
            }
        }, confirmButton = {
            TextButton(enabled = typed.length == 4, onClick = {
                if (typed == groups[ask - 1]) { Backup.confirmSaved(context); showKey = null } else wrong = true
            }) { Text(T("Перевірити")) }
        }, dismissButton = { TextButton(onClick = { verifying = false }) { Text(T("Показати ще раз")) } })
    }

    if (confirmNewKey) AlertDialog(onDismissRequest = { confirmNewKey = false }, title = { Text(T("Створити новий ключ?")) },
        text = { Text(T("Нові копії будуть зашифровані новим ключем. Старі копії відкриваються лише старим ключем — збережіть його, якщо вони вам потрібні.")) },
        confirmButton = { TextButton(onClick = { confirmNewKey = false; showKey = Backup.newKey(context); keyIsNew = true }) { Text(T("Створити")) } },
        dismissButton = { TextButton(onClick = { confirmNewKey = false }) { Text(T("Скасувати")) } })

}

@Composable
private fun CloudButton(title: String, subtitle: String, icon: androidx.compose.ui.graphics.vector.ImageVector, enabled: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 5.dp).press(.97f, enabled, onClick = onClick).drop(RoundedCornerShape(22.dp)).padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = Pal.accent)
        Column(Modifier.padding(start = 15.dp).weight(1f)) {
            Text(title, fontWeight = FontWeight.SemiBold)
            Text(subtitle, Modifier.padding(top = 2.dp), color = Dim, fontSize = 13.sp)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Dim)
    }
}

/** "Restore from file": pick a .pmbackup, type the recovery key, replace the library. Used by Backup and by Import. */
@Composable
fun RestoreBackupButton(onRestored: () -> Unit = {}) {
    val app = LocalApp.current
    val context = LocalContext.current
    var restoreBytes by remember { mutableStateOf<ByteArray?>(null) }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) app.scope.launch { restoreBytes = withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } } }
    }
    PillButton(Icons.Rounded.UploadFile, T("Відновити з файлу"), Modifier.fillMaxWidth()) { open.launch(arrayOf("*/*")) }
    restoreBytes?.let { bytes ->
        var key by remember { mutableStateOf("") }
        var error by remember { mutableStateOf<String?>(null) }
        var working by remember { mutableStateOf(false) }
        val locked = remember(bytes) { Backup.isEncrypted(bytes) }
        AlertDialog(onDismissRequest = { restoreBytes = null }, title = { Text(T("Відновити копію")) }, text = {
            Column {
                if (locked) {
                    Text(T("Введіть ключ відновлення (52 символи, дефіси й пробіли можна не вводити). Поточні дані на пристрої буде замінено."), fontSize = 14.sp)
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(key, { key = it; error = null }, Modifier.fillMaxWidth(), label = { Text(T("Ключ")) }, isError = error != null,
                        textStyle = LocalTextStyle.current.copy(fontFamily = FontFamily.Monospace))
                } else Text(T("Поточні дані на пристрої буде замінено даними з копії."), fontSize = 14.sp)
                error?.let { Text(it, color = MaterialTheme.colorScheme.error, fontSize = 13.sp) }
                if (working) LinearProgressIndicator(Modifier.fillMaxWidth().padding(top = 8.dp), color = Pal.accent)
            }
        }, confirmButton = {
            TextButton(enabled = (!locked || key.isNotBlank()) && !working, onClick = {
                working = true
                app.scope.launch {
                    try {
                        withContext(Dispatchers.IO) { Backup.restore(context, bytes, key) }
                        restoreBytes = null; onRestored()
                        app.toast(T("Дані відновлено. Перезапустіть застосунок, щоб застосувати налаштування й чергу."))
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e.message ?: T("Не вдалося відновити") }
                    finally { working = false }
                }
            }) { Text(T("Відновити")) }
        }, dismissButton = { TextButton(onClick = { restoreBytes = null }) { Text(T("Скасувати")) } })
    }
}
