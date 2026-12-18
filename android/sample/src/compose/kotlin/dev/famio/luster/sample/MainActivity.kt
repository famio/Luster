package dev.famio.luster.sample

import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import dev.famio.luster.compose.LusterView

/**
 * The Compose demo, the same as the iOS and Flutter ones (see [Demo]): it
 * opens on Namiura and follows the system's light or dark appearance. The
 * View app shows the same with `dev.famio.luster.LusterView`. See [Launch]
 * for what adb can set.
 */
class MainActivity : AppCompatActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val launch = Launch.of(intent)
        setContent {
            val dark = isSystemInDarkTheme()
            MaterialTheme(colorScheme = if (dark) darkColorScheme() else lightColorScheme()) {
                val background = Modifier.fillMaxSize().background(if (dark) Color.Black else Color.White)
                val context = LocalContext.current
                when {
                    // The badge alone, filling the window: a still to compare with the View app's.
                    launch.bare -> LusterView(
                        source = remember { launch.document(context).first },
                        modifier = background,
                        options = launch.settings.options,
                        appearance = launch.settings.appearance,
                    )
                    launch.list -> BadgeList(launch.settings, background, stills = launch.stills)
                    else -> {
                        val state = remember { DemoState.of(context, launch) }
                        Demo(state, dark, launch.status, Modifier.fillMaxSize())
                    }
                }
            }
        }
    }
}
