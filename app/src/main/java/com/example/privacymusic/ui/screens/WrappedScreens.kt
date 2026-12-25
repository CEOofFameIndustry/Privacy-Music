package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.theme.ink
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.press
import com.example.privacymusic.ui.theme.glide
import com.example.privacymusic.ui.theme.RoundButton
import androidx.compose.ui.draw.shadow
import com.example.privacymusic.i18n.T

import androidx.compose.animation.core.*
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.example.privacymusic.data.StatsCalc
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.PlayContext
import com.example.privacymusic.ui.components.Thumb
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Statistics as bold, colourful cards in the spirit of a year-in-review story: minutes, the song and artist №1,
 * the tops, your kind of listener, discoveries and a summary. Swipe through them on the Statistics page or watch
 * them full screen as a story (tap right / left, hold to pause). All computed on this device.
 */
enum class WrapCard { MINUTES, TOP_SONG, TOP_SONGS, TOP_ARTIST, TOP_ARTISTS, PERSONA, DISCOVERY, SUMMARY }

private fun g(vararg c: Long) = c.map { Color(it) }
// The same as on the computer.
private val GRADIENTS = listOf(
    g(0xFFFF9A5A, 0xFFFF4F5E, 0xFFB3194F), g(0xFF35C4E8, 0xFF4A55F0, 0xFF3A1D9E), g(0xFFB9E34B, 0xFF17A673, 0xFF06594F), g(0xFFFF7A7A, 0xFFD62473, 0xFF5A14A8),
    g(0xFF45D6B5, 0xFF14808F, 0xFF1B3B80), g(0xFFFFD15C, 0xFFFF8126, 0xFFC93A1C), g(0xFFF45B9B, 0xFF8A2A9B, 0xFF221A5C), g(0xFF5D7BFF, 0xFF2C3AA8, 0xFF14142E),
)

fun wrapCards(s: StatsCalc.Stats): List<WrapCard> = buildList {
    add(WrapCard.MINUTES)
    if (s.topSongs.isNotEmpty()) add(WrapCard.TOP_SONG)
    if (s.topSongs.size >= 3) add(WrapCard.TOP_SONGS)
    if (s.topArtists.isNotEmpty()) add(WrapCard.TOP_ARTIST)
    if (s.topArtists.size >= 3) add(WrapCard.TOP_ARTISTS)
    add(WrapCard.PERSONA)
    add(WrapCard.DISCOVERY)
    add(WrapCard.SUMMARY)
}

private fun persona(s: StatsCalc.Stats): Triple<String, String, androidx.compose.ui.graphics.vector.ImageVector> {
    val peak = s.hours.indices.maxByOrNull { s.hours[it] } ?: 20
    return when (peak) {
        in 5..11 -> Triple(T("Ранкова пташка"), T("Музика у вас звучить переважно зранку — найчастіше о {0}:00.", peak), Icons.Rounded.WbSunny)
        in 12..17 -> Triple(T("Денний слухач"), T("Ваш саундтрек — посеред дня, найчастіше о {0}:00.", peak), Icons.Rounded.LightMode)
        in 18..22 -> Triple(T("Вечірній мрійник"), T("Найбільше музики у вас увечері — найчастіше о {0}:00.", peak), Icons.Rounded.WbTwilight)
        else -> Triple(T("Нічна сова"), T("Коли всі сплять, ви слухаєте — найчастіше о {0}:00.", peak), Icons.Rounded.Bedtime)
    }
}

private fun weekday(i: Int) = listOf(T("понеділок"), T("вівторок"), T("середа"), T("четвер"), T("п'ятниця"), T("субота"), T("неділя"))[i]

/**
 * A number that counts up the first time its card is shown. Later (the statistics refresh while music plays, or the
 * card comes back into view) it moves on from the number it shows — it never drops back to zero and flashes.
 */
@Composable
private fun countUp(target: Long, play: Boolean): Long {
    val v = remember { Animatable(if (play) 0f else -1f) }
    LaunchedEffect(target, play) {
        if (!play) return@LaunchedEffect
        if (v.value < 0f) v.snapTo(0f)
        v.animateTo(target.toFloat(), tween(if (v.value == 0f) 1400 else 600, easing = FastOutSlowInEasing))
    }
    return v.value.coerceAtLeast(0f).toLong()
}

