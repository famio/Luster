package dev.famio.luster.sample

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.famio.luster.LusterBadge
import dev.famio.luster.LusterSnapshot
import dev.famio.luster.LusterSource
import dev.famio.luster.LusterState
import dev.famio.luster.compose.LusterView
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * The demo: the badge above, and below it a table of rows that open another
 * source, set the metal lines, the metal, the lighting and its exposure and
 * rotation, the resting tilt and spin, the auto rotation speed, the entrance
 * and how long it takes, engrave a logo and a text on the back, and export the
 * badge as a GLB. Picking an entrance makes the badge view again, so it brings
 * the badge on from the resting pose as a new view does. A badge that cannot be
 * made says why where it would be, or in a toast while another is there. The
 * table scrolls down to the window's bottom edge, under the navigation bar.
 * With [showStatus], a status line under the table says what the badge reports,
 * and how long a mint took.
 */
@Composable
fun Demo(state: DemoState, dark: Boolean, showStatus: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var status by remember { mutableStateOf("idle") }
    /** The badge on screen, once it is ready: what the Export GLB row writes out. */
    var ready by remember { mutableStateOf<LusterBadge?>(null) }
    /** Whether the view has a badge up: one stays there while another is struck, and when that fails. */
    var showsBadge by remember(state.entrancesPicked) { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    val mintStatus = remember { MintStatus() }
    DisposableEffect(mintStatus) {
        mintStatus.start()
        onDispose { mintStatus.stop() }
    }
    val openSvg = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            try {
                val (bytes, name) = readSvg(context, uri)
                state.source = LusterSource.bytes(bytes)
                state.title = name
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                status = "failed: ${error.message}"
                context.toast(R.string.open_failed, error.reason)
            }
        }
    }
    val openBackLogo = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            try {
                val (bytes, name) = readSvg(context, uri)
                state.settings = state.settings.copy(backLogo = BackLogo(name, LusterSource.bytes(bytes)))
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                status = "failed: ${error.message}"
                context.toast(R.string.open_failed, error.reason)
            }
        }
    }
    val saveGlb = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("model/gltf-binary"),
    ) { uri ->
        val badge = ready
        if (uri == null || badge == null) {
            status = "not saved"
            context.toast(R.string.save_cancelled)
            return@rememberLauncherForActivityResult
        }
        val name = state.title
        val metal = state.settings.metal
        saving = true
        scope.launch {
            try {
                val size = writeGlb(context, uri, badge, metal)
                status = "exported $name.glb · ${size / 1024} KB"
                context.toast(R.string.saved, name, size / 1024)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                status = "failed: ${error.message}"
                context.toast(R.string.save_failed, error.reason)
            } finally {
                saving = false
            }
        }
    }

    val foreground = if (dark) Color.White else Color.Black
    Column(modifier.background(if (dark) Color.Black else Color.White)) {
        // A new view each time an entrance is picked: it mints the source again and plays the
        // entrance from the resting pose, with nothing left of a drag or a turn on its own.
        key(state.entrancesPicked) {
            LusterView(
                source = state.source,
                // A square as wide as the window; the table scrolls in what is left.
                modifier = Modifier.fillMaxWidth().aspectRatio(1f),
                options = state.settings.options,
                appearance = state.settings.appearance,
                restingTilt = state.settings.restingTilt,
                restingSpin = state.settings.restingSpin,
                autoRotationEnabled = state.settings.spin != 0f,
                autoRotationSpeed = state.settings.spin,
                entrance = state.settings.entrance,
                entranceDurationMillis = state.settings.entranceDurationMillis,
                placeholder = { badge ->
                    when (badge) {
                        is LusterState.Failed -> Failure(badge.error, foreground)
                        else -> CircularProgressIndicator()
                    }
                },
                onStateChange = {
                    ready = (it as? LusterState.Ready)?.badge
                    status = mintStatus.of(it)
                    if (it is LusterState.Ready) showsBadge = true
                    if (it is LusterState.Failed && showsBadge) {
                        context.toast(R.string.badge_failed_because, it.error.reason)
                    }
                },
            )
        }
        // Down to the window's bottom edge, under the navigation bar, unless the status line is
        // there: the last row scrolls up clear of the bar.
        Column(
            Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState())
                .then(if (showStatus) Modifier else Modifier.navigationBarsPadding())
                .padding(start = 16.dp, top = 12.dp, end = 16.dp, bottom = 8.dp),
        ) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                       .background(if (dark) Color(0xFF1C1C1E) else Color(0xFFF2F2F7))) {
                TableRow("Source", state.title, R.drawable.ic_folder, foreground, "›") {
                    openSvg.launch(arrayOf("image/svg+xml"))
                }
                for (menu in listOf(DemoMenu.metalLines, DemoMenu.metal, DemoMenu.lighting)) {
                    RowDivider(dark)
                    MenuRow(menu, state, foreground)
                }
                for (slider in listOf(DemoSlider.lightingExposure, DemoSlider.lightingRotation, DemoSlider.grayscale,
                                      DemoSlider.restingTilt, DemoSlider.restingSpin,
                                      DemoSlider.autoRotationSpeed)) {
                    RowDivider(dark)
                    SliderRow(slider, state, foreground)
                }
                RowDivider(dark)
                MenuRow(DemoMenu.entrance, state, foreground) {
                    // The badge it is over goes with the view.
                    ready = null
                    state.entrancesPicked++
                }
                RowDivider(dark)
                SliderRow(DemoSlider.entranceDuration, state, foreground)
                RowDivider(dark)
                MenuRow(DemoMenu.backLogo, state, foreground,
                        openFile = { openBackLogo.launch(arrayOf("image/svg+xml")) })
                RowDivider(dark)
                SliderRow(DemoSlider.backLogoScale, state, foreground)
                RowDivider(dark)
                BackTextRow(state, foreground)
                RowDivider(dark)
                SliderRow(DemoSlider.backTextScale, state, foreground)
                for (menu in listOf(DemoMenu.backOrder, DemoMenu.backArrangement)) {
                    RowDivider(dark)
                    MenuRow(menu, state, foreground)
                }
                RowDivider(dark)
                TableRow("Export GLB", null, R.drawable.ic_export, foreground, null,
                         enabled = ready != null && !saving) {
                    status = "saving ${state.title}.glb…"
                    saveGlb.launch("${state.title}.glb")
                }
            }
        }
        // Above the system's navigation bar, which the window is drawn under.
        if (showStatus) {
            Text(status, Modifier.navigationBarsPadding().padding(start = 16.dp, end = 16.dp, bottom = 8.dp),
                 fontFamily = FontFamily.Monospace, fontSize = 11.sp, color = Color(0xFF8E8E93),
                 maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        }
    }
}

