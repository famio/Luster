package dev.famio.luster.sample

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.famio.luster.LusterSource

/**
 * What the demo shows: the document, what the Source row calls it, the menus' and sliders'
 * settings, and how many times an entrance has been picked: the badge view is made again for each.
 */
class DemoState(source: LusterSource, title: String, settings: DemoSettings) {
    var source by mutableStateOf(source)
    var title by mutableStateOf(title)
    var settings by mutableStateOf(settings)
    var entrancesPicked by mutableIntStateOf(0)

    companion object {
        fun of(context: Context, launch: Launch): DemoState {
            val (source, title) = launch.document(context)
            return DemoState(source, title, launch.settings)
        }
    }
}
