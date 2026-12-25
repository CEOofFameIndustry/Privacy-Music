package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.components.AlertDialog
import com.example.privacymusic.ui.theme.drop
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.press
import com.example.privacymusic.ui.theme.bounce
import com.example.privacymusic.ui.theme.Danger
import com.example.privacymusic.ui.components.*
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.draw.drawBehind
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.foundation.Canvas
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateFloat
import com.example.privacymusic.i18n.T

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.Links
import com.example.privacymusic.data.Diag
import com.example.privacymusic.data.Settings
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.theme.Dim
import com.example.privacymusic.ui.theme.Pal
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val bgPresets get() = listOf(
    T("Ніч") to Settings.NIGHT, "AMOLED" to 0xFF000000.toInt(), T("Графіт") to 0xFF141416.toInt(), T("Північ") to 0xFF0B1020.toInt(), T("Ліс") to 0xFF0C1A12.toInt(),
    T("Вино") to 0xFF1A0C12.toInt(), T("Фіолет") to 0xFF140C24.toInt(), T("Океан") to 0xFF061A22.toInt(), T("Кава") to 0xFF1A130D.toInt(),
)
private val accentPresets = listOf(Settings.EMBER, 0xFFFF8A3D.toInt(), 0xFFFFC233.toInt(), 0xFF9BD64A.toInt(), 0xFF35C98A.toInt(), 0xFF2FC4D4.toInt(), 0xFF4A9DFF.toInt(), 0xFF7D7BFF.toInt(), 0xFFB876FF.toInt(), 0xFFFF6FAE.toInt(), 0xFFC2A07C.toInt(), 0xFFFFFFFF.toInt())

/** A colour to pick: the chosen one is drawn in with a ring around it. */
@Composable
private fun Swatch(color: Color, selected: Boolean, label: String? = null, fill: Brush? = null, icon: androidx.compose.ui.graphics.vector.ImageVector? = null, onClick: () -> Unit) {
    val on by animateFloatAsState(if (selected) 1f else 0f, bounce(), label = "on")
    val dark = if (fill != null) false else color.luminance() > .45f
    Column(Modifier.width(62.dp).press(.9f, onClick = onClick), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(54.dp).drawBehind {
            val r = size.minDimension / 2; val inner = r - 5.5.dp.toPx() * on.coerceAtLeast(0f)
            if (on > 0f) drawCircle(Color.White.copy(alpha = on.coerceIn(0f, 1f)), r - 1.2.dp.toPx(), style = Stroke(2.4.dp.toPx()))
            if (fill != null) drawCircle(fill, inner) else drawCircle(color, inner)
            drawCircle(Color.White.copy(alpha = .16f), inner - .5.dp.toPx(), style = Stroke(1.dp.toPx()))
        }, contentAlignment = Alignment.Center) {
            if (selected || icon != null) Icon(if (selected && icon == null) Icons.Rounded.Check else icon!!, null, Modifier.size(22.dp), tint = if (dark) Color(0xff14141a) else Color.White)
        }
        if (label != null) Text(label, Modifier.padding(top = 6.dp), fontSize = 12.sp, color = if (selected) Color.White else Dim, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1, softWrap = false)
    }
}

