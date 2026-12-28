package dev.famio.luster.sample

import android.content.Context
import android.content.Intent
import androidx.annotation.DrawableRes
import dev.famio.luster.LusterAppearance
import dev.famio.luster.LusterColor
import dev.famio.luster.LusterEntrance
import dev.famio.luster.LusterLighting
import dev.famio.luster.LusterOptions
import dev.famio.luster.LusterSource
import dev.famio.luster.LusterView
import java.util.Locale

/** Everything the demo's menus and sliders set. */
data class DemoSettings(
    /** The lines and the edge's top left in the metal rather than plated in the art's colours. */
    val metalLines: Boolean = false,
    val metal: LusterColor = LusterColor.Gold,
    /** The lighting picked from the menu, before the two sliders below bring it up or turn it. */
    val lighting: LusterLighting = LusterLighting.SHOWCASE,
    /** Stops brighter, or darker below zero, than [lighting] is. */
    val lightingExposure: Float = 0f,
    /** How much of the badge's colour is taken out: 1 for one not earned yet. */
    val grayscale: Float = 0f,
    /** How far [lighting] is turned about the vertical, radians. */
    val lightingRotation: Float = 0f,
    /** How far the badge leans back at rest, radians. */
    val restingTilt: Float = LusterView.restingTilt,
    /** How far the badge is turned at rest, radians. */
    val restingSpin: Float = LusterView.restingSpin,
    /**
     * How fast the badge turns on its own, radians a second; 0, it does not.
     * Negative turns it the other way.
     */
    val spin: Float = 0f,
    /**
     * How a new badge is brought on. Picking one makes the badge view again,
     * so it plays as it would where a view brings a badge on.
     */
    val entrance: LusterEntrance = LusterEntrance.NONE,
    /** How long an entrance takes, seconds. */
    val entranceDuration: Float = LusterView.entranceDurationMillis / 1000f,
) {
    /** How long an entrance takes, milliseconds, as the views take it. */
    val entranceDurationMillis get() = Math.round(entranceDuration * 1000)

    val options get() = LusterOptions(metalLines = metalLines)

    val appearance get() = LusterAppearance(
        metal, lighting.copy(exposure = lightingExposure, rotation = lightingRotation), grayscale)
}

/**
 * One of the demo's menus: what it is called, its choices, and which one is
 * set. The same menus, with the same choices, as the iOS and Flutter demos,
 * each called after the argument it sets. The source and the GLB are not
 * menus: one has a row that opens a file, the other a row that saves one. Nor
 * are the numbers: each has a [DemoSlider].
 */
class DemoMenu(
    val title: String,
    /** The argument the menu sets, and the extra adb sets it by (see [Launch]). */
    val key: String,
    @param:DrawableRes val icon: Int,
    val items: List<Item>,
) {
    class Item(
        val title: String,
        val isOn: (DemoSettings) -> Boolean,
        val apply: (DemoSettings) -> DemoSettings,
    )

    /** What the menu's row shows: the choice that is set. */
    fun current(settings: DemoSettings) = items.firstOrNull { it.isOn(settings) }?.title ?: "—"

    companion object {
        val metalLines = choices(
            "Metal lines", "metalLines", R.drawable.ic_lines, { it.metalLines }, { copy(metalLines = it) },
            listOf("Off" to false, "On" to true),
        )

        val metal = choices(
            "Metal", "metal", R.drawable.ic_metal, { it.metal }, { copy(metal = it) },
            listOf(
                "Gold" to LusterColor.Gold,
                "Silver" to LusterColor.Silver,
                "Copper" to LusterColor.Copper,
            ),
        )

        val lighting = choices(
            "Lighting", "lighting", R.drawable.ic_light, { it.lighting }, { copy(lighting = it) },
            listOf(
                "Showcase" to LusterLighting.SHOWCASE,
                "Off" to LusterLighting.OFF,
            ),
        )

        val entrance = choices(
            "Entrance", "entrance", R.drawable.ic_intro, { it.entrance }, { copy(entrance = it) },
            listOf(
                "None" to LusterEntrance.NONE,
                "Spin left" to LusterEntrance.SPIN_LEFT,
                "Spin right" to LusterEntrance.SPIN_RIGHT,
                "Flip up" to LusterEntrance.FLIP_UP,
                "Flip down" to LusterEntrance.FLIP_DOWN,
            ),
        )

        /** The menus, for adb to set by name; the table lays them out among the sliders. */
        val all = listOf(metalLines, metal, lighting, entrance)

        private fun <T> choices(
            title: String,
            key: String,
            @DrawableRes icon: Int,
            get: (DemoSettings) -> T,
            set: DemoSettings.(T) -> DemoSettings,
            values: List<Pair<String, T>>,
        ) = DemoMenu(title, key, icon, values.map { (name, value) ->
            Item(name, isOn = { get(it) == value }, apply = { it.set(value) })
        })
    }
}

