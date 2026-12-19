package dev.famio.luster

import dev.famio.luster.core.lightingJson
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * How a badge is lit: a studio of panels the badge reflects, lamps that
 * shine on it, the surround between them, and how its surfaces are
 * finished. Every platform reads and writes the same JSON ([toJson],
 * [fromJson]), so a studio built in one app looks the same in another.
 * Angles are radians.
 *
 * [SHOWCASE] and [OFF] are the engine's own; a copy of one, changed, is a
 * studio that starts from it. What a studio leaves out takes the engine's
 * default. At most 32 panels, 8 lamps and 8 surround stops are used; past
 * that, and any number out of its range, is kept to what the engine can
 * hold.
 */
data class LusterLighting(
    /** The lights the badge reflects, painted into its panorama. */
    val panels: List<LusterPanel> = emptyList(),
    /** The lights that shade it. */
    val lamps: List<LusterLamp> = emptyList(),
    /** What the panorama is where no panel is, floor to ceiling; null is the showcase's. */
    val surround: List<LusterSurroundStop>? = null,
    val surfaces: LusterSurfaces = LusterSurfaces.POLISHED,
    /** Stops of light over the whole studio, -5 to 5: +1 is twice as bright. */
    val exposure: Float = 0f,
    /**
     * Radians about the vertical, counterclockwise seen from above, panels
     * and lamps alike but for a lamp that follows the camera.
     */
    val rotation: Float = 0f,
) {
    /** The name of the engine's lighting this is, `showcase` or `off`; null for one's own. */
    val name: String?
        get() = when (this) {
            SHOWCASE -> "showcase"
            OFF -> "off"
            else -> null
        }

    /**
     * Its JSON, every field written, as every platform reads it. JSON has no
     * room for a number that is not finite: a NaN is left out, to take the
     * field's default, and an infinity is written as a number past any
     * range, for the engine to keep to its limit.
     */
    fun toJson(): String = JSONObject().apply {
        put("version", VERSION)
        put("panels", JSONArray(panels.map { it.json() }))
        put("lamps", JSONArray(lamps.map { it.json() }))
        surround?.let { stops -> put("surround", JSONArray(stops.map { it.json() })) }
        put("surfaces", surfaces.key)
        putFinite("exposure", exposure)
        putFinite("rotation", rotation)
    }.toString()

    /** What the engine is given: the name of one of its own, or the JSON. */
    internal val engine: String get() = name ?: toJson()

    companion object {
        /** The version of the JSON written, and the newest read. */
        internal const val VERSION = 1

        /**
         * A product photographer's studio: strip lights that sweep across the
         * enamel as a band of sheen when the badge turns, over a dim tent that
         * keeps plated lines their colour at any angle, and no lamps. The
         * enamel shows the colours the document paints.
         */
        val SHOWCASE: LusterLighting by lazy { engine("showcase") }

        /** For checking a badge's shape: lamps alone, no reflections, and nothing that shines. */
        val OFF: LusterLighting by lazy { engine("off") }

        /** The engine's lightings, in the order a picker shows them. */
        val presets: List<LusterLighting> get() = listOf(SHOWCASE, OFF)

        /** The engine's lighting by its name, `showcase` or `off`; null for any other. */
        fun named(name: String): LusterLighting? = when (name) {
            "showcase" -> SHOWCASE
            "off" -> OFF
            else -> null
        }

        /**
         * Reads a lighting's JSON as the engine does, kept to what it can hold.
         *
         * @throws LusterException.InvalidLighting for what is no lighting, or
         *     one of a newer version than this engine reads.
         */
        fun fromJson(json: String): LusterLighting = parse(read(json))

        private fun engine(name: String) = parse(read(name))

        private fun read(lighting: String): String = try {
            lightingJson(lighting)
        } catch (e: dev.famio.luster.core.LusterException) {
            throw e.translated()
        }

        /** Reads JSON with this side alone; the engine has kept it to its limits. */
        internal fun parse(json: String): LusterLighting = try {
            val o = JSONObject(json)
            val version = o.optInt("version", VERSION)
            if (version > VERSION) {
                throw LusterException.InvalidLighting("the lighting is version $version, newer than this engine reads")
            }
            LusterLighting(
                panels = o.objects("panels").map(LusterPanel::of),
                lamps = o.objects("lamps").map(LusterLamp::of),
                surround = if (o.has("surround")) o.objects("surround").map(LusterSurroundStop::of) else null,
                surfaces = LusterSurfaces.of(o.optString("surfaces")) ?: LusterSurfaces.POLISHED,
                exposure = o.float("exposure", 0f),
                rotation = o.float("rotation", 0f),
            )
        } catch (e: JSONException) {
            throw LusterException.InvalidLighting(e.message ?: "not JSON")
        }
    }
}

