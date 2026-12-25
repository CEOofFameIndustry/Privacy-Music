package com.example.privacymusic.ui.theme

import android.os.Build
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.example.privacymusic.data.Settings
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

// ---------- two springs: everything that moves uses one of them ----------
/** Settles softly, without swinging: pages, panels, sizes. */
fun <T> glide(threshold: T? = null): FiniteAnimationSpec<T> = spring(dampingRatio = 0.86f, stiffness = 340f, visibilityThreshold = threshold)
/** Swings a little past its place: buttons, hearts, things that pop up. */
fun <T> bounce(): FiniteAnimationSpec<T> = spring(dampingRatio = 0.55f, stiffness = 480f)
val SoftOut = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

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
/** What lies under the glass: the page draws itself into [layer]; the glass shows a blurred piece of it, and its rim bends one. */
class Glass(internal val layer: GraphicsLayer) { internal var origin by mutableStateOf(Offset.Zero) }
@Composable fun rememberGlass(): Glass { val layer = rememberGraphicsLayer(); return remember(layer) { Glass(layer) } }
/** The page as it is seen through whatever lies over it (menus and dialogs too, though they are windows of their own). */
val LocalGlass = staticCompositionLocalOf<Glass?> { null }
/** A page whose list runs under its own buttons: what those see through themselves. */
val LocalPageGlass = compositionLocalOf<Glass?> { null }
val canBlur = Build.VERSION.SDK_INT >= 31
/** Switched on in Appearance: clear glass that bends what lies at its rim. Off: matte. */
val liquid: Boolean get() = canBlur && Settings.themeGlass.value

/** Put on what may be seen through the glass. */
fun Modifier.underGlass(glass: Glass): Modifier = if (!canBlur) this else
    onGloballyPositioned { glass.origin = it.positionOnScreen() }.drawWithContent { glass.layer.record { this@drawWithContent.drawContent() }; drawLayer(glass.layer) }

/** The light under a finger that touches the glass. */
class Touch { internal var at by mutableStateOf(Offset.Zero); internal val on = Animatable(0f) }
@Composable
fun rememberTouch(): Touch = remember { Touch() }
/** Follows the finger over the glass without taking the touches from what lies on it. */
fun Modifier.touched(touch: Touch): Modifier = composed {
    val scope = rememberCoroutineScope()
    if (!liquid) this else pointerInput(touch) {
        awaitEachGesture {
            touch.at = awaitFirstDown(false, PointerEventPass.Initial).position
            scope.launch { touch.on.animateTo(1f, tween(140)) }
            do { val e = awaitPointerEvent(PointerEventPass.Initial); e.changes.firstOrNull()?.let { touch.at = it.position } } while (e.changes.any { it.pressed })
            scope.launch { touch.on.animateTo(0f, tween(420)) }
        }
    }
}

/**
 * A sheet of clear glass over the page: what is under it shows through blurred, and at the rim the picture of what lies
 * around is thrown in, squeezed and a little split into colours, the way a thick curved edge does it. [tint]: how much of
 * the sheet's own colour is in it. The blur works on a copy a quarter of the size (sixteen times fewer pixels; blurred,
 * nobody can tell). Before Android 13 the rim only shines; before Android 12, or with no page to look at, the sheet is solid.
 */
fun Modifier.glass(glass: Glass?, shape: Shape, tint: Float = .56f, blur: Dp = 18.dp, touch: Touch? = null): Modifier = composed {
    val blurred = rememberGraphicsLayer(); val rim = rememberGraphicsLayer()
    val lens = remember { if (Build.VERSION.SDK_INT >= 33) Lens() else null }
    var place by remember { mutableStateOf<LayoutCoordinates?>(null, neverEqualPolicy()) }
    val clear = liquid
    onGloballyPositioned { place = it }.drawBehind {
        if (size.minDimension < 1f) return@drawBehind
        val outline = shape.createOutline(size, layoutDirection, this)
        val here = place?.takeIf { it.isAttached }
        if (!canBlur || glass == null || here == null) { drawOutline(outline, Pal.sheet.copy(alpha = .97f)); rimOf(outline); return@drawBehind }
        val by = glass.origin - here.positionOnScreen()
        val k = .25f; val r = (if (clear) blur else 22.dp).toPx() * k
        blurred.renderEffect = BlurEffect(r, r, TileMode.Clamp)
        blurred.colorFilter = if (clear) Vivid else null
        blurred.record(size = IntSize((size.width * k).roundToInt().coerceAtLeast(1), (size.height * k).roundToInt().coerceAtLeast(1))) {
            drawRect(Pal.bg); scale(k, k, Offset.Zero) { translate(by.x, by.y) { drawLayer(glass.layer) } }
        }
        val path = Path().apply { addOutline(outline) }
        clipPath(path) {
            scale(1 / k, 1 / k, Offset.Zero) { drawLayer(blurred) }
            drawRect(Pal.sheet.copy(alpha = if (clear) tint else .64f.coerceAtLeast(tint)))
            if (clear) {
                drawRect(Brush.verticalGradient(0f to Color.White.copy(alpha = .10f), .45f to Color.White.copy(alpha = .02f), 1f to Color.White.copy(alpha = .045f)))
                val t = touch?.on?.value ?: 0f
                if (t > 0f) { val d = 130.dp.toPx(); drawRect(Brush.radialGradient(listOf(Color.White.copy(alpha = .20f * t), Color.Transparent), touch!!.at, d)) }
            }
        }
        if (clear && lens != null) {
            val pad = (Lens.REACH * density).roundToInt()
            rim.record(size = IntSize(size.width.roundToInt() + 2 * pad, size.height.roundToInt() + 2 * pad)) { translate(pad + by.x, pad + by.y) { drawLayer(glass.layer) } }
            rim.renderEffect = lens.over(size, pad.toFloat(), (outline as? Outline.Rounded)?.roundRect, density)
            translate(-pad.toFloat(), -pad.toFloat()) { drawLayer(rim) }
        } else rimOf(outline)
    }
}
private val Vivid = ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(1.7f) })

