package com.example.privacymusic.ui.screens

import com.example.privacymusic.ui.theme.SoftOut
import com.example.privacymusic.ui.theme.title
import com.example.privacymusic.ui.theme.press
import kotlinx.coroutines.flow.distinctUntilChanged

import com.example.privacymusic.i18n.T

import com.example.privacymusic.ui.theme.Danger

import com.example.privacymusic.ui.theme.Pal

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.*
import com.example.privacymusic.net.YouTubeMusic
import com.example.privacymusic.ui.LocalApp
import com.example.privacymusic.ui.PlayContext
import com.example.privacymusic.ui.components.*
import com.example.privacymusic.ui.theme.Dim
import com.example.privacymusic.ui.theme.Gentle
import com.example.privacymusic.ui.theme.LocalInk
import com.example.privacymusic.ui.theme.ink
import androidx.compose.animation.core.tween
import androidx.compose.ui.graphics.graphicsLayer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.util.concurrent.TimeUnit

private enum class Range(private val raw: String, val days: Int?) { WEEK("7 днів", 7), MONTH("4 тижні", 28), HALF("6 місяців", 182), YEAR("Рік", 365), ALL("Весь час", null) ; val label: String get() = T(raw) }

private typealias Ranked = StatsCalc.Ranked

private fun compute(range: Range): StatsCalc.Stats {
    val since = range.days?.let { System.currentTimeMillis() - TimeUnit.DAYS.toMillis(it.toLong()) } ?: 0L
    val st = StatsCalc.compute(Library.plays(since), range.days, System.currentTimeMillis(), if (since > 0) Library.firstPlayOfArtists() else emptyMap())
    val photos = Library.artistImages()
    return st.copy(topArtists = st.topArtists.map { a -> a.id?.let(photos::get)?.let { a.copy(thumbnail = it) } ?: a })
}

/** Stats holds arrays (compared by identity in a data class): compare those by content, the rest as usual. */
private val NO_HOURS = LongArray(0)
private fun sameStats(a: StatsCalc.Stats, b: StatsCalc.Stats) =
    a.hours.contentEquals(b.hours) && a.weekdays.contentEquals(b.weekdays) &&
        a.copy(hours = NO_HOURS, weekdays = NO_HOURS) == b.copy(hours = NO_HOURS, weekdays = NO_HOURS)

private fun minutes(ms: Long) = ms / 60_000
private fun prettyMinutes(ms: Long): String { val m = minutes(ms); return if (ms in 1 until 60_000) T("< 1 хв") else if (m >= 120) T("{0} год {1} хв", m / 60, m % 60) else T("{0} хв", m) }

