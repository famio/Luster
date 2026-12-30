package dev.famio.luster

import dev.famio.luster.core.Arrangement
import dev.famio.luster.core.Entrance
import dev.famio.luster.core.MintOptions
import dev.famio.luster.core.MintRequest
import dev.famio.luster.core.ReversePart
import dev.famio.luster.core.Rgba
import dev.famio.luster.core.copper
import dev.famio.luster.core.defaultGold
import dev.famio.luster.core.silver
import dev.famio.luster.core.version
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import java.util.Objects

/** The metal's colour, sRGB 0…1. */
data class LusterColor(val red: Float, val green: Float, val blue: Float) {
    companion object {
        // Asked of the engine when first wanted: a colour of one's own needs no engine.
        /** The engine's default metal: pale gold. */
        val Gold by lazy { defaultGold().let { LusterColor(it.r, it.g, it.b) } }
        val Silver by lazy { silver().let { LusterColor(it.r, it.g, it.b) } }
        val Copper by lazy { copper().let { LusterColor(it.r, it.g, it.b) } }
    }

    internal fun core() = Rgba(red, green, blue, 1f)
}

/**
 * What to strike. Changing any of it rebuilds the badge.
 *
 * A badge is the art's silhouette in metal, its fills set into it as enamel
 * that runs on to the edge, recessed below the metal its lines stand in. The
 * metal's colour is not here: it changes no part of the badge, and belongs to
 * [LusterAppearance].
 */
data class LusterOptions(
    /**
     * Leave the lines and the edge's top in the metal. By default they are
     * plated in the colours the document paints on them, each line in its
     * stroke colour.
     */
    val metalLines: Boolean = false,
    /**
     * Leave out the faces no view can see. Worth it for a badge being sent
     * somewhere, not for one on screen: the search costs more than the
     * triangles do.
     */
    val withoutHiddenFaces: Boolean = false,
    /** What is engraved on the badge's back: nothing unless given. */
    val reverse: LusterReverse = LusterReverse(),
)

/**
 * What is engraved on a badge's back: cut into the metal, its floor polished
 * where the back is satin.
 *
 * ```
 * LusterReverse(listOf(LusterReversePart.logo(mark), LusterReversePart.text("2026.12.29", scale = 0.8f)))
 * ```
 */
data class LusterReverse(
    /**
     * In the order they are set: from the top, or from the left. At most 8,
     * with 100 characters in all; more fail with
     * [LusterException.InputTooComplex].
     */
    val parts: List<LusterReversePart> = emptyList(),
    /** How they are set. */
    val arrangement: LusterArrangement = LusterArrangement.AUTOMATIC,
)

/**
 * A logo or a text on a badge's back. Its `scale` is how many times its usual
 * size it is, 0.1 to 10; where the badge has no room for that, all the parts
 * are made smaller together.
 */
class LusterReversePart private constructor(
    private val logo: LusterSource?,
    private val text: String,
    private val scale: Float,
) {
    companion object {
        /**
         * An SVG, engraved wherever it paints: its colours do not matter, and
         * what it leaves clear stays standing.
         */
        fun logo(source: LusterSource, scale: Float = 1f) = LusterReversePart(source, "", scale)

        /**
         * The date the badge was earned, say. Printable ASCII, spaces, line
         * breaks and 年月日: any other character fails with
         * [LusterException.UnsupportedText].
         */
        fun text(text: String, scale: Float = 1f) = LusterReversePart(null, text, scale)
    }

    /** As the engine takes it, a web logo fetched. */
    internal suspend fun load() = ReversePart(logo?.load() ?: ByteArray(0), text, scale)

    override fun equals(other: Any?) = other is LusterReversePart &&
        logo == other.logo && text == other.text && scale.compareTo(other.scale) == 0

    override fun hashCode() = Objects.hash(logo, text, scale)

    override fun toString() = "LusterReversePart(${logo ?: text}, scale=$scale)"
}

/** How what is on a badge's back is set. */
enum class LusterArrangement {
    /**
     * As [VERTICAL], or as [HORIZONTAL] on a badge so low that they are much
     * larger that way.
     */
    AUTOMATIC,

    /** One under another. */
    VERTICAL,

    /** Side by side, from the left. */
    HORIZONTAL,
}

internal fun LusterArrangement.core() = when (this) {
    LusterArrangement.AUTOMATIC -> Arrangement.AUTOMATIC
    LusterArrangement.VERTICAL -> Arrangement.VERTICAL
    LusterArrangement.HORIZONTAL -> Arrangement.HORIZONTAL
}

/**
 * How a view brings a new badge on. Each that turns is named for the way the
 * badge's face moves, as a drag that way would move it: [SPIN_RIGHT] turns as
 * a positive `autoRotationSpeed` does, so with a negative one [SPIN_LEFT]
 * carries on into the turning the way it goes.
 */
enum class LusterEntrance {
    /** Shown at its pose at once. */
    NONE,

    /**
     * Turns in about its own vertical axis, a turn and a quarter, its face
     * moving left, and slows into its pose.
     */
    SPIN_LEFT,

