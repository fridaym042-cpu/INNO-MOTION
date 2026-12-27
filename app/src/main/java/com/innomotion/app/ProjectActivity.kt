package com.innomotion.app

import android.app.Activity
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.OpenableColumns
import android.view.Gravity
import android.view.View
import android.widget.*
import com.innomotion.app.Ui.button
import com.innomotion.app.Ui.dp
import com.innomotion.app.Ui.label

class ProjectActivity : Activity() {
    private val store by lazy { ProjectStore(this) }
    private lateinit var p: Project
    private lateinit var timeline: Timeline
    private lateinit var stage: Stage
    private lateinit var panel: LinearLayout
    private lateinit var addButton: ImageView
    private var mode = ""
    private val panelColor = 0xFF17181C.toInt()
    private var audioOnly = false
    private lateinit var clock: TextView
    private lateinit var playButton: ImageView
    private var playing = false
    private var last = 0L
    private val undo = ArrayList<List<Clip>>()
    private val redo = ArrayList<List<Clip>>()
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            if (!playing) return
            val now = SystemClock.elapsedRealtime()
            timeline.time = minOf(timeline.end(), timeline.time + now - last)
            last = now
            sync()
            if (timeline.time >= timeline.end()) pause() else handler.postDelayed(this, 33)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        p = store.load(intent.getStringExtra("id") ?: "") ?: return finish()
        window.statusBarColor = panelColor; window.navigationBarColor = panelColor
        clock = label("", 13f, Ui.NEON)
        timeline = Timeline(this) { p.clips }
        timeline.onSeek = { pause(); sync() }
        timeline.beforeEdit = { pause(); remember() }
        timeline.afterEdit = { changed() }
        val ratio = when (p.aspect) { "16:9" -> 16f / 9; "1:1" -> 1f; else -> 9f / 16 }
        stage = Stage(this, ratio) { p.clips }
        stage.onStart = { pause(); timeline.selected?.takeIf { it.type != "audio" }?.let { remember() } }
        stage.onChange = { dx, dy, grow, turn ->
            timeline.selected?.takeIf { it.type != "audio" }?.let { c ->
                val v = c.valuesAt(timeline.time)
                put(c, listOf(v[0] + dx, v[1] + dy, (v[2] * grow).coerceIn(0.05f, 10f), v[3] + turn, v[4]))
                sync()
            }
        }
        stage.onEnd = { store.save(p) }
        val preview = FrameLayout(this).apply {
            setBackgroundColor(0xFF000000.toInt())
            addView(stage, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
        }
        playButton = icon(R.drawable.i_play, "Play") { if (playing) pause() else play() }
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(0xFF000000.toInt()) }
        fun tinted(res: Int, name: String, onTap: () -> Unit) = icon(res, name, onTap).apply { setPadding(dp(10), dp(8), dp(10), dp(8)) }
        val header = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL; setBackgroundColor(panelColor) }
        header.addView(tinted(R.drawable.i_backarrow, "Back") { finish() })
        header.addView(label(p.name, 15f).apply { maxLines = 1 }, LinearLayout.LayoutParams(0, -2, 1f))
        header.addView(tinted(R.drawable.i_export, "Export, not available yet") { toast("Video export isn't built yet") }.apply {
            background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = dp(8).toFloat(); setStroke(dp(1), Ui.NEON) }
            elevation = dp(4).toFloat(); alpha = 0.6f })
        header.addView(label("INNO MOTION", 12f, Ui.NEON).apply { setPadding(dp(8), 0, dp(10), 0) })
        root.addView(header)
        root.addView(preview, LinearLayout.LayoutParams(-1, 0, 1f))
        val controls = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL; setBackgroundColor(panelColor) }
        listOf(tinted(R.drawable.i_undo, "Undo") { swap(undo, redo) }, tinted(R.drawable.i_redo, "Redo") { swap(redo, undo) })
            .forEach { controls.addView(it) }
        controls.addView(clock.apply { gravity = Gravity.CENTER }, LinearLayout.LayoutParams(0, -2, 1f))
        listOf(tinted(R.drawable.i_back1, "Back one frame") { step(-1) }, playButton,
            tinted(R.drawable.i_fwd1, "Forward one frame") { step(1) }, tinted(R.drawable.i_key, "Keyframe") { toggleKey() })
            .forEach { controls.addView(it) }
        playButton.setPadding(dp(10), dp(8), dp(10), dp(8))
        root.addView(controls)
        val area = FrameLayout(this)
        area.addView(timeline, FrameLayout.LayoutParams(-1, -1))
        addButton = tinted(R.drawable.i_plus, "Add layer") { mode = "add"; panel() }.apply {
            background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(0xFF14B8A6.toInt()) }
            setPadding(dp(14), dp(14), dp(14), dp(14))
        }
        area.addView(addButton, FrameLayout.LayoutParams(dp(56), dp(56), Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(16), dp(16)) })
        root.addView(area, LinearLayout.LayoutParams(-1, dp(250)))
        panel = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(panelColor); setPadding(dp(4), dp(4), dp(4), dp(4)) }
        root.addView(panel)
        stage.selected = { timeline.selected }
        timeline.onSelect = { mode = ""; panel(); sync() }
        panel()
        setContentView(root)
        if (p.clips.isEmpty()) p.old.forEach { add(Uri.parse(it.first), it.second) }
        stage.post { sync() }
    }

    private fun panel() {
        panel.removeAllViews()
        val c = timeline.selected?.takeIf { s -> p.clips.any { it === s } }
        if (c == null && mode != "add") mode = ""
        val open = c != null || mode == "add"
        addButton.visibility = if (open) View.GONE else View.VISIBLE
        (addButton.parent as View).let { a -> a.layoutParams?.let { it.height = dp(if (open) 180 else 250); a.layoutParams = it } }
        panel.visibility = if (open) View.VISIBLE else View.GONE
        panel.layoutParams?.let { it.height = dp(210); panel.layoutParams = it }
        if (c == null) {
            if (!open) return
            row(listOf(item(R.drawable.i_plus, "Media") { mode = ""; audioOnly = false; pick() },
                item(R.drawable.i_beat, "Audio") { mode = ""; audioOnly = true; pick() },
                item(R.drawable.i_text, "Text") { mode = ""; textDialog(null) }), 3)
            row(listOf(item(R.drawable.i_shape, "Shape") { mode = ""; shapes() },
                item(R.drawable.i_backarrow, "Close") { mode = ""; panel() }), 3)
            return
        }
        val visual = c.type != "audio"
        if (mode == "beats") {
            row(listOf(item(R.drawable.i_plus, "Add / remove beat") { markBeat() },
                item(R.drawable.i_beat, "Auto beats") { beats() },
                item(R.drawable.i_delete, "Clear all") { remember(); c.beats = emptyList(); changed() },
                item(R.drawable.i_backarrow, "Done") { mode = ""; panel() }), 4)
            row(listOf(playButtonCopy()), 1)
            return
        }
        if (mode == "volume") {
            panel.addView(label("Volume", 14f, Ui.NEON))
            panel.addView(SeekBar(this).apply {
                max = 100; progress = (c.vol * 100).toInt()
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onStartTrackingTouch(bar: SeekBar) { remember() }
                    override fun onProgressChanged(bar: SeekBar, value: Int, fromUser: Boolean) { if (fromUser) { c.vol = value / 100f; sync() } }
                    override fun onStopTrackingTouch(bar: SeekBar) { store.save(p) }
                })
            }, LinearLayout.LayoutParams(-1, 0, 1f))
            row(listOf(item(R.drawable.i_backarrow, "Done") { mode = ""; panel() }), 1)
            return
        }
        if (mode.isNotEmpty() && visual) { transformPanel(c); return }
        row(listOf(item(R.drawable.i_backarrow, "Back") { timeline.selected = null; mode = ""; panel(); sync() },
            item(R.drawable.i_split, "Split") { split() },
            item(R.drawable.i_copy, "Duplicate") { edit { x -> p.clips.add(p.clips.indexOf(x), x.copy(start = x.start + x.len)) } },
            item(R.drawable.i_up, "Up") { edit { move(it, -1) } },
            item(R.drawable.i_down, "Down") { edit { move(it, 1) } },
            item(R.drawable.i_delete, "Delete") { edit { p.clips.remove(it); timeline.selected = null } }), 6)
        row(listOf(item(R.drawable.i_split, "Trim start") { trim(true) }, item(R.drawable.i_split, "Trim end") { trim(false) }), 2)
        val tools = mutableListOf<View>()
        if (c.type == "video" || c.type == "audio") tools.add(tile(R.drawable.i_values, "Volume") { mode = "volume"; panel() })
        if (visual) tools.add(tile(R.drawable.i_values, "Move & Transform") { mode = "Move"; panel() })
        if (c.type == "text" || c.type == "shape") tools.add(tile(R.drawable.i_shape, "Color & Fill") { edit { x ->
            val colors = listOf("#FFFFFF", "#00FF9C", "#FF3B5C", "#FFD84D", "#3B82FF", "#000000")
            x.uri = colors[(colors.indexOf(x.uri) + 1) % colors.size] } })
        if (c.type == "text") tools.add(tile(R.drawable.i_text, "Edit Text") { textDialog(c) })
        if (c.type == "video" || c.type == "audio") tools.add(tile(R.drawable.i_beat, "Beat Marks") { mode = "beats"; panel() })
        if (visual) {
            tools.add(tile(R.drawable.i_values, "Effects") { effects() })
            tools.add(tile(R.drawable.i_ease, "Animation") { animations() })
            tools.add(tile(R.drawable.i_ease, "Easing") { ease() })
            tools.add(tile(R.drawable.i_copy, "Copy Key") { copyKey() })
            tools.add(tile(R.drawable.i_paste, "Paste Key") { pasteKey() })
        }
        tools.chunked(3).forEach { row(it, 3) }
    }

    private fun tile(res: Int, name: String, onTap: () -> Unit) = item(res, name, onTap).apply {
        gravity = Gravity.CENTER
        val colors = intArrayOf(0xFF00FF9C.toInt(), 0xFF38BDF8.toInt(), 0xFFFF5CA8.toInt(), 0xFFFFD84D.toInt(), 0xFFB388FF.toInt(), 0xFFFF8A4C.toInt())
        val accent = colors[Math.floorMod(name.hashCode(), colors.size)]
        (getChildAt(0) as ImageView).setColorFilter(accent)
        background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = dp(14).toFloat(); setColor((accent and 0x00FFFFFF) or 0x26000000); setStroke(dp(3), 0xFF17181C.toInt()) }
    }

    private fun playButtonCopy() = tile(R.drawable.i_play, "Play / pause, tap beats as you listen") { if (playing) pause() else play() }

    private fun markBeat() {
        val c = timeline.selected ?: return
        if (timeline.time < c.start || timeline.time > c.start + c.len) return toast("Put the line inside the clip")
        val at = c.source(timeline.time)
        remember()
        val near = c.beats.firstOrNull { Math.abs(it - at) < 100 }
        c.beats = if (near != null) c.beats.filter { it != near } else (c.beats + at).sorted()
        store.save(p); timeline.invalidate()
    }

    private fun row(row: List<View>, columns: Int) {
        val line = LinearLayout(this)
        row.forEach { line.addView(it, LinearLayout.LayoutParams(0, -2, 1f)) }
        repeat(columns - row.size) { line.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f)) }
        panel.addView(line, LinearLayout.LayoutParams(-1, 0, 1f))
    }

    private fun addLayer(type: String, name: String) {
        pause(); remember()
        val clip = Clip("#FFFFFF", type, name, timeline.time, 3000, 0, 600_000)
        p.clips.add(0, clip); timeline.selected = clip
        changed()
    }

    private fun choose(title: String, items: List<String>, done: (Int) -> Unit) {
        android.app.AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert).setTitle(title)
            .setItems(items.toTypedArray()) { _, i -> done(i) }.show()
    }

    private fun shapes() = choose("Add shape", listOf("Square", "Circle")) { addLayer("shape", if (it == 0) "Square" else "Circle") }

    private fun textDialog(c: Clip?) {
        val input = EditText(this).apply { setText(c?.name ?: ""); hint = "Your text" }
        android.app.AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert).setTitle("Text").setView(input)
            .setPositiveButton("OK") { _, _ ->
                val value = input.text.toString().trim()
                if (value.isNotEmpty()) { if (c == null) addLayer("text", value) else edit { it.name = value } }
            }.setNegativeButton("Cancel", null).show()
    }

    private fun effects() {
        if (timeline.selected?.type.let { it == null || it == "audio" }) return toast("Tap a picture layer first")
        choose("Effects", listOf("None", "Black and white", "Sepia", "Invert", "Shake", "Zoom pulse")) { n -> edit { it.fx = n } }
    }

    private fun animations() {
        val c = timeline.selected?.takeIf { it.type != "audio" } ?: return toast("Tap a picture layer first")
        choose("Animation (replaces keyframes)", listOf("Zoom in", "Slide in", "Spin in", "Fade in", "Fade out", "Remove animation")) { n ->
            edit {
                val rest = c.valuesAt(c.start + c.len / 2)
                val from = rest.toMutableList()
                when (n) { 0 -> from[2] *= 0.5f; 1 -> from[0] -= 1f; 2 -> from[3] -= 360f; 3, 4 -> from[4] = 0f }
                val dur = minOf(500L, c.len / 2)
                c.base = rest
                c.keys = when (n) {
                    5 -> emptyList()
                    4 -> listOf(Key(c.off + c.len - dur, rest, 3), Key(c.off + c.len, from, 3))
                    else -> listOf(Key(c.off, from, 2), Key(c.off + dur, rest, 3))
                }
            }
        }
    }

    private fun transformPanel(c: Clip) {
        val top = LinearLayout(this)
        listOf("Done", "Move", "Rotate", "Scale", "Opacity").forEach { name ->
            top.addView(label(name, 14f, if (name == mode) Ui.NEON else 0xFFFFFFFF.toInt()).apply {
                gravity = Gravity.CENTER; setPadding(0, dp(8), 0, dp(8)); contentDescription = name
                text = when (name) { "Done" -> "\u2713"; "Move" -> "\u2725"; "Rotate" -> "\u27F3"; "Scale" -> "\u2922"; else -> "\u25D0" }; textSize = 24f
                setOnClickListener { mode = if (name == "Done") "" else name; panel() }
            }, LinearLayout.LayoutParams(0, -2, 1f))
        }
        panel.addView(top)
        val readout = label("", 13f, Ui.NEON).apply { gravity = Gravity.CENTER; setOnClickListener { values() } }
        fun show() {
            val v = c.valuesAt(timeline.time)
            readout.text = when (mode) {
                "Move" -> "X %.1f%%   Y %.1f%%".format(v[0] * 100, v[1] * 100)
                "Rotate" -> "%.1f\u00B0".format(v[3])
                "Scale" -> "%.1f%%".format(v[2] * 100)
                else -> "%.0f%%".format(v[4] * 100)
            } + "   (tap to type)"
        }
        fun slider(index: Int): SeekBar {
            val low = when (index) { 0, 1 -> -1f; 2 -> 0.05f; 3 -> -180f; else -> 0f }
            val high = when (index) { 0, 1 -> 1f; 2 -> 4f; 3 -> 180f; else -> 1f }
            var editing = false
            return SeekBar(this).apply {
                max = 1000
                progress = ((c.valuesAt(timeline.time)[index] - low) / (high - low) * 1000).toInt().coerceIn(0, 1000)
                progressTintList = android.content.res.ColorStateList.valueOf(Ui.NEON)
                thumbTintList = progressTintList
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onStartTrackingTouch(bar: SeekBar) {
                        editing = timeline.time >= c.start && timeline.time <= c.start + c.len
                        if (editing) { pause(); remember() } else toast("Put the green line inside the clip")
                    }
                    override fun onProgressChanged(bar: SeekBar, value: Int, fromUser: Boolean) {
                        if (!fromUser || !editing) return
                        val v = c.valuesAt(timeline.time).toMutableList()
                        v[index] = low + (high - low) * value / 1000f
                        put(c, v); sync(); show()
                    }
                    override fun onStopTrackingTouch(bar: SeekBar) { if (editing) store.save(p); editing = false }
                })
            }
        }
        val indexes = when (mode) { "Move" -> listOf(0, 1); "Rotate" -> listOf(3); "Scale" -> listOf(2); else -> listOf(4) }
        indexes.forEach { i ->
            if (mode == "Move") panel.addView(label(if (i == 0) "Left / right" else "Up / down", 12f))
            panel.addView(slider(i), LinearLayout.LayoutParams(-1, 0, 1f))
        }
        show()
        panel.addView(readout)
    }

    private fun tool(s: String, onTap: () -> Unit) = button(s, false, onTap).apply {
        textSize = 13f; gravity = Gravity.CENTER; setPadding(dp(12), dp(10), dp(12), dp(10))
    }

    private fun icon(res: Int, name: String, onTap: () -> Unit): ImageView = ImageView(this).apply {
        setImageResource(res)
        contentDescription = name
        setPadding(dp(13), dp(9), dp(13), dp(9))
        val v = android.util.TypedValue()
        theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, v, true)
        setBackgroundResource(v.resourceId)
        setOnClickListener { onTap() }
    }

    private fun item(res: Int, name: String, onTap: () -> Unit) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        minimumWidth = dp(52)
        addView(icon(res, name, onTap))
        addView(label(name, 10f).apply { gravity = Gravity.CENTER })
    }

    private fun bar(vararg views: View) = LinearLayout(this).apply {
        gravity = Gravity.CENTER
        setPadding(dp(4), dp(4), dp(4), dp(4))
        views.forEach { addView(it, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(3); marginEnd = dp(3) }) }
    }

    private fun play() {
        if (p.clips.isEmpty()) return
        if (timeline.time >= timeline.end()) timeline.time = 0
        playing = true; playButton.setImageResource(R.drawable.i_pause)
        last = SystemClock.elapsedRealtime()
        handler.post(tick)
    }

    private fun pause() {
        if (!playing) return
        playing = false; playButton.setImageResource(R.drawable.i_play)
        handler.removeCallbacks(tick)
        sync()
    }

    private fun step(frames: Int) {
        pause()
        timeline.time = (timeline.time + frames * 1000L / p.fps).coerceIn(0, timeline.end())
        sync()
    }

    private fun sync() {
        val t = timeline.time
        stage.show(t, playing)
        clock.text = "%d:%05.2f".format(t / 60000, t % 60000 / 1000f)
        timeline.invalidate()
    }

    private var copied: Key? = null

    private fun keyHere(c: Clip) = c.keys.firstOrNull { Math.abs(it.t - c.source(timeline.time)) <= 500L / p.fps + 1 }

    /** Writes to the keyframe at the playhead once a clip is animated, otherwise to the whole clip. */
    private fun put(c: Clip, v: List<Float>, ease: Int? = null) {
        if (c.keys.isEmpty()) { c.base = v; return }
        val old = keyHere(c)
        val key = Key(old?.t ?: c.source(timeline.time), v, ease ?: old?.ease ?: 0)
        c.keys = (c.keys.filter { it !== old } + key).sortedBy { it.t }
    }

    private fun picture(action: (Clip) -> Unit) {
        val c = timeline.selected?.takeIf { it.type != "audio" } ?: return toast("Tap a video or image clip first")
        if (timeline.time < c.start || timeline.time > c.start + c.len) return toast("Put the green line inside the clip")
        pause(); remember(); action(c); changed()
    }

    private fun toggleKey() = picture { c ->
        val old = keyHere(c)
        if (old != null) {
            c.keys = c.keys.filter { it !== old }
            if (c.keys.isEmpty()) c.base = old.v
        } else c.keys = (c.keys + Key(c.source(timeline.time), c.valuesAt(timeline.time))).sortedBy { it.t }
        Unit
    }

    private fun ease() = picture { c ->
        val k = c.keys.lastOrNull { it.t <= c.source(timeline.time) + 40 }
        if (k == null) toast("Add a keyframe first") else {
            val next = (k.ease + 1) % EASES.size
            c.keys = c.keys.map { if (it === k) it.copy(ease = next) else it }
            toast(EASES[next])
        }
    }

    private fun copyKey() {
        copied = timeline.selected?.let { keyHere(it) }
        toast(if (copied == null) "Put the green line on a diamond" else "Keyframe copied")
    }

    private fun pasteKey() {
        val k = copied ?: return toast("Copy a keyframe first")
        picture { c ->
            val old = keyHere(c)
            c.keys = (c.keys.filter { it !== old } + k.copy(t = c.source(timeline.time))).sortedBy { it.t }
        }
    }

    private fun values() {
        val c = timeline.selected?.takeIf { it.type != "audio" } ?: return toast("Tap a video or image clip first")
        pause()
        val v = c.valuesAt(timeline.time)
        val names = listOf("X (% of width)", "Y (% of height)", "Scale (%)", "Rotation (degrees)", "Opacity (%)")
        val factor = listOf(100f, 100f, 100f, 1f, 100f)
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(20), 0, dp(20), 0) }
        val inputs = names.mapIndexed { i, n ->
            box.addView(label(n, 12f))
            EditText(this).apply {
                inputType = android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_DECIMAL or android.text.InputType.TYPE_NUMBER_FLAG_SIGNED
                setText((v[i] * factor[i]).toString()); box.addView(this)
            }
        }
        android.app.AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert).setTitle("Transform")
            .setView(ScrollView(this).apply { addView(box) })
            .setPositiveButton("Apply") { _, _ -> picture { clip ->
                put(clip, List(5) { (inputs[it].text.toString().toFloatOrNull()?.div(factor[it])) ?: v[it] })
            } }
            .setNegativeButton("Cancel", null).show()
    }

    private fun snapshot() = p.clips.map { it.copy() }
    private fun remember() { undo.add(snapshot()); if (undo.size > 30) undo.removeAt(0); redo.clear() }

    private fun changed() {
        store.save(p); sync(); panel()
    }

    private fun swap(from: ArrayList<List<Clip>>, to: ArrayList<List<Clip>>) {
        if (from.isEmpty()) return
        pause(); to.add(snapshot())
        p.clips.clear(); p.clips.addAll(from.removeAt(from.lastIndex))
        timeline.selected = null
        changed()
    }

    private fun edit(action: (Clip) -> Unit) {
        val c = timeline.selected ?: return toast("Tap a clip first")
        pause(); remember(); action(c); changed()
    }

    private fun move(c: Clip, by: Int) {
        val i = p.clips.indexOf(c)
        val j = (i + by).coerceIn(0, p.clips.lastIndex)
        p.clips.removeAt(i); p.clips.add(j, c)
    }

    private fun trim(start: Boolean) {
        val c = timeline.selected ?: return
        val cut = timeline.time - c.start
        if (cut < 100 || cut > c.len - 100) return toast("Put the green line inside the clip")
        edit {
            if (start) { it.start += cut; it.off += cut; it.len -= cut } else it.len = cut
        }
    }

    private fun split() {
        val c = timeline.selected ?: return toast("Tap a clip first")
        val cut = timeline.time - c.start
        if (cut < 100 || cut > c.len - 100) return toast("Put the green line inside the clip")
        edit {
            p.clips.add(p.clips.indexOf(it) + 1, it.copy(start = it.start + cut, len = it.len - cut, off = it.off + cut))
            it.len = cut
        }
    }

    private fun beats() {
        val c = timeline.selected?.takeIf { it.type != "image" } ?: return toast("Tap an audio or video clip first")
        toast("Finding beats...")
        Thread {
            val found = runCatching { Beats.find(applicationContext, c.uri) }.getOrNull()
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                val target = p.clips.firstOrNull { it === c }
                if (found == null || target == null) toast("Couldn't read beats from this clip")
                else { remember(); target.beats = found; changed(); toast("${found.size} beats marked") }
            }
        }.start()
    }

    private fun pick() {
        pause()
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, if (audioOnly) arrayOf("audio/*") else arrayOf("video/*", "image/*", "audio/*"))
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), 1)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 1 || resultCode != RESULT_OK || data == null) return
        val many = data.clipData
        val uris = if (many != null) (0 until many.itemCount).map { many.getItemAt(it).uri } else listOfNotNull(data.data)
        remember()
        uris.forEach { uri ->
            runCatching { contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            val name = contentResolver.query(uri, null, null, null, null)?.use {
                if (it.moveToFirst()) it.getString(it.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) else null
            } ?: "Media"
            add(uri, name)
        }
        changed()
    }

    /** New clips become a new top layer starting at the playhead. */
    private fun add(uri: Uri, name: String) {
        runCatching {
            val type = contentResolver.getType(uri)!!.substringBefore('/')
            val length = if (type == "image") 3000L else MediaMetadataRetriever().let {
                it.setDataSource(this, uri)
                val v = it.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toLong()
                it.release(); v
            }
            val max = if (type == "image") 600_000L else length
            val clip = Clip(uri.toString(), type, name, timeline.time, length, 0, max)
            p.clips.add(0, clip); timeline.selected = clip
        }.onFailure { toast("Couldn't add $name") }
    }

    override fun onPause() {
        if (::timeline.isInitialized) { pause(); stage.release() }
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        if (::timeline.isInitialized) stage.post { sync() }
    }

    private fun toast(s: String) = Toast.makeText(this, s, Toast.LENGTH_SHORT).show()
}
