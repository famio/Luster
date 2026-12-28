package dev.famio.luster

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Display
import android.view.Surface
import androidx.annotation.RestrictTo
import dev.famio.luster.core.coast
import dev.famio.luster.core.entrance as entranceLeft
import dev.famio.luster.core.fieldOfView
import dev.famio.luster.core.filamentCalibration
import dev.famio.luster.core.Finish
import dev.famio.luster.core.handling
import dev.famio.luster.core.LampKind
import dev.famio.luster.core.lightDirection
import dev.famio.luster.core.LightingPreset
import dev.famio.luster.core.look
import dev.famio.luster.core.Look
import dev.famio.luster.core.MaterialRole
import dev.famio.luster.core.studioCamera
import dev.famio.luster.core.StudioLighting
import dev.famio.luster.core.studioLighting
import dev.famio.luster.core.studioPreset
import com.google.android.filament.Camera
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.Fence
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.Renderer
import com.google.android.filament.SwapChain
import com.google.android.filament.SwapChainFlags
import com.google.android.filament.Texture
import com.google.android.filament.TransformManager
import com.google.android.filament.Viewport
import com.google.android.filament.android.DisplayHelper
import com.google.android.filament.gltfio.Gltfio
import com.google.android.filament.gltfio.UbershaderProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.nio.ByteBuffer
import kotlin.coroutines.resume
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * What a badge view draws, whatever kind of view it is: the badge in the
 * studio, minted and re-lit as its settings change, turned by drags measured
 * in points, coasting on, and drawn into whatever surface it is given.
 * [LusterView] and the Compose view are each a surface and a hand on it.
 *
 * Lives on the main thread, where Filament's engine is made. Public for
 * luster-compose only.
 */
@RestrictTo(RestrictTo.Scope.LIBRARY_GROUP)
class LusterStage(private val context: Context) {

    companion object {
        init {
            // Filament's native side, loaded once per process.
            Gltfio.init()
        }

        // Drag sensitivity (radians per point), the tilt limit, and where the
        // badge rests: the engine's, so a flick feels the same everywhere.
        private val handling = handling()
        val restingPose = floatArrayOf(handling.restingTilt, handling.restingSpin)
        /** How fast a view turns the badge on its own unless told otherwise, radians a second. */
        val autoRotationSpeed = handling.autoRotationSpeed
        /** How long an entrance takes unless a view is told otherwise, milliseconds. */
        val entranceDurationMillis = Math.round(handling.entranceDuration * 1000)
        private val atRest = Look(1f, 0f, 0f)
        /**
         * What the studio's environment and camera are worth to this
         * renderer: the engine's, matched against the Apple side.
         */
        private val calibration = filamentCalibration()
        /** What names the showcase's panorama, which every stage keeps once it has it. */
        private val showcaseKey = studioLighting("showcase", 0f, 0f).environmentKey
        /**
         * The directional lamps Filament is given as such; past them a lamp
         * is a point far off along its direction, lit as brightly at the badge.
         */
        private const val DIRECTIONAL_LAMPS = 5
        /** How far off that point stands, in lengths of the badge's longer side. */
        private const val FAR = 50f
        /** How large a still of a background alone is drawn to read its colour, pixels. */
        private const val BACKGROUND_SAMPLE = 16
    }

    /** The document to strike. A different one mints a new badge; the same one does nothing. */
    var source: LusterSource? = null
        set(value) {
            val same = value == field
            field = value
            if (!same && !released) restrike()
        }

    var options: LusterOptions = LusterOptions()
        set(value) {
            val same = value == field
            field = value
            if (!same && !released) restrike()
        }

    var appearance: LusterAppearance = LusterAppearance()
        set(value) {
            // The view takes the colour out of the finished picture: nothing
            // is lit or plated again for it.
            val same = value.copy(grayscale = field.grayscale) == field
            field = value
            if (!same && !released) relight()
        }

    var onStateChange: ((LusterState) -> Unit)? = null

    /**
     * Whether a badge is on screen: from when the GPU has finished the first
     * frame that draws it. A view with none shows its placeholder.
     */
    var showing = false
        private set(value) {
            if (value == field) return
            field = value
            onShowingChange?.invoke(value)
        }

    /** Told when [showing] changes. */
    var onShowingChange: ((Boolean) -> Unit)? = null

