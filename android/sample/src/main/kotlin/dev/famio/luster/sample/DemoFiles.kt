package dev.famio.luster.sample

import android.content.Context
import android.net.Uri
import android.os.SystemClock
import android.provider.OpenableColumns
import android.view.Choreographer
import android.widget.Toast
import androidx.annotation.StringRes
import dev.famio.luster.LusterBadge
import dev.famio.luster.LusterColor
import dev.famio.luster.LusterSource
import dev.famio.luster.LusterState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** A bundled SVG, by its asset name. */
fun sample(context: Context, name: String): LusterSource =
    LusterSource.bytes(context.assets.open("$name.svg").use { it.readBytes() })

/** Reads an SVG the user picked, with the name to call it by. */
suspend fun readSvg(context: Context, uri: Uri): Pair<ByteArray, String> = withContext(Dispatchers.IO) {
    val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
        ?: error("cannot open $uri")
    val name = context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
        ?.use { if (it.moveToFirst()) it.getString(0) else null }
    bytes to (name?.replace(Regex("\\.svg$", RegexOption.IGNORE_CASE), "") ?: "SVG")
}

/** Writes [badge] as a GLB, in [metal], to [uri]; returns its size in bytes. */
suspend fun writeGlb(context: Context, uri: Uri, badge: LusterBadge, metal: LusterColor): Int {
    val glb = badge.glb(metal = metal)
    withContext(Dispatchers.IO) {
        context.contentResolver.openOutputStream(uri)?.use { it.write(glb) } ?: error("cannot open $uri")
    }
    return glb.size
}

/** What went wrong, for a person to read. */
val Throwable.reason: String get() = message ?: toString()

/** Tells the user, briefly, what saving or opening a file came to, or why there is no new badge. */
fun Context.toast(@StringRes text: Int, vararg args: Any) {
    // In place of the one before it: toasts wait for each other, and a slider can fail many times.
    lastToast?.cancel()
    lastToast = Toast.makeText(applicationContext, getString(text, *args), Toast.LENGTH_SHORT).also { it.show() }
}

private var lastToast: Toast? = null

/**
 * The status line: what the badge reports, and for a badge that is ready, how
 * long it took and the longest gap between frames meanwhile. [start] it while
 * the screen is shown.
 */
class MintStatus {
    private val gaps = FrameGaps()
    private var started = 0L

    fun start() = gaps.start()

    fun stop() = gaps.stop()

    fun of(state: LusterState): String = when (state) {
        is LusterState.Idle -> "idle"
        is LusterState.Minting -> {
            gaps.reset()
            started = SystemClock.elapsedRealtime()
            "minting…"
        }
        is LusterState.Ready -> "ready ${state.badge.designKey.take(6)} · " +
            "${SystemClock.elapsedRealtime() - started} ms · longest frame gap ${gaps.longest} ms"
        is LusterState.Failed -> "failed: ${state.error}"
    }
}

/**
 * The longest time between frames since [reset], in milliseconds. A mint
 * that blocked the main thread shows up as a long gap.
 */
private class FrameGaps {
    var longest = 0L
        private set
    private var last = 0L
    private val choreographer = Choreographer.getInstance()
    private val frames = object : Choreographer.FrameCallback {
        override fun doFrame(now: Long) {
            if (last > 0) longest = maxOf(longest, (now - last) / 1_000_000)
            last = now
            choreographer.postFrameCallback(this)
        }
    }

    fun start() = choreographer.postFrameCallback(frames)

    fun stop() {
        choreographer.removeFrameCallback(frames)
        last = 0L
    }

    fun reset() {
        longest = 0L
    }
}
