package com.example.privacymusic.ui.components

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.BasicAlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import com.example.privacymusic.ui.theme.LocalGlass
import com.example.privacymusic.ui.theme.glass
import com.example.privacymusic.ui.theme.title

/** Every question of the app: a deep sheet of glass in the middle of the screen (the parts are those of Material's dialog). */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun AlertDialog(onDismissRequest: () -> Unit, confirmButton: @Composable () -> Unit, modifier: Modifier = Modifier, dismissButton: @Composable (() -> Unit)? = null, title: @Composable (() -> Unit)? = null,
    text: @Composable (() -> Unit)? = null, properties: DialogProperties = DialogProperties()) {
    val shape = RoundedCornerShape(30.dp)
    BasicAlertDialog(onDismissRequest, modifier, properties) {
        CompositionLocalProvider(LocalContentColor provides Color.White) {
            Column(Modifier.glass(LocalGlass.current, shape, tint = .74f, blur = 30.dp).clip(shape).padding(start = 24.dp, end = 24.dp, top = 24.dp, bottom = 16.dp)) {
                if (title != null) Box(Modifier.padding(bottom = 14.dp)) { ProvideTextStyle(title(22), title) }
                if (text != null) Box(Modifier.weight(1f, fill = false).padding(bottom = 18.dp)) { ProvideTextStyle(MaterialTheme.typography.bodyMedium, text) }
                FlowRow(Modifier.align(Alignment.End), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) { dismissButton?.invoke(); confirmButton() }
            }
        }
    }
}