/** Where the badge would be, when it could not be made: that it could not, and why. */
@Composable
private fun Failure(error: Throwable, foreground: Color) {
    Column(Modifier.padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(painterResource(R.drawable.ic_warning), contentDescription = null, tint = Color(0xFF8E8E93),
             modifier = Modifier.size(36.dp))
        Text(stringResource(R.string.badge_failed), Modifier.padding(top = 8.dp), color = foreground,
             fontSize = 16.sp)
        Text(error.reason, Modifier.padding(top = 4.dp), color = Color(0xFF8E8E93), fontSize = 13.sp,
             textAlign = TextAlign.Center, maxLines = 4, overflow = TextOverflow.Ellipsis)
    }
}

/** A row of the table: an icon and a name, then what is set, then a mark of what a tap does. */
@Composable
private fun TableRow(
    /** What the row is: its accessibility name. */
    title: String,
    value: String?,
    icon: Int,
    foreground: Color,
    accessory: String?,
    enabled: Boolean = true,
    /** Null for a row that is only a heading, as a slider's is over it. */
    onClick: (() -> Unit)?,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .alpha(if (enabled) 1f else 0.35f)
            .then(if (onClick != null) Modifier.clickable(enabled = enabled, onClick = onClick) else Modifier)
            .semantics { contentDescription = title }
            .heightIn(min = 48.dp)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = Color(0xFF0A84FF),
             modifier = Modifier.size(22.dp))
        Text(title, Modifier.padding(start = 14.dp).weight(1f), color = foreground, fontSize = 16.sp)
        if (value != null) {
            Text(value, Modifier.widthIn(max = 180.dp), color = Color(0xFF8E8E93), fontSize = 16.sp, maxLines = 1,
                 overflow = TextOverflow.Ellipsis)
        }
        if (accessory != null) {
            Text(accessory, Modifier.padding(start = 8.dp), color = Color(0xFFC7C7CC), fontSize = 18.sp)
        }
    }
}

/**
 * A slider's row: its value, which can be copied into an app, over the slider that sets it. Under
 * the icon, a button sets the value back; it is off while the value is on its reset value.
 */
@Composable
private fun SliderRow(slider: DemoSlider, state: DemoState, foreground: Color) {
    val value = slider.get(state.settings)
    Column {
        TableRow(slider.title, slider.text(value), slider.icon, foreground, null, onClick = null)
        Row(verticalAlignment = Alignment.CenterVertically) {
            // As wide as the row's icon and the gap after it, the button centred under the icon.
            Box(Modifier.width(52.dp).padding(start = 9.dp)) {
                IconButton(
                    { state.settings = slider.reset(state.settings) },
                    Modifier.size(36.dp),
                    enabled = !slider.isReset(state.settings),
                    colors = IconButtonDefaults.iconButtonColors(contentColor = Color(0xFF0A84FF)),
                ) {
                    Icon(painterResource(R.drawable.ic_reset), contentDescription = "Reset ${slider.title}",
                         modifier = Modifier.size(20.dp))
                }
            }
            Slider(
                value = value,
                onValueChange = {
                    val settings = slider.apply(state.settings, it)
                    if (settings != state.settings) state.settings = settings
                },
                valueRange = slider.range,
                steps = slider.steps,
                modifier = Modifier.weight(1f).padding(end = 16.dp)
                    .semantics { contentDescription = slider.title },
            )
        }
    }
}