/** HSV picker. For backgrounds the brightness is capped so white text always stays readable. */
@Composable
private fun ColorPickerDialog(title: String, initial: Int, maxValue: Float, onPick: (Int) -> Unit, onDismiss: () -> Unit) {
    val hsv = remember { FloatArray(3).also { android.graphics.Color.colorToHSV(initial, it) } }
    var h by remember { mutableFloatStateOf(hsv[0]) }
    var sat by remember { mutableFloatStateOf(hsv[1]) }
    var v by remember { mutableFloatStateOf(hsv[2].coerceAtMost(maxValue)) }
    val color = Color(android.graphics.Color.HSVToColor(floatArrayOf(h, sat, v)))
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        Column {
            Box(Modifier.fillMaxWidth().height(72.dp).clip(RoundedCornerShape(20.dp)).background(color))
            Text("#%06X".format(color.toArgb() and 0xFFFFFF), Modifier.padding(top = 6.dp), color = Dim, fontSize = 13.sp)
            Text(T("Відтінок"), Modifier.padding(top = 10.dp), fontSize = 13.sp)
            SoftSlider(h, { h = it }, range = 0f..360f, color = Color.White)
            Text(T("Насиченість"), fontSize = 13.sp)
            SoftSlider(sat, { sat = it }, color = Color.White)
            Text(T("Яскравість"), fontSize = 13.sp)
            SoftSlider(v, { v = it }, range = 0f..maxValue, color = Color.White)
        }
    }, confirmButton = { TextButton(onClick = { onPick(color.toArgb()); onDismiss() }) { Text(T("Готово")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(T("Скасувати")) } })
}

/** The two faces of the interface, each drawn as a tiny screen. */
@Composable
private fun StyleOption(modifier: Modifier, selected: Boolean, airy: Boolean, title: String, text: String, onClick: () -> Unit) {
    val edge by animateColorAsState(if (selected) Pal.accent else Color.Transparent, label = "edge")
    Column(modifier.fillMaxHeight().press(.96f, onClick = onClick).drop(RoundedCornerShape(26.dp)).border(2.dp, edge, RoundedCornerShape(26.dp)).padding(14.dp)) {
        val accent = Pal.accent
        Canvas(Modifier.fillMaxWidth().height(118.dp).clip(RoundedCornerShape(16.dp)).background(Color.Black.copy(alpha = .3f))) {
            val g = 10.dp.toPx(); val w = size.width - g * 2; val soft = Color.White.copy(alpha = .24f); val dim = Color.White.copy(alpha = .12f)
            fun bar(x: Float, y: Float, wide: Float, h: Float, c: Color, r: Float = h / 2) = drawRoundRect(c, Offset(x, y), Size(wide, h), CornerRadius(r))
            if (airy) {
                val s = 56.dp.toPx(); bar((size.width - s) / 2, g, s, s, accent.copy(alpha = .85f), 11.dp.toPx())
                bar((size.width - w * .5f) / 2, g + s + 9.dp.toPx(), w * .5f, 6.dp.toPx(), Color.White.copy(alpha = .75f)); bar((size.width - w * .3f) / 2, g + s + 20.dp.toPx(), w * .3f, 5.dp.toPx(), soft)
                bar(g, size.height - 15.dp.toPx(), w, 5.dp.toPx(), dim); bar(g, size.height - 15.dp.toPx(), w * .4f, 5.dp.toPx(), Color.White.copy(alpha = .75f))
            } else {
                for (i in 0..2) bar(g + i * (w * .27f + 5.dp.toPx()), g, w * .27f, 11.dp.toPx(), if (i == 0) accent.copy(alpha = .85f) else dim)
                for (i in 0..3) { val y = g + 20.dp.toPx() + i * 21.dp.toPx(); bar(g, y, 16.dp.toPx(), 16.dp.toPx(), soft, 4.5.dp.toPx()); bar(g + 23.dp.toPx(), y + 2.dp.toPx(), w * (.5f - i % 2 * .1f), 5.dp.toPx(), Color.White.copy(alpha = .7f)); bar(g + 23.dp.toPx(), y + 10.dp.toPx(), w * .3f, 4.dp.toPx(), dim) }
            }
        }
        Text(title, Modifier.padding(top = 12.dp), style = title(16))
        Text(text, Modifier.padding(top = 3.dp), color = Dim, fontSize = 12.5.sp, lineHeight = 16.5.sp)
    }
}

