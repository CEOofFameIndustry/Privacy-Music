package com.example.privacymusic.ui.theme

import android.os.Build
import androidx.compose.animation.core.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.roundToInt
import kotlin.math.sin

// ---------- how everything moves ----------
/**
 * A pull that grows from nothing: from rest a thing sets off softly, and it comes to its place softly. Caught on its way, or
 * let go by a finger, it goes on at the speed it has. (A spring pulls with all its force at once: a quarter of the way is
 * gone in three frames, and that looks like a jerk.) [a] is how quickly the pull grows, [p] how quickly it all dies down,
 * [q] how quickly it swings; with [q] = 0 it does not swing, and [a] = [p].
 */
private class Pull(private val a: Float, private val p: Float = a, private val q: Float = 0f) : FloatAnimationSpec {
    /** How far from its place it still is after [t] seconds, and how fast it goes; it began [e] away at the speed [v]. */
    private inline fun <R> at(t: Float, e: Float, v: Float, then: (Float, Float) -> R): R {
        if (q == 0f) {
            val b = v + a * e; val c = a * b - a * a * e / 2; val d = exp(-a * t); val x = e + b * t + c * t * t
            return then(d * x, d * (b + 2 * c * t - a * x))
        }
        val k = p * p + q * q; val c1 = (2 * p * v + k * e) / ((a - p) * (a - p) + q * q); val c2 = e - c1; val c3 = (v + a * c1 + p * c2) / q
        val d1 = c1 * exp(-a * t); val d = exp(-p * t); val cos = cos(q * t); val sin = sin(q * t)
        return then(d1 + d * (c2 * cos + c3 * sin), -a * d1 + d * ((q * c3 - p * c2) * cos - (p * c3 + q * c2) * sin))
    }
    override fun getDurationNanos(initialValue: Float, targetValue: Float, initialVelocity: Float): Long =
        if (initialValue == targetValue && initialVelocity == 0f) 0L else ((if (q == 0f) 13f / a else 8f / p) * 1e9f).toLong()
    override fun getValueFromNanos(playTimeNanos: Long, initialValue: Float, targetValue: Float, initialVelocity: Float): Float =
        if (playTimeNanos >= getDurationNanos(initialValue, targetValue, initialVelocity)) targetValue else at(playTimeNanos / 1e9f, initialValue - targetValue, initialVelocity) { x, _ -> targetValue + x }
    override fun getVelocityFromNanos(playTimeNanos: Long, initialValue: Float, targetValue: Float, initialVelocity: Float): Float =
        if (playTimeNanos >= getDurationNanos(initialValue, targetValue, initialVelocity)) 0f else at(playTimeNanos / 1e9f, initialValue - targetValue, initialVelocity) { _, v -> v }
}
private data class Moves<T>(private val pull: Pull) : FiniteAnimationSpec<T> {
    override fun <V : AnimationVector> vectorize(converter: TwoWayConverter<T, V>): VectorizedFiniteAnimationSpec<V> = VectorizedFloatAnimationSpec(pull)
}
private val Near = Pull(22f); private val Far = Pull(18f); private val Swing = Pull(24f, 11f, 22f)
/** Settles softly, without swinging: pages, panels, sizes. */
fun <T> glide(): FiniteAnimationSpec<T> = Moves(Near)
/** The same over a long way: the player that rises from the dock. */
fun <T> glideFar(): FiniteAnimationSpec<T> = Moves(Far)
/** Swings a little past its place: buttons, hearts, things that pop up. */
fun <T> bounce(): FiniteAnimationSpec<T> = Moves(Swing)
val SoftOut = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)
/** For what appears and fades: as gentle at its start as at its end. */
val Gentle = CubicBezierEasing(0.4f, 0f, 0.4f, 1f)

/** How much is seen of what is written on the plates while a page changes what it says; the plates themselves stay. */
val LocalInk = staticCompositionLocalOf<() -> Float> { { 1f } }
@Composable
fun Modifier.ink(): Modifier { val ink = LocalInk.current; return graphicsLayer { alpha = ink() } }

/** Gives in under the finger and springs back. */
fun Modifier.gives(source: InteractionSource, to: Float = 0.95f): Modifier = composed {
    val pressed by source.collectIsPressedAsState()
    val k by animateFloatAsState(if (pressed) to else 1f, if (pressed) spring(stiffness = 900f) else bounce(), label = "press")
    graphicsLayer { scaleX = k; scaleY = k }
}
/** A click (and a long press) on something that gives in under the finger instead of rippling. */
fun Modifier.press(to: Float = 0.95f, enabled: Boolean = true, onLongClick: (() -> Unit)? = null, onClick: () -> Unit): Modifier = composed {
    val source = remember { MutableInteractionSource() }
    gives(source, to).then(if (onLongClick != null) Modifier.combinedClickable(source, null, enabled = enabled, onLongClick = onLongClick, onClick = onClick)
        else Modifier.clickable(source, null, enabled = enabled, role = Role.Button, onClick = onClick))
}

