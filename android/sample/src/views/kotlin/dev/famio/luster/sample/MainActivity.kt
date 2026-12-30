package dev.famio.luster.sample

import android.os.Bundle
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.PopupMenu
import android.widget.SeekBar
import android.widget.TextView
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.DrawableRes
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.updatePadding
import androidx.lifecycle.lifecycleScope
import dev.famio.luster.LusterBadge
import dev.famio.luster.LusterSource
import dev.famio.luster.LusterState
import dev.famio.luster.LusterView
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/**
 * The View demo: the same as the Compose app, with
 * `dev.famio.luster.LusterView` laid out in Android Views. The badge is above,
 * and below it a table of rows that open another source, set the metal lines,
 * the metal, the lighting and its exposure and rotation, the resting tilt and
 * spin, the auto rotation speed, the entrance and how long it takes, engrave a
 * logo and a text on the back, and export the badge as a GLB. Picking an
 * entrance puts a new badge view in the old one's place, so it brings the badge
 * on from the resting pose as a new view does. The table scrolls down to the
 * window's bottom edge, under the navigation bar. A badge that cannot be made
 * says why where it would be, or in a toast while another is there;
 * `--ez status true` shows a status line under the table. See [Launch] for
 * what adb can set.
 */
class MainActivity : AppCompatActivity() {

    private lateinit var badge: LusterView
    private lateinit var status: TextView
    private lateinit var sourceRow: View
    private lateinit var backTextRow: View
    private lateinit var exportRow: View
    private val menuRows = mutableMapOf<DemoMenu, View>()
    private val sliderRows = mutableMapOf<DemoSlider, View>()

    /** What the Source row calls the document. */
    private var documentTitle = ""
    private var settings = DemoSettings()

    /** The badge on screen, once it is ready: what the Export GLB row writes out. */
    private var ready: LusterBadge? = null

    /** Whether the view has a badge up: one stays there while another is struck, and when that fails. */
    private var showsBadge = false
    private var saving = false
    private val mintStatus = MintStatus()

