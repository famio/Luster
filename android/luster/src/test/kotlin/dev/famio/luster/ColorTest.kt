package dev.famio.luster

import org.junit.Assert.assertEquals
import org.junit.Test

class ColorTest {
    @Test
    fun aColourIsPackedAsTheBytesItWasMadeOf() {
        for (rgb in intArrayOf(0xE6331A, 0x0A84FF, 0x808080, 0x1C1C1E, 0x000000, 0xFFFFFF)) {
            val color = LusterColor((rgb shr 16) / 255f, (rgb shr 8 and 255) / 255f, (rgb and 255) / 255f)
            assertEquals(0xFF000000.toInt() or rgb, color.argb())
        }
    }

    @Test
    fun aChannelOutOfRangeIsHeldToIt() {
        assertEquals(0xFFFF0000.toInt(), LusterColor(2f, -1f, Float.NaN).argb())
    }
}
