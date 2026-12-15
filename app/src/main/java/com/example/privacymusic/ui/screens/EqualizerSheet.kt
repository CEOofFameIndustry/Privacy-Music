package com.example.privacymusic.ui.screens

import com.example.privacymusic.i18n.T
import com.example.privacymusic.ui.theme.Pal
import com.example.privacymusic.ui.theme.Dim

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.Song
import com.example.privacymusic.playback.Eq

/**
 * Equalizer: for all songs (the main one) or just for this song, like on the computer. Drag a band up or down
 * on the graph (double tap = 0 dB); presets of one's own are saved with a name and removed with ×.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EqualizerSheet(song: Song?, onDismiss: () -> Unit) {
    val st by Eq.state.collectAsState()
    var perSong by remember { mutableStateOf(song != null && st.songs.containsKey(song.id)) }
    var naming by remember { mutableStateOf<String?>(null) }
    val sid = song?.id
    val songMode = perSong && sid != null
    val gains = if (songMode) st.songs[sid] ?: st.gains else st.gains
    val on = if (songMode) st.songs.containsKey(sid) else st.on
    fun store(g: List<Float>) { if (songMode) Eq.setSong(sid!!, g) else Eq.setGains(g) }
    val preset = Eq.PRESETS.firstOrNull { it.second == gains }?.first
    val mine = st.presets.firstOrNull { it.second == gains }?.first

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Pal.card) {
        Column(Modifier.padding(horizontal = 18.dp).padding(bottom = 24.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Equalizer, null, tint = Pal.accent)
                Text(T("Еквалайзер"), Modifier.padding(start = 10.dp).weight(1f), fontWeight = FontWeight.Bold, fontSize = 18.sp)
                if (!songMode) Switch(on, { Eq.setOn(it) })
            }
            // Main setting / this song only.
            Row(Modifier.padding(top = 12.dp).fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(Pal.chip).padding(3.dp)) {
                @Composable fun seg(label: String, sel: Boolean, enabled: Boolean, onClick: () -> Unit) =
                    Box(Modifier.weight(1f).clip(RoundedCornerShape(8.dp)).background(if (sel) Pal.accent else Color.Transparent)
                        .clickable(enabled = enabled, onClick = onClick).padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                        Text(label, color = if (sel) Pal.onAccent else if (enabled) Color.White else Dim, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                    }
                seg(T("Для всіх пісень"), !songMode, true) { perSong = false }
                seg(T("Для цієї пісні"), songMode, sid != null) { perSong = true }
            }
            if (songMode) Text(if (on) T("Ця пісня звучить зі своїм налаштуванням.") else T("Змініть будь-яку смугу — і ця пісня завжди звучатиме саме так."),
                Modifier.padding(top = 8.dp), color = Dim, fontSize = 13.sp)

            // Presets: built-in, then the user's own (× removes).
            LazyRow(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items(Eq.PRESETS) { (name, g) ->
                    FilterChip(on && preset == name, { store(g) }, { Text(T(name)) })
                }
                items(st.presets, key = { "my:" + it.first }) { (name, g) ->
                    FilterChip(on && mine == name, { store(g) }, { Text(name) }, trailingIcon = {
                        Icon(Icons.Rounded.Close, T("Видалити пресет"), Modifier.size(16.dp).clickable { Eq.deletePreset(name) })
                    })
                }
            }

            EqGraph(gains, on) { store(it) }

            naming?.let { n ->
                Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedTextField(n, { naming = it.take(30) }, Modifier.weight(1f), singleLine = true, placeholder = { Text(T("Назва пресета")) })
                    TextButton(onClick = { naming = null }) { Text(T("Скасувати")) }
                    TextButton(enabled = n.isNotBlank(), onClick = { Eq.savePreset(n.trim(), gains); naming = null }) { Text(T("Зберегти")) }
                }
            }
            Row(Modifier.padding(top = 6.dp).fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                if (naming == null && preset == null && mine == null && gains.any { kotlin.math.abs(it) > 0.05f })
                    TextButton(onClick = { naming = "" }) { Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text(T("Зберегти як пресет")) }
                if (songMode && on) TextButton(onClick = { Eq.clearSong(sid!!) }) { Text(T("Прибрати налаштування цієї пісні")) }
                else TextButton(onClick = { store(Eq.FLAT) }) { Icon(Icons.Rounded.Refresh, null); Spacer(Modifier.width(6.dp)); Text(T("Скинути")) }
            }
        }
    }
}

/** The sound curve with one handle per band; drag a column up/down, double tap = 0 dB. */
@Composable
private fun EqGraph(gains: List<Float>, on: Boolean, onChange: (List<Float>) -> Unit) {
    val accent = if (on) Pal.accent else Dim
    val current by rememberUpdatedState(gains)
    Column(Modifier.padding(top = 14.dp)) {
        Row {
            gains.forEach { v ->
                Text("%+.0f".format(v), Modifier.weight(1f), color = if (kotlin.math.abs(v) > 0.05f) accent else Dim, fontSize = 11.sp, textAlign = TextAlign.Center)
            }
        }
        Canvas(Modifier.fillMaxWidth().height(190.dp).padding(vertical = 6.dp)
            .pointerInput(Unit) {
                fun band(x: Float) = (x / size.width * 10).toInt().coerceIn(0, 9)
                fun db(y: Float): Float { val pad = 10f; val half = size.height / 2f - pad; return (((size.height / 2f - y) / half) * 12f).coerceIn(-12f, 12f).let { Math.round(it).toFloat() } }
                var b = 0
                detectVerticalDragGestures(onDragStart = { b = band(it.x); onChange(current.toMutableList().also { g -> g[b] = db(it.y) }) }) { change, _ ->
                    change.consume(); val v = db(change.position.y)
                    if (current[b] != v) onChange(current.toMutableList().also { g -> g[b] = v })
                }
            }
            .pointerInput(Unit) {
                detectTapGestures(onDoubleTap = { o -> val b = (o.x / size.width * 10).toInt().coerceIn(0, 9); onChange(current.toMutableList().also { it[b] = 0f }) })
            }) {
            val w = size.width; val h = size.height; val pad = 10f
            fun y(v: Float) = h / 2f - v / 12f * (h / 2f - pad)
            listOf(12f, 6f, 0f, -6f, -12f).forEach { d ->
                drawLine(Color.White.copy(alpha = if (d == 0f) .28f else .1f), Offset(0f, y(d)), Offset(w, y(d)), strokeWidth = if (d == 0f) 2f else 1f)
            }
            val pts = buildList { add(Offset(0f, y(gains[0]))); gains.forEachIndexed { i, v -> add(Offset((i + 0.5f) / 10f * w, y(v))) }; add(Offset(w, y(gains[9]))) }
            val line = Path().apply {
                moveTo(pts[0].x, pts[0].y)
                for (i in 0 until pts.size - 1) {
                    val p0 = pts[maxOf(i - 1, 0)]; val p1 = pts[i]; val p2 = pts[i + 1]; val p3 = pts[minOf(i + 2, pts.size - 1)]
                    cubicTo(p1.x + (p2.x - p0.x) / 6f, p1.y + (p2.y - p0.y) / 6f, p2.x - (p3.x - p1.x) / 6f, p2.y - (p3.y - p1.y) / 6f, p2.x, p2.y)
                }
            }
            val area = Path().apply { addPath(line); lineTo(w, h / 2f); lineTo(0f, h / 2f); close() }
            drawPath(area, Brush.verticalGradient(listOf(accent.copy(alpha = .38f), accent.copy(alpha = .05f), accent.copy(alpha = .38f))))
            drawPath(line, accent, style = Stroke(width = 5f))
            gains.forEachIndexed { i, v ->
                val c = Offset((i + 0.5f) / 10f * w, y(v))
                drawLine(Color.White.copy(alpha = .06f), Offset(c.x, pad), Offset(c.x, h - pad), strokeWidth = 1f)
                drawCircle(Color.White, 11f, c); drawCircle(accent, 7f, c)
            }
        }
        Row {
            Eq.FREQS.forEach { f ->
                Text(if (f >= 1000) "${(f / 1000).let { if (it % 1 == 0f) it.toInt().toString() else it.toString() }}k" else f.toInt().toString(),
                    Modifier.weight(1f), color = Dim, fontSize = 11.sp, textAlign = TextAlign.Center)
            }
        }
        Text(T("Потягніть смугу вгору чи вниз, подвійний дотик — 0 дБ."), Modifier.padding(top = 6.dp), color = Dim, fontSize = 12.sp)
    }
}
