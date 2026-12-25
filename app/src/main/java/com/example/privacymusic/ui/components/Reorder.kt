package com.example.privacymusic.ui.components

import com.example.privacymusic.i18n.T
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.gestures.verticalDrag
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import com.example.privacymusic.ui.theme.Dim
import com.example.privacymusic.ui.theme.Pal
import com.example.privacymusic.ui.theme.glide
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Rows of a lazy list that can be dragged to another place by their handle: the one in the hand follows the finger, the
 * others step aside, and near an edge the list goes on by itself. Rows are known by the keys they have in the list.
 */
@Stable
class Reorder internal constructor(private val list: LazyListState, private val scope: CoroutineScope, private val touch: HapticFeedback, private val edge: Float) {
    internal var keys: () -> List<Any> = { emptyList() }
    internal var move: (Int, Int) -> Unit = { _, _ -> }
    internal var dropped: (Int, Int) -> Unit = { _, _ -> }
    var held by mutableStateOf<Any?>(null); private set
    internal var shift by mutableFloatStateOf(0f); private set
    private var from = 0
    private var pull = 0f
    private var home: Job? = null
    /** The layout a move was made on: until the list is laid out again its places are out of date. */
    private var stale: LazyListLayoutInfo? = null

    internal fun take(key: Any) {
        home?.cancel(); finish()
        from = keys().indexOf(key).takeIf { it >= 0 } ?: return
        held = key; shift = 0f; pull = 0f; stale = null
        touch.performHapticFeedback(HapticFeedbackType.LongPress)
        home = scope.launch { while (true) { withFrameNanos { }; if (pull != 0f) { shift += list.scrollBy(pull); settle() } } }
    }
    internal fun drag(by: Float) {
        val key = held ?: return
        shift += by; settle()
        val seen = list.layoutInfo; val me = seen.visibleItemsInfo.firstOrNull { it.key == key } ?: return
        val top = me.offset + shift - seen.viewportStartOffset; val bottom = seen.viewportEndOffset - seen.afterContentPadding - (me.offset + shift + me.size)
        pull = when { top < edge -> (top - edge) * .16f; bottom < edge -> (edge - bottom) * .16f; else -> 0f }.coerceIn(-22f, 22f)
    }
    internal fun release() {
        if (held == null) return
        home?.cancel(); pull = 0f
        home = scope.launch { animate(shift, 0f, animationSpec = glide(.5f)) { v, _ -> shift = v }; finish() }
    }
    private fun finish() {
        val key = held ?: return
        held = null; shift = 0f
        val to = keys().indexOf(key)
        if (to >= 0 && to != from) dropped(from, to)
    }
    private fun settle() {
        val key = held ?: return; val seen = list.layoutInfo
        if (seen === stale) return
        val me = seen.visibleItemsInfo.firstOrNull { it.key == key } ?: return
        val mid = me.offset + shift + me.size / 2f
        val over = seen.visibleItemsInfo.firstOrNull { it.key != key && mid >= it.offset && mid < it.offset + it.size } ?: return
        val all = keys(); val a = all.indexOf(key); val b = all.indexOf(over.key)
        if (a < 0 || b < 0) return
        // Not at the very edge of the neighbour, or a trembling finger would swap them back and forth.
        val deep = (mid - over.offset) / over.size
        if (if (b > a) deep < .25f else deep > .75f) return
        // The list holds on to its first row: moved away, it would take the whole list along.
        if (me.index == list.firstVisibleItemIndex || over.index == list.firstVisibleItemIndex) list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        shift += if (b > a) (me.offset - (over.offset + over.size - me.size)).toFloat() else (me.offset - over.offset).toFloat()
        stale = seen; move(a, b)
        touch.performHapticFeedback(HapticFeedbackType.TextHandleMove)
    }
}

/** [keys]: the rows as they stand now; [move]: put one in another place (shown at once); [dropped]: the finger is up, the row went from … to …. */
@Composable
fun rememberReorder(list: LazyListState, keys: () -> List<Any>, move: (Int, Int) -> Unit, dropped: (Int, Int) -> Unit = { _, _ -> }): Reorder {
    val scope = rememberCoroutineScope(); val touch = LocalHapticFeedback.current; val edge = with(LocalDensity.current) { 56.dp.toPx() }
    return remember(list) { Reorder(list, scope, touch, edge) }.also { it.keys = keys; it.move = move; it.dropped = dropped }
}

/** Put on the row: it rises when it is taken. */
@Composable
fun LazyItemScope.movable(r: Reorder, key: Any, inset: androidx.compose.ui.unit.Dp = 0.dp): Modifier {
    val taken = r.held == key
    val up by animateFloatAsState(if (taken) 1f else 0f, glide(), label = "taken")
    return (if (taken) Modifier.zIndex(1f) else Modifier.animateItem()).padding(horizontal = inset)
        .graphicsLayer { if (r.held == key) translationY = r.shift; val k = 1f + .025f * up; scaleX = k; scaleY = k; shadowElevation = 14.dp.toPx() * up; shape = RoundedCornerShape(16.dp); clip = up > 0f }
        .then(if (taken) Modifier.background(Pal.sheet) else Modifier)
}

/** ≡ — the row is dragged by it. */
@Composable
fun DragMark(r: Reorder, key: Any, modifier: Modifier = Modifier) {
    val now by rememberUpdatedState(key)
    Box(modifier.width(46.dp).pointerInput(r) {
        awaitEachGesture {
            val down = awaitFirstDown(); down.consume(); r.take(now)
            verticalDrag(down.id) { r.drag(it.positionChange().y); it.consume() }
            r.release()
        }
    }, contentAlignment = Alignment.Center) { Icon(Icons.Rounded.DragHandle, T("Перетягнути"), Modifier.size(23.dp), tint = Dim) }
}