    private val openSvg = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) lifecycleScope.launch {
            try {
                val (bytes, name) = readSvg(this@MainActivity, uri)
                badge.source = LusterSource.bytes(bytes)
                documentTitle = name
                update()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                status.text = getString(R.string.failed, error.message)
                toast(R.string.open_failed, error.reason)
            }
        }
    }

    private val openBackLogo = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) lifecycleScope.launch {
            try {
                val (bytes, name) = readSvg(this@MainActivity, uri)
                settings = settings.copy(backLogo = BackLogo(name, LusterSource.bytes(bytes)))
                update()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                status.text = getString(R.string.failed, error.message)
                toast(R.string.open_failed, error.reason)
            }
        }
    }

    private val saveGlb = registerForActivityResult(
        ActivityResultContracts.CreateDocument("model/gltf-binary"),
    ) { uri ->
        val ready = ready
        if (uri == null || ready == null) {
            status.text = getString(R.string.not_saved)
            toast(R.string.save_cancelled)
            return@registerForActivityResult
        }
        val name = documentTitle
        val metal = settings.metal
        saving = true
        update()
        lifecycleScope.launch {
            try {
                val size = writeGlb(this@MainActivity, uri, ready, metal)
                status.text = getString(R.string.exported, name, size / 1024)
                toast(R.string.saved, name, size / 1024)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                status.text = getString(R.string.failed, error.message)
                toast(R.string.save_failed, error.reason)
            } finally {
                saving = false
                update()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val launch = Launch.of(intent)
        val (source, title) = launch.document(this)
        documentTitle = title
        settings = launch.settings

        if (launch.bare) {
            // The badge alone, filling the window: a still to compare with the Compose app's.
            badge = LusterView(this)
            setContentView(badge)
            badge.options = settings.options
            badge.appearance = settings.appearance
            badge.source = source
            return
        }

        setContentView(R.layout.activity_main)
        badge = findViewById(R.id.badge)
        status = findViewById(R.id.status)
        if (launch.status) status.visibility = View.VISIBLE
        // The window is drawn under the system's navigation bar. The table scrolls down to the
        // bottom edge, its last row clear of the bar once scrolled up, unless the status line is
        // shown: that sits above the bar.
        val scroll = findViewById<View>(R.id.scroll)
        val statusBottom = status.paddingBottom
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.root)) { _, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.navigationBars())
            if (launch.status) {
                status.updatePadding(bottom = statusBottom + bars.bottom)
            } else {
                scroll.updatePadding(bottom = bars.bottom)
            }
            insets
        }

        val table = findViewById<ViewGroup>(R.id.table)
        // The rows' ripples within its rounded corners.
        table.clipToOutline = true
        sourceRow = addRow(table, R.layout.row, "Source", R.drawable.ic_folder, "›")
        sourceRow.setOnClickListener { openSvg.launch(arrayOf("image/svg+xml")) }
        addMenuRows(table, DemoMenu.metalLines, DemoMenu.metal, DemoMenu.lighting)
        addSliderRows(table, DemoSlider.lightingExposure, DemoSlider.lightingRotation, DemoSlider.grayscale,
                      DemoSlider.restingTilt, DemoSlider.restingSpin, DemoSlider.autoRotationSpeed)
        addMenuRows(table, DemoMenu.entrance)
        addSliderRows(table, DemoSlider.entranceDuration)
        addMenuRows(table, DemoMenu.backLogo)
        addSliderRows(table, DemoSlider.backLogoScale)
        backTextRow = addRow(table, R.layout.row, getString(R.string.back_text), R.drawable.ic_text, "›")
        backTextRow.setOnClickListener { editBackText() }
        addSliderRows(table, DemoSlider.backTextScale)
        addMenuRows(table, DemoMenu.backOrder, DemoMenu.backArrangement)
        exportRow = addRow(table, R.layout.row, "Export GLB", R.drawable.ic_export, null)
        exportRow.setOnClickListener {
            status.text = getString(R.string.saving, documentTitle)
            saveGlb.launch("$documentTitle.glb")
        }

        setUpBadge()
        update()
        badge.source = source
    }

    /** Gives the badge view its placeholder, and has the rows and the status line follow it. */
    private fun setUpBadge() {
        val spinner = findViewById<View>(R.id.spinner)
        val failure = findViewById<View>(R.id.failure)
        val failureReason = findViewById<TextView>(R.id.failure_reason)
        badge.placeholderView = findViewById(R.id.placeholder)
        badge.onStateChange = { state ->
            // The placeholder shows the spinner while minting, and why a badge could not be made.
            val failed = state as? LusterState.Failed
            spinner.visibility = if (failed == null) View.VISIBLE else View.GONE
            failure.visibility = if (failed == null) View.GONE else View.VISIBLE
            failureReason.text = failed?.error?.reason
            ready = (state as? LusterState.Ready)?.badge
            status.text = mintStatus.of(state)
            if (state is LusterState.Ready) showsBadge = true
            if (failed != null && showsBadge) toast(R.string.badge_failed_because, failed.error.reason)
            update()
        }
    }

    /**
     * Puts a new badge view in the old one's place, with everything set as it was, and frees the
     * old one. The new one mints the source again and plays the entrance from the resting pose,
     * with nothing left of a drag or a turn on its own: as a view brings a badge on in an app.
     */
    private fun replaceBadge() {
        val old = badge
        val source = old.source
        // Nothing from the old view reaches the rows or the placeholder after this.
        old.onStateChange = null
        old.placeholderView = null
        val frame = old.parent as ViewGroup
        val index = frame.indexOfChild(old)
        val params = old.layoutParams
        frame.removeView(old)
        old.release()
        badge = LusterView(this).also { it.id = R.id.badge }
        // Under the placeholder, as the old one was.
        frame.addView(badge, index, params)
        ready = null
        showsBadge = false
        setUpBadge()
        // The settings before the document, so the first badge is struck and brought on with them.
        update()
        badge.source = source
    }

    override fun onStart() {
        super.onStart()
        mintStatus.start()
    }

    override fun onStop() {
        mintStatus.stop()
        super.onStop()
    }

    override fun onDestroy() {
        // The view does nothing after: its engine is freed.
        badge.release()
        super.onDestroy()
    }

    /** Adds a row to the table, from [layout], with its icon, name and the mark of what a tap does. */
    private fun addRow(
        table: ViewGroup,
        layout: Int,
        title: String,
        @DrawableRes icon: Int,
        accessory: String?,
    ): View {
        val row = layoutInflater.inflate(layout, table, false)
        row.contentDescription = title
        row.findViewById<ImageView>(R.id.icon).setImageResource(icon)
        row.findViewById<TextView>(R.id.title).text = title
        row.findViewById<TextView>(R.id.accessory).text = accessory
        table.addView(row)
        return row
    }

    /** Adds a row for each of [menus], which opens its choices. */
    private fun addMenuRows(table: ViewGroup, vararg menus: DemoMenu) {
        for (menu in menus) {
            val row = addRow(table, R.layout.row, menu.title, menu.icon, "⌄")
            row.setOnClickListener { showMenu(menu, row.findViewById(R.id.value)) }
            menuRows[menu] = row
        }
    }

    /** Adds a row for each of [sliders]: its value over the slider, and a button that resets it. */
    private fun addSliderRows(table: ViewGroup, vararg sliders: DemoSlider) {
        for (slider in sliders) {
            val row = addRow(table, R.layout.slider_row, slider.title, slider.icon, null)
            val bar = row.findViewById<SeekBar>(R.id.slider)
            setUpSlider(slider, bar)
            row.findViewById<ImageButton>(R.id.reset).apply {
                contentDescription = "Reset ${slider.title}"
                setOnClickListener {
                    settings = slider.reset(settings)
                    bar.progress = slider.progress(slider.get(settings))
                    update()
                }
            }
            sliderRows[slider] = row
        }
    }

    /**
     * Opens [menu]'s choices at the row's end, under what is set, with the one that is set checked.
     * Any choice of the entrance's, the one already set too, puts a new badge view in; one that
     * takes a file asks for it.
     */
    private fun showMenu(menu: DemoMenu, anchor: View) {
        val popup = PopupMenu(this, anchor, Gravity.END)
        menu.items.forEachIndexed { index, item ->
            popup.menu.add(0, index, index, item.title).isChecked = item.isOn(settings)
        }
        // One choice of the group, shown as such.
        popup.menu.setGroupCheckable(0, true, true)
        popup.setOnMenuItemClickListener {
            val item = menu.items[it.itemId]
            if (item.opensFile) {
                openBackLogo.launch(arrayOf("image/svg+xml"))
            } else {
                settings = item.apply(settings)
                if (menu === DemoMenu.entrance) replaceBadge() else update()
            }
            true
        }
        popup.show()
    }

    /** Asks for the text on the badge's back, engraved once it is done. */
    private fun editBackText() {
        val field = EditText(this).apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            setHint(R.string.back_text_example)
            setText(settings.backText)
            setSelection(text.length)
        }
        // In line with the dialog's own text.
        val margin = (20 * resources.displayMetrics.density).toInt()
        val frame = FrameLayout(this).apply {
            setPadding(margin, 0, margin, 0)
            addView(field)
        }
        val dialog = AlertDialog.Builder(this)
            .setTitle(R.string.back_text)
            .setMessage(R.string.back_text_hint)
            .setView(frame)
            .setPositiveButton(android.R.string.ok) { _, _ ->
                settings = settings.copy(backText = field.text.toString())
                update()
            }
            .setNegativeButton(android.R.string.cancel, null)
            .create()
        // Ready to type in.
        field.requestFocus()
        dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_VISIBLE)
        dialog.show()
    }

    /** [slider]'s SeekBar, with a stop for each of the Compose slider's. */
    private fun setUpSlider(slider: DemoSlider, bar: SeekBar) {
        bar.contentDescription = slider.title
        bar.max = slider.intervals
        bar.progress = slider.progress(slider.get(settings))
        bar.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(seekBar: SeekBar, progress: Int, fromUser: Boolean) {
                if (!fromUser) return
                settings = slider.apply(settings, slider.valueAt(progress))
                update()
            }

            override fun onStartTrackingTouch(seekBar: SeekBar) = Unit

            override fun onStopTrackingTouch(seekBar: SeekBar) = Unit
        })
    }

    /** Sets the badge and the rows to what is chosen. Setting what is already set does nothing. */
    private fun update() {
        badge.options = settings.options
        badge.appearance = settings.appearance
        badge.restingTilt = settings.restingTilt
        badge.restingSpin = settings.restingSpin
        badge.autoRotationEnabled = settings.spin != 0f
        badge.autoRotationSpeed = settings.spin
        badge.entrance = settings.entrance
        badge.entranceDurationMillis = settings.entranceDurationMillis

        sourceRow.findViewById<TextView>(R.id.value).text = documentTitle
        backTextRow.findViewById<TextView>(R.id.value).text = settings.backTextShown
        for ((menu, row) in menuRows) {
            row.findViewById<TextView>(R.id.value).text = menu.current(settings)
        }
        for ((slider, row) in sliderRows) {
            row.findViewById<TextView>(R.id.value).text = slider.text(slider.get(settings))
            row.findViewById<View>(R.id.reset).isEnabled = !slider.isReset(settings)
        }
        val canSave = ready != null && !saving
        exportRow.isEnabled = canSave
        exportRow.alpha = if (canSave) 1f else 0.35f
    }
}
