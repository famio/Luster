package dev.famio.luster

import android.os.SystemClock
import androidx.annotation.MainThread
import dev.famio.luster.core.studioFaces
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer

/**
 * What every stage is lit with, made for the process off the main thread:
 * each lighting's panorama as Filament's cubemaps take it, and the
 * reverse's grit. Each stage uploads them to its own Filament engine.
 */
internal object Studio {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val showcaseKept = Kept { Panorama.of("showcase") }
    private val gritKept = Kept { Pixels.grit() }

    /** The showcase's panorama, kept for good. */
    val showcase: Deferred<Panorama> get() = showcaseKept.get(scope)

    /** The reverse's sandblast: the same for every badge. */
    val grit: Deferred<Pixels> get() = gritKept.get(scope)

    /** Starts making both, if nothing has yet. */
    fun prewarm() {
        showcase
        grit
    }

    /**
     * Another lighting's panorama: painted once, and shared by every stage
     * that shows it. Let go of the claim when the stage moves on.
     */
    @MainThread
    fun claim(lighting: String, key: String): Environments.Claim = Environments.claim(key) {
        scope.async { Panorama.of(lighting) }
    }
}

/**
 * The panoramas of lightings other than the showcase. One a stage shows
 * stays while any shows it; one that was shown for a while is kept for a
 * few after, the last [KEPT_IDLE]; one only passed through goes as soon as
 * nothing shows it. Main thread only.
 */
internal object Environments {
    const val KEPT_IDLE = 4
    /** How long a lighting is shown before it is worth keeping, milliseconds. */
    const val KEEP_AFTER = 500L

    class Entry(val key: String, val panorama: Deferred<Panorama>) {
        var claims = 0
        var kept = false
    }

    private val entries = mutableListOf<Entry>()

    /** The keys of the panoramas held, oldest first: for tests. */
    val keys: List<String> get() = entries.map { it.key }

    class Claim(private val entry: Entry, val panorama: Deferred<Panorama>) {
        private var since = 0L
        private var left = false

        /** It is on screen from now. */
        fun show() {
            if (since == 0L) since = SystemClock.uptimeMillis()
        }

        /** Done with it: kept if it was on screen for a while. */
        fun leave() {
            if (left) return
            left = true
            leave(entry, since != 0L && SystemClock.uptimeMillis() - since >= KEEP_AFTER)
        }
    }

    @MainThread
    fun claim(key: String, paint: () -> Deferred<Panorama>): Claim {
        val entry = entries.firstOrNull { it.key == key }?.also { entries.remove(it) }
            ?: Entry(key, paint())
        // Most recently asked for last; held from now, before it is painted.
        entries.add(entry)
        entry.claims += 1
        return Claim(entry, entry.panorama)
    }

    private fun leave(entry: Entry, kept: Boolean) {
        entry.claims -= 1
        if (kept) entry.kept = true
        // A failed panorama is painted again next time.
        if (entry.panorama.isCompleted && entry.panorama.getCompletionExceptionOrNull() != null) entry.kept = false
        tidy()
    }

    private fun tidy() {
        val idle = { e: Entry -> e.claims == 0 }
        entries.removeAll { idle(it) && !it.kept }
        val kept = entries.filter(idle)
        for (old in kept.dropLast(KEPT_IDLE)) entries.remove(old)
    }
}

/** A lighting's panorama as Filament takes it: the reflections' faces, the irradiance's, and its range. */
internal class Panorama(val key: String, val range: Float, val cube: Faces, val irradiance: Faces) {
    companion object {
        /** Paints it, if the engine has not, and converts it. Blocks: call it off the main thread. */
        fun of(lighting: String): Panorama {
                val faces = studioFaces(lighting, 256u, 16u)
            return Panorama(faces.key, faces.range, Faces.of(faces.cubemap), Faces.of(faces.irradiance))
        }
    }
}

/** Made once and kept, unless making it failed: then the next ask tries again. */
private class Kept<T>(private val make: () -> T) {
    private var made: Deferred<T>? = null

    @Synchronized
    fun get(scope: CoroutineScope): Deferred<T> = made ?: scope.async {
        try {
            make()
        } catch (e: Throwable) {
            forget()
            throw e
        }
    }.also { made = it }

    @Synchronized
    private fun forget() {
        made = null
    }
}

/** A cubemap's six faces as linear floats, ready to upload. */
internal class Faces(val size: Int, val floats: FloatBuffer) {
    companion object {
        /** Converts the engine's stacked sRGB faces. Blocks: call it off the main thread. */
        fun of(texture: dev.famio.luster.core.Texture): Faces {
            val size = texture.width.toInt()
            // Three channels, linear, floating point: what Filament's
            // prefilter reads and, more to the point, what it writes back.
            val floats = ByteBuffer.allocateDirect(size * size * 6 * 3 * 4)
                .order(ByteOrder.nativeOrder())
                .asFloatBuffer()
            // A byte has 256 values: each is made linear once, not once a texel.
            val linear = FloatArray(256) { (it / 255f).linear() }
            var at = 0
            while (at < texture.rgba.size) {
                for (channel in 0 until 3) {
                    floats.put(linear[texture.rgba[at + channel].toInt() and 0xFF])
                }
                at += 4
            }
            floats.rewind()
            return Faces(size, floats)
        }
    }
}