/** How the badge's surfaces are finished in a studio. */
enum class LusterSurfaces(internal val key: String) {
    /** Polished gold and glassy enamel, for a studio of panels: lamps alone leave its metal dark. */
    POLISHED("polished"),

    /** Rough everywhere, nothing that shines, for a studio of lamps: panels alone hardly light it. */
    MATTE("matte");

    internal companion object {
        fun of(key: String) = entries.firstOrNull { it.key == key }
    }
}

/** The shape of a panel: an ellipse, or a rectangle with its corners rounded a lot or a little. */
enum class LusterPanelShape(internal val key: String) {
    ELLIPSE("ellipse"),
    ROUNDED("rounded"),
    RECTANGLE("rectangle");

    internal companion object {
        fun of(key: String) = entries.firstOrNull { it.key == key }
    }
}

/**
 * A light the badge reflects, painted into the panorama around it: a flat
 * panel facing the badge. [azimuth] runs from straight ahead of the badge
 * (0) towards its right, [elevation] up from the horizon; [width] and
 * [height] are the angles it spans from the badge. Left at its defaults, it
 * is a small white softbox straight ahead.
 */
data class LusterPanel(
    val azimuth: Float = 0f,
    val elevation: Float = 0f,
    val width: Float = 0.5f,
    val height: Float = 0.5f,
    /** How far it is turned about its centre. */
    val roll: Float = 0f,
    val shape: LusterPanelShape = LusterPanelShape.RECTANGLE,
    /** How far either side of its edge it fades, as a part of its half-size. */
    val softness: Float = 0.25f,
    /** Linear RGB, 0 to 1 a channel; how bright it is is [intensity]. */
    val color: LusterColor = WHITE,
    /** Its radiance: the showcase's softbox overhead is 7.5, its strips 3.5 to 8. */
    val intensity: Float = 3.5f,
    /** What its radiance is multiplied by at its top and at its bottom. */
    val falloffTop: Float = 1f,
    val falloffBottom: Float = 1f,
) {
    internal fun json() = JSONObject().apply {
        putFinite("azimuth", azimuth)
        putFinite("elevation", elevation)
        putFinite("width", width)
        putFinite("height", height)
        putFinite("roll", roll)
        put("shape", shape.key)
        putFinite("softness", softness)
        put("color", color.json())
        putFinite("intensity", intensity)
        put("falloff", JSONArray().put(listed(falloffTop)).put(listed(falloffBottom)))
    }

    internal companion object {
        fun of(o: JSONObject): LusterPanel {
            val d = LusterPanel()
            val falloff = o.optJSONArray("falloff")?.takeIf { it.length() == 2 }
            return LusterPanel(
                azimuth = o.float("azimuth", d.azimuth),
                elevation = o.float("elevation", d.elevation),
                width = o.float("width", d.width),
                height = o.float("height", d.height),
                roll = o.float("roll", d.roll),
                shape = LusterPanelShape.of(o.optString("shape")) ?: d.shape,
                softness = o.float("softness", d.softness),
                color = o.color("color") ?: d.color,
                intensity = o.float("intensity", d.intensity),
                falloffTop = falloff?.getDouble(0)?.toFloat() ?: d.falloffTop,
                falloffBottom = falloff?.getDouble(1)?.toFloat() ?: d.falloffBottom,
            )
        }
    }
}

