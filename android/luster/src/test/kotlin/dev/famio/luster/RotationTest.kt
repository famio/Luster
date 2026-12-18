package dev.famio.luster

import kotlin.math.abs
import org.junit.Assert.assertTrue
import org.junit.Test

class RotationTest {
    private fun column(m: FloatArray, c: Int) = floatArrayOf(m[c * 4], m[c * 4 + 1], m[c * 4 + 2])

    private fun near(a: FloatArray, b: FloatArray) = a.indices.all { abs(a[it] - b[it]) < 1e-5f }

    /** A flip turns the badge over about its own x, wherever the pose has turned it. */
    @Test
    fun aFlipTurnsTheBadgeAboutItsOwnHorizontalAxis() {
        val pose = rotation(0.12f, 1.3f)
        for (flip in floatArrayOf(0.4f, 1.6f, 3.1f)) {
            val turned = rotation(0.12f, 1.3f, flip)
            assertTrue(near(column(turned, 0), column(pose, 0)))
            assertTrue(!near(column(turned, 2), column(pose, 2)))
            // With no spin, a flip is a tilt.
            assertTrue(near(rotation(0.12f, 0f, flip), rotation(0.12f + flip, 0f)))
        }
    }
}