/** The light a rim catches: from above on the left, its echo on the other side. */
internal fun DrawScope.rimOf(outline: Outline, k: Float = 1f, width: Dp = 1.dp) {
    val brush = if (!liquid) Brush.verticalGradient(listOf(Color.White.copy(alpha = .16f * k), Color.White.copy(alpha = .05f * k)))
        else Brush.linearGradient(0f to Color.White.copy(alpha = .46f * k), .34f to Color.White.copy(alpha = .12f * k), .7f to Color.White.copy(alpha = .06f * k), 1f to Color.White.copy(alpha = .26f * k), start = Offset.Zero, end = Offset(size.width.coerceAtMost(size.height * 3f), size.height))
    drawOutline(outline, brush, style = Stroke(width.toPx()))
}

/** The rim of the glass, worked out on the graphics card (Android 13 and later). */
@androidx.annotation.RequiresApi(33)
private class Lens {
    private val shader = android.graphics.RuntimeShader(TEXT)
    private var key: Any? = null
    private var effect: RenderEffect? = null
    fun over(size: Size, pad: Float, round: androidx.compose.ui.geometry.RoundRect?, density: Float): RenderEffect {
        val corners = round?.let { floatArrayOf(it.topLeftCornerRadius.x, it.topRightCornerRadius.x, it.bottomRightCornerRadius.x, it.bottomLeftCornerRadius.x) } ?: FloatArray(4)
        val now = listOf(size, pad, corners.toList(), density)
        effect?.let { if (key == now) return it }
        shader.setFloatUniform("size", size.width, size.height); shader.setFloatUniform("pad", pad); shader.setFloatUniform("corners", corners); shader.setFloatUniform("px", density)
        return android.graphics.RenderEffect.createRuntimeShaderEffect(shader, "page").asComposeRenderEffect().also { key = now; effect = it }
    }
    companion object {
        /** So far outside of the sheet the rim looks (dp). */
        const val REACH = 30f
        private const val TEXT = """
uniform shader page; uniform float2 size; uniform float pad; uniform float4 corners; uniform float px;
float box(float2 p, float2 h, float r) { float2 q = abs(p) - h + r; return min(max(q.x, q.y), 0.) + length(max(q, float2(0.))) - r; }
half4 main(float2 xy) {
    float2 mid = size * .5; float2 p = xy - pad - mid;
    float r = min(p.y < 0. ? (p.x < 0. ? corners.x : corners.y) : (p.x < 0. ? corners.w : corners.z), min(mid.x, mid.y));
    float d = box(p, mid, r); float deep = -d; float rim = 13. * px;
    if (d > .5 || deep > rim) { return half4(0.); }
    float2 q = abs(p) - mid + r; float2 side = float2(p.x < 0. ? -1. : 1., p.y < 0. ? -1. : 1.);
    float2 n = (q.x > 0. && q.y > 0.) ? normalize(q) * side : (q.x > q.y ? float2(side.x, 0.) : float2(0., side.y));
    float t = clamp(deep / rim, 0., 1.);
    // The curve of the rim: steep at the edge, flat where the sheet begins.
    float far = 27. * px * (1. - sqrt(1. - t * t));
    float2 edge = xy + n * (deep + 1.5 * px);
    float3 bent = float3(0.);
    for (int i = 0; i < 4; i++) {
        float k = far * (.82 + .06 * float(i));
        bent += float3(page.eval(edge + n * k * .92).r, page.eval(edge + n * k).g, page.eval(edge + n * k * 1.08).b);
    }
    bent *= .25;
    float thin = (1. - smoothstep(.35, 1., t)) * .66;
    float2 up = normalize(float2(-.55, -.84));
    float lit = pow(max(dot(n, up), 0.), 1.7) * .95 + pow(max(dot(n, -up), 0.), 2.6) * .5 + .13;
    float line = exp(-pow(max(deep - .6 * px, 0.) / (.75 * px), 2.));
    float shine = clamp(line * lit * .62 + exp(-deep / (4.2 * px)) * lit * .09, 0., 1.);
    float a = 1. - (1. - thin) * (1. - shine);
    float3 c = bent * thin * (1. - shine) + float3(shine);
    return half4(half3(c), half(a)) * half(clamp(.5 - d, 0., 1.));
}"""
    }
}