/**
 * A light that shines on the badge, from where [azimuth] and [elevation]
 * say. With no [distance] it is so far that its light is parallel; with
 * one, in lengths of the badge's longer side, it stands that far from the
 * badge's centre, and with a [cone] as well (a half-angle) it is a spot
 * aimed at it. [intensity] is its brightness at the badge's centre, however
 * far it stands: the lamps' lighting has a key of 110 and a fill of 60.
 */
data class LusterLamp(
    val azimuth: Float = 0f,
    val elevation: Float = 0f,
    /** Linear RGB, 0 to 1 a channel. */
    val color: LusterColor = WHITE,
    val intensity: Float = 110f,
    val distance: Float? = null,
    val cone: Float? = null,
    /** How much of the cone fades to its edge. */
    val coneSoftness: Float = 0.2f,
    /** Rides on the camera, placed by its view rather than the studio's, and not turned by the lighting's rotation. */
    val followsCamera: Boolean = false,
) {
    internal fun json() = JSONObject().apply {
        putFinite("azimuth", azimuth)
        putFinite("elevation", elevation)
        put("color", color.json())
        putFinite("intensity", intensity)
        distance?.let { putFinite("distance", it) }
        cone?.let { putFinite("cone", it) }
        putFinite("coneSoftness", coneSoftness)
        put("followsCamera", followsCamera)
    }

    internal companion object {
        fun of(o: JSONObject): LusterLamp {
            val d = LusterLamp()
            return LusterLamp(
                azimuth = o.float("azimuth", d.azimuth),
                elevation = o.float("elevation", d.elevation),
                color = o.color("color") ?: d.color,
                intensity = o.float("intensity", d.intensity),
                distance = if (o.has("distance")) o.float("distance", 0f) else null,
                cone = if (o.has("cone")) o.float("cone", 0f) else null,
                coneSoftness = o.float("coneSoftness", d.coneSoftness),
                followsCamera = o.optBoolean("followsCamera", false),
            )
        }
    }
}

/** The surround's colour at an elevation; between stops it is graded. */
data class LusterSurroundStop(
    val elevation: Float,
    /** Linear RGB, its radiance. */
    val color: LusterColor,
) {
    internal fun json() = JSONObject().apply {
        putFinite("elevation", elevation)
        put("color", color.json())
    }

    internal companion object {
        fun of(o: JSONObject) = LusterSurroundStop(
            elevation = o.float("elevation", 0f),
            color = o.color("color") ?: LusterColor(0f, 0f, 0f),
        )
    }
}

private val WHITE = LusterColor(1f, 1f, 1f)

/** A colour as the JSON writes it: `[r, g, b]`. */
private fun LusterColor.json() = JSONArray().put(listed(red)).put(listed(green)).put(listed(blue))

private fun JSONObject.color(key: String): LusterColor? {
    val v = optJSONArray(key) ?: return null
    if (v.length() != 3) throw JSONException("a colour is [r, g, b]")
    return LusterColor(v.getDouble(0).toFloat(), v.getDouble(1).toFloat(), v.getDouble(2).toFloat())
}

private fun JSONObject.float(key: String, default: Float): Float =
    if (has(key) && !isNull(key)) getDouble(key).toFloat() else default

private fun JSONObject.objects(key: String): List<JSONObject> {
    val list = optJSONArray(key) ?: return emptyList()
    return (0 until list.length()).map { list.getJSONObject(it) }
}

/** A number JSON can hold: none for a NaN, to take the field's default, and one past any range for an infinity. */
private fun finite(v: Float): Double? = when {
    v.isNaN() -> null
    v.isInfinite() -> if (v < 0) -1e30 else 1e30
    // Its shortest decimal, as the other platforms write it.
    else -> v.toString().toDouble()
}

private fun JSONObject.putFinite(key: String, v: Float) {
    finite(v)?.let { put(key, it) }
}

/** The same in a list, where nothing can be left out: a NaN is 1, the default of every list's numbers. */
private fun listed(v: Float): Double = finite(v) ?: 1.0