/** A value between two ends, with its name and number over the line. */
@Composable
private fun Scale(name: String, value: String, at: Float, range: ClosedFloatingPointRange<Float>, onChange: (Float) -> Unit) = Column(Modifier.padding(horizontal = 18.dp, vertical = 6.dp)) {
    Row { Text(name, Modifier.weight(1f), fontSize = 15.sp, fontWeight = FontWeight.Medium); Text(value, color = Dim, fontSize = 14.sp) }
    SoftSlider(at, onChange, range = range)
}

@Composable
fun AppearanceScreen() {
    val app = LocalApp.current
    val context = LocalContext.current
    val bg = Settings.themeBg.value; val accent = Settings.themeAccent.value
    val dim by Settings.themeDim.state.collectAsState()
    val blur by Settings.themeBlur.state.collectAsState()
    val corner by Settings.themeCorner.state.collectAsState()
    val font by Settings.themeFont.state.collectAsState()
    val hasImage = Pal.image != null
    val hasVideo = Pal.video != null
    var picker by remember { mutableStateOf<String?>(null) }
    val pickImage = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri: Uri? ->
        if (uri != null) app.scope.launch { if (!Pal.setImage(context, uri)) app.toast(T("Не вдалося відкрити зображення")) }
    }
    var copying by remember { mutableStateOf(false) }
    val pickVideo = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri: Uri? ->
        if (uri != null) { copying = true; app.scope.launch { Pal.setVideo(context, uri)?.let(app::toast); copying = false } }
    }
    LaunchedEffect(blur) { delay(250); Pal.reload(context) }

    Column(Modifier.fillMaxSize()) {
        TopBar(T("Оформлення"), onBack = { app.nav.popBackStack() })
        PageList {
            item { Group(null) {
                Toggle(Icons.Rounded.Flare, T("Живе світло"), T("Застосунок підсвічується кольорами обкладинки, що грає"), Settings.themeAura)
                if (com.example.privacymusic.ui.theme.canBlur) Toggle(Icons.Rounded.WaterDrop, T("Рідке скло"), T("Панелі, меню й кнопки з прозорого скла, край якого заломлює те, що довкола. Без нього вони матові"), Settings.themeGlass)
                Toggle(Icons.Rounded.AutoAwesome, T("Колір з обкладинки"), T("Кнопки й позначки беруть колір пісні, що грає"), Settings.themeAuto)
            } }
            item { Head(T("Акцентний колір")) }
            item {
                val auto = Settings.themeAuto.value
                LazyRow(contentPadding = PaddingValues(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    item { Swatch(Color.White, auto, T("Авто"), Brush.sweepGradient(listOf(0xFFFF5A4D, 0xFFFFC233, 0xFF35C98A, 0xFF4A9DFF, 0xFFB876FF, 0xFFFF5A4D).map { Color(it) }), Icons.Rounded.AutoAwesome) { Settings.themeAuto.set(true) } }
                    // A colour of one's own stops following the cover.
                    items(accentPresets) { c -> Swatch(Color(c), !auto && accent == c) { Settings.themeAccent.set(c); Settings.themeAuto.set(false) } }
                    item { Swatch(Color(accent), !auto && accent !in accentPresets, T("Свій"), icon = Icons.Rounded.Colorize) { picker = "accent" } }
                }
            }
            item { Head(T("Колір фону")) }
            item {
                LazyRow(contentPadding = PaddingValues(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(bgPresets) { (name, c) -> Swatch(Color(c), bg == c, name) { Settings.themeBg.set(c) } }
                    item { Swatch(Color(bg), bgPresets.none { it.second == bg }, T("Свій"), icon = Icons.Rounded.Colorize) { picker = "bg" } }
                }
            }
            item { Head(T("Стиль інтерфейсу")) }
            item {
                val style by Settings.uiStyle.state.collectAsState()
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Max).padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    StyleOption(Modifier.weight(1f), style == "ytm", false, T("Щільний"), T("Більше на екрані, дії поруч із піснею")) { Settings.uiStyle.set("ytm") }
                    StyleOption(Modifier.weight(1f), style == "minimal", true, T("Просторий"), T("Великі обкладинки, спокійний плеєр, медіатека за категоріями")) { Settings.uiStyle.set("minimal") }
                }
            }
            item { Group(T("Обкладинки й текст")) {
                Row(Modifier.padding(horizontal = 18.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(56.dp).clip(RoundedCornerShape(corner.dp)).background(Brush.linearGradient(listOf(Pal.accent, Pal.accent.copy(alpha = .45f)))), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.MusicNote, null, tint = Pal.onAccent) }
                    Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                        Text(T("Назва пісні"), fontSize = 15.5.sp, fontWeight = FontWeight.Medium); Text(T("Виконавець • 3:21"), color = Dim, fontSize = 13.sp)
                    }
                    Box(Modifier.size(44.dp).clip(CircleShape).background(Pal.accent), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.PlayArrow, null, Modifier.size(27.dp), tint = Pal.onAccent) }
                }
                Scale(T("Заокруглення кутів"), "$corner dp", corner.toFloat(), 0f..28f) { Settings.themeCorner.set(it.toInt()) }
                Scale(T("Розмір тексту"), "$font%", font.toFloat(), 85f..130f) { Settings.themeFont.set((it / 5).toInt() * 5) }
            } }
            item { Group(T("Власний фон")) {
                Row(Modifier.padding(horizontal = 14.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    PillButton(Icons.Rounded.Image, if (hasImage) T("Змінити") else T("Зображення"), Modifier.weight(1f)) { pickImage.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
                    PillButton(Icons.Rounded.Movie, if (hasVideo) T("Змінити відео") else T("Відео"), Modifier.weight(1f), enabled = !copying) { pickVideo.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly)) }
                }
                if (copying) LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 10.dp), color = Pal.accent)
                if (hasVideo && Pal.videoFailed) Text(T("Цей телефон не може відтворити вибране відео, тому показано фонову картинку. Спробуйте інше відео (MP4, H.264)."), Modifier.padding(horizontal = 18.dp, vertical = 4.dp), color = Danger, fontSize = 13.sp)
                if (hasImage || hasVideo) Scale(T("Затемнення"), "$dim%", dim.toFloat(), 20f..95f) { Settings.themeDim.set(it.toInt()) }
                if (hasImage) Scale(T("Розмиття"), "$blur", blur.toFloat(), 0f..20f) { Settings.themeBlur.set(it.toInt()) }
                if (hasImage) SettingRow(Icons.Rounded.HideImage, T("Прибрати зображення"), null, { Pal.clearImage(context) }) {}
                if (hasVideo) SettingRow(Icons.Rounded.VideocamOff, T("Прибрати відео"), null, { Pal.clearVideo(context) }) {}
                Text(T("Зображення копіюється в приватну пам'ять застосунку. Системний вибір фото не дає застосунку доступу до решти галереї.") + "\n\n" +
                    T("Відео грає без звуку по колу й ставиться на паузу, коли застосунок згорнуто. До 300 МБ. Відео витрачає більше батареї, ніж картинка; ") +
                    T("воно має пріоритет над фоновим зображенням і не входить у резервну копію."), Modifier.padding(start = 18.dp, end = 18.dp, top = 8.dp, bottom = 10.dp), color = Dim, fontSize = 12.5.sp)
            } }
            item {
                PillButton(Icons.Rounded.Restore, T("Скинути оформлення"), Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 22.dp)) {
                    Settings.themeBg.set(Settings.NIGHT); Settings.themeAccent.set(Settings.EMBER); Settings.themeAuto.set(true); Settings.themeAura.set(true); Settings.themeGlass.set(true); Settings.themeDim.set(60)
                    Settings.themeBlur.set(0); Settings.themeCorner.set(12); Settings.themeFont.set(100); Pal.clearImage(context); Pal.clearVideo(context)
                }
            }
        }
    }
    when (picker) {
        "bg" -> ColorPickerDialog(T("Колір фону"), bg, 0.35f, { Settings.themeBg.set(it) }, { picker = null })
        "accent" -> ColorPickerDialog(T("Акцентний колір"), accent, 1f, { Settings.themeAccent.set(it); Settings.themeAuto.set(false) }, { picker = null })
    }
}