/**
 * A drop of the same glass for what lies in a page (buttons, chips, cards): light falls into it from above and runs along
 * its rim. [color]: a coloured one. [lit]: how bright a clear one is.
 */
fun Modifier.drop(shape: Shape, lit: Float = 1f, color: Color? = null): Modifier = clip(shape).drawBehind { dropOf(shape.createOutline(size, layoutDirection, this), lit, color) }
internal fun DrawScope.dropOf(outline: Outline, lit: Float = 1f, color: Color? = null) {
    if (color != null) drawOutline(outline, color)
    if (!liquid) { if (color == null) drawOutline(outline, Color.White.copy(alpha = .11f * lit)); return }
    if (color == null) drawOutline(outline, Brush.verticalGradient(listOf(Color.White.copy(alpha = (.165f * lit).coerceAtMost(1f)), Color.White.copy(alpha = (.085f * lit).coerceAtMost(1f)))))
    else drawOutline(outline, Brush.verticalGradient(0f to Color.White.copy(alpha = .24f), .6f to Color.Transparent))
    // Half of the line lies outside and is cut off.
    rimOf(outline, if (color == null) .5f + .5f * lit.coerceAtMost(1f) else 1f, 1.8.dp)
}
/** The groove a drop lies in: sunk into the page, its lower edge catches a little light. */
fun Modifier.groove(shape: Shape): Modifier = clip(shape).drawBehind {
    if (!liquid) { drawRect(Color.White.copy(alpha = .12f)); return@drawBehind }
    drawRect(Color.White.copy(alpha = .07f)); drawRect(Brush.verticalGradient(0f to Color.Black.copy(alpha = .26f), .5f to Color.Black.copy(alpha = .15f), 1f to Color.Black.copy(alpha = .12f)))
    drawOutline(shape.createOutline(size, layoutDirection, this), Brush.verticalGradient(0f to Color.Black.copy(alpha = .2f), .6f to Color.White.copy(alpha = .03f), 1f to Color.White.copy(alpha = .16f)), style = Stroke(1.6.dp.toPx()))
}
/** The two edges of a drop on its way to ([left], [right]), part [index] of a row: the one in front hurries, the other is drawn after it. */
@Composable
fun flowing(left: Float, right: Float, index: Int): Pair<State<Float>, State<Float>> {
    val last = remember { intArrayOf(index) }
    val ahead = remember(index) { (index >= last[0]).also { last[0] = index } }
    val quick = spring<Float>(.82f, 560f); val slow = spring<Float>(.84f, 230f)
    return if (!liquid) animateFloatAsState(left, glide(), label = "left") to animateFloatAsState(right, glide(), label = "right")
        else animateFloatAsState(left, if (ahead) slow else quick, label = "left") to animateFloatAsState(right, if (ahead) quick else slow, label = "right")
}
/** Over the page's own list if there is one to look through, else a drop. */
@Composable
fun Modifier.floating(shape: Shape): Modifier { val g = LocalPageGlass.current; return if (g != null && canBlur) glass(g, shape, .48f, 10.dp).clip(shape) else drop(shape, 1.1f) }

/** A round button that gives in under the finger. */
@Composable
fun RoundButton(onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, color: Color = Color.Transparent, glass: Boolean = false, content: @Composable androidx.compose.foundation.layout.BoxScope.() -> Unit) {
    val source = remember { MutableInteractionSource() }
    androidx.compose.foundation.layout.Box(modifier.gives(source, .86f).then(when {
        glass -> Modifier.floating(CircleShape)
        color == Color.Transparent -> Modifier
        // A veil of white is a clear drop, anything else a coloured one.
        else -> Modifier.drawBehind { val o = CircleShape.createOutline(size, layoutDirection, this); clipPath(Path().apply { addOutline(o) }) { if (color.alpha < .3f) dropOf(o, color.alpha / .11f) else dropOf(o, 1f, color) } }
    }).clickable(source, androidx.compose.material3.ripple(bounded = false, radius = 24.dp), enabled = enabled, role = Role.Button, onClick = onClick),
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
