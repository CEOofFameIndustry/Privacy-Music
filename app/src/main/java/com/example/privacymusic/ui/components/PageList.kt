package com.example.privacymusic.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.example.privacymusic.ui.dockPadding

/** The list of a page under its title. What has been scrolled away melts under the title instead of being cut off by it. */
@Composable
fun PageList(state: LazyListState = rememberLazyListState(), sides: Dp = 0.dp, gap: Dp = 0.dp, content: LazyListScope.() -> Unit) {
    // 0 at the very top, 1 once a row has gone up.
    fun gone(px: Float) = if (state.firstVisibleItemIndex > 0) 1f else (state.firstVisibleItemScrollOffset / px).coerceIn(0f, 1f)
    LazyColumn(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = if (gone(1f) > 0f) CompositingStrategy.Offscreen else CompositingStrategy.Auto }.drawWithContent {
        drawContent()
        val h = 22.dp.toPx(); val k = gone(h)
        if (k > 0f) drawRect(Brush.verticalGradient(0f to Color.Black.copy(alpha = 1f - k), 1f to Color.Black, endY = h), size = size.copy(height = h), blendMode = BlendMode.DstIn)
    }, state = state, contentPadding = dockPadding(sides), verticalArrangement = Arrangement.spacedBy(gap), content = content)
}