    /**
     * A badge can reach the screen well after it is put in the scene: Filament
     * skips frames while the GPU is still busy, and the GPU takes its time
     * over the first frame that draws it — seconds each, on an emulator that
     * draws in software. Until a frame has been drawn with the badge,
     * [unseen] is set; then [arriving] is signalled once the GPU has finished
     * that frame.
     */
    private var unseen = false
    private var arriving: Fence? = null

    var momentumEnabled = true

    /**
     * Whether the badge keeps turning on its own while nothing holds it, the
     * way it was last flicked. Never while the system has animations turned off.
     */
    var autoRotationEnabled = false
        set(value) {
            // Turned on again, it turns again after a touch.
            if (value && !field) halted = false
            field = value
            if (value) wake()
        }

    /**
     * A touch has stopped the badge turning on its own, until it is turned on
     * again: whoever touched it wants to look.
     */
    private var halted = false

    /**
     * How fast the badge turns on its own, radians a second. A new one sets
     * which way it turns by its sign, below zero the other way, until a flick.
     */
    var autoRotationSpeed = Companion.autoRotationSpeed
        set(value) {
            if (value != field) {
                // A new speed starts it again after a touch.
                halted = false
                if (value != 0f) direction = if (value < 0f) -1f else 1f
                wake()
            }
            field = value
        }

    /**
     * How a new badge is brought on. A new one plays at once on the badge on
     * screen, and waits while the view is off the screen. A touch ends a spin
     * where it is, and a flip runs on to its end. None plays while the system
     * has animations turned off.
     */
    var entrance = LusterEntrance.NONE
        set(value) {
            val changed = value != field
            field = value
            if (changed && value != LusterEntrance.NONE && model != null) enter()
        }

    /** How long an entrance takes, milliseconds. */
    var entranceDurationMillis = Companion.entranceDurationMillis

    /** How long an entrance takes, seconds. */
    private val entranceDuration get() = entranceDurationMillis / 1000f

    /** The entrance under way, and how far into it the badge is, seconds. */
    private var entering: Pair<LusterEntrance, Float>? = null

    /**
     * Whether any of the view is on the screen, as its view last found: an
     * entrance moves on only then, so that it is not played out unseen.
     */
    var onScreen = true

    /** Which way the badge turns on its own: the way it was last flicked. */
    private var direction = 1f

    /**
     * The pose the badge opens on, tilt (about x) and spin (about y) in
     * radians. A different one turns the badge to it, and stops it there; the
     * same one again leaves it where it is. The tilt is kept within the limit
     * a drag has.
     */
    var restingPose: FloatArray = Companion.restingPose.copyOf()
        get() = field.copyOf()
        set(value) {
            require(value.size == 2) { "a pose is a tilt and a spin" }
            if (value.contentEquals(field)) return
            field = value.copyOf()
            velocity = 0f
            pose[0] = min(handling.tiltLimit, max(-handling.tiltLimit, value[0]))
            pose[1] = value[1]
            if (!released) turn()
        }

    /** Whether a pinch brings the badge closer; turned off, it is put back. */
    var zoomEnabled = true
        set(value) {
            field = value
            if (!value) {
                pinch = null
                see(atRest)
            }
        }

    /**
     * Whether a drag turns the badge; turned off, one under way ends and a
     * flick stops.
     */
    var rotationEnabled = true
        set(value) {
            if (value == field) return
            field = value
            if (!value) {
                dragging = false
                velocity = 0f
                // No frame may come now to stop the clock.
                if (!wantsFrames) lastFrame = 0L
                // It may turn on its own again.
                wake()
            }
        }

    /** Set by [release]: the engine is gone, and the setters do nothing. */
    var released = false
        private set

    // Filament draws one directional light unless asked for more: a dominant
    // one and up to four others, none of which casts a shadow here.
    private val engine = Engine.Builder()
        .config(Engine.Config().apply { enableMultipleDirectionalLights = true })
        .build()
    private val renderer = engine.createRenderer()
    private val scene = engine.createScene()
    private val view = engine.createView()
    private val cameraEntity = EntityManager.get().create()
    private val camera: Camera = engine.createCamera(cameraEntity)
    private val materials = UbershaderProvider(engine)
    private val displayHelper = DisplayHelper(context)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private var swapChain: SwapChain? = null
    private var model: BadgeModel? = null
    /** Uploaded once, and lent to every badge. */
    private var grit: Texture? = null
    private var lights = mutableListOf<Int>()
    private var environment: IndirectLight? = null
    /** The lighting on screen, and the metal the badge is plated in under it. */
    private var shown: StudioLighting? = null
    private var shownMetal = appearance.metal
    /** The showcase's cubemaps, kept for good once made: the lamps' lighting reflects them too. */
    private var showcase: Cubemaps? = null
    /** Another lighting's, while it is on screen. */
    private var own: Cubemaps? = null
    /**
     * Readying a new lighting whose cubemaps are still to come; the one on
     * screen stays until they are. A newer lighting gives it up.
     */
    private var dressing: Job? = null
    private var minting: Job? = null