@Composable
private fun Head(text: String) = Text(text, Modifier.padding(start = 32.dp, top = 26.dp, bottom = 12.dp), color = Dim, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)

// ---------------------------------------------------------------------------------------------

@Composable
fun SupportScreen() {
    val app = LocalApp.current
    val context = LocalContext.current
    fun open(url: String) = runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }.onFailure { app.toast(T("Немає застосунку, щоб відкрити посилання")) }
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Підтримати автора"), onBack = { app.nav.popBackStack() })
        PageList(sides = 16.dp) {
            item {
                Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    // The heart beats.
                    val beat by androidx.compose.animation.core.rememberInfiniteTransition(label = "beat").animateFloat(1f, 1f, androidx.compose.animation.core.infiniteRepeatable(androidx.compose.animation.core.keyframes { durationMillis = 1500; 1f at 0; 1.14f at 130; 1f at 300; 1.1f at 430; 1f at 640 }), label = "beat")
                    Box(Modifier.size(84.dp).clip(CircleShape).background(Pal.accent.copy(alpha = .18f)), contentAlignment = Alignment.Center) {
                        Icon(Icons.Rounded.Favorite, null, Modifier.size(42.dp).graphicsLayer { scaleX = beat; scaleY = beat }, tint = Pal.accent)
                    }
                    Text(T("Дякуємо, що слухаєте з Privacy Music"), Modifier.padding(top = 18.dp), style = title(22), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                    Text(T("Застосунок безкоштовний, без реклами й стеження. Ось як можна допомогти йому розвиватися:"), Modifier.padding(top = 6.dp),
                        color = Dim, fontSize = 14.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
            }
            item { Text(T("Криптовалюта"), Modifier.padding(top = 14.dp, bottom = 6.dp), style = title(19)) }
            item {
                Text(T("Підтримка приймається лише в криптовалюті. Monero рекомендовано: перекази в ній приватні за замовчуванням. Для USDT використовуйте лише мережу Arbitrum One — кошти з інших мереж буде втрачено."),
                    Modifier.padding(bottom = 10.dp), color = Dim, fontSize = 13.sp)
            }
            items(Links.donations) { d ->
                Column(Modifier.fillMaxWidth().padding(vertical = 5.dp).then(if (d.address.isNotEmpty()) Modifier.press(.97f) {
                        (context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager)
                            .setPrimaryClip(android.content.ClipData.newPlainText(d.coin, d.address))
                        app.toast(T("Адресу скопійовано"))
                    } else Modifier).drop(RoundedCornerShape(24.dp)).padding(16.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        coinLogo(d.coin)?.let { androidx.compose.foundation.Image(androidx.compose.ui.res.painterResource(it), null, Modifier.padding(end = 12.dp).size(32.dp)) }
                        Text(d.coin, fontWeight = FontWeight.Bold, fontSize = 15.sp)
                        Text("  · " + T("мережа {0}", d.network), color = Dim, fontSize = 13.sp, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(end = 8.dp))
                        if (d.recommended) Text(T("Рекомендовано"), Modifier.clip(RoundedCornerShape(10.dp)).background(Pal.accent).padding(horizontal = 8.dp, vertical = 2.dp),
                            color = Pal.onAccent, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    }
                    if (d.address.isEmpty()) Text(T("Адресу буде додано незабаром"), Modifier.padding(top = 6.dp), color = Dim, fontSize = 13.sp)
                    else {
                        Text(d.address, Modifier.padding(top = 6.dp), fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace, fontSize = 12.sp, color = Dim)
                        Text(T("Натисніть, щоб скопіювати адресу"), Modifier.padding(top = 4.dp), color = Pal.accent, fontSize = 12.sp)
                    }
                }
            }
        }
    }
}

/** The coin's own logo (res/drawable/ic_coin_*.xml), same drawings as on the computer (desktop/src/links.rs). */
private fun coinLogo(coin: String): Int? = when {
    coin.startsWith("Monero") -> com.example.privacymusic.R.drawable.ic_coin_xmr
    coin.startsWith("Bitcoin") -> com.example.privacymusic.R.drawable.ic_coin_btc
    coin.startsWith("Tether") -> com.example.privacymusic.R.drawable.ic_coin_usdt
    else -> null
}

@Composable
fun ReportScreen(initialKind: String) {
    val app = LocalApp.current
    val context = LocalContext.current
    var text by remember { mutableStateOf("") }
    var includeTech by remember { mutableStateOf(true) }
    var kind by remember { mutableStateOf(initialKind) }
    var preview by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxSize()) {
        TopBar(if (kind == "bug") T("Повідомити про помилку") else T("Запропонувати ідею"), onBack = { app.nav.popBackStack() })
        PageList(sides = 16.dp) {
            item {
                Segments(2, if (kind == "bug") 0 else 1, { kind = if (it == 0) "bug" else "idea" }, Modifier.fillMaxWidth().padding(bottom = 14.dp), 46.dp) { i, on ->
                    Text(if (i == 0) T("Помилка") else T("Ідея"), color = if (on) Pal.picked else Color.White, fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold)
                }
                Field(text, { text = it }, if (kind == "bug") T("Що сталося і як це повторити?") else T("Опишіть ідею"), Modifier.fillMaxWidth(), lines = 6)
                if (kind == "bug") Row(Modifier.padding(top = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(T("Додати технічні дані (версія, модель телефону, останні помилки)"), Modifier.weight(1f).padding(end = 14.dp), fontSize = 14.sp)
                    Knob(includeTech) { includeTech = it }
                }
                Text(T("Лист піде автору з вашого поштового застосунку. Звіт не містить вашої медіатеки, історії, пошуків чи акаунта, і перед надсиланням ви побачите весь текст."),
                    color = Dim, fontSize = 13.sp, modifier = Modifier.padding(top = 14.dp))
                Spacer(Modifier.height(16.dp))
                PillButton(Icons.AutoMirrored.Rounded.Send, T("Переглянути й надіслати"), Modifier.fillMaxWidth(), text.isNotBlank(), main = true) { preview = Diag.report(context, text, includeTech && kind == "bug") }
                if (Links.ISSUES.isNotEmpty()) PillButton(Icons.Rounded.BugReport, T("Відкрити трекер помилок"), Modifier.fillMaxWidth().padding(top = 10.dp)) { runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(Links.ISSUES))) } }
            }
        }
    }
    preview?.let { body ->
        AlertDialog(onDismissRequest = { preview = null }, title = { Text(T("Ось що буде надіслано")) }, text = {
            LazyColumn(Modifier.heightIn(max = 380.dp)) { item { Text(body, fontSize = 12.sp, color = Dim) } }
        }, confirmButton = {
            TextButton(onClick = {
                preview = null
                val subject = if (kind == "bug") T("Privacy Music: помилка") else T("Privacy Music: ідея")
                val mail = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:${Links.BUG_EMAIL}")).putExtra(Intent.EXTRA_SUBJECT, subject).putExtra(Intent.EXTRA_TEXT, body)
                runCatching { context.startActivity(mail) }.onFailure {
                    // No e-mail app: let the user pick any app and send it to the address themselves.
                    context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_EMAIL, arrayOf(Links.BUG_EMAIL)).putExtra(Intent.EXTRA_SUBJECT, subject).putExtra(Intent.EXTRA_TEXT, body), null))
                }
            }) { Text(T("Надіслати")) }
        }, dismissButton = { TextButton(onClick = { preview = null }) { Text(T("Скасувати")) } })
    }
}
