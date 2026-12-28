package dev.famio.luster

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class GrayscaleTest {
    /** Red, green, blue and alpha as [amount] leaves them. */
    private fun filtered(amount: Float, vararg color: Float): FloatArray {
        val m = grayscaleMatrix(amount)!!
        return FloatArray(4) { row ->
            (0 until 4).sumOf { (m[row * 5 + it] * color[it]).toDouble() }.toFloat() + m[row * 5 + 4]
        }
    }

    @Test
    fun noneIsTakenOutAtZeroBelowItOrForNoNumber() {
        for (amount in floatArrayOf(0f, -1f, Float.NaN)) assertNull(grayscaleMatrix(amount))
    }

    @Test
    fun theColourGoesByItsLumaAndTheAlphaStays() {
        val luma = 117.65f
        assertArrayEquals(floatArrayOf(luma, luma, luma, 128f), filtered(1f, 200f, 100f, 50f, 128f), 0.01f)
        assertArrayEquals(
            floatArrayOf((200 + luma) / 2, (100 + luma) / 2, (50 + luma) / 2, 255f),
            filtered(0.5f, 200f, 100f, 50f, 255f), 0.01f)
    }

    @Test
    fun moreThanAllIsAll() {
        assertArrayEquals(grayscaleMatrix(1f)!!, grayscaleMatrix(2f)!!, 0f)
    }

    @Test
    fun greyStaysAsItIs() {
        assertEquals(90f, filtered(0.7f, 90f, 90f, 90f, 255f)[0], 0.01f)
    }
}