/**
 * One of the demo's sliders: what it is called, its ends, how far apart its
 * stops are, the value its reset button sets, and how the value it sets
 * reads. Each is called after the argument it sets, as on iOS and in Flutter,
 * and its row shows the value as it can be copied into an app.
 */
class DemoSlider(
    val title: String,
    /** The argument the slider sets, and the extra adb sets it by (see [Launch]). */
    val key: String,
    @param:DrawableRes val icon: Int,
    val range: ClosedFloatingPointRange<Float>,
    /** How many stops there are to one unit: the stops are its inverse apart. */
    private val perUnit: Int,
    /** The value the row's reset button sets: the one the slider starts on. */
    private val reset: Float,
    val get: (DemoSettings) -> Float,
    private val set: DemoSettings.(Float) -> DemoSettings,
    /** What the row shows for a value. */
    val text: (Float) -> String,
) {
    /** How many stops apart the ends are: a SeekBar's max. */
    val intervals = Math.round((range.endInclusive - range.start) * perUnit)

    /** How many stops lie between the ends: a Compose slider's steps. */
    val steps get() = intervals - 1

    /** A value off the slider, on its nearest stop, within its ends. */
    fun stop(value: Float) = (Math.round(value * perUnit).toFloat() / perUnit).coerceIn(range)

    /** The settings with this slider's value moved to [value]'s stop. */
    fun apply(settings: DemoSettings, value: Float) = settings.set(stop(value))

    /** Whether [settings] have this slider on its reset value's stop: then its reset button is off. */
    fun isReset(settings: DemoSettings) = stop(get(settings)) == stop(reset)

    /** The settings with this slider's value back on its reset value. */
    fun reset(settings: DemoSettings) = apply(settings, reset)

    /** Which stop from the low end [value] is on: a SeekBar's progress. */
    fun progress(value: Float) = Math.round((value - range.start) * perUnit)

    /** The value at a SeekBar's [progress]. */
    fun valueAt(progress: Int) = stop(range.start + progress.toFloat() / perUnit)

    companion object {
        /** Stops up or down: +1 is twice as bright. */
        val lightingExposure = DemoSlider(
            "Lighting exposure", "lightingExposure", R.drawable.ic_light, -2f..2f, 10, 0f,
            { it.lightingExposure }, { copy(lightingExposure = it) },
            { String.format(Locale.ROOT, "%+.1f EV", it) },
        )

        /** Counterclockwise seen from above, as a positive auto rotation turns the badge. */
        val lightingRotation = DemoSlider(
            "Lighting rotation", "lightingRotation", R.drawable.ic_spin, -3.14f..3.14f, 100, 0f,
            { it.lightingRotation }, { copy(lightingRotation = it) }, { radians(it) },
        )

        /** 1 leaves no colour, as a badge not earned yet is shown. */
        val grayscale = DemoSlider(
            "Grayscale", "grayscale", R.drawable.ic_metal, 0f..1f, 20, 0f,
            { it.grayscale }, { copy(grayscale = it) },
            { String.format(Locale.ROOT, "%.2f", it) },
        )

        /** Within the limit a drag has. */
        val restingTilt = DemoSlider(
            "Resting tilt", "restingTilt", R.drawable.ic_pose, -0.55f..0.55f, 100, LusterView.restingTilt,
            { it.restingTilt }, { copy(restingTilt = it) }, { radians(it) },
        )

        val restingSpin = DemoSlider(
            "Resting spin", "restingSpin", R.drawable.ic_pose, -3.14f..3.14f, 100, LusterView.restingSpin,
            { it.restingSpin }, { copy(restingSpin = it) }, { radians(it) },
        )

        /** 0 is off, and to the right the face moves right. */
        val autoRotationSpeed = DemoSlider(
            "Auto rotation speed", "autoRotationSpeed", R.drawable.ic_spin, -3f..3f, 20, 0f,
            { it.spin }, { copy(spin = it) },
            { if (it == 0f) "Off" else String.format(Locale.ROOT, "%+.2f rad/s", it) },
        )

        val entranceDuration = DemoSlider(
            "Entrance duration", "entranceDuration", R.drawable.ic_timer, 0.2f..3f, 10,
            LusterView.entranceDurationMillis / 1000f,
            { it.entranceDuration }, { copy(entranceDuration = it) },
            { String.format(Locale.ROOT, "%.1f s", it) },
        )

        val all = listOf(lightingExposure, lightingRotation, grayscale, restingTilt, restingSpin, autoRotationSpeed,
                         entranceDuration)

        private fun radians(value: Float) = String.format(Locale.ROOT, "%+.2f rad", value)
    }
}