@Composable
fun StatsScreen() {
    val app = LocalApp.current
    val enabled by Settings.stats.state.collectAsState()
    var range by remember { mutableStateOf(Range.MONTH) }
    // Recomputed when the library changes (every half minute while music plays), but only a real change reaches the
    // screen: identical numbers don't recompose the cards.
    val fresh by kept("stats:${range.name}", null) { Library.observeListening { compute(range) }.distinctUntilChanged(::sameStats) }
    // The other periods are counted while this one is looked at: choosing one of them has its numbers at once.
    LaunchedEffect(Unit) { kotlinx.coroutines.delay(600); for (r in Range.entries) keepAhead("stats:${r.name}") { kotlinx.coroutines.withContext(Dispatchers.IO) { compute(r) } } }
    // What is on the screen. The last period stays until the next one is counted, and they change places while the page is faded out: nothing is seen to jump.
    var shown by remember { mutableStateOf(fresh?.let { range to it }) }
    val there = remember { androidx.compose.animation.core.Animatable(if (shown != null) 1f else 0f) }
    LaunchedEffect(range, fresh) {
        val next = fresh
        if (next != null) { if (shown.let { it != null && it.first != range }) there.animateTo(0f, tween(150, easing = Gentle)); shown = range to next }
        if (shown != null) there.animateTo(1f, tween(300, easing = Gentle))
    }
    val stats = shown?.second
    var confirm by remember { mutableStateOf(false) }
    var story by remember { mutableStateOf(false) }
    // Real artist photos instead of album covers: fetched once per artist, then cached in the local database.
    val missing = fresh?.topArtists?.mapNotNull { it.id }?.filter { it.startsWith("UC") }.orEmpty()
    LaunchedEffect(missing) {
        val known = kotlinx.coroutines.withContext(Dispatchers.IO) { Library.artistImages() }
        for (id in missing.filter { it !in known }) {
            val url = runCatching { YouTubeMusic.browse(id, auth = false).header?.thumbnail }.getOrNull() ?: continue
            kotlinx.coroutines.withContext(Dispatchers.IO) { Library.putArtistImage(id, url) }
        }
    }
    Column(Modifier.fillMaxSize()) {
        TopBar(T("Статистика"), onBack = { app.nav.popBackStack() })
        PageList {
            item {
                androidx.compose.animation.AnimatedVisibility(!enabled) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 14.dp).clip(RoundedCornerShape(24.dp)).background(Pal.chip).padding(18.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(T("Збір статистики вимкнено"), style = title(16))
                            Text(T("Нові прослуховування не записуються."), Modifier.padding(top = 3.dp), color = Dim, fontSize = 13.sp)
                        }
                        Knob(enabled) { Settings.stats.set(true) }
                    }
                }
                ChipsRow(Range.entries.map { it.label to (it == range) }, { range = Range.entries[it] }, Modifier.padding(top = 4.dp, bottom = 14.dp))
            }
            // The upper plates keep their places through all periods, so only what is written on them goes; below, everything may move, so everything goes.
            fun part(key: Any? = null, stays: Boolean = false, content: @Composable () -> Unit) = item(key) {
                if (stays) CompositionLocalProvider(LocalInk provides { there.value }) { Column { content() } } else Column(Modifier.graphicsLayer { alpha = there.value }) { content() }
            }
            val s = stats ?: run { item { Box(Modifier.fillMaxWidth().padding(horizontal = 24.dp).height(500.dp).shine(RoundedCornerShape(30.dp))) }; return@PageList }
            if (s.streams + s.skips == 0) { part { EmptyState(Icons.Rounded.BarChart, T("Поки немає даних"), T("Послухайте музику — тут з'являться хвилини, топ пісень і виконавців, години прослуховування.")) }; return@PageList }
            part(stays = true) { WrappedPager(s, shown!!.first.label) { story = true } }
            part(stays = true) { ShelfHeader(T("Детальніше")) }
            part(stays = true) {
                Row(Modifier.height(IntrinsicSize.Max).padding(horizontal = 16.dp, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    StatTile(prettyMinutes(s.avgDayMs), T("у середньому на день"), Modifier.weight(1f))
                    StatTile("${s.streak}", if (s.streak == 1) T("день поспіль") else T("днів поспіль"), Modifier.weight(1f))
                    StatTile("${if (s.streams + s.skips > 0) s.skips * 100 / (s.streams + s.skips) else 0}%", T("пропущено до 30 с"), Modifier.weight(1f))
                }
            }
            if (s.topArtists.isNotEmpty()) {
                part { ShelfHeader(T("Топ виконавців")) }
                s.topArtists.forEachIndexed { i, a -> part("a${a.key}") { RankRow(i + 1, a, round = true, minutesFirst = true) { a.id?.let(app::browse) } } }
            }
            if (s.topSongs.isNotEmpty()) {
                part { ShelfHeader(T("Топ пісень"), onPlay = { app.open(s.topSongs.first().first, PlayContext.Local(s.topSongs.map { it.first }, T("Ваш топ"))) }) }
                s.topSongs.forEachIndexed { i, (song, r) ->
                    part("s${r.key}") { RankRow(i + 1, r) { app.open(song, PlayContext.Local(s.topSongs.map { it.first }, T("Ваш топ"))) } }
                }
            }
            if (s.topAlbums.isNotEmpty()) {
                part { ShelfHeader(T("Топ альбомів")) }
                s.topAlbums.forEachIndexed { i, a -> part("al${a.key}") { RankRow(i + 1, a, minutesFirst = true) { a.id?.let(app::browse) } } }
            }
            part {
                ShelfHeader(T("Коли ви слухаєте"))
                val peak = s.hours.indices.maxBy { s.hours[it] }
                Bars(s.hours.toList(), (0..23).map { if (it % 6 == 0) "${it}:00" else "" }, T("Найактивніше о {0}:00", peak))
            }
            part {
                ShelfHeader(T("Дні тижня"))
                Bars(s.weekdays.toList(), listOf(T("Пн"), T("Вт"), T("Ср"), T("Чт"), T("Пт"), T("Сб"), T("Нд")))
            }
            part {
                ShelfHeader(T("Останні {0} днів", s.days.size))
                Bars(s.days.map { it.second }, emptyList(), s.bestDay?.let { (d, ms) -> T("Рекорд: {0} — ", prettyMinutes(ms)) + java.text.SimpleDateFormat("d MMMM yyyy", com.example.privacymusic.i18n.I18n.locale()).format(java.util.Date(d)) })
            }
            s.firstSong?.let { f -> part {
                ShelfHeader(T("Перша пісня періоду"))
                ItemRow(f, { app.open(f) }, null)
            } }
            part {
                Text(T("Рахується лише на цьому пристрої й нікуди не надсилається. Правила як у Spotify: прослуховування зараховується після 30 секунд, топ пісень — за кількістю прослуховувань, топ виконавців — за хвилинами."), Modifier.padding(start = 20.dp, end = 20.dp, top = 28.dp), color = Dim, fontSize = 13.sp)
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 22.dp).height(50.dp).press(.96f) { confirm = true }.clip(CircleShape).background(Danger.copy(alpha = .14f)), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.DeleteOutline, null, tint = Danger); Text(T("Видалити всю статистику"), Modifier.padding(start = 8.dp), color = Danger, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
    if (story) shown?.let { (r, s) -> WrappedStory(s, r.label) { story = false } }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text(T("Видалити статистику?")) },
        text = { Text(T("Усі записи про час прослуховування буде видалено з пристрою. Історія, лайки й плейлисти не зміняться.")) },
        confirmButton = { TextButton(onClick = { confirm = false; app.scope.launch(Dispatchers.IO) { Library.clearStats() } }) { Text(T("Видалити"), color = Danger) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text(T("Скасувати")) } })
}

