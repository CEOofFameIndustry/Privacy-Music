package com.example.privacymusic.ui.components

import com.example.privacymusic.ui.theme.drop
import com.example.privacymusic.i18n.T
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.example.privacymusic.data.Settings
import com.example.privacymusic.ui.theme.Dim
import com.example.privacymusic.ui.theme.Pal
import com.example.privacymusic.ui.theme.RoundButton
import com.example.privacymusic.ui.theme.title

/**
 * User-arranged page layouts: the order of a page's blocks and which are hidden, stored as a plain local setting
 * ("id1,-id2,id3", a leading "-" = hidden). Blocks that appear later (a new shelf) slot in at their default place.
 */
object Layouts {
    fun parse(s: String): List<Pair<String, Boolean>> =
        s.split(',').filter { it.isNotBlank() }.map { if (it.startsWith("-")) it.drop(1) to false else it to true }

    fun encode(l: List<Pair<String, Boolean>>): String = l.joinToString(",") { (id, on) -> (if (on) "" else "-") + clean(id) }

    /** Ids must survive the comma-separated format. */
    fun clean(id: String) = id.replace(",", " ")

    /** The saved arrangement applied to the blocks available right now. */
    fun arrange(saved: String, available: List<String>): List<Pair<String, Boolean>> {
        val ids = available.map(::clean)
        val result = parse(saved).filter { it.first in ids }.distinctBy { it.first }.toMutableList()
        val known = result.map { it.first }.toSet()
        ids.forEachIndexed { i, id -> if (id !in known) result.add(i.coerceAtMost(result.size), id to true) }
        return result
    }

    fun visible(saved: String, available: List<String>): List<String> = arrange(saved, available).filter { it.second }.map { it.first }
}

/** Default order of the bottom tabs per interface style. */
fun defaultTabs(): List<String> = if (Pal.minimal) listOf("home", "library", "search") else listOf("home", "search", "library")

/**
 * Full-page editor: drag ≡ to move a block, the eye shows / hides it. The bottom tabs can be reordered here too.
 * Everything is saved on the device only.
 */
@Composable
fun LayoutEditor(title: String, pref: Settings.Pref<String>, entries: List<Pair<String, String>>, onDone: () -> Unit) {
    val saved by pref.state.collectAsState()
    val labels = remember(entries) { entries.associate { Layouts.clean(it.first) to it.second } }
    val blocks = remember(entries) { Layouts.arrange(saved, entries.map { it.first }).toMutableStateList() }
    val tabLabels = mapOf("home" to T("Головна"), "search" to T("Пошук"), "library" to T("Медіатека"))
    val tabs = remember { Layouts.arrange(Settings.layoutTabs.value, defaultTabs()).toMutableStateList() }
    fun save() { pref.set(Layouts.encode(blocks)); Settings.layoutTabs.set(Layouts.encode(tabs)) }
    BackHandler { save(); onDone() }
    val list = rememberLazyListState()
    fun SnapshotStateList<Pair<String, Boolean>>.put(from: Int, to: Int) = add(to, removeAt(from))
    val order = rememberReorder(list, { blocks.map { "b:" + it.first } }, { a, b -> blocks.put(a, b) })
    val tabOrder = rememberReorder(list, { tabs.map { "t:" + it.first } }, { a, b -> tabs.put(a, b) })
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(Modifier.fillMaxWidth().height(68.dp).padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, Modifier.weight(1f), style = title(26), maxLines = 1, overflow = TextOverflow.Ellipsis)
            SmallButton(T("Скинути")) {
                blocks.clear(); blocks.addAll(Layouts.arrange("", entries.map { it.first }))
                tabs.clear(); tabs.addAll(Layouts.arrange("", defaultTabs()))
            }
            SmallButton(T("Готово"), main = true) { save(); onDone() }
        }
        PageList(list, sides = 12.dp) {
            item(key = "how") { Text(T("Перетягніть ≡, щоб змінити порядок. Око — показати або сховати блок. Зберігається лише на цьому пристрої."), Modifier.padding(start = 6.dp, end = 6.dp, bottom = 12.dp), color = Dim, fontSize = 13.sp) }
            items(blocks, key = { "b:" + it.first }) { (id, on) ->
                BlockRow(order, "b:$id", labels[id] ?: id, on) { val i = blocks.indexOfFirst { it.first == id }; blocks[i] = id to !on }
            }
            item(key = "tabs") { Text(T("Вкладки внизу"), Modifier.padding(start = 6.dp, top = 26.dp, bottom = 10.dp), style = title(19)) }
            items(tabs, key = { "t:" + it.first }) { (id, _) -> BlockRow(tabOrder, "t:$id", tabLabels[id] ?: id, true, null) }
        }
    }
}

@Composable
private fun LazyItemScope.BlockRow(order: Reorder, key: String, label: String, on: Boolean, onHide: (() -> Unit)?) {
    val lit by animateFloatAsState(if (on) 1f else .45f, label = "lit")
    Row(movable(order, key).fillMaxWidth().padding(vertical = 3.dp).height(56.dp).drop(RoundedCornerShape(18.dp)).padding(start = 4.dp, end = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        DragMark(order, key, Modifier.fillMaxHeight())
        Text(label, Modifier.weight(1f).padding(start = 6.dp).graphicsLayer { alpha = lit }, fontSize = 16.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (onHide != null) RoundButton(onHide, Modifier.size(46.dp)) { Icon(if (on) Icons.Rounded.Visibility else Icons.Rounded.VisibilityOff, if (on) T("Сховати") else T("Показати"), Modifier.size(22.dp), tint = if (on) Pal.accent else Dim) }
    }
}