// ---------- glass ----------
/** What lies under the glass: the page draws itself into [layer] and the glass shows a blurred piece of it. */
class Glass(internal val layer: GraphicsLayer) { internal var origin by mutableStateOf(Offset.Zero) }
@Composable fun rememberGlass(): Glass { val layer = rememberGraphicsLayer(); return remember(layer) { Glass(layer) } }
val canBlur = Build.VERSION.SDK_INT >= 31

/** Put on what may be seen through the glass. */
fun Modifier.underGlass(glass: Glass): Modifier = if (!canBlur) this else
    onGloballyPositioned { glass.origin = it.positionInRoot() }.drawWithContent { glass.layer.record { this@drawWithContent.drawContent() }; drawLayer(glass.layer) }

/**
 * A sheet of glass over the page: what is under it shows through blurred. The blur works on a copy a quarter of the size
 * (sixteen times fewer pixels; blurred, nobody can tell). Before Android 12 there is no such effect: the sheet is solid.
 */
fun Modifier.glass(glass: Glass, shape: Shape): Modifier = composed {
    val blurred = rememberGraphicsLayer()
    var at by remember { mutableStateOf(Offset.Zero) }
    val tint = Pal.sheet.copy(alpha = if (canBlur) .64f else .97f)
    onGloballyPositioned { at = it.positionInRoot() }.drawBehind {
        if (size.minDimension < 1f) return@drawBehind
        val outline = shape.createOutline(size, layoutDirection, this)
        if (canBlur) {
            val k = .25f
            blurred.renderEffect = BlurEffect(22.dp.toPx() * k, 22.dp.toPx() * k, TileMode.Clamp)
            blurred.record(size = IntSize((size.width * k).roundToInt().coerceAtLeast(1), (size.height * k).roundToInt().coerceAtLeast(1))) {
                scale(k, k, Offset.Zero) { translate(glass.origin.x - at.x, glass.origin.y - at.y) { drawLayer(glass.layer) } }
            }
            clipPath(Path().apply { addOutline(outline) }) { scale(1 / k, 1 / k, Offset.Zero) { drawLayer(blurred) } }
        }
        drawOutline(outline, tint)
        drawOutline(outline, Brush.verticalGradient(listOf(Color.White.copy(alpha = .16f), Color.White.copy(alpha = .05f))), style = Stroke(1.dp.toPx()))
    }
}

/** A round button that gives in under the finger. */
@Composable
fun RoundButton(onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, color: Color = Color.Transparent, content: @Composable androidx.compose.foundation.layout.BoxScope.() -> Unit) {
    val source = remember { MutableInteractionSource() }
    androidx.compose.foundation.layout.Box(modifier.gives(source, .86f).then(if (color != Color.Transparent) Modifier.drawBehind { drawOutline(CircleShape.createOutline(size, layoutDirection, this), color) } else Modifier)
        .clickable(source, androidx.compose.material3.ripple(bounded = false, radius = 24.dp), enabled = enabled, role = Role.Button, onClick = onClick),
        contentAlignment = androidx.compose.ui.Alignment.Center) { content() }
}

/** What is inside fades out towards the top and the bottom instead of being cut off there. */
fun Modifier.softEdges(top: androidx.compose.ui.unit.Dp, bottom: androidx.compose.ui.unit.Dp): Modifier = graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
    drawContent()
    if (size.height < 1f) return@drawWithContent
    val a = top.toPx() / size.height; val b = 1f - bottom.toPx() / size.height
    if (a > 0f) drawRect(Brush.verticalGradient(0f to Color.Transparent, 1f to Color.Black, endY = top.toPx()), size = size.copy(height = top.toPx()), blendMode = BlendMode.DstIn)
    if (b < 1f) drawRect(Brush.verticalGradient(0f to Color.Black, 1f to Color.Transparent, startY = size.height * b, endY = size.height), Offset(0f, size.height * b), size.copy(height = bottom.toPx()), blendMode = BlendMode.DstIn)
}
/** The same for the left and right ends of a line that runs. */
fun Modifier.softSides(by: androidx.compose.ui.unit.Dp): Modifier = graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
    drawContent()
    val k = (by.toPx() / size.width.coerceAtLeast(1f)).coerceAtMost(.5f)
    drawRect(Brush.horizontalGradient(0f to Color.Transparent, k to Color.Black, 1f - k to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
}