/** The line between rows, from under the names to the edge. */
@Composable
private fun RowDivider(dark: Boolean) {
    Box(Modifier.fillMaxWidth().padding(start = 52.dp).height(0.5.dp)
            .background(if (dark) Color(0xFF38383A) else Color(0xFFC6C6C8)))
}

/** The row that sets the text on the badge's back, in a dialog: it is engraved once it is done. */
@Composable
private fun BackTextRow(state: DemoState, foreground: Color) {
    /** The text as it is typed, while the dialog is open. */
    var draft by remember { mutableStateOf<TextFieldValue?>(null) }
    TableRow(stringResource(R.string.back_text), state.settings.backTextShown, R.drawable.ic_text, foreground, "›") {
        val text = state.settings.backText
        draft = TextFieldValue(text, TextRange(text.length))
    }
    draft?.let { typed ->
        val focus = remember { FocusRequester() }
        AlertDialog(
            onDismissRequest = { draft = null },
            title = { Text(stringResource(R.string.back_text)) },
            text = {
                Column {
                    Text(stringResource(R.string.back_text_hint))
                    OutlinedTextField(
                        value = typed,
                        onValueChange = { draft = it },
                        modifier = Modifier.fillMaxWidth().padding(top = 16.dp).focusRequester(focus),
                        placeholder = { Text(stringResource(R.string.back_text_example)) },
                        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                        singleLine = true,
                    )
                    // Ready to type in.
                    LaunchedEffect(focus) { focus.requestFocus() }
                }
            },
            confirmButton = {
                TextButton({
                    state.settings = state.settings.copy(backText = typed.text)
                    draft = null
                }) { Text(stringResource(android.R.string.ok)) }
            },
            dismissButton = {
                TextButton({ draft = null }) { Text(stringResource(android.R.string.cancel)) }
            },
        )
    }
}

/**
 * A row that opens `menu`, its choices checked as they are set. [openFile] asks for the file of a
 * choice that takes one. [onPick] is told of every other choice picked, the one already set too.
 */
@Composable
private fun MenuRow(
    menu: DemoMenu,
    state: DemoState,
    foreground: Color,
    openFile: () -> Unit = {},
    onPick: () -> Unit = {},
) {
    var open by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxWidth()) {
        TableRow(menu.title, menu.current(state.settings), menu.icon, foreground, "⌄") { open = true }
        // The choices open at the row's end, under what is set.
        Box(Modifier.align(Alignment.BottomEnd)) {
            DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                for (item in menu.items) {
                    DropdownMenuItem(
                        text = { Text(if (item.isOn(state.settings)) "✓  ${item.title}" else "    ${item.title}") },
                        onClick = {
                            open = false
                            if (item.opensFile) {
                                openFile()
                            } else {
                                state.settings = item.apply(state.settings)
                                onPick()
                            }
                        },
                    )
                }
            }
        }
    }
}

/** The bundled samples `--ez list true` sets in a list, by asset name and title. */
private val listed = listOf(
    "namiura" to "Namiura",
    "sample-badge" to "Seal",
    "pin-with-stroke" to "Pin",
    "fuji" to "Fuji",
    "many-colour-cells" to "Colour wheel",
    "wreathed-emblem" to "Wreath",
)

/** Badges in a scrolling list: a drag on one turns it, a swipe beside it scrolls. */
@Composable
fun BadgeList(settings: DemoSettings, modifier: Modifier = Modifier, stills: Boolean = false) {
    val context = LocalContext.current
    LazyColumn(modifier.fillMaxSize()) {
        items(listed) { (name, title) ->
            Text(title, Modifier.padding(start = 16.dp, top = 24.dp), fontSize = 16.sp,
                 color = Color(0xFF8E8E93))
            // Narrower than the list, so there is room beside it to scroll.
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                val svg = remember(name) { sample(context, name) }
                if (stills) {
                    val still by produceState<ImageBitmap?>(null, name, settings) {
                        value = LusterSnapshot.bitmap(context, svg, settings.options, settings.appearance,
                                                      pixelSize = 520).asImageBitmap()
                    }
                    still?.let { Image(it, title, Modifier.size(260.dp)) }
                        ?: Box(Modifier.size(260.dp))
                } else {
                    LusterView(
                        source = svg,
                        modifier = Modifier.size(260.dp),
                        options = settings.options,
                        appearance = settings.appearance,
                    )
                }
            }
        }
    }
}
