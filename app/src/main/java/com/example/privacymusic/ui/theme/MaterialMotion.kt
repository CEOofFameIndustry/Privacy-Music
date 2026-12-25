// Material 3 1.4 has the way its parts move, but keeps it to itself; from 1.5 on it is open to all and the next line can go.
@file:Suppress("INVISIBLE_REFERENCE", "INVISIBLE_MEMBER")

package com.example.privacymusic.ui.theme

import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.tween
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable

/** Material's own parts (sheets, menus, the sign of a refresh) move like everything else in the app. */
private object Motion : MotionScheme {
    override fun <T> defaultSpatialSpec(): FiniteAnimationSpec<T> = glide()
    override fun <T> fastSpatialSpec(): FiniteAnimationSpec<T> = glide()
    override fun <T> slowSpatialSpec(): FiniteAnimationSpec<T> = glideFar()
    override fun <T> defaultEffectsSpec(): FiniteAnimationSpec<T> = tween(240, easing = Gentle)
    override fun <T> fastEffectsSpec(): FiniteAnimationSpec<T> = tween(210, easing = Gentle)
    override fun <T> slowEffectsSpec(): FiniteAnimationSpec<T> = tween(320, easing = Gentle)
}

@Composable
internal fun GentleMaterial(colors: ColorScheme, shapes: Shapes, type: Typography, content: @Composable () -> Unit) =
    MaterialTheme(colorScheme = colors, motionScheme = Motion, shapes = shapes, typography = type, content = content)