    /** As [SPIN_LEFT], its face moving right. */
    SPIN_RIGHT,

    /**
     * Shows its back first, then turns over onto its face about its own
     * horizontal axis, as a coin does, its face coming up from below.
     */
    FLIP_UP,

    /** As [FLIP_UP], its face coming down from above. */
    FLIP_DOWN,
}

internal fun LusterEntrance.core() = when (this) {
    LusterEntrance.NONE -> Entrance.NONE
    LusterEntrance.SPIN_LEFT -> Entrance.SPIN_LEFT
    LusterEntrance.SPIN_RIGHT -> Entrance.SPIN_RIGHT
    LusterEntrance.FLIP_UP -> Entrance.FLIP_UP
    LusterEntrance.FLIP_DOWN -> Entrance.FLIP_DOWN
}

/**
 * How the badge is lit and plated. Changing it re-lights and re-plates; it never rebuilds.
 *
 * [grayscale] is how much of the badge's colour is taken out, 0 to 1, its
 * gloss left as it is: 1 for a badge not earned yet, brought back to 0 as it
 * is. Changing it alone lights and plates nothing again, so it can change
 * every frame.
 */
data class LusterAppearance(
    val metal: LusterColor = LusterColor.Gold,
    val lighting: LusterLighting = LusterLighting.SHOWCASE,
    val grayscale: Float = 0f,
)

/** Entry points to the engine. */
object Luster {

    /** The engine's version. */
    val version: String get() = version()

    /**
     * What web sources are fetched with, process-wide: [LusterHttpLoader]
     * unless the app sets another.
     */
    @Volatile
    var loader: LusterLoader = LusterHttpLoader

    /**
     * Mints a badge from an SVG, on the engine's own threads; a web source is
     * fetched with [loader] first.
     *
     * Cancelling the calling coroutine stops the engine at its next
     * checkpoint, unless someone else still wants the same badge, and the call
     * ends with [CancellationException]. At most two mints run at once across
     * the process; the rest wait their turn. Recent badges are kept by their
     * bytes and options, so asking again is immediate, and asking for one
     * already being minted waits for that mint rather than starting another.
     *
     * @throws LusterException when the document, its source or the engine fails.
     */
    suspend fun mint(source: LusterSource, options: LusterOptions = LusterOptions()): LusterBadge {
        val (svg, reverse) = coroutineScope {
            val parts = options.reverse.parts.map { async { it.load() } }
            source.load() to parts.awaitAll()
        }
        val asked = MintOptions(
            withoutHiddenFaces = options.withoutHiddenFaces,
            metalLines = options.metalLines,
            reverse = reverse,
            reverseArrangement = options.reverse.arrangement.core(),
        )
        // Closing the request gives it up, if it has not come by then.
        return MintRequest(svg, asked).use { request ->
            try {
                LusterBadge(request.badge())
            } catch (e: dev.famio.luster.core.LusterException) {
                throw e.translated()
            }
        }
    }

    /**
     * Starts making what every view and still is lit with (the studio's
     * panorama and the reverse's grit) and loads the engine, so the first
     * badge on screen need not wait for them. Call it early, e.g. at launch.
     */
    fun prewarm() {
        Studio.prewarm()
    }
}

/** The engine's error as this side tells it; a mint given up is a cancellation. */
internal fun dev.famio.luster.core.LusterException.translated(): Exception = when (this) {
    is dev.famio.luster.core.LusterException.InvalidSvg -> LusterException.InvalidSvg(reason)
    is dev.famio.luster.core.LusterException.InputTooComplex -> LusterException.InputTooComplex(reason)
    is dev.famio.luster.core.LusterException.NothingToMint -> LusterException.NothingToMint()
    is dev.famio.luster.core.LusterException.UnsupportedText -> LusterException.UnsupportedText(characters)
    is dev.famio.luster.core.LusterException.Internal -> LusterException.EngineFailure(reason)
    is dev.famio.luster.core.LusterException.InvalidLighting -> LusterException.InvalidLighting(reason)
    is dev.famio.luster.core.LusterException.Cancelled -> CancellationException("the mint was given up")
}

/**
 * A struck badge: what a view shows, and the bytes to send one somewhere else.
 * The views hand one over in [LusterState.Ready].
 */
class LusterBadge internal constructor(internal val core: dev.famio.luster.core.LusterBadge) {
    /**
     * Identifies the badge: the document and the options it was struck with.
     * Equal keys mean the same badge.
     */
    val designKey: String = core.designKey()

    /**
     * The badge as a glTF binary: meshes, materials and textures in one file,
     * its metal plated in [metal], [scale] units (metres, in glTF) across. The
     * same badge always writes the same bytes. Runs on [Dispatchers.Default].
     */
    suspend fun glb(scale: Float = 1f, metal: LusterColor = LusterColor.Gold): ByteArray =
        withContext(Dispatchers.Default) { core.glb(scale, metal.core()) }

    override fun equals(other: Any?) = other is LusterBadge && other.designKey == designKey
    override fun hashCode() = designKey.hashCode()
    override fun toString() = "LusterBadge($designKey)"
}