    private var pose = Companion.restingPose.copyOf()
    private var velocity = 0f
    private var dragging = false

    /**
     * How close a pinch has brought the badge, and where it looks: a point of
     * the frame it fits at rest, in fractions of that frame from its middle,
     * y down. Kept across badges, as the pose is.
     */
    private var look = atRest
    /** The zoom and the point of the badge between the fingers as a pinch began. */
    private var pinch: Triple<Float, Float, Float>? = null
    /** The view's size, pixels. */
    private var width = 1
    private var height = 1
    private var aspect = 1f
    /**
     * What the badge on stage measures across its face, wide by tall. Up here
     * with the rest that `init` may read: a stage made once the showcase's
     * panorama is ready lights itself, lamps and all, before it is whole.
     */
    private var badgeSize = 1f to 1f
    private var lastFrame = 0L

    /**
     * Whether what is on screen is out of date. A badge at rest is drawn
     * once and left: the surface keeps the last frame, and drawing it again
     * every vsync would only keep the GPU busy and the phone warm.
     */
    private var stale = true
    private val wanted = Channel<Unit>(Channel.CONFLATED)

    /** Told when the stage wants a frame and may not be getting them. */
    var onFrameWanted: (() -> Unit)? = null

    /**
     * Whether the stage needs another frame: to draw a change, to coast on,
     * or to hear that the GPU has drawn the first badge.
     */
    val wantsFrames: Boolean
        get() = !released && (velocity != 0f || entering != null || turningOnItsOwn || arriving != null ||
            (stale && swapChain != null))

    /** Whether the badge turns on its own now: asked to, on screen, and with nothing holding it. */
    private val turningOnItsOwn: Boolean
        get() = autoRotationEnabled && !halted && autoRotationSpeed != 0f && model != null && !dragging && pinch == null && !reducedMotion()

    /** Waits until the stage [wantsFrames]. */
    suspend fun frameWanted() {
        while (!wantsFrames) wanted.receive()
    }

    /** Something on screen has changed: the next frame draws it. */
    private fun redraw() {
        stale = true
        wake()
    }

    private fun wake() {
        wanted.trySend(Unit)
        onFrameWanted?.invoke()
    }

    init {
        view.camera = camera
        view.scene = scene
        camera.setExposure(calibration.aperture, calibration.shutter, calibration.sensitivity)
        // Nothing behind the badge: no skybox, a clear frame, and the view
        // laid over what is under it by its alpha.
        view.blendMode = com.google.android.filament.View.BlendMode.TRANSLUCENT
        renderer.clearOptions = Renderer.ClearOptions().apply {
            clear = true
            clearColor = doubleArrayOf(0.0, 0.0, 0.0, 0.0)
        }
        relight()
    }

    // MARK: The surface

    /**
     * Draws into [surface] from now on. [flags] are the swap chain's: they
     * must ask for a transparent one, or the clear frame comes out black.
     */
    fun attach(surface: Surface, flags: Long, display: Display?) {
        if (released) return
        swapChain?.let { engine.destroySwapChain(it) }
        swapChain = engine.createSwapChain(surface, flags)
        if (display != null) displayHelper.attach(renderer, display)
        redraw()
    }

    fun resize(width: Int, height: Int) {
        if (released || width <= 0 || height <= 0) return
        view.viewport = Viewport(0, 0, width, height)
        this.width = width
        this.height = height
        aspect = width.toFloat() / height.toFloat()
        frame()
    }

    /**
     * The window is in sight again: draws a frame, whatever has changed.
     * Android drops a TextureView's picture as its window goes out of sight,
     * and unless the activity was stopped meanwhile it leaves the view empty
     * until the next frame, which a badge at rest would never draw.
     */
    fun windowShown() = redraw()

    /** The surface is going: stop drawing into it, and wait until Filament has. */
    fun detach() {
        if (released) return
        displayHelper.detach()
        swapChain?.let {
            engine.destroySwapChain(it)
            engine.flushAndWait()
            swapChain = null
        }
    }