/** Slides in from below, one after another — once per card; a card already seen stays as it is (no flash). */
@Composable
private fun Modifier.enter(i: Int, play: Boolean): Modifier {
    val p = remember { Animatable(0f) }
    LaunchedEffect(play) { if (play && p.value < 1f) { delay(120L * i); p.animateTo(1f, spring(dampingRatio = 0.75f, stiffness = 260f)) } }
    return graphicsLayer { alpha = p.value.coerceIn(0f, 1f); translationY = (1f - p.value) * 60f }
}

@Composable
fun WrapCardView(card: WrapCard, s: StatsCalc.Stats, period: String, modifier: Modifier = Modifier, play: Boolean = true) {
    val app = LocalApp.current
    val g = GRADIENTS[card.ordinal % GRADIENTS.size]
    // A slowly turning glow behind the text, so the card feels alive.
    val spin = rememberInfiniteTransition(label = "glow").animateFloat(0f, 360f, infiniteRepeatable(tween(18_000, easing = LinearEasing)), label = "spin")
    Box(modifier.clip(RoundedCornerShape(30.dp)).background(Brush.linearGradient(g))) {
        Box(Modifier.size(440.dp).align(Alignment.TopEnd).offset(170.dp, (-170).dp).graphicsLayer { rotationZ = spin.value; compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }.drawBehind {
            drawRect(Brush.sweepGradient(listOf(.34f, 0f, .2f, 0f, .34f).map { Color.White.copy(alpha = it) }))
            drawRect(Brush.radialGradient(0f to Color.Black, .55f to Color.Black.copy(alpha = .7f), 1f to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
        })
        Column(Modifier.fillMaxSize().ink().padding(24.dp)) {
            Text(period, Modifier.enter(0, play), color = Color.White.copy(alpha = .85f), fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
            Spacer(Modifier.height(10.dp))
            when (card) {
                WrapCard.MINUTES -> {
                    val min = s.totalMs / 60_000
                    Text(T("Ви слухали"), Modifier.enter(1, play), style = title(24))
                    Spacer(Modifier.weight(1f))
                    Text("%,d".format(countUp(min, play)).replace(',', ' '), Modifier.enter(2, play), style = title(76))
                    Text(T("хвилин музики"), Modifier.enter(3, play), style = title(26))
                    Spacer(Modifier.weight(1f))
                    val days = s.totalMs / 86_400_000.0
                    Text(if (days >= 1) T("Це {0} діб без перерви.", "%.1f".format(days)) else T("Це {0} годин без перерви.", s.totalMs / 3_600_000),
                        Modifier.enter(4, play), fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                    Text(T("{0} прослуховувань • {1} пісень • {2} виконавців", s.streams, s.tracks, s.artists), Modifier.enter(5, play).padding(top = 6.dp),
                        color = Color.White.copy(alpha = .85f), fontSize = 14.sp)
                }
                WrapCard.TOP_SONG -> {
                    val (song, r) = s.topSongs.first()
                    Text(T("Ваша пісня №1"), Modifier.enter(1, play), style = title(26))
                    Spacer(Modifier.weight(1f))
                    Thumb(song.thumbnail, Modifier.enter(2, play).fillMaxWidth(0.72f).aspectRatio(1f).align(Alignment.CenterHorizontally).shadow(26.dp, RoundedCornerShape(22.dp)), 720, RoundedCornerShape(22.dp))
                    Spacer(Modifier.weight(1f))
                    Text(song.title, Modifier.enter(3, play), style = title(28), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(song.artistText, Modifier.enter(4, play), fontSize = 17.sp, color = Color.White.copy(alpha = .85f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(T("Ви слухали її {0} разів — {1}", countUp(r.plays.toLong(), play), prettyMinutesW(r.ms)), Modifier.enter(5, play).padding(top = 8.dp), fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                }
                WrapCard.TOP_SONGS -> {
                    Text(T("Ваш топ пісень"), Modifier.enter(1, play), style = title(26))
                    Spacer(Modifier.height(14.dp))
                    s.topSongs.take(5).forEachIndexed { i, (song, r) ->
                        Row(Modifier.enter(i + 2, play).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("${i + 1}", Modifier.width(34.dp), style = title(26))
                            Thumb(song.thumbnail, Modifier.size(54.dp), 200, RoundedCornerShape(12.dp))
                            Column(Modifier.padding(start = 12.dp).weight(1f)) {
                                Text(song.title, fontWeight = FontWeight.Bold, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(song.artistText + " • " + T("{0} разів", r.plays), color = Color.White.copy(alpha = .8f), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    LightButton(Icons.Rounded.PlayArrow, T("Слухати ваш топ"), Modifier.enter(8, play)) { app.open(s.topSongs.first().first, PlayContext.Local(s.topSongs.map { it.first }, T("Ваш топ"))) }
                }
                WrapCard.TOP_ARTIST -> {
                    val a = s.topArtists.first()
                    Text(T("Ваш виконавець №1"), Modifier.enter(1, play), style = title(26))
                    Spacer(Modifier.weight(1f))
                    Thumb(a.thumbnail, Modifier.enter(2, play).fillMaxWidth(0.66f).aspectRatio(1f).align(Alignment.CenterHorizontally), 720, CircleShape)
                    Spacer(Modifier.weight(1f))
                    Text(a.title, Modifier.enter(3, play), style = title(34), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(T("{0} разом", prettyMinutesW(a.ms)), Modifier.enter(4, play).padding(top = 6.dp), fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                    val share = if (s.totalMs > 0) a.ms * 100 / s.totalMs else 0
                    Text(T("Це {0}% усього, що ви слухали.", share), Modifier.enter(5, play), color = Color.White.copy(alpha = .85f), fontSize = 14.sp)
                }
                WrapCard.TOP_ARTISTS -> {
                    Text(T("Ваші улюблені виконавці"), Modifier.enter(1, play), style = title(26))
                    Spacer(Modifier.height(14.dp))
                    s.topArtists.take(5).forEachIndexed { i, a ->
                        Row(Modifier.enter(i + 2, play).padding(vertical = 6.dp).then(if (a.id != null) Modifier.pointerInput(a.id) { detectTapGestures { app.browse(a.id) } } else Modifier),
                            verticalAlignment = Alignment.CenterVertically) {
                            Text("${i + 1}", Modifier.width(34.dp), style = title(26))
                            Thumb(a.thumbnail, Modifier.size(54.dp), 200, CircleShape)
                            Column(Modifier.padding(start = 12.dp).weight(1f)) {
                                Text(a.title, fontWeight = FontWeight.Bold, fontSize = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(prettyMinutesW(a.ms), color = Color.White.copy(alpha = .8f), fontSize = 13.sp)
                            }
                        }
                    }
                }
                WrapCard.PERSONA -> {
                    val (name, text, icon) = persona(s)
                    Text(T("Який ви слухач"), Modifier.enter(1, play), style = title(22))
                    Spacer(Modifier.weight(1f))
                    Icon(icon, null, Modifier.enter(2, play).size(88.dp))
                    Text(name, Modifier.enter(3, play).padding(top = 10.dp), style = title(40))
                    Text(text, Modifier.enter(4, play).padding(top = 8.dp), fontSize = 16.sp)
                    Spacer(Modifier.weight(1f))
                    // Listening through the day, as bars.
                    val max = (s.hours.maxOrNull() ?: 0L).coerceAtLeast(1L)
                    Row(Modifier.enter(5, play).fillMaxWidth().height(70.dp), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                        s.hours.forEach { v -> Box(Modifier.weight(1f).fillMaxHeight((v.toFloat() / max).coerceAtLeast(0.04f)).clip(RoundedCornerShape(3.dp)).background(Color.White.copy(alpha = if (v == max) 1f else .45f))) }
                    }
                    val wd = s.weekdays.indices.maxByOrNull { s.weekdays[it] }
                    if (wd != null && s.weekdays[wd] > 0) Text(T("Ваш наймузичніший день тижня — {0}.", weekday(wd)), Modifier.enter(6, play).padding(top = 10.dp), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
                WrapCard.DISCOVERY -> {
                    Text(T("Ваші відкриття"), Modifier.enter(1, play), style = title(26))
                    Spacer(Modifier.weight(1f))
                    @Composable fun big(i: Int, value: Long, label: String) = Column(Modifier.enter(i, play).padding(vertical = 8.dp)) {
                        Text("%,d".format(countUp(value, play)).replace(',', ' '), style = title(52))
                        Text(label, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    }
                    big(2, s.newArtists.toLong(), T("нових для вас виконавців"))
                    big(3, s.tracks.toLong(), T("різних пісень"))
                    big(4, s.streak.toLong(), if (s.streak == 1) T("день поспіль з музикою") else T("днів поспіль з музикою"))
                    Spacer(Modifier.weight(1f))
                    s.bestDay?.let { (d, ms) ->
                        Text(T("Рекордний день: {0} — {1}", java.text.SimpleDateFormat("d MMMM", com.example.privacymusic.i18n.I18n.locale()).format(java.util.Date(d)), prettyMinutesW(ms)),
                            Modifier.enter(5, play), fontSize = 14.sp, color = Color.White.copy(alpha = .9f))
                    }
                }
                WrapCard.SUMMARY -> {
                    Text(T("Ваш підсумок"), Modifier.enter(1, play), style = title(26))
                    Spacer(Modifier.height(16.dp))
                    Row(Modifier.enter(2, play)) {
                        Column(Modifier.weight(1f)) {
                            Text(T("Виконавці"), fontWeight = FontWeight.Bold, color = Color.White.copy(alpha = .75f), fontSize = 13.sp)
                            s.topArtists.take(5).forEachIndexed { i, a -> Text("${i + 1}  ${a.title}", fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp)) }
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(T("Пісні"), fontWeight = FontWeight.Bold, color = Color.White.copy(alpha = .75f), fontSize = 13.sp)
                            s.topSongs.take(5).forEachIndexed { i, (song, _) -> Text("${i + 1}  ${song.title}", fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp)) }
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    Row(Modifier.enter(3, play)) {
                        Column(Modifier.weight(1f)) {
                            Text(T("Хвилин"), color = Color.White.copy(alpha = .75f), fontSize = 13.sp, fontWeight = FontWeight.Bold)
                            Text("%,d".format(s.totalMs / 60_000).replace(',', ' '), style = title(30))
                        }
                        Column(Modifier.weight(1f)) {
                            Text(T("Ваш типаж"), color = Color.White.copy(alpha = .75f), fontSize = 13.sp, fontWeight = FontWeight.Bold)
                            Text(persona(s).first, style = title(20), maxLines = 2)
                        }
                    }
                    Text("Privacy Music", Modifier.enter(4, play).padding(top = 14.dp), color = Color.White.copy(alpha = .6f), fontSize = 12.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

@Composable
private fun LightButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, modifier: Modifier = Modifier, onClick: () -> Unit) =
    Row(modifier.height(46.dp).press(.95f, onClick = onClick).clip(CircleShape).background(Color.White).padding(start = 15.dp, end = 20.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(22.dp), tint = Color(0xff14141a)); Text(label, Modifier.padding(start = 7.dp), color = Color(0xff14141a), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
    }

internal fun prettyMinutesW(ms: Long): String { val m = ms / 60_000; return if (ms in 1 until 60_000) T("< 1 хв") else if (m >= 120) T("{0} год {1} хв", m / 60, m % 60) else T("{0} хв", m) }

/** The summary as text for sharing (no picture is uploaded anywhere: the user picks the app to send it with). */
fun wrapText(s: StatsCalc.Stats, period: String): String = buildString {
    appendLine(T("Мій підсумок у Privacy Music") + " — " + period)
    appendLine(T("{0} хвилин музики", s.totalMs / 60_000))
    if (s.topArtists.isNotEmpty()) { appendLine(); appendLine(T("Виконавці")); s.topArtists.take(5).forEachIndexed { i, a -> appendLine("${i + 1}. ${a.title}") } }
    if (s.topSongs.isNotEmpty()) { appendLine(); appendLine(T("Пісні")); s.topSongs.take(5).forEachIndexed { i, (song, _) -> appendLine("${i + 1}. ${song.artistText} — ${song.title}") } }
    appendLine(); append(T("Ваш типаж") + ": " + persona(s).first)
}

/** Full-screen story: segments on top, tap right / left, hold to pause; each card stays 7 seconds. */
@Composable
fun WrappedStory(s: StatsCalc.Stats, period: String, onClose: () -> Unit) {
    val cards = remember(s) { wrapCards(s) }
    val context = LocalContext.current
    var page by remember { mutableStateOf(0) }
    var paused by remember { mutableStateOf(false) }
    val progress = remember { Animatable(0f) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(page, paused) {
        if (paused) { progress.stop(); return@LaunchedEffect }
        progress.animateTo(1f, tween(((1f - progress.value) * 7000).toInt().coerceAtLeast(1), easing = LinearEasing))
        if (page < cards.lastIndex) { progress.snapTo(0f); page++ }
    }
    // The bar is reset before the page changes, so the new card always gets its full time.
    fun go(d: Int) { val n = (page + d).coerceIn(0, cards.lastIndex); scope.launch { progress.snapTo(0f); page = n } }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            androidx.compose.animation.AnimatedContent(page, transitionSpec = {
                // The next card slides over the one that sinks back; going back, the top one is taken away.
                val on = targetState > initialState
                if (on) androidx.compose.animation.slideInHorizontally(glide()) { it } togetherWith (androidx.compose.animation.scaleOut(tween(340), .9f) + androidx.compose.animation.fadeOut(tween(340)))
                else ((androidx.compose.animation.scaleIn(glide(), .9f) + androidx.compose.animation.fadeIn(tween(200))) togetherWith androidx.compose.animation.slideOutHorizontally(tween(300, easing = FastOutSlowInEasing)) { it }).apply { targetContentZIndex = -1f }
            }, label = "story") { p ->
                WrapCardView(cards[p], s, period, Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(top = 26.dp, start = 6.dp, end = 6.dp, bottom = 64.dp))
            }
            // Tap zones (left third = back, rest = next); hold anywhere to pause.
            Box(Modifier.fillMaxSize().padding(top = 80.dp, bottom = 80.dp).pointerInput(cards.size) {
                detectTapGestures(onPress = { paused = true; tryAwaitRelease(); paused = false }, onTap = { o -> go(if (o.x < size.width / 3f) -1 else 1) })
            })
            Row(Modifier.statusBarsPadding().padding(horizontal = 12.dp, vertical = 10.dp).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                cards.indices.forEach { i ->
                    Box(Modifier.weight(1f).height(4.dp).clip(CircleShape).background(Color.White.copy(alpha = .26f))) {
                        Box(Modifier.fillMaxHeight().fillMaxWidth(when { i < page -> 1f; i == page -> progress.value; else -> 0f }).background(Color.White))
                    }
                }
            }
            Row(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(12.dp).fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                RoundButton(onClose, Modifier.size(48.dp), color = Color.White.copy(alpha = .14f)) { Icon(Icons.Rounded.Close, T("Закрити"), tint = Color.White) }
                if (page == cards.lastIndex) LightButton(Icons.Rounded.Share, T("Поділитися підсумком")) { shareText(context, wrapText(s, period)) }
                RoundButton({ paused = !paused }, Modifier.size(48.dp), color = Color.White.copy(alpha = .14f)) { PlayPause(!paused, 26.dp) }
            }
        }
    }
}

/** The cards on the Statistics page: swipe through them, or open the story. */
@Composable
fun WrappedPager(s: StatsCalc.Stats, period: String, onStory: () -> Unit) {
    val cards = remember(s) { wrapCards(s) }
    val pager: PagerState = rememberPagerState { cards.size }
    val scope = rememberCoroutineScope()
    // Cards that have played their entrance: shown as they are from then on (swiping back and forth doesn't replay it).
    val seen = remember { mutableStateMapOf<WrapCard, Boolean>() }
    LaunchedEffect(pager.settledPage, cards) { cards.getOrNull(pager.settledPage)?.let { seen[it] = true } }
    Column {
        HorizontalPager(pager, Modifier.fillMaxWidth().height(500.dp), contentPadding = PaddingValues(horizontal = 24.dp), pageSpacing = 12.dp,
            key = { cards.getOrNull(it)?.ordinal ?: it }) { p ->
            val card = cards[p]
            key(card) { WrapCardView(card, s, period, Modifier.fillMaxSize(), play = seen[card] == true) }
        }
        Row(Modifier.fillMaxWidth().padding(top = 10.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            cards.indices.forEach { i ->
                val on = pager.currentPage == i
                val wide by animateDpAsState(if (on) 20.dp else 6.dp, glide(), label = "dot")
                Box(Modifier.padding(3.dp).size(wide, 6.dp).clip(CircleShape).background(if (on) Color.White else Color.White.copy(alpha = .3f))
                    .pointerInput(i) { detectTapGestures { scope.launch { pager.animateScrollToPage(i) } } })
            }
        }
        com.example.privacymusic.ui.components.PillButton(Icons.Rounded.PlayArrow, T("Переглянути як історію"), Modifier.align(Alignment.CenterHorizontally).padding(top = 14.dp), onClick = onStory)
    }
}