/**
 * How the demo was opened. Set from adb, so a still can be taken the same way
 * twice:
 *
 *     adb shell am start -n dev.famio.luster.sample/.MainActivity \
 *         --ez bare true --es sample fuji --es lighting Off --es metal Silver --es metalLines On
 *
 * That opens the Compose app; `-n dev.famio.luster.sample.views/dev.famio.luster.sample.MainActivity`
 * opens the View one. `bare` shows the badge alone, filling the window; `list`
 * (the Compose app only) sets badges in a scrolling list. The others pick a
 * sample from the assets and a choice from each menu: the extra is the
 * argument the menu sets, its value the choice's name as it shows. Each
 * slider is set the same way with a number, on its nearest stop:
 * `--ef autoRotationSpeed 0.5` turns the badge on its own at that speed,
 * radians a second, and `lightingExposure`, `lightingRotation`, `grayscale`, `restingTilt`,
 * `restingSpin` and `entranceDuration` are set alike. `--ez status true` shows the status line under the table.
 */
data class Launch(
    val bare: Boolean,
    val list: Boolean,
    /** Whether the status line is shown: what the badge reports, and how long a mint took. */
    val status: Boolean,
    /** The list drawn as stills (LusterSnapshot) rather than live views. */
    val stills: Boolean,
    val sample: String,
    /** A web document to open on instead of [sample]. */
    val url: String?,
    val settings: DemoSettings,
) {
    /** The document the demo opens on, and what the Source row calls it. */
    fun document(context: Context): Pair<LusterSource, String> = when (url) {
        null -> sample(context, sample) to if (sample == SAMPLE) SAMPLE_TITLE else sample
        else -> LusterSource.url(url) to
            url.substringAfterLast('/').replace(Regex("\\.svg$", RegexOption.IGNORE_CASE), "")
    }

    companion object {
        /** The document the demo opens on; any other is opened from a file. */
        const val SAMPLE = "namiura"
        const val SAMPLE_TITLE = "Namiura"

        fun of(intent: Intent): Launch {
            var settings = DemoSettings()
            for (menu in DemoMenu.all) {
                val wanted = intent.getStringExtra(menu.key) ?: continue
                val item = menu.items.firstOrNull { it.title.equals(wanted, ignoreCase = true) } ?: continue
                settings = item.apply(settings)
            }
            for (slider in DemoSlider.all) {
                if (!intent.hasExtra(slider.key)) continue
                settings = slider.apply(settings, intent.getFloatExtra(slider.key, slider.get(settings)))
            }
            return Launch(
                bare = intent.getBooleanExtra("bare", false),
                list = intent.getBooleanExtra("list", false),
                status = intent.getBooleanExtra("status", false),
                stills = intent.getBooleanExtra("stills", false),
                sample = intent.getStringExtra("sample") ?: SAMPLE,
                url = intent.getStringExtra("url"),
                settings = settings,
            )
        }
    }
}
