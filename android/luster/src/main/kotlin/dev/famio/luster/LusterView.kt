package dev.famio.luster

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.util.AttributeSet
import android.view.Choreographer
import android.view.MotionEvent
import android.view.TextureView
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import com.google.android.filament.android.UiHelper
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.pow

/** What the view is doing. */
sealed interface LusterState {
    object Idle : LusterState
    object Minting : LusterState
    data class Ready(val badge: LusterBadge) : LusterState
    data class Failed(val error: Throwable) : LusterState
}

/**
 * A badge struck from an SVG, lit in the studio. Drag to turn it; it keeps
 * spinning briefly with momentum, and with [autoRotationEnabled] goes on
 * turning on its own. Pinch to bring it closer and slide two
 * fingers to look about it; a double tap puts it back.
 *
 * The view is clear round the badge: it draws the badge over whatever is
 * behind it, so a background is the layout's, under the view. It is a
 * [TextureView] for that, which composes with the views around it as a
 * window of its own could not.
 *
 * Minting runs off the main thread and the previous badge stays on screen while
 * a new one is struck. Setting [source] to a different document cancels the
 * one in flight; setting what is already there does nothing. For Compose,
 * `dev.famio.luster.compose.LusterView` draws the same badge without a View.
 */
class LusterView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) :
    TextureView(context, attrs) {

    companion object {
        /**
         * Where the badge sits before it is touched, slightly off-axis:
         * [restingTilt] and [restingSpin], in that order.
         */
        val restingPose: FloatArray get() = LusterStage.restingPose.copyOf()

        /** How far the badge leans back at rest unless told otherwise, radians. */
        val restingTilt: Float get() = LusterStage.restingPose[0]

        /** How far the badge is turned at rest unless told otherwise, radians. */
        val restingSpin: Float get() = LusterStage.restingPose[1]

        /**
         * How fast the badge turns on its own unless told otherwise, radians
         * a second: about once in twelve seconds.
         */
        val autoRotationSpeed: Float get() = LusterStage.autoRotationSpeed

        /** How long an entrance takes unless told otherwise, milliseconds: a second. */
        val entranceDurationMillis: Int get() = LusterStage.entranceDurationMillis
    }

    private val stage = LusterStage(context)

    /** The document to strike. A different one mints a new badge. */
    var source: LusterSource?
        get() = stage.source
        set(value) {
            // The same source again does nothing, and leaves a placeholder
            // fading out to finish.
            if (value == stage.source) return
            stage.source = value
            updatePlaceholder(fade = false)
        }

    var options: LusterOptions
        get() = stage.options
        set(value) { stage.options = value }

    /** Lighting and metal. Changing it re-lights and re-plates; it never rebuilds. */
    var appearance: LusterAppearance
        get() = stage.appearance
        set(value) {
            val gray = stage.appearance.grayscale
            stage.appearance = value
            if (value.grayscale != gray) takeColorOut(value.grayscale)
        }

    var onStateChange: ((LusterState) -> Unit)?
        get() = stage.onStateChange
        set(value) { stage.onStateChange = value }

    /**
     * Whether a flick keeps the badge turning. A flick never does while the
     * system has animations turned off, whatever this says.
     */
    var momentumEnabled: Boolean
        get() = stage.momentumEnabled
        set(value) { stage.momentumEnabled = value }

    /** Whether a pinch brings the badge closer. Turned off, the badge is put back at its size. */
    var zoomEnabled: Boolean
        get() = stage.zoomEnabled
        set(value) { stage.zoomEnabled = value }

    /**
     * Whether a drag turns the badge. Turned off, the badge stops where it is
     * and a drag is left to what is round the view, such as a scrolling list.
     * A pinch still brings it closer, and it still turns on its own and plays
     * its entrance, which only a pinch then interrupts.
     */
    var rotationEnabled: Boolean
        get() = stage.rotationEnabled
        set(value) { stage.rotationEnabled = value }

    /**
     * How far the badge leans back at rest, about the horizontal axis, radians:
     * [LusterView.restingTilt] unless given. It is kept within the limit a drag
     * has. A different one turns the badge to it.
     */
    var restingTilt: Float
        get() = stage.restingPose[0]
        set(value) { stage.restingPose = floatArrayOf(value, stage.restingPose[1]) }

    /**
     * How far the badge is turned at rest, about the vertical axis, radians:
     * [LusterView.restingSpin] unless given. A different one turns the badge
     * to it.
     */
    var restingSpin: Float
        get() = stage.restingPose[1]
        set(value) { stage.restingPose = floatArrayOf(stage.restingPose[0], value) }

    /**
     * Whether the badge keeps turning on its own. A touch stops it until this
     * is turned on again. It never does while the system has animations
     * turned off, whatever this says.
     */
    var autoRotationEnabled: Boolean
        get() = stage.autoRotationEnabled
        set(value) { stage.autoRotationEnabled = value }

    /**
     * How fast the badge turns on its own, radians a second:
     * [LusterView.autoRotationSpeed] unless given. Above zero it turns
     * counterclockwise seen from above, its face moving right, as a drag to
     * the right turns it; below zero the other way. A flick turns it the way
     * it was flicked.
     */
    var autoRotationSpeed: Float
        get() = stage.autoRotationSpeed
        set(value) { stage.autoRotationSpeed = value }

    /**
     * How a new badge is brought on: at its pose at once unless given. A new
     * one plays at once on the badge on screen, and waits while the view is
     * off the screen. A touch ends a spin where it is, and a flip runs on to
     * its end. None plays while the system has animations turned off.
     */
    var entrance: LusterEntrance
        get() = stage.entrance
        set(value) { stage.entrance = value }

    /** How long an entrance takes, milliseconds: [LusterView.entranceDurationMillis] unless given. */
    var entranceDurationMillis: Int
        get() = stage.entranceDurationMillis
        set(value) { stage.entranceDurationMillis = value }

    /**
     * Shown while a source is set and no badge is on screen: while the first
     * is struck, and if it fails. Like a list's empty view, it is yours to lay
     * out, over this view; the view shows it, and fades it out as the badge
     * arrives. A badge struck later takes the place of the one on screen
     * without it.
     */
    var placeholderView: View? = null
        set(value) {
            if (value === field) return
            // The view shows only its own.
            field?.putAway()
            field = value
            updatePlaceholder(fade = false)
        }

    private val uiHelper = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
    private val choreographer = Choreographer.getInstance()
    private var lastTouch = 0f to 0f
    private var tracker: VelocityTracker? = null
    private val touchConfig = ViewConfiguration.get(context)
    /** Where the finger came down, and when. */
    private var touchDown = Triple(0f, 0f, 0L)
    /** The last tap, for a second one to make a double tap. */
    private var lastTap: Triple<Float, Float, Long>? = null
    /** The two fingers pinching, by pointer id, and their spread as they began. */
    private var pinch: Triple<Int, Int, Float>? = null
    /** A pinch was made since the fingers came down: the one left behind does not turn the badge. */
    private var pinched = false

    init {
        uiHelper.isOpaque = false
        uiHelper.renderCallback = object : UiHelper.RendererCallback {
            override fun onNativeWindowChanged(surface: android.view.Surface) {
                stage.attach(surface, uiHelper.swapChainFlags, display)
            }

            override fun onDetachedFromSurface() = stage.detach()

            override fun onResized(width: Int, height: Int) = stage.resize(width, height)
        }
        uiHelper.attachTo(this)
        isClickable = true
        stage.onShowingChange = { updatePlaceholder(fade = true) }
        stage.onFrameWanted = { schedule() }
    }

    /** Out of the view's own picture, as it is laid over what is behind it. */
    private fun takeColorOut(amount: Float) {
        setLayerPaint(grayscaleMatrix(amount)?.let {
            Paint().apply { colorFilter = ColorMatrixColorFilter(it) }
        })
    }

    private fun updatePlaceholder(fade: Boolean) {
        val placeholder = placeholderView ?: return
        if (source != null && !stage.showing) {
            placeholder.animate().cancel()
            placeholder.alpha = 1f
            placeholder.visibility = View.VISIBLE
        } else if (placeholder.visibility == View.VISIBLE) {
            if (!fade) {
                placeholder.putAway()
                return
            }
            placeholder.animate().alpha(0f).setDuration(200)
                .setInterpolator(DecelerateInterpolator())
                .withEndAction { placeholder.putAway() }
        }
    }

    /** Hidden, and whole for the next time it is shown. */
    private fun View.putAway() {
        animate().cancel()
        visibility = View.GONE
        alpha = 1f
    }

    // A touch turns the badge; there is no click for performClick to stand for.
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                // Nothing here takes a touch: it is what is behind's.
                if (!rotationEnabled && !zoomEnabled) return false
                // The drag is the badge's, in a scrolling list or a pager too.
                if (rotationEnabled) parent?.requestDisallowInterceptTouchEvent(true)
                stage.dragStarted()
                lastTouch = event.x to event.y
                touchDown = Triple(event.x, event.y, event.eventTime)
                pinched = false
                tracker?.recycle()
                tracker = VelocityTracker.obtain().apply { addMovement(event) }
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                if (pinch == null && zoomEnabled) {
                    // The drag gives way to the pinch, without a flick.
                    if (!pinched) stage.dragEnded(null)
                    pinched = true
                    // The pinch is the badge's even where a drag is not.
                    parent?.requestDisallowInterceptTouchEvent(true)
                    pinchWith(event, (0 until event.pointerCount).map(event::getPointerId))
                }
            }
            MotionEvent.ACTION_POINTER_UP -> {
                val pinching = pinch
                val lifted = event.getPointerId(event.actionIndex)
                if (pinching != null && (lifted == pinching.first || lifted == pinching.second)) {
                    // Two still down carry the pinch on from where they are.
                    val left = (0 until event.pointerCount).filter { it != event.actionIndex }.map(event::getPointerId)
                    if (left.size >= 2) {
                        pinchWith(event, left)
                    } else {
                        pinch = null
                        stage.pinchEnded()
                    }
                }
            }
            MotionEvent.ACTION_MOVE -> {
                val pinching = pinch
                if (pinching != null) {
                    val a = event.findPointerIndex(pinching.first)
                    val b = event.findPointerIndex(pinching.second)
                    if (a >= 0 && b >= 0) {
                        val (x, y) = middle(event, a, b)
                        stage.pinched(spread(event, a, b) / pinching.third, x, y)
                    }
                    return true
                }
                if (pinched) return true
                tracker?.addMovement(event)
                val dx = event.x - lastTouch.first
                val dy = event.y - lastTouch.second
                lastTouch = event.x to event.y
                stage.dragged(dx * pointScale(), dy * pointScale())
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (pinched) {
                    pinch = null
                    pinched = false
                    stage.pinchEnded()
                    tracker?.recycle()
                    tracker = null
                    return true
                }
                if (event.actionMasked == MotionEvent.ACTION_UP) {
                    tapped(event)
                    // The lift may come with the last of the movement: it counts too.
                    val dx = event.x - lastTouch.first
                    val dy = event.y - lastTouch.second
                    if (dx != 0f || dy != 0f) stage.dragged(dx * pointScale(), dy * pointScale())
                }
                val tracker = tracker
                this.tracker = null
                var velocity: Float? = null
                if (tracker != null) {
                    tracker.addMovement(event)
                    // Pixels a second, then points.
                    tracker.computeCurrentVelocity(1000)
                    if (event.actionMasked == MotionEvent.ACTION_UP) {
                        velocity = tracker.xVelocity * pointScale()
                    }
                    tracker.recycle()
                }
                stage.dragEnded(velocity)
            }
        }
        return true
    }

    /** Pinches with the first two of [ids], from the badge where it is. */
    private fun pinchWith(event: MotionEvent, ids: List<Int>) {
        val a = event.findPointerIndex(ids[0])
        val b = event.findPointerIndex(ids[1])
        pinch = Triple(ids[0], ids[1], spread(event, a, b))
        val (x, y) = middle(event, a, b)
        stage.pinchStarted(x, y)
    }

    /** The distance between the fingers at [a] and [b], pixels. */
    private fun spread(event: MotionEvent, a: Int, b: Int) =
        max(1f, hypot(event.getX(a) - event.getX(b), event.getY(a) - event.getY(b)))

    /** The point halfway between them. */
    private fun middle(event: MotionEvent, a: Int, b: Int) =
        (event.getX(a) + event.getX(b)) / 2 to (event.getY(a) + event.getY(b)) / 2

    /** A finger lifted where it came down, soon: a second one soon after puts the badge back. */
    private fun tapped(event: MotionEvent) {
        val (x, y, time) = touchDown
        val slop = touchConfig.scaledDoubleTapSlop.toFloat()
        val timeout = ViewConfiguration.getDoubleTapTimeout()
        if (event.eventTime - time > timeout || hypot(event.x - x, event.y - y) > touchConfig.scaledTouchSlop) return
        val last = lastTap
        if (last != null && time - last.third <= timeout && hypot(x - last.first, y - last.second) <= slop) {
            lastTap = null
            stage.putBack()
        } else {
            lastTap = Triple(x, y, event.eventTime)
        }
    }

    /** Apple measures a drag in points; this turns Android's pixels into them. */
    private fun pointScale() = 160f / resources.displayMetrics.densityDpi

    /** The part of the view on the screen, found every frame. */
    private val visible = android.graphics.Rect()

    /** Whether a frame callback is posted. Frames are asked for only while the stage wants them. */
    private var scheduled = false

    private val frames = object : Choreographer.FrameCallback {
        override fun doFrame(frameTimeNanos: Long) {
            scheduled = false
            stage.onScreen = getGlobalVisibleRect(visible)
            stage.frame(frameTimeNanos, draw = uiHelper.isReadyToRender)
            if (stage.wantsFrames) schedule()
        }
    }

    private fun schedule() {
        if (scheduled || !isAttachedToWindow || stage.released) return
        scheduled = true
        choreographer.postFrameCallback(frames)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        schedule()
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        if (visibility == View.VISIBLE) stage.windowShown()
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        choreographer.removeFrameCallback(frames)
        scheduled = false
        stage.pause()
    }

    /** Frees the engine. Call it when the view is done with; the view does nothing after. */
    fun release() {
        if (stage.released) return
        choreographer.removeFrameCallback(frames)
        scheduled = false
        tracker?.recycle()
        tracker = null
        uiHelper.detach()
        stage.release()
    }
}

/** The colour as Android packs one, opaque, each channel its nearest byte. */
internal fun LusterColor.argb(): Int {
    fun byte(value: Float) = (value.coerceIn(0f, 1f) * 255 + 0.5f).toInt()
    return (255 shl 24) or (byte(red) shl 16) or (byte(green) shl 8) or byte(blue)
}

/** sRGB to linear, for the colours Filament takes. */
internal fun Float.linear(): Float =
    if (this <= 0.04045f) this / 12.92f else ((this + 0.055f) / 1.055f).pow(2.4f)