    /**
     * Advances the coast to [frameTimeNanos] and, when [draw] says the
     * surface is ready and something has changed, draws a frame. Call it
     * once a frame while the stage [wantsFrames].
     */
    fun frame(frameTimeNanos: Long, draw: Boolean = true) {
        if (released) return
        val dt = if (lastFrame == 0L) 0f else (frameTimeNanos - lastFrame) / 1_000_000_000f
        lastFrame = frameTimeNanos
        entering?.takeIf { onScreen }?.let { (kind, elapsed) ->
            val now = elapsed + dt
            entering = if (now < entranceDuration) kind to now else null
            turn()
        }
        val speed = kotlin.math.abs(autoRotationSpeed)
        if (turningOnItsOwn && kotlin.math.abs(velocity) <= speed) {
            // A flick slower than the turn on its own gives way to it.
            velocity = 0f
            pose[1] += direction * speed * dt
            turn()
        } else if (!dragging && velocity != 0f) {
            val coast = coast(velocity, dt)
            pose[1] += coast.turn
            velocity = coast.velocity
            turn()
        }
        val chain = swapChain ?: return
        // A frame Filament skips, the GPU being behind, is still to draw.
        if (draw && stale && renderer.beginFrame(chain, frameTimeNanos)) {
            renderer.render(view)
            renderer.endFrame()
            stale = false
            if (unseen) {
                unseen = false
                arriving = engine.createFence()
                // Sent now: a badge at rest draws no next frame to carry the
                // fence to the GPU, and the placeholder would wait for a touch.
                engine.flush()
            }
        }
        arriving?.let {
            if (it.wait(Fence.Mode.DONT_FLUSH, 0) == Fence.FenceStatus.CONDITION_SATISFIED) {
                engine.destroyFence(it)
                arriving = null
                showing = true
            }
        }
        // Frames stop here until something changes: the next starts the
        // clock again.
        if (!wantsFrames) lastFrame = 0L
    }

    /** No frame is coming for a while: the next one starts the clock again. */
    fun pause() {
        lastFrame = 0L
    }

    // MARK: The hand

    /** A finger is down: a turning badge stops under it, unless a drag does not turn it. */
    fun dragStarted() {
        if (!rotationEnabled) return
        settleEntrance()
        dragging = true
        // A touch before a badge is on screen leaves the one to come turning.
        if (model != null) halted = true
        velocity = 0f
    }

    /** The finger moved by [dx], [dy] points. */
    fun dragged(dx: Float, dy: Float) {
        if (!dragging) return
        pose[1] += dx * handling.spinPerPoint
        // Screen y grows downward: dragging down tips the top toward the
        // viewer.
        pose[0] = min(handling.tiltLimit, max(-handling.tiltLimit, pose[0] + dy * handling.tiltPerPoint))
        turn()
    }

    /**
     * The finger is up, moving [velocity] points a second across, or the
     * drag was taken away when it is null: then the badge stays put.
     */
    fun dragEnded(velocity: Float?) {
        if (!dragging) return
        dragging = false
        if (velocity != null && momentumEnabled && !reducedMotion()) {
            this.velocity = velocity * handling.spinPerPoint
            if (this.velocity != 0f) direction = if (this.velocity < 0f) -1f else 1f
        }
        // Coasting, or turning on its own again.
        wake()
    }

    // MARK: Bringing it closer

    /**
     * Two fingers came down, their middle at [x], [y] pixels in the view; the
     * drag gives way to them without a flick.
     */
    fun pinchStarted(x: Float, y: Float) {
        if (released || !zoomEnabled || model == null) return
        settleEntrance()
        dragging = false
        halted = true
        velocity = 0f
        val (atX, atY) = fraction(x, y)
        pinch = Triple(look.zoom, look.x + atX / look.zoom, look.y + atY / look.zoom)
    }

    /**
     * The fingers are [scale] times as far apart as they began, their middle
     * at [x], [y]: the point of the badge that was between them stays there.
     */
    fun pinched(scale: Float, x: Float, y: Float) {
        val (zoom, pointX, pointY) = pinch ?: return
        val (atX, atY) = fraction(x, y)
        see(look(zoom * scale, pointX, pointY, atX, atY))
    }

    fun pinchEnded() {
        pinch = null
        wake()
    }

    /** Back at its size, in the middle: a double tap. */
    fun putBack() = see(atRest)

    private fun see(look: Look) {
        if (released || look == this.look) return
        this.look = look
        frame()
    }

