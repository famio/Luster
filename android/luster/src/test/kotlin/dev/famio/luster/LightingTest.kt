package dev.famio.luster

import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class LightingTest {

    private val studio = LusterLighting(
        panels = listOf(LusterPanel(azimuth = 0.25f, shape = LusterPanelShape.ELLIPSE, falloffTop = 0.5f)),
        lamps = listOf(LusterLamp(elevation = 0.4f, distance = 3f, cone = 0.3f, followsCamera = true)),
        surround = listOf(LusterSurroundStop(-1f, LusterColor(0.1f, 0.2f, 0.3f))),
        surfaces = LusterSurfaces.MATTE,
        exposure = -1.5f,
        rotation = 0.1f,
    )

    @Test
    fun aLightingReadsBackAsItWasWritten() {
        assertEquals(studio, LusterLighting.parse(studio.toJson()))
    }

    @Test
    fun whatTheJsonLeavesOutTakesTheDefaults() {
        val read = LusterLighting.parse("""{"panels":[{}],"lamps":[{}]}""")
        assertEquals(LusterLighting(panels = listOf(LusterPanel()), lamps = listOf(LusterLamp())), read)
        assertNull(read.surround)
        assertNull(read.lamps[0].distance)
    }

    @Test
    fun theJsonIsWrittenAsTheOtherPlatformsWriteIt() {
        val json = org.json.JSONObject(LusterLighting(panels = listOf(LusterPanel(width = 0.1f))).toJson())
        assertEquals(1, json.getInt("version"))
        assertEquals("0.1", json.getJSONArray("panels").getJSONObject(0).get("width").toString())
        assertEquals("[1,1]", json.getJSONArray("panels").getJSONObject(0).getJSONArray("falloff").toString())
        assertEquals("polished", json.getString("surfaces"))
    }

    @Test
    fun aNumberThatIsNotFiniteIsWrittenAsJsonCanHoldIt() {
        val json = org.json.JSONObject(
            LusterLighting(exposure = Float.NaN, rotation = Float.POSITIVE_INFINITY,
                           panels = listOf(LusterPanel(color = LusterColor(Float.NaN, 0f, 0f)))).toJson())
        assertTrue(!json.has("exposure"))
        assertEquals(1e30, json.getDouble("rotation"), 1e20)
        assertEquals(1.0, json.getJSONArray("panels").getJSONObject(0).getJSONArray("color").getDouble(0), 0.0)
    }

    @Test
    fun aNewerLightingIsRefused() {
        try {
            LusterLighting.parse("""{"version":2}""")
            fail("read a newer lighting")
        } catch (e: LusterException.InvalidLighting) {
            assertTrue(e.reason.contains("version 2"))
        }
    }

    @Test
    fun whatIsNoLightingIsRefused() {
        for (json in listOf("{", """{"panels":[{"color":[1,2]}]}""")) {
            try {
                LusterLighting.parse(json)
                fail("read $json")
            } catch (_: LusterException.InvalidLighting) {
            }
        }
    }

    /** One stage's letting go does not take a panorama another is still waiting for. */
    @Test
    fun aPanoramaAskedForIsHeldBeforeItIsPainted() {
        val waiting = CompletableDeferred<Panorama>()
        val other = Environments.claim("test-other") { CompletableDeferred() }
        val asked = Environments.claim("test-asked") { waiting }
        other.leave()
        assertTrue("test-asked" in Environments.keys)
        assertTrue("test-other" !in Environments.keys)
        asked.leave()
        // Only passed through, never shown: let go at once.
        assertTrue("test-asked" !in Environments.keys)
    }

    @Test
    fun aPanoramaAskedForAgainIsShared() {
        var painted = 0
        val paint = { painted += 1; CompletableDeferred<Panorama>() }
        val a = Environments.claim("test-shared", paint)
        val b = Environments.claim("test-shared", paint)
        assertEquals(1, painted)
        a.leave()
        assertTrue("test-shared" in Environments.keys)
        b.leave()
    }

    /** Each level is a buffer of its own, its faces in the engine's order. */
    @Test
    fun aCubemapComesApartIntoItsLevels() {
        // Every byte says which level and face it is of.
        val bytes = java.io.ByteArrayOutputStream()
        for (level in 0..2) for (face in 0 until 6) {
            repeat((4 shr level) * (4 shr level) * 6) { bytes.write(level * 8 + face) }
        }
        val faces = Faces.of(dev.famio.luster.core.Cubemap(4u, 3u, bytes.toByteArray()))
        assertEquals(3, faces.levels.size)
        faces.levels.forEachIndexed { level, texels ->
            val view = texels.duplicate()
            for (face in 0 until 6) repeat((4 shr level) * (4 shr level) * 6) {
                assertEquals((level * 8 + face).toByte(), view.get())
            }
            assertEquals(0, view.remaining())
        }
    }
}
