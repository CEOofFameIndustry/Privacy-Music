package com.example.privacymusic

import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.VectorConverter
import com.example.privacymusic.ui.theme.bounce
import com.example.privacymusic.ui.theme.glide
import com.example.privacymusic.ui.theme.glideFar
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** The movements of the app: soft from rest, no jump where one is caught or ends. */
class MotionTest {
    private class Run(spec: FiniteAnimationSpec<Float>, private val from: Float, private val to: Float, private val speed: Float = 0f) {
        private val v = spec.vectorize(Float.VectorConverter)
        val ms = v.getDurationNanos(AnimationVector1D(from), AnimationVector1D(to), AnimationVector1D(speed)) / 1_000_000 + 1
        fun at(t: Long) = v.getValueFromNanos(t * 1_000_000, AnimationVector1D(from), AnimationVector1D(to), AnimationVector1D(speed)).value
        fun speed(t: Long) = v.getVelocityFromNanos(t * 1_000_000, AnimationVector1D(from), AnimationVector1D(to), AnimationVector1D(speed)).value
    }
    private val all = listOf(glide<Float>(), glideFar(), bounce())

    @Test fun setsOffSoftly() { for (s in all) { val r = Run(s, 0f, 1000f); assertEquals(0f, r.at(0), .01f); assertTrue("${r.at(16)}", r.at(16) in 0f..12f); assertTrue("${r.at(48)}", r.at(48) in 30f..200f) } }

    @Test fun arrives() { for (s in all) { val r = Run(s, 0f, 1000f); assertTrue("${r.ms}", r.ms in 400..900); assertTrue("${r.at(r.ms - 1)}", abs(r.at(r.ms - 1) - 1000f) < 1f); assertEquals(1000f, r.at(r.ms), 0f); assertEquals(0f, r.speed(r.ms), 0f) } }

    @Test fun glideDoesNotSwing() { var last = 0f; val r = Run(glide(), 0f, 1000f); for (t in 0..r.ms step 4) { assertTrue(r.at(t) >= last - .01f && r.at(t) <= 1000f); last = r.at(t) } }
    @Test fun bounceSwingsALittle() { val r = Run(bounce(), 0f, 1000f); val top = (0..r.ms step 4).maxOf { r.at(it) }; assertTrue("$top", top in 1050f..1160f) }

    /** The speed it tells is the speed it has. */
    @Test fun speedIsTrue() { for (s in all) { val r = Run(s, 0f, 1000f, 800f); for (t in 20..500L step 20) assertEquals((r.at(t + 1) - r.at(t - 1)) / .002f, r.speed(t), 60f) } }

    /** Turned back halfway it goes on from the same place at the same speed. */
    @Test fun caughtOnTheWay() { for (s in all) { val a = Run(s, 0f, 1000f); val x = a.at(120); val v = a.speed(120); val b = Run(s, x, 0f, v); assertEquals(x, b.at(0), .01f); assertEquals(v, b.speed(0), 5f); assertTrue(b.at(16) > x) } }
}