    /** A point in the view, in fractions of it from its middle. */
    private fun fraction(x: Float, y: Float) =
        x / max(width, 1) - 0.5f to y / max(height, 1) - 0.5f

    /** Whether the system has animations turned off, Android's way of asking for reduced motion. */
    private fun reducedMotion() =
        Settings.Global.getFloat(context.contentResolver,
                                 Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

    // MARK: The badge

    private fun restrike() {
        val source = source
        minting?.cancel()
        if (source == null) {
            show(null)
            onStateChange?.invoke(LusterState.Idle)
            return
        }
        onStateChange?.invoke(LusterState.Minting)
        minting = scope.launch {
            try {
                val badge = Luster.mint(source, options)
                // The buffers are read off the main thread; Filament's own
                // objects are made on it, where the engine lives.
                val parts = withContext(Dispatchers.Default) { BadgeParts.of(badge.core) }
                // Gold with nothing to reflect is black: the first badge waits
                // for the panorama, which is seldom still being made.
                val grit = grit()
                lit()
                show(parts, grit)
                onStateChange?.invoke(LusterState.Ready(badge))
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Throwable) {
                onStateChange?.invoke(LusterState.Failed(error))
            }
        }
    }

    private fun show(parts: BadgeParts?, grit: Texture? = null) {
        model?.let {
            scene.removeEntities(it.entities)
            it.destroy()
        }
        model = null
        unseen = false
        arriving?.let { engine.destroyFence(it) }
        arriving = null
        if (parts == null || grit == null) {
            entering = null
            showing = false
            redraw()
            return
        }

        val built = BadgeModel(engine, materials, parts, grit, shownMetal, finishes(shown))
        scene.addEntities(built.entities)
        model = built
        badgeSize = parts.size
        // A point's or a spot's place is measured by the badge.
        shown?.let { studio -> if (studio.lamps.any { it.kind != LampKind.DIRECTIONAL }) relight() }
        frame()
        enter()
        redraw()
        // Only the first badge waits for its frame: a later one takes the
        // place of one on screen, with no placeholder to take away.
        if (showing) return
        unseen = true
    }

    private suspend fun grit(): Texture {
        grit?.let { return it }
        val pixels = Studio.grit.await()
        // Another badge may have made it meanwhile.
        return grit ?: upload(engine, pixels, srgb = false).also { grit = it }
    }

    // MARK: The studio

    /**
     * Lights the badge as [appearance] says: at once when its cubemaps are
     * at hand, and otherwise once they are, the lighting on screen staying
     * until then.
     */
    private fun relight() {
        dressing?.cancel()
        dressing = null
        val wanted = appearance
        // A LusterLighting is one the engine has read.
        val studio = studioLighting(wanted.lighting.engine, 0f, 0f)
        // A lighting with no panorama keeps the showcase's, at no strength:
        // gold with nothing to reflect is black.
        val key = studio.environmentKey.ifEmpty { showcaseKey }
        val ready = showcase?.takeIf { it.key == key } ?: own?.takeIf { it.key == key }
        if (ready != null) {
            light(studio, ready)
            return
        }
        dressing = scope.launch {
            val made = try {
                if (key == showcaseKey) showcaseCubemaps() else ownCubemaps(studio.json, key)
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (error: Throwable) {
                // The lighting on screen stays.
                android.util.Log.w("Luster", "could not light the badge", error)
                dressing = null
                return@launch
            }
            // Nothing has come between: a newer lighting would have cancelled this.
            dressing = null
            light(studio, made)
        }
    }

    /** Waits until the lighting asked for is on screen, or has failed. */
    private suspend fun lit() {
        while (true) {
            val job = dressing ?: return
            job.join()
            // A newer lighting may have taken its place meanwhile.
            if (dressing === job) return
        }
    }

    private suspend fun showcaseCubemaps(): Cubemaps {
        showcase?.let { return it }
        val panorama = Studio.showcase.await()
        // Another lighting may have made them meanwhile.
        return showcase ?: Cubemaps(panorama, null).also { showcase = it }
    }

    private suspend fun ownCubemaps(json: String, key: String): Cubemaps {
        val claim = Studio.claim(json, key)
        val panorama = try {
            claim.panorama.await()
        } catch (e: Throwable) {
            claim.leave()
            throw e
        }
        return Cubemaps(panorama, claim)
    }

    /** Puts [studio] on stage, lit by [cubemaps]. */
    private fun light(studio: StudioLighting, cubemaps: Cubemaps) {
        val preset = studioPreset(studio.json, cubemaps.range)
        shownMetal = appearance.metal
        shown = studio
        model?.dress(shownMetal, finishes(studio))
        turn()
        placeLamps(studio, preset)
        environment?.let { engine.destroyIndirectLight(it) }
        environment = IndirectLight.Builder()
            .reflections(cubemaps.reflections)
            .irradiance(cubemaps.irradiance)
            .intensity(preset.environment * preset.filamentEnvironmentLux)
            .apply { if (studio.rotation != 0f) rotation(turned(studio.rotation)) }
            .build(engine)
            .also { scene.indirectLight = it }
        cubemaps.claim?.show()
        // Another lighting's cubemaps go once nothing is lit by them.
        if (cubemaps !== own && cubemaps !== showcase) {
            own?.destroy()
            own = cubemaps
        } else if (cubemaps === showcase) {
            own?.destroy()
            own = null
        }
        redraw()
    }

    /** How each material is finished in [studio]; none until a lighting is on screen. */
    private fun finishes(studio: StudioLighting?): Map<MaterialRole, Finish> =
        studio?.finishes?.associate { it.role to it.finish } ?: emptyMap()

    /**
     * Puts [studio]'s lamps in the scene, placed for the badge on stage, in
     * Filament's units: lux for a directional lamp, candela for a point or a
     * spot, which gives what the engine asks for at one length of the
     * badge's longer side.
     */
    private fun placeLamps(studio: StudioLighting, preset: LightingPreset) {
        scene.removeEntities(lights.toIntArray())
        lights.forEach { entity ->
            engine.lightManager.destroy(entity)
            EntityManager.get().destroy(entity)
        }
        lights.clear()
        val size = max(max(badgeSize.first, badgeSize.second), 1e-3f)
        var directional = 0
        for (lamp in studio.lamps) {
            val lux = lamp.intensity * preset.filamentLux
            val toward = lightDirection(lamp.pitch, lamp.yaw)
            val (r, g, b) = Triple(lamp.color.r, lamp.color.g, lamp.color.b)
            val builder = when {
                lamp.kind == LampKind.DIRECTIONAL && directional++ < DIRECTIONAL_LAMPS ->
                    LightManager.Builder(LightManager.Type.DIRECTIONAL)
                        .intensity(lux)
                        .direction(toward.x, toward.y, toward.z)
                lamp.kind == LampKind.DIRECTIONAL -> {
                    val far = FAR * size
                    LightManager.Builder(LightManager.Type.POINT)
                        .position(-toward.x * far, -toward.y * far, -toward.z * far)
                        .intensityCandela(lux * far * far)
                        .falloff(20 * far)
                }
                else -> {
                    val p = lamp.position
                    // Filament fades a point's light out to nothing at its
                    // falloff: far enough off, it has hardly begun at the badge.
                    val reach = 20 * max(kotlin.math.sqrt(p.x * p.x + p.y * p.y + p.z * p.z), 1f) * size
                    val kind = if (lamp.kind == LampKind.SPOT) LightManager.Type.SPOT else LightManager.Type.POINT
                    LightManager.Builder(kind)
                        .position(p.x * size, p.y * size, p.z * size)
                        .intensityCandela(lux * size * size)
                        .falloff(reach)
                        .apply {
                            if (lamp.kind == LampKind.SPOT) {
                                direction(toward.x, toward.y, toward.z)
                                spotLightCone(min(lamp.inner, lamp.outer), lamp.outer)
                            }
                        }
                }
            }
            val entity = EntityManager.get().create()
            builder.color(r, g, b).castShadows(false).build(engine, entity)
            scene.addEntity(entity)
            lights.add(entity)
        }
    }

    /** A lighting's cubemaps on this stage's engine, and its claim on the panorama they were made from. */
    private inner class Cubemaps(panorama: Panorama, val claim: Environments.Claim?) {
        val key = panorama.key
        val range = panorama.range
        val reflections = cubemap(panorama.reflections)
        val irradiance = cubemap(panorama.irradiance)

        fun destroy() {
            engine.destroyTexture(reflections)
            engine.destroyTexture(irradiance)
            claim?.leave()
        }
    }

    /**
     * A cubemap from the engine's, which has blurred it for every roughness
     * a reflection needs: all that is left to do here is upload the levels.
     */
    private fun cubemap(faces: Faces): Texture {
        val built = Texture.Builder()
            .width(faces.size)
            .height(faces.size)
            .levels(faces.levels.size)
            .sampler(Texture.Sampler.SAMPLER_CUBEMAP)
            .format(Texture.InternalFormat.RGB16F)
            .build(engine)
        faces.levels.forEachIndexed { level, texels ->
            val size = faces.size shr level
            // A view of its own: the faces are shared by every stage.
            val pixels = Texture.PixelBufferDescriptor(texels.duplicate(), Texture.Format.RGB, Texture.Type.HALF)
            built.setImage(engine, level, 0, 0, 0, size, size, 6, pixels)
        }
        return built
    }

    // MARK: Framing it

    /**
     * Points the camera at the badge, wide enough to hold it: the engine's
     * framing, the one every platform uses.
     */
    private fun frame() {
        val setup = studioCamera()
        val fov = fieldOfView(badgeSize.first, badgeSize.second, aspect)
        camera.setProjection(fov.toDouble(), aspect.toDouble(), 0.1, 100.0, Camera.Fov.VERTICAL)
        camera.lookAt(0.0, 0.0, setup.distance.toDouble(), 0.0, 0.0, 0.0, 0.0, 1.0, 0.0)
        // Closer is a part of that frame, from where the camera stands: the
        // light and its reflections stay as they are. Filament's shift is in
        // views across, half the clip's units.
        val zoom = look.zoom.toDouble()
        camera.setScaling(zoom, zoom)
        camera.setShift(-zoom * look.x, zoom * look.y)
        redraw()
    }

    // MARK: Turning it

    private fun turn() {
        val model = model ?: return
        val (tilt, spin, flip) = shownPose()
        val transforms: TransformManager = engine.transformManager
        val instance = transforms.getInstance(model.root)
        val rotation = rotation(tilt, spin, flip)
        transforms.setTransform(instance, rotation)
        // The camera looks down -z, so how squarely the reverse faces it is
        // the z of the reverse's normal, -z turned by the pose.
        model.face(-rotation[10])
        redraw()
    }

    /**
     * The pose on screen, tilt and spin, with as much of the entrance's spin
     * as is left, and what is left of a flip, turned after them.
     */
    private fun shownPose(): Triple<Float, Float, Float> {
        val (kind, elapsed) = entering ?: return Triple(pose[0], pose[1], 0f)
        val left = entranceLeft(kind.core(), elapsed / max(entranceDuration, 0.001f))
        return Triple(pose[0], pose[1] + left.spin, left.flip)
    }

    /** Starts the entrance on the badge on screen, unless it has none. */
    private fun enter() {
        entering = if (entrance == LusterEntrance.NONE || entranceDuration <= 0f || reducedMotion()) null
        else entrance to 0f
        turn()
        wake()
    }

    /**
     * A touch ends a spin entrance where it is, the spin kept in the pose. A
     * flip, which no tilt and spin can hold, runs on to its end under the
     * finger.
     */
    private fun settleEntrance() {
        val kind = entering?.first
        if (kind != LusterEntrance.SPIN_LEFT && kind != LusterEntrance.SPIN_RIGHT) return
        pose[1] = shownPose().second
        entering = null
        turn()
    }

    // MARK: Stills

    /**
     * Draws [badge] at [pose] into a square [size] pixels across, as a view
     * shows it, over [background] or over nothing, and reads it back. For a
     * stage with no surface of its own; on the main thread. The colour the
     * [appearance] has taken out is taken out of the badge alone.
     */
    internal suspend fun still(badge: LusterBadge, pose: FloatArray, size: Int,
                               background: LusterColor?): Bitmap {
        minting?.cancel()
        val parts = withContext(Dispatchers.Default) { BadgeParts.of(badge.core) }
        val grit = grit()
        lit()
        show(parts, grit)
        this.pose = pose.copyOf()
        turn()
        val gray = grayscaleMatrix(appearance.grayscale) ?: return picture(size, background)
        val drawn = picture(size, null)
        // The background as Filament draws it, which tone maps it, so that it
        // is the one behind a badge in colour.
        val behind = background?.let { color ->
            val entities = model?.entities ?: intArrayOf()
            scene.removeEntities(entities)
            try {
                val sample = picture(BACKGROUND_SAMPLE, color)
                sample.getPixel(BACKGROUND_SAMPLE / 2, BACKGROUND_SAMPLE / 2).also { sample.recycle() }
            } finally {
                scene.addEntities(entities)
            }
        }
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        behind?.let(canvas::drawColor)
        canvas.drawBitmap(drawn, 0f, 0f, Paint().apply { colorFilter = ColorMatrixColorFilter(gray) })
        drawn.recycle()
        return out
    }

    /** The scene as it stands, square, [size] pixels across, over [background] or over nothing. */
    private suspend fun picture(size: Int, background: LusterColor?): Bitmap {
        view.viewport = Viewport(0, 0, size, size)
        aspect = 1f
        frame()
        renderer.clearOptions = Renderer.ClearOptions().apply {
            clear = true
            clearColor = background?.let {
                doubleArrayOf(it.red.linear().toDouble(), it.green.linear().toDouble(), it.blue.linear().toDouble(), 1.0)
            } ?: doubleArrayOf(0.0, 0.0, 0.0, 0.0)
        }
        val chain = engine.createSwapChain(size, size,
            SwapChainFlags.CONFIG_TRANSPARENT or SwapChainFlags.CONFIG_READABLE)
        try {
            val pixels = ByteBuffer.allocateDirect(size * size * 4)
            // Filament may ask to skip a frame it thinks would come too soon.
            check((0 until 8).any { renderer.beginFrame(chain, System.nanoTime()) }) {
                "Filament would not draw the still"
            }
            suspendCancellableCoroutine { done ->
                renderer.render(view)
                renderer.readPixels(0, 0, size, size, Texture.PixelBufferDescriptor(
                    pixels, Texture.Format.RGBA, Texture.Type.UBYTE, 1, 0, 0, 0,
                    Handler(Looper.getMainLooper())) { done.resume(Unit) })
                renderer.endFrame()
                // Nothing is drawn, let alone read, until Filament is told to
                // get on with it; the read then lands on the main looper.
                engine.flushAndWait()
            }
            // Top row first, as a bitmap is: Filament turns a read of a
            // headless swap chain right way up itself.
            pixels.rewind()
            // Premultiplied, as Filament blends and as a bitmap keeps it.
            return Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).apply {
                copyPixelsFromBuffer(pixels)
            }
        } finally {
            engine.destroySwapChain(chain)
            engine.flushAndWait()
        }
    }

    /** Frees the engine. The stage does nothing after. */
    fun release() {
        if (released) return
        released = true
        scope.cancel()
        detach()
        model?.destroy()
        arriving?.let { engine.destroyFence(it) }
        grit?.let { engine.destroyTexture(it) }
        lights.forEach {
            engine.lightManager.destroy(it)
            EntityManager.get().destroy(it)
        }
        environment?.let { engine.destroyIndirectLight(it) }
        showcase?.destroy()
        own?.destroy()
        engine.destroyRenderer(renderer)
        engine.destroyView(view)
        engine.destroyScene(scene)
        engine.destroyCameraComponent(cameraEntity)
        materials.destroyMaterials()
        materials.destroy()
        engine.destroy()
    }
}

/**
 * Rx(tilt) · Ry(spin) · Rx(flip), column-major, as Filament wants it: the
 * Apple side's order, so tilt stays about the screen's x and a drag down
 * tips the top toward the viewer even with the badge turned over, and a
 * flip turns the badge over about its own x however it is spun.
 */
internal fun rotation(tilt: Float, spin: Float, flip: Float = 0f): FloatArray {
    val (ct, st) = cos(tilt) to sin(tilt)
    val (cs, ss) = cos(spin) to sin(spin)
    val (cf, sf) = cos(flip) to sin(flip)
    // Rx(tilt) · Ry(spin)'s columns; the flip mixes the last two.
    val y = floatArrayOf(0f, ct, st)
    val z = floatArrayOf(ss, -st * cs, ct * cs)
    return floatArrayOf(
        cs, st * ss, -ct * ss, 0f,
        cf * y[0] + sf * z[0], cf * y[1] + sf * z[1], cf * y[2] + sf * z[2], 0f,
        -sf * y[0] + cf * z[0], -sf * y[1] + cf * z[1], -sf * y[2] + cf * z[2], 0f,
        0f, 0f, 0f, 1f,
    )
}

/**
 * A turn of [angle] radians about the vertical, counterclockwise seen from
 * above, as Filament's image-based light takes it: 3×3, column-major.
 */
internal fun turned(angle: Float): FloatArray {
    val (c, s) = cos(angle) to sin(angle)
    return floatArrayOf(c, 0f, -s, 0f, 1f, 0f, s, 0f, c)
}
