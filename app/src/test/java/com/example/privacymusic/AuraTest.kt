package com.example.privacymusic

import com.example.privacymusic.ui.theme.Aura
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.pow

/** The light taken from a cover: accents must read on the dark interface, grey covers have none, black gives no holes. */
class AuraTest {
    private fun lum(c: Int): Double {
        fun f(s: Int): Double { val v = (c shr s and 255) / 255.0; return if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4) }
        return 0.2126 * f(16) + 0.7152 * f(8) + 0.0722 * f(0)
    }
    private fun contrast(a: Int, b: Int): Double { val x = lum(a) + 0.05; val y = lum(b) + 0.05; return maxOf(x, y) / minOf(x, y) }
    private fun flat(c: Int) = IntArray(48 * 48) { c or (255 shl 24) }

    @Test fun accentsReadOnDark() {
        for (c in listOf(0xC8141E, 0x1E3CC8, 0xFADC28, 0x14783C, 0x781EA0, 0xF08214)) {
            val a = Aura.accent(flat(c)); assertNotNull("%06x".format(c), a)
            assertTrue("%06x -> %06x".format(c, a!! and 0xffffff), contrast(a, 0x0b0b10) > 7.0)
        }
    }
    @Test fun greyCoversHaveNoAccent() = assertNull(Aura.accent(IntArray(48 * 48) { val v = (it % 48 * 5) xor (it / 48 * 5) and 255; (255 shl 24) or (v shl 16) or (v shl 8) or v }))
    @Test fun softLightHasNoGlareOrHoles() {
        for (v in listOf(0x000000, 0xffffff)) {
            val p = Aura.softPixels(flat(v)); val mid = p[80 * 160 + 80] and 255
            assertTrue("$mid", mid in 8..200)
        }
    }
}