@Composable
private fun StatTile(value: String, label: String, modifier: Modifier) {
    Column(modifier.fillMaxHeight().clip(RoundedCornerShape(22.dp)).background(Pal.chip).ink().padding(14.dp)) {
        Text(value, style = title(if (value.length > 7) 17 else 25), maxLines = 1, softWrap = false)
        Text(label, Modifier.padding(top = 4.dp), color = Dim, fontSize = 12.5.sp, lineHeight = 15.5.sp, maxLines = 3)
    }
}

@Composable
private fun RankRow(rank: Int, r: Ranked, round: Boolean = false, minutesFirst: Boolean = false, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("${rank}", Modifier.width(34.dp), style = title(if (rank <= 3) 22 else 17), color = if (rank <= 3) Pal.accent else Dim)
        Thumb(r.thumbnail, Modifier.size(50.dp), 160, if (round) CircleShape else RoundedCornerShape(Pal.corner))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(r.title, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
            Text(listOf(r.subtitle, T("{0} разів", r.plays)).filter { it.isNotBlank() }.joinToString(" • "), color = Dim, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Text(prettyMinutes(r.ms), color = Dim, fontSize = 13.sp)
    }
}

/** Bars that rise one after another; the highest one is lit. */
@Composable
private fun Bars(values: List<Long>, labels: List<String>, note: String? = null) {
    val max = (values.maxOrNull() ?: 0L).coerceAtLeast(1L)
    val up = remember { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(Unit) { up.animateTo(1f, androidx.compose.animation.core.tween(900, easing = androidx.compose.animation.core.LinearEasing)) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).clip(RoundedCornerShape(24.dp)).background(Pal.card).padding(18.dp)) {
        if (note != null) Text(note, Modifier.padding(bottom = 14.dp), color = Color.White.copy(alpha = .8f), fontSize = 14.sp, fontWeight = FontWeight.Medium)
        val accent = Pal.accent
        Canvas(Modifier.fillMaxWidth().height(116.dp)) {
            val w = size.width / values.size; val wide = (w * .66f).coerceAtMost(26.dp.toPx())
            values.forEachIndexed { i, v ->
                val k = SoftOut.transform(((up.value * 1.5f - i.toFloat() / values.size * .5f)).coerceIn(0f, 1f))
                val h = (v.toFloat() / max * size.height * k).coerceAtLeast(3.dp.toPx())
                drawRoundRect(if (v == max && v > 0) accent else Color.White.copy(alpha = .2f), Offset(i * w + (w - wide) / 2, size.height - h), Size(wide, h), CornerRadius((wide / 2).coerceAtMost(7.dp.toPx())))
            }
        }
        if (labels.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(top = 8.dp)) { labels.forEach { Text(it, Modifier.weight(1f).wrapContentWidth(Alignment.CenterHorizontally, unbounded = true), color = Dim, fontSize = 11.5.sp, maxLines = 1, softWrap = false) } }
    }
}
