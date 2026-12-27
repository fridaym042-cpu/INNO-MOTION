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
        window.statusBarColor = Ui.BG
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
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Ui.BG) }
        root.addView(bar(tool("Back") { finish() }, clock, tool("+ Add") { pick() }))
        root.addView(preview, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(bar(icon(R.drawable.i_undo, "Undo") { swap(undo, redo) }, icon(R.drawable.i_back1, "Back one frame") { step(-1) },
            playButton, icon(R.drawable.i_fwd1, "Forward one frame") { step(1) }, icon(R.drawable.i_redo, "Redo") { swap(redo, undo) }))
        root.addView(timeline, LinearLayout.LayoutParams(-1, dp(180)))
        root.addView(bar(item(R.drawable.i_split, "Split") { split() },
            item(R.drawable.i_copy, "Copy") { edit { c -> p.clips.add(p.clips.indexOf(c), c.copy(start = c.start + c.len)) } },
            item(R.drawable.i_delete, "Delete") { edit { p.clips.remove(it); timeline.selected = null } },
            item(R.drawable.i_up, "Up") { edit { move(it, -1) } }, item(R.drawable.i_down, "Down") { edit { move(it, 1) } },
            item(R.drawable.i_beat, "Beats") { beats() }))
        root.addView(bar(item(R.drawable.i_key, "Keyframe") { toggleKey() }, item(R.drawable.i_ease, "Easing") { ease() },
            item(R.drawable.i_copy, "Copy key") { copyKey() }, item(R.drawable.i_paste, "Paste key") { pasteKey() },
            item(R.drawable.i_values, "Transform") { values() }))
        setContentView(root)
        if (p.clips.isEmpty()) p.old.forEach { add(Uri.parse(it.first), it.second) }
        stage.post { sync() }
    }

    private fun tool(s: String, onTap: () -> Unit) = button(s, false, onTap).apply {
        textSize = 13f; gravity = Gravity.CENTER; setPadding(dp(12), dp(10), dp(12), dp(10))
    }

    private fun icon(res: Int, name: String, onTap: () -> Unit) = ImageView(this).apply {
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
        store.save(p); sync()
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
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("video/*", "image/*", "audio/*"))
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
