package dev.famio.luster

import android.os.SystemClock
import androidx.annotation.MainThread
import dev.famio.luster.core.Cubemap
import dev.famio.luster.core.studioCubemaps
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import java.nio.ByteBuffer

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

/** A lighting's panorama as Filament takes it: the reflections' cubemap, the irradiance's, and its range. */
internal class Panorama(val key: String, val range: Float, val reflections: Faces, val irradiance: Faces) {
    companion object {
        /** Paints it, if the engine has not, and blurs it. Blocks: call it off the main thread. */
        fun of(lighting: String): Panorama {
            val made = studioCubemaps(lighting, 256u, 16u)
            return Panorama(made.key, made.range, Faces.of(made.reflections), Faces.of(made.irradiance))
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

/**
 * A cubemap's levels, ready to upload in linear half floats: each half as
 * wide as the one before. The first is its six faces one after another; the
 * rest are the first row of each face, then the second row of each, and so on.
 *
 * Filament's Java API takes a buffer for a level past the first to be smaller
 * than it is (it halves the region's height once more for each level), and
 * refuses any region of one but a single row.
 */
internal class Faces(val size: Int, val levels: List<ByteBuffer>) {
    /** Calls [upload] with each part to be set: its level, first row, height, and six faces' texels. */
    inline fun forEachRegion(upload: (level: Int, y: Int, height: Int, texels: ByteBuffer) -> Unit) {
        levels.forEachIndexed { level, texels ->
            val width = size shr level
            val height = if (level == 0) width else 1
            val bytes = width * height * 6 * BYTES_PER_TEXEL
            for (y in 0 until width step height) {
                // A view of its own: the faces are shared by every stage.
                val region = texels.duplicate()
                region.position(y / height * bytes)
                region.limit(region.position() + bytes)
                upload(level, y, height, region.slice())
            }
        }
    }

    companion object {
        /** Copies the engine's into memory Filament can read. Blocks: call it off the main thread. */
        fun of(cubemap: Cubemap): Faces {
            val size = cubemap.size.toInt()
            var from = 0
            val levels = List(cubemap.levels.toInt()) { level ->
                val width = size shr level
                val row = width * BYTES_PER_TEXEL
                val buffer = ByteBuffer.allocateDirect(row * width * 6)
                if (level == 0) {
                    buffer.put(cubemap.rgb16f, 0, buffer.capacity())
                } else {
                    for (y in 0 until width) {
                        for (face in 0 until 6) buffer.put(cubemap.rgb16f, from + (face * width + y) * row, row)
                    }
                }
                from += buffer.capacity()
                buffer.rewind()
                buffer
            }
            return Faces(size, levels)
        }

        /** Three channels of half floats. */
        const val BYTES_PER_TEXEL = 3 * 2
    }
}
