#!/usr/bin/env bash
set -e
cat > 'app/src/main/java/com/innomotion/app/ProjectActivity.kt' <<'INNO_EOF'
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
    private var mode = ""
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
        root.addView(bar(tool("Back") { finish() }, clock))
        root.addView(preview, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(bar(icon(R.drawable.i_undo, "Undo") { swap(undo, redo) }, icon(R.drawable.i_back1, "Back one frame") { step(-1) },
            playButton, icon(R.drawable.i_fwd1, "Forward one frame") { step(1) }, icon(R.drawable.i_redo, "Redo") { swap(redo, undo) },
            icon(R.drawable.i_key, "Keyframe") { toggleKey() }))
        val plus = label("+", 32f, Ui.BG).apply {
            gravity = Gravity.CENTER; includeFontPadding = false; contentDescription = "Add media"
            background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(Ui.NEON) }
            setOnClickListener { pick() }
        }
        val area = FrameLayout(this).apply {
            addView(timeline, FrameLayout.LayoutParams(-1, -1))
            addView(plus, FrameLayout.LayoutParams(dp(56), dp(56), Gravity.BOTTOM or Gravity.END).apply { setMargins(0, 0, dp(14), dp(10)) })
        }
        root.addView(area, LinearLayout.LayoutParams(-1, dp(170)))
        panel = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Ui.CARD); setPadding(dp(8), dp(6), dp(8), dp(6)) }
        root.addView(panel, LinearLayout.LayoutParams(-1, dp(168)))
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
        if (c == null) {
            panel.addView(label("Tap a clip to edit it, or tap + to add media.", 13f).apply { gravity = Gravity.CENTER }, -1, -1)
            return
        }
        val visual = c.type != "audio"
        if (mode.isNotEmpty() && visual) { transformPanel(c); return }
        val tools = mutableListOf(
            item(R.drawable.i_split, "Split") { split() },
            item(R.drawable.i_copy, "Duplicate") { edit { x -> p.clips.add(p.clips.indexOf(x), x.copy(start = x.start + x.len)) } },
            item(R.drawable.i_delete, "Delete") { edit { p.clips.remove(it); timeline.selected = null } },
            item(R.drawable.i_up, "Layer up") { edit { move(it, -1) } },
            item(R.drawable.i_down, "Layer down") { edit { move(it, 1) } })
        if (c.type != "image") tools.add(item(R.drawable.i_beat, "Beats") { beats() })
        if (visual) {
            tools.add(item(R.drawable.i_values, "Transform") { mode = "Move"; panel() })
            tools.add(item(R.drawable.i_ease, "Easing") { ease() })
            tools.add(item(R.drawable.i_copy, "Copy key") { copyKey() })
            tools.add(item(R.drawable.i_paste, "Paste key") { pasteKey() })
        }
        tools.chunked(5).forEach { row ->
            val line = LinearLayout(this)
            row.forEach { line.addView(it, LinearLayout.LayoutParams(0, -2, 1f)) }
            repeat(5 - row.size) { line.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f)) }
            panel.addView(line, LinearLayout.LayoutParams(-1, 0, 1f))
        }
    }

    private fun transformPanel(c: Clip) {
        val top = LinearLayout(this)
        listOf("Done", "Move", "Rotate", "Scale", "Opacity").forEach { name ->
            top.addView(label(name, 14f, if (name == mode) Ui.NEON else 0xFFFFFFFF.toInt()).apply {
                gravity = Gravity.CENTER; setPadding(0, dp(8), 0, dp(8))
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
        fun ruler(index: Int) = Ruler(this, {
            val inside = timeline.time >= c.start && timeline.time <= c.start + c.len
            if (inside) { pause(); remember() } else toast("Put the green line inside the clip")
            inside
        }, { dx ->
            val v = c.valuesAt(timeline.time).toMutableList()
            v[index] = when (index) {
                2 -> (v[2] + dx * 0.005f).coerceIn(0.05f, 10f)
                3 -> v[3] + dx * 0.5f
                4 -> (v[4] + dx * 0.004f).coerceIn(0f, 1f)
                else -> v[index] + dx * 0.002f
            }
            put(c, v); sync(); show()
        }, { store.save(p) })
        val indexes = when (mode) { "Move" -> listOf(0, 1); "Rotate" -> listOf(3); "Scale" -> listOf(2); else -> listOf(4) }
        indexes.forEach { i ->
            if (mode == "Move") panel.addView(label(if (i == 0) "Left / right" else "Up / down (drag sideways)", 10f))
            panel.addView(ruler(i), LinearLayout.LayoutParams(-1, 0, 1f))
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
INNO_EOF
cat > 'app/src/main/java/com/innomotion/app/Stage.kt' <<'INNO_EOF'
package com.innomotion.app

import android.content.Context
import android.graphics.ImageDecoder
import android.graphics.SurfaceTexture
import android.media.MediaPlayer
import android.net.Uri
import android.view.*
import android.widget.FrameLayout
import android.widget.ImageView
import java.util.IdentityHashMap
import kotlin.math.*

/** Composites every live layer with its transform. Drag, pinch and twist edit the selected one. */
class Stage(context: Context, private val ratio: Float, private val clips: () -> List<Clip>) : FrameLayout(context) {
    private class Layer(var view: View? = null, var player: MediaPlayer? = null, var ready: Boolean = false)
    private val layers = IdentityHashMap<Clip, Layer>()
    private var time = 0L
    private var playing = false
    var onStart: () -> Unit = {}
    var onChange: (Float, Float, Float, Float) -> Unit = { _, _, _, _ -> }
    var onEnd: () -> Unit = {}
    private var px = 0f
    private var py = 0f
    private var span = 0f
    private var angle = 0f
    private var moved = false
    var selected: () -> Clip? = { null }
    private var handle = false
    private val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)

    /** Screen positions of the selected layer's corners. */
    private fun corners(): FloatArray? {
        val c = selected() ?: return null
        val v = layers[c]?.view ?: return null
        if (v.alpha == 0f || v.width == 0) return null
        var w = v.width.toFloat(); var h = v.height.toFloat(); var x = 0f; var y = 0f
        val pic = (v as? ImageView)?.drawable
        if (pic != null && pic.intrinsicWidth > 0) {
            val s = minOf(w / pic.intrinsicWidth, h / pic.intrinsicHeight)
            x = (w - pic.intrinsicWidth * s) / 2; y = (h - pic.intrinsicHeight * s) / 2
            w -= 2 * x; h -= 2 * y
        }
        val p = floatArrayOf(x, y, x + w, y, x + w, y + h, x, y + h)
        v.matrix.mapPoints(p)
        for (i in p.indices) p[i] += if (i % 2 == 0) v.left.toFloat() else v.top.toFloat()
        return p
    }

    override fun dispatchDraw(canvas: android.graphics.Canvas) {
        super.dispatchDraw(canvas)
        val p = corners() ?: return
        val d = resources.displayMetrics.density
        paint.color = -1; paint.strokeWidth = 2 * d
        for (i in 0 until 4) { val j = (i + 1) % 4; canvas.drawLine(p[i * 2], p[i * 2 + 1], p[j * 2], p[j * 2 + 1], paint) }
        for (i in 0 until 4) canvas.drawCircle(p[i * 2], p[i * 2 + 1], 7 * d, paint)
    }

    override fun onMeasure(w: Int, h: Int) {
        var width = MeasureSpec.getSize(w)
        var height = (width / ratio).toInt()
        if (height > MeasureSpec.getSize(h)) { height = MeasureSpec.getSize(h); width = (height * ratio).toInt() }
        super.onMeasure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY))
    }

    fun show(t: Long, play: Boolean) {
        time = t; playing = play
        val list = clips()
        // Keep only clips on screen or starting within a second, to save RAM.
        var videos = 0
        val wanted = list.filter { t >= it.start - 1000 && t < it.start + it.len }
            .filter { it.type != "video" || ++videos <= 3 }
        layers.keys.toList().filter { k -> wanted.none { it === k } }.forEach { drop(it) }
        wanted.forEach { c -> update(c, layers[c] ?: make(c), list.size - list.indexOfFirst { it === c }) }
        invalidate()
    }

    private fun update(c: Clip, l: Layer, order: Int) {
        val live = time >= c.start && time < c.start + c.len
        l.view?.let {
            val v = c.valuesAt(time)
            it.translationZ = order.toFloat()
            it.translationX = v[0] * width; it.translationY = v[1] * height
            it.scaleX = v[2]; it.scaleY = v[2]; it.rotation = v[3]
            it.alpha = if (live) v[4] else 0f
        }
        val m = l.player ?: return
        if (!l.ready) return
        runCatching {
            val at = (time - c.start + c.off).toInt().coerceAtLeast(0)
            val drift = abs(m.currentPosition - at)
            if (playing && live) {
                if (drift > 350) m.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
                if (!m.isPlaying) m.start()
            } else {
                if (m.isPlaying) m.pause()
                if (drift > 15) m.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
            }
        }
    }

    private fun make(c: Clip): Layer {
        val l = Layer()
        layers[c] = l
        val uri = Uri.parse(c.uri)
        runCatching {
            when (c.type) {
                "audio" -> { l.player = MediaPlayer.create(context, uri); l.ready = l.player != null }
                "image" -> l.view = ImageView(context).apply {
                    setImageBitmap(ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { d, info, _ ->
                        d.setTargetSampleSize(maxOf(1, maxOf(info.size.width, info.size.height) / 960))
                    })
                }
                else -> l.view = TextureView(context).apply {
                    isOpaque = false
                    surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                        override fun onSurfaceTextureAvailable(s: SurfaceTexture, w: Int, h: Int) {
                            runCatching {
                                l.player = MediaPlayer().apply {
                                    setDataSource(context, uri)
                                    setSurface(Surface(s))
                                    setOnPreparedListener {
                                        l.ready = true
                                        l.view?.let { v -> fit(v, it.videoWidth, it.videoHeight) }
                                        show(time, playing)
                                    }
                                    prepareAsync()
                                }
                            }
                        }
                        override fun onSurfaceTextureSizeChanged(s: SurfaceTexture, w: Int, h: Int) {}
                        override fun onSurfaceTextureUpdated(s: SurfaceTexture) {}
                        override fun onSurfaceTextureDestroyed(s: SurfaceTexture) = true
                    }
                }
            }
            l.view?.let { addView(it, LayoutParams(-1, -1, Gravity.CENTER)) }
        }
        return l
    }

    private fun fit(view: View, w: Int, h: Int) {
        if (w <= 0 || h <= 0) return
        val s = minOf(width / w.toFloat(), height / h.toFloat())
        view.layoutParams = LayoutParams((w * s).toInt(), (h * s).toInt(), Gravity.CENTER)
    }

    private fun drop(c: Clip) {
        val l = layers.remove(c) ?: return
        l.ready = false
        l.player?.release()
        l.view?.let { removeView(it) }
    }

    fun release() { layers.keys.toList().forEach { drop(it) } }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        val two = e.pointerCount > 1
        val x = if (two) (e.getX(0) + e.getX(1)) / 2 else e.x
        val y = if (two) (e.getY(0) + e.getY(1)) / 2 else e.y
        val s = if (two) hypot(e.getX(1) - e.getX(0), e.getY(1) - e.getY(0)) else 0f
        val a = if (two) Math.toDegrees(atan2(e.getY(1) - e.getY(0), e.getX(1) - e.getX(0)).toDouble()).toFloat() else 0f
        // Dragging a corner handle resizes around the layer's centre.
        if (e.actionMasked == MotionEvent.ACTION_DOWN) {
            val p = corners()
            val r = 24 * resources.displayMetrics.density
            handle = p != null && (0 until 4).any { hypot(x - p[it * 2], y - p[it * 2 + 1]) < r }
        }
        if (two) handle = false
        if (handle && e.actionMasked == MotionEvent.ACTION_MOVE) {
            val p = corners() ?: return true
            val cx = (p[0] + p[4]) / 2; val cy = (p[1] + p[5]) / 2
            val before = hypot(px - cx, py - cy)
            if (!moved) { moved = true; onStart() }
            if (before > 1) onChange(0f, 0f, hypot(x - cx, y - cy) / before, 0f)
            px = x; py = y
            return true
        }
        when (e.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                if (!moved && hypot(x - px, y - py) < 4 && !two) return true
                if (!moved) { moved = true; onStart() }
                var turn = a - angle
                if (turn > 180) turn -= 360
                if (turn < -180) turn += 360
                onChange((x - px) / width, (y - py) / height, if (span > 0 && s > 0) s / span else 1f, if (two) turn else 0f)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { if (moved) onEnd(); moved = false }
        }
        // Reset the reference point whenever fingers change, so layers don't jump.
        if (e.actionMasked == MotionEvent.ACTION_POINTER_UP) { val i = if (e.actionIndex == 0) 1 else 0; px = e.getX(i); py = e.getY(i); span = 0f }
        else { px = x; py = y; span = s; angle = a }
        return true
    }
}
INNO_EOF
cat > 'app/src/main/java/com/innomotion/app/Ruler.kt' <<'INNO_EOF'
package com.innomotion.app

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.view.MotionEvent
import android.view.View

/** A sliding dial: drag sideways to change a value. */
class Ruler(context: Context, private val onStart: () -> Boolean, private val onDrag: (Float) -> Unit, private val onEnd: () -> Unit) : View(context) {
    private val d = resources.displayMetrics.density
    private val paint = Paint()
    private var shift = 0f
    private var last = 0f
    private var active = false

    override fun onDraw(c: Canvas) {
        var x = shift % (10 * d)
        paint.color = 0xFF5A6488.toInt(); paint.strokeWidth = d
        while (x < width) { c.drawLine(x, height * .3f, x, height * .7f, paint); x += 10 * d }
        paint.color = 0xFF00FF9C.toInt(); paint.strokeWidth = 3 * d
        c.drawLine(width / 2f, height * .1f, width / 2f, height * .9f, paint)
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.action) {
            MotionEvent.ACTION_DOWN -> { last = e.x; active = onStart(); parent.requestDisallowInterceptTouchEvent(true) }
            MotionEvent.ACTION_MOVE -> if (active) { val dx = (e.x - last) / d; last = e.x; shift += dx * d; onDrag(dx); invalidate() }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> if (active) { active = false; onEnd() }
        }
        return true
    }
}
INNO_EOF
mkdir -p app/src/main/res/drawable-nodpi
base64 -d > app/src/main/res/drawable-nodpi/ic_logo.png <<'INNO_EOF'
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
YsHn2IAVZRQ2CddrqtXqr2Mz4h3hR0kCO3NdE83IIxH0ff+B7u5uZ3cW8ZtT+Pv7+19Yq9V6mZlz
2ewDu5sEEr1WLle4NHpvE4VFo3Zb1Wp167Jly44eGBiYtbMkjOYEmI0bN76pUqk8Ws+91LqyYsWK
FwKNtcvduKctvu8PhRmfpllA6tdaaxMuVPojIyMv3ZHw1kOpm/tfoZRaHTmk0HQ3x1N3ScB26saD
n43IMfNxuzsJsVgsz1B2NDBecsklydHR0ffnCrnHxtduaVMqlmq+7/+7Wq0+MjY2do9fq11cq9V+
PJbLPT7RovzOBqkmAfOZ2ZTL5T+FTX53Olg1hwqHh4dnDw8O/ya2vmN8z1+9O9cmCv/dfvvtMz3P
GwkF2TS7y/BDaa1569atvxgaGrpkzZo1B+xIwOLCtXLlE6fk8/k/xMJmirX2mJnXrdt4HgDwkl1z
oNG1KhQKn4mSaOrrXWZ7nYnW7MZGxq6czOnGhXZo29C5KgwZMrNvjGEdJrGMe/0osSUSKWbWYQai
1tpXSvk67LO5K89ELPFkKzMfb0XMYrFsN1D19vYm8vn80X19fQvz+fxD1WplealUvNPzvM+WSqVP
rlm37jXMfMwjj6w+tPn3H3tsw37ZbPasUrX06c2bN3+qr6//sXBA1rsqXuHaks/MvGnTls8BO17/
aRauFSvWPK9UKn3b87yxWAjKZ2bj17zR2+667aC4OO2K+9rS3392PKw5mYuoVqt+qVQqZfP5/9uB
GNTDcytXrmzLjeV+6PuqEl0npZQ2xrAOs/AGBgZ2K4Ehuh6e5y2PVubqAta8vhSu2dVqtaE1a9ZM
n8jpxq9TqVTqCUXPxASlvq4WXxMM3wPXfI89rXbm2FW8vGKydbJYKPHxqPm0zUy0WCz1geCJVate
Pzg4+OmB4eG3MfMhO/ud2Md2A2y1Wu2Larl2WcB8XzOzyeVyWy677LK2yVxMczbkmsfWvGhoaOT6
arU6LoU/EBgVFCAx8+Dg4Em7GpKLkjBKpdLtTWsxEw2uhlkbrXVlZGTkQATrh6LpfCnmED/p+/4T
E60hhWnkipl5bHTsXwgSbHZaE7YkvAfbtg29KdbDZLs1J264GsXMXCwWvzKRSEbnf/HFF7eMjY39
NpQaX/u+GSdY0ZpaTByV8tk03C97nlerVCrLfd//baVU+m2lUvqt53m/9zxvMN6VpXky05y5GstM
/DMzZ2x6vcVi2ZlIyXCgcKJ2UhOtI4U/m2RmOTw6egE3FfzyroQPw0F1zdq1n55kUB0nDA899NBL
h4ZGro+FCqOZuhnnknylmdkMDA+/dVfCT9Extm7deqwK0sDNBAkGcTemAuHN3978+vHz7e/vP6NW
q93RlGVnJqiDCtp5VavDt912W8euuI3omPlc/s/xwX5HCTXlclnd/+ijBzIzxd1WdKwf//jHrSMj
I0vr4cbIzcULzmMCo7QOe2kE3F7ZwKOjuQu2bNlyFObP3+6aL1++vKu/v//j5XJ5bSRiO1sfi9WI
XWlDiRaLZaIwl9yD2iNiZrr55pszpVJpY+ha9C6ue0XJGyafz/fdeOONbTtyHatWrXrp4ODgjZ7n
jctWmyxZIBr0SqXSN7EL3TGi7xeLxUtiyQo8mYhFYc8tW7Z+NP77kXiNjIwcn8vlbosnuuzs2oTZ
gWb9+s3zdjZQRw5vy5YtRzHrMjPryUK04YcfuK/SVc2v3d3dLZYsWeJ8+9vfbstlc0ujNPsJW36F
6fhGa1axUGFv7XGOkkKar2t8MlR3j0uWTBkeHrkzLmKTJfqE5x/d+C//t7qzWCyWZ5bwOQDQ19d3
fhRH2oPkDd42OPipZvcVidnatWtnjoyM3BgatbpwTTZbr3d7CMN/1Wr1r82uaDIhfuSuRzp9X21u
mKUJQ1ocduZgz/OGHnnkkZmxsKoMxGvsM7HsTRUX2okSQmJf88O0/IsmC9M2u69KqdITT7Cop8rH
r08Q+tPha79gAscYbYB6SxQBjGUtxorNw3U1paI9O3lVbZhP9/7ETddy0kzS8PtuKGKtpVJ5bTTx
mWhNrD4hCXcHZ2YeLRRO2NWwsMVisUw66Pf29rYWisUtzGx000x6Z6nSzGxqtdrmW2+9taXZfUWD
qu/782KCskPhmsDdse/7G1auXNm2swxBZqaRkZF3jROD6HWbwmaR8Obz+bibIWamRYsWZfL54kB4
wt5uCrpiZh7NZm/fkehG7+XBBx+c7nlB6nxo7uq1anp86rxiZlOpVu+eP39+tMMAxScNfs3/ZlMh
8XgBq3dl1lHUl68sreBWdQVH57Q7ghKJWD6f//BECTMTCRiHArZ5c/9ulRpYLBbLhO5r3bp1F8ST
EnbWeSE2qPphksUFze4rLmDlcvllUYvFCRzLdusmPH5jFla+z7lc7oidCIIAgEKhcGc8NDmhC4mJ
4/rNm0+PrRlKAFi1YtUrVbBWpHalldb2iSHMlUpl5J577umKhGGyaz88PPzpeuFyzG1tv84YuNGR
kZH58d+Psj37Nvd9o95xf/vrGKswZvZDo3Shdw/HwoHOHjw/gplpcHDwSGauRGuYO7k2xve80p//
9rejduaqLRaLZYcDUJix99BE61GTFCxHgqCZ2RSL5c1LlixpnSjcVK9DGhj6ZrhO4u9KIez4ZSrt
s2aTHc2+eyKRjA+CK1euPEEpVQuTN8YPpuNdSODsPH9lk2N0ACCbzXeHxcT+rhbuNp2/YWbetHXT
y5tDfSHEzGLJkiWpatV7hJkNxwS3+XgqHPi9Wm3DkiVLpjSHO9ev3/z6KHxZf98T1JAZo+vi9fHc
3zjuXPfUwUfvTym1LrLYzW3I4rczaEBdW2v/+iwWyx4TzbhHRkZeFw74ak9CZX3btl2wA2EhAKjV
ao9NlHK9i8WwUSLHpTs4jgMAAwMDP4gL5cRNhxvhw0Kh8O34IB6ED2/O5POFjWHo0uyJgIX1YGbr
1m2XTHTOddfUt+3M5nT87fpLxpJN8vn8l5vPd+vWrdOr1eowM2utlDaxtHuOu0dj6p3mP5a9nSe7
lnsiYGGYeLuMxMlajRWLxb9b92WxWPbKfQFAqVS6J0pj31Gfu/hAGK19VWu1zcuXL5/MfclgM8mh
N0XD8O6KlzGGfeUHs/ZybcWyZcvcCY5DzEy33XZbR7lcGQgHURMvAQi6ToSuRJmg4ZPWeu2mTc8H
GjsfMzONDo6eFtVjTRTu3KVzDuriOJ/PPxhbr2oOrVKlUvlDc+3XDsJuxTVrNh4W2+DUAYBapfb7
eOgwXjcWL4GIxKtYzH8pPIe97k0YpfAvW7bsIM/zslELrB0IWJhFWfzevhBQi8Xy7BQvCQCDg4Ov
n8wBTNoHsZFQwNnR0fPjjmKiY8S27FB7ImDRAK6Urmaz2UObZ+7Rcfr6+s6qpx1OUsOmgySCILOx
UrkTYTf/+OuMjo7+dqJ6rN0RMKWDbhme53nNjX2jz1vWbzkxdHg6fm0nW2fMZrN/iE0MZBDqzE6Y
sDJOxLi+fMZDQ8N/2Nuw4UT3eHQ0f1rYJURP2jszuDkqXDNdMElo1fIswNpuy16PPQAonc50A4Ax
BgBA1BjT4v8e/5tkIISo1WqbH1u16jJmpnnz5ukJ3J0ZGBh4bjqdfikAszvPLTPHz4MAGClFMp1O
vyD6ctOvUCaT+Wj4vjj6fd7ulSn6MhdLpcXReXV3dwsi0kuWLJmWyWTeEP6M3OVr0vwHSoIMoF3X
dad0db2p6e+WAKBr5tT3O45DzGx2/GJCANDGmIuZmR544AEBgO+9998HZDKZS8Lvjbu20XkyAGU0
pJCoVqsrp02b+rbw3mgi4n3wHBEAaK1fA4CFlCY6NjXdT2M0QwihfL+4YWDgn7Hn0GKxWHZv1rx+
/frTd7fnIcfqvkZD97WjNanR0eylu5O8sbNas1Kpck38PXSHbmbDhg2HeJ5XjVLRd9BF3zCzqVQq
/v33339oFAaLHMnmzVvfuyfZmDvqATg2lrs/cnqR6+nr68vUarWBqHZqsi1rolCt7/sPxcKlQaf9
sdxPm7MOt/sIa+m01mpkYOQl+9r1hCUHbqlUXhlP0mhuVaW1ZhVsW2NK+dJfrPuyWCx7I2BidHTs
vonSzXep7svzNj788MMtk6x91ZMLwo0zjR+ui+yFGEQtmjYvW7TMbR7Mh4ZGvjnROtAE4TgVdMwv
3oTYvmlRWC+bzd8Uy+bb4/ONbzHj+37tH//4x9EAcMsttyQBYGwsd04YUVNseGfJIDwwMLCQmWnN
mjVJZqZyuXyQ1roUzT8mFNpATnxm5kq5/P3JJht78RxFBfCvnTBE3JyJWC+5GPnQvj4Xi8XyLHJf
q1evPSPKJNytATkchEZHRz+xM/c1NDTyhYkcwp64mnDtSjOzGhgYeCkQrLsxM1155a0ttVrt8V1x
k1GyRD6ff0t0rpF4rVu37mDf8wvx7Vf2xjXGnWMul3s/M9Py5csTzEy+799R7/9odpy8oXx/eOXK
lfuH5+sCQLVa/elk63RNv68rlUr+gQce2H9ft25iZon582W+WLytedPQCZJfIic5sGrVqmm70uTY
YrFYmgcdcfLJJ7tjY9l7d+a+JtiRWTOzKZVKmyZzXzFnJD3Pe3RH7YX2QMSCPbDGxi4JQ6ApZqb+
/qE37krYL9y8kquVysAjjzzS2dyRf2Qk+4XJmuk292oMU8XNZC2wTFPn+EKhECVP0NDQ0NzmrMwJ
6+3ChsHZseyv4+L16KOPHlar1SrN+5xtdx6he+vr6/9eJPj76jmKXuuJJ9a/JZ7BOtFmmCbWGSSb
zf7Chg8tFssezZiZmTZs2PCSXckKnCADT4WD0McnG4RimXzvaRaVHTiF3ao7q1a9f8ePlc/n/xKm
b+9QwKLGf8Vi8btxp8jMYv78+bJSqdzXnMU4UWH1jt7PdgXIShk2hn3Pyy9fv34WAFQqlV9P1Gh4
ovCjMYY39/e/EACtWcNJABgeHv1ys7OdQDhN2OIrt3r16tmBUHeLffQc1UOvlUrlgejaN+9fFl2n
8Ny07/u1tWvXHhkP2VosFstuhQ+LxeLV0ax5t9e+arWNmzZtSu9ovy8AKBfL/4w7vAmSE+Id5/Xu
7D2mlPKHh4ePAYCV/155lFa6HB5rwq1H4oLAzHpD34aXIlz/iq7JihUrXha+RzVR3VdzJ4l8Pv+o
7/mjDR3bYdg1TOYYO3vJkiXTPM+vNaKdEzcEZq2VYeZyufTAueee60Zb4fT29spqtfav5qLwyRoK
l8vlH08W6t2L5ygqgP9stH/bRGJf/3fDfV1h3ZfFYtmj0CEAPP7448f5wSZcejLnsJ0jiIXVstns
xyYbECOHt3Xr1ueHWYd6kvUQnmzA29WuHFFHisHh4f+3K1mOkfAUS6UnQkEgxMKHA0NDl0z0OuNC
YY3X8Tdt2nR4qVT6TWyLlR21xFLMbPLF4t+yo9kvTjTojxMyY5jDjdJGG9c7Ebiv4WPCLUnMLoi1
CcOVtK9EI2q827d+/dG1arUWHWdC5xtuihq0svRHH12z5rDJ9qSzWCyWnbqvoaHha5oLX3fVfXme
t37ZsmWZHax9BXtx5Ys/jMRgV/YRq1QqD/meP7ajpInYQB1tr/KP888/P1kuljeHIawddtCPBLhc
Ln8+OtfIRXZ3dyfiGzM2Z9HV9ygL1rNMvlC4DwC2bdv2pqgF10TrZM3C7Pu+qtVqO01oUSoogvY9
b3RTNtsFAMuXL08Eodnsl+Lhxx2Jted5m5ctW+buw2eIgt6ZvYlcLvdY3JFONhmJnODA0NDn97UT
tFgszwLCNkl0770PPrdarfrx8NWOnE9sII4yD3fkvgQz04oVKw72fT8XTzCYdE0qbM6wefPm5xQK
xevDLDW1EwEzYY/CXDabvSjcRtjsvLGuNr7nVzdv3nxE7HwlAGzduvXlUa7Bdmng4wUpug5nBduO
sCwVSg/vLIw22dfi9VJNqfOKmblULv8ymnz09vbK7u5ukc/l/zKZg2tyfFwsFq/fVyG7+P5f2Wz+
quY11OamvWESiQq78j+wZMmSVNQ+a4LXlTYj0WKxTDb4OIFjGLh8p4Wvk699bYgyD7F9F4zGusjQ
yDeaM/l44lZLYT1W5REAqFQq85o7mTeHoyZuT9TUqijmfuKZgCZIZb8vLFoW4xxjMXCMza6UeVwi
ggldaN9dQQajCBxR7oIdCcpEqe27mKyic7ncC5mZ4tmDlUplw2RNkZuFdiyX+/q+cj2ReI2N5T7d
vFnmRK5ZKRXEez3PbNmy5XnxMHbz1jUWi8Uy6cy5u7tb9PX1TVNKDTTXOE08yEYOxLDyg1l0Ppv/
6A4GQ2JmWrZsWUYp9fiEbqYpWSFqzjc4OPguAFi2bFmmXC6vnqiWi+MCFstyGycGk6Tph8eLkijG
FdBGhcHVam1d1AB4/O/HBDFcexsbG4uSIhJhGHFmrVYr70oyx2SNdieol+JSqfREd3d3Il679dBD
K+f4vl9vmDvhtjdBUkwUZn39vnBgsaSND00UvmxOmw96Ita7538kvL/uRKK1cePG/bf19Z1VKBSe
E90T+1drsVgQH7wKhULPLq99acNaaVa+0qzZVKvVDWHm4Q7Xvgb6B84O7YqaSLTqH75fdzM33HDD
lGiA9jzvc3H3xrGBPmpLVP+YrM1VrPt8eDzDzOzVarktW7ZMjTsAAOjv758b714/cT0Vh2tSvr9p
06YTQsGuO7ns2FjUUX6Xm/9y03YnYc48K7+esVcvFI+VJpy6XbumJrQxzMqPdkV+5d4IWHidIqH+
cMwh14V+orovZvZCEb4aQQutZPx1r7jiitTQ0NCb8vn85YODg1ePDAy8lJkTVrwsFkvzAESbNm3q
8jxvOFoviq+7aKPDbUZi4qU1K6XZ8/yw7iuYRU8Wioo2xaxUqncws9FhOG3SDLmwvdHQyMgP426m
r6/v6NDxmbjbqu+kHP/3LgpbdKxsNnt9UxgrErDrmsWnPiBHaf5+vf7tofjWKPH91Caqq9sV8WrU
TIUiqg2XSqX88uWbupo3rfQ874WRu22yXuOTR5Qfvefz4oXau0M81JrP5z8chTbj65qxGq/GvVZ1
B/nYJZdc0h693t13r2zLZrOvLRQKl1er1dF8vrCxXKvNt3+lFotlQqIBdmho5GsTrtPo2ECrYgO2
0ux5ng7WqKrrwo4Xk7kvyQzatGnraVEIbCcp5eHWKKq0Zs2aY2N7WwkAqNVqf4zONTgvNbFoTeRk
mjZvNDrI/DPG8OatW98eXZPwfdCSJUumlcvlsdga12R1airsR/iJ5hBkkMzRm/Z9f1V8M8fd6jAS
hm2VH2yCWSgUf9Z0nEjAXrSdA4uLd/Th1zcA/d2eOLC44A0PD3+roVXbJ+WMc9ZBqy/Dmu/s7e1O
LFu2LDM0NPrGUql0qe/7m8KejMrzvE9EPSHjkwqLxWIZ577+8Y9/zCiXyqOsg1TzutOKhdmUCj60
iv6t2Kt54Sw+f95O3JcEgFKpdEUoTDusiQrXo8zY2Nif4r8fvX65XD5ruy4VEwjYjtaYovfke742
xnC5VF7fJDoOAGzatOmd9bBq6EK1Ca6DrjtRFSQl+H6hv79/RvQazYN9Pl/s3q2u+9qMO4bn+Vyr
eZqZeXB09LSmazOhA4sVPTMrxawUG6VZ+0H3j7CRciJaB93ZMxNt6gkAt99+++xapdYbr2ObrPNI
rFmvKZfLZu3ja/+vXK5eXqlUtsSNYi6X++kDDzywf/OzY7FYLBPOojdu3NzDzKx85SsVmy2baNas
WfmKle+z8hX7vs++52uttCmXq4/39fXtqO5LAMCDDz54hO/7lZ1tZRJPUtiwYcMb4uGx6PUffPDB
6Z7n5cft7Gv0hAKw/UcU8lPs1XyuVqph66jyjyZyNNnR7HXRtamLt69YKRWKi2G/kcTyp4ncQnTe
W7ZsOdDzvGI8wWKHIhsez/cD8apWqlprw6VSecUVQco5NQ/0+Xz+1Jgbaohk6FSNUvF0dtXUiUNG
7jNyoPGdnePHGxwcfEO5Wn0i3KDS21m5RfxcwvrrcRQLhRvXrVv3wvizade7LBbLjgRMLF++PFEp
V1aH9VW6PjiHbisSL99X7Hs+e57HnudxrVYLM+5yF+7EfTkAMDY2duE41xS9/rjkDRMkhTBzdiy7
qbe3d7t2VDE3d2XczUy2z1VzckhcEGo1jyvlqlZK8+Dg4GmNcGdwvPvuu29qtVodDZNJjO/7wXVo
ukZ+GD7ctGnTWZOtJ0X1TdnR7JKwe7wyTSHN8euLqnGewfXmSrkSrAsODX2x+ZpHovnvf//7AK31
WHgME5xn+DFBJmAkYgMDQz/YlWdmdHT01Gq1em39l6MwbryYewJ3GbsHJgq3BuJZeWDTli3vHB9u
tsJlsVh2LF5R1tpZocNQwaDp1x1G4LoaA6lXCwfSSsX4vm+KxWLxgQceOHiyLTiiry9atMitVqrL
or6HjZCkaoiY0qy0Zj/Y0JAHhofPB7bvjh5rEDtXB5mQKhI/E0uqaKy5xJ2MX38fXs3jSuhoCoXS
stB5jKv9GhkceWeQnej5XiTeNY89z2ff86PX08YYrlarm9esWZNsDh9G1JM5BkfeUR/41UQCqzi6
D57nca1a42qlxuVyxdRqnqlUq4WBgYFZzU4vfsxKrbI6LOTW0X2MRMwEJXscpeqESRVBUXOheH9/
f/8CZp5+7LHHJkJHN314OH9ssVj8XKVSuSuezBit5U0kYM11Z/F1QmbmWq3Wt23r1q+cf/75yfiz
Yv8yLRbLzqDGLrmlx5jZ+F7gvsLwYOOzFw76oQuoVqpcLpXDDRSHvhcXlYlEkplpYCBI7fZ9X0eD
duQwIjcTCoxhrU2tWsvdd999s4Ag020iYXz44f6WSqm6qZ4UERfCSHzVeAGu1SJBqHK1WuVKOQgf
ZvP5LzWFDwUA5HK5G4OtVaoqEq9a+BE50bBrCQ8NDV22EydKzEwrV65sq5QrgxxksmsVOqOGaI1z
ucH1Lle4VCxFNVOTJl1EYbdyufxTZjZezfP9KPQbmyxwkzNSgbuuJ314tVp+bCy7Kp/LP1SreXl/
fMzPRK5tsibDzbVnkV6H/6iVCqWL16x5cHrzpMRiiWP7iVkmdV9EpNY/sf7tmUzmGN9XmogkAwAD
0WcwBz+P8DMDhg1LKWW1Ws1XKnxxOPPnSZWSiPP54kcBBC0xBIv4TzNH/8FgZg0hnGKpfNMLX/jC
beF56gleVp544n6lYrH8RwAfYcMGBMHM4SkzAArPn8LjGDAHx2PDYDATkSyVyiZbLN4Uvq5hZiIi
c++99x7iuokzlFIMImkMAJjG9Qn9DoGE5/nK9/EzAFi8eDFPdh2YWR5zzDGFfD5/a4pS72FmA0Cw
4eC86tc7eHkGwzDDGAM2howx0JouBYClS5dOFGZjIuKhoaHedCr9UQACzI2eKAQ0bi2DQI2DBe/D
EBEc122bMiVxVONVAWOMAoMASCKSRFR/SY79HAmqvxciMtH9klKiWCwuLpVKX581a9ajkeASkZ7k
Hlue5Vg7bpkMAwAz9ptxdjC2G4AZwXgaiYkJBs9QFOrfAulEMkFa68vmzJnRD8BdvHgxRb34olBW
JAQrV67cP5Fw3qC1JsMsDRtw+L9AYMYN3sIYo7LZ0V9gglZU8YE6OIb+fegmhWFTfx1jgkG/8Tn4
d/37bGCMMalUkrRWD1yxaNEqZhbhgCsA4Oijj35hOp1ylK9McG00jGHo+usZaK2N67qiXC6vuvvu
JQ8zs1iwYMFOB+NKpXK1MWDDLIwxwWvWr3f42vHzNcYk0ylZKBQf6evbeBczi3nz5qkJRFKH65p3
l8qV+92ES4ZZgwhEgVhxXRDDz6HIEwAhhCCCCJyaMkppEzhknwE4JALhiq5h4xZyQ8WCc2Y2RoXX
UpTL5Tu3bNvyhra2tgWzZs16NHLmRKR2NPmxWCyW7dwXAIyMjLxE+Ypr1Zqu1Wr1daEoRFarVoNQ
W6XKlUqFK5UqVyrV6Oe9VatWPWcnx3HCMNwF4ZqHX6vWuFarjQvBBf9d40qlGrRyymbv2pWwEjPT
+vXrU5VKZaMxhsvliqmG51gJz7lcrnCpVG58lIPPhWKJc7l8FAb9YlP4MOpKcn1QJ1X2g98vcbFY
4kL4USyWOJfPq7Cf4A4TWZrPGwBKpdJjxhguV6q6XA7OtRyeX6lY5mL9eMXGuQ4N9ezsOLG1zTPC
bvN+FKJthFSjMGUsXBx+KKVY6WA9Mgpr1r++3Yce999RCLceivS81QMDA+fEzs1uk2KxDsyy9yQS
qYukI8EcxJi4YWsQheI4iKnFQm9GJ5IJkcsV/nHUUUctv+222w56aPnyF2zauun57PHJvu/P3bRp
U1fk8i655JIkGB8KI1aCEYbvOHREZrxjYjBK5fJl4wNekz/fhxxySLVarf6JiMDGaG1MGCpksGmE
C7XRgWvSoeMIwltUKBT9sbGRG6Pz7e7uFkSkn3jiiRlE4pU1z4M2WsbdXORUtTEsSIh8oVBVnveb
uLPdCRIAarXazUSEcE/KMFTIiByZ1hpKaSilmAAuFUte2fOu2dlxQhcmu7q6bsnn8ze5rutobfzx
7pPr1yEeumzEGMPvNUxVcG7jfrZuhOvPhzaGhRRaa7Uhm83+eOXKla+cOXPmFVFXfyIysbDi05/u
bgGbMWkFzPKfc19EpDds6HtpKpV4jVLh2lc4YDUGLW7+xShsJsvlClKpxCmlUunx55100vI5sw+4
L+2m74eLZUqp1/m+r5nZJSLz7ne/+znpTPo4r+YxEK1RxT7QCJElXFfmC8WRlVu33hi6lF1aF1FK
LTbawASDZCNUCBM7BqCNhjYGvlKsjfHa2lql1mbJ0UcfvSoaXBcuXCgAoKur61UtLZl23/NVGKLE
uBClZmitvdbWFqp53j3Tp0/fGgtB7lL4dqxYvM7zfB2GTUPhDY6hOTpX3yitua29zS2VS7cdMnv2
ql05zsKFC5mZMTQ0dK5SekUi4bphuQG0NvXQYSNEHAlT7N6EYcaGVDWLVyRswXlrbTSYOZvNqVKp
+lvFvPKAAw7oiNziM3Kdq6fHgMiGQK2AWf6TtLQkv+I4DhlteNwAhYb7akyt60tVMGBorSClbHUc
59CE67b5StWmTOnC0PDw/0un01887LDDcpECOo7zPtd1SQfWpXEcEwyQRkduwBjHdRjAr199yik5
BIkCOxsYAiEYG7unWCxuSCYSQgct8mFMMFBzuN5G4VtRytdSSmpva0uUisX7mPXnwpAWA8DSpUsB
AL4y88eJVnTOALTRmmG4c0pHslQu5RKO86Wo6HdXrj0Rmd7eXnnogQcuq1Qr/8ik08IYo+suL1wD
831fpTJp4TiOn83nv/bIhg3vj5/rjsfVHgOADj/88MGxseqra7XailQq6aqg6tuwMbFkF24ktoSf
TfSh9TjXivDrbCIxNxyeu0kmE9J1XUGEe4XAw9M6O38zderUFUSknlGuK/i7IDAoXfrDbPDtM+2I
8uRgsxAtcfclAHBfX99B7e3tp3k1j41hSYLqWjU+/60+vCH0M4ET04aV7xsQGSmkO33a1OS2oaHb
3zl//kVLlixxhoaGmIjULbfc0s6Md3o1DwALYxpZbw0H1jg33/cpOzp63bjY1I6FgMMsttrw4PAt
7R3tH6tUK8ZwI8vRGIAIMGEKYmdnpywU8oODgwMXnX/++ZctXrxYh8kEHCUV3Pngg9OFEHOLpRIb
raUQMhIuZmbd0dHh1Go1XSwWf7V27dr/O/HEE9eEv7vLDmP+/PlERJzNZn8vhHg5g9loE10LY5gx
ddpUZ2RkZAUZfu+MGTMe2t37TUQmdJb9jz322KvnzJnzo5aWlrd5vg/f85VgQ8wQRET1e66jkCDX
hd9wkABCFCR6sDGsCYYAdlzXcV1XMgOlUmmp1vo7U6ZM+VPsmSN6ZjoUAsF4+dJNpPQsBg6wI4wV
MMuT/DwQkTcyMvb5RMJNl8tlTSQkDAejPBqD17jPURAuKEKGEEK2tbVLNiwr1Up/uVz+y6zp0z9+
xx13qLlz51Lk/J///OfPa29vm1YqlbSUsp52zZE4huErbbTf1trmlkqlh6+44or7d1MMGABa0i2L
ldYfIyKqr++gnnGnMpmM47oOqpXKZaVi6UuzZ88ejoQznurNzHrj5q2v6ejomJLNjmkphWSjwQzl
uq6TaWlxPM/7u1erLezq6rprgtfYVQwAVCqVP4LExYY5EdZRmVQ6LR1HopDLX3LHo0u+smDegmIY
htO7KwZRViIR9QN4+8DA8NktLamFLS0tBwNAtVqFVsogWJsCA8QmKIuoJ9gTJEAsBBkiYgI5yWRS
AkC5XM4DWNzf33/d4Ycf/udItACIMD3+mSVeDAJ6BYi0u+6K96q2rpNRHnrYDi0Wy5PnvOqtjcqe
d2qtVivXajVdqVRMuVzmcin4qJQrYeZeuZ79ls8XdL5QUOVyJd5stTg4NPTX9Vs2fWDZ2rUd8eOE
n2UY2vut1prHxrIqn8tzPl/gQqHAxWKRC4UiZ7M5nc1mlVcLMtwGR0Y+HP6+s7vvr6+vL1MoFNfV
ajXOZnN6bCzLwyOjenhkRGvDPDI2tmFoaOiNsd+ZqAhYAsDw8MiNnq94YGhIDQwN6aHhYc3MnC8U
tmTz+Y/Fft7Zlea3O3HE1D8wtLRcrZmBwcFqzfM4m81uymazr2r6uX3xDAgAuO222zq2bdv22VKp
dFehUKw11xwbbeLVx5zL5nS5XK5/rVwq+8Vi4Z6BgYEvbty4cf+mY8hn8B9SFKoQuPvbbZS7up/4
T4aGLv+6HWWsA7M8WbGOYBasNm3acmFCyIVK+SmjDUhQo79gmOgQhPeCjUaY4WQyaeFIiXK5XCwW
i3drrW/KVrK3ztlvzvqmgd+EYThBRHrdunUHE4m3FkslAJDGmKhYFlFFWWtbmwCAYrH4j+Gxse7D
58z5W/j7ajffopg9e3a5mC/+M5FIHFIqlxkMlU6lHAjC4NDgL+69557Pv+Utb8nGzlU3D/BEpFet
WjWNhDytUCgwmE060+KyMShUSj/Ysnnz/x177LH9zEyLFy/ek/Pc7rwBKN+YxY6Up3V2TkmWSuWb
1j7xxEdPOeWU/pjrMvvoGeAwpJgD8F0A331k1aqjDzrggIOK2fy8jo4OFIr557muO7NSKQ93Tum8
f2xs7Kh0KvU2EjSWL+ZXSJI3G2P+1N7e/liz8IfX9JlZkMxMIGLc3f0aEP1VDP7602hvm4VatmKM
+3s7ylgsT4LzWrZsmbt8+fKuUqny9XD2zIV80ZRC11UqlbhULHGhUNSFQsEvFIv1fQ+LpRLnC/kH
h0aGPt83OnpQs3uYqOlqY9uQ/HnMzCMjIyqbzfLo2BiPjI6q4eERXfM89pXPuVzu7k2bNr252cHt
0mDS2yubj7l167bzjDE8MjJWMcxcKBTXbenfskPXFRH1KdywYfN7SuUKb+3f5ldrHg8OjazYsmXL
K5uPta/uDwCMjo4eXCgWsyPZ7BdChd+u/+O+HIjnc6/sXr58pzsb3/Pvf5+wqb//wvWbNr17oFic
1XzuS54t3eLDhA08+p0D8e/vfyqz/rLnidqNnuAbjchf/SB659s2WBbLkyBgCQBYv359T9BDr+AV
CgUTFOQWuVgo6EK+4BcKBR21uiuVS1woFv+VzWa7s9mhkycQLWdHIS1mFsuWLXL7t21bViqVeXh4
RAUfw7rmeVyp1XhodPjuvm19Z8YHw96YIO34TcV+jrtFPMS2cuXKowYGhpXRzCOjozesWrVqWiQ6
OxtoI3HbtHHL72tVj8dGx/yBoYHv33jjjW27+hp7E0rs7+8/JPrvvQlLTjz49krwEgeTbHUTTkSc
6N5G4cb169enJghDOs+6QuQl3cFkYu2vPo3ll56VKP/+kQT/wTh8i6Gxq39qRxqLZV//zYUz+BUr
VrywUqkuq1arXi6XU/l8XheLRb9YLGqv5oVrHpqLxeKGgaGhSzds2PDSiQb3XRlUozWd9eu3PG9k
dIy3DQx4AwMD2gubApdKpTu3DW07s2lA3EXhCgdiAFjem8CW31+Eob8dFXy9Oxp0qX/bwL+Gh0c/
sSuuq9kJPfbYY1OHtg3p7Fi2b+vA1tftzmvsKyHDLqbiB78A2k6U6oLVPaFgpe+95ACZveo1cuOi
19RfYyfnFNud+tk4CyR0dwsM39uOLZfdL7Yt+rvDf+CEt9hz+XYWW654px1tnjzsGtizD4oa9VYq
lVcaNjcRUUu5XPallDKZTCKRSAijDSrVyrqaV7tVa33TfRs23P3aE08sNYXKgqyzXc8IFABUMum8
I5lMaiHIBRjlUunXhsx1XR1df4gJhtilNRMGAUskgvUmLfPXvtk4ia+xl/g2prxyNbhbgHoMoQfM
TKVi4YzDDz98MBpwd/HcJQA1a9asd6bcxL8GhofefMghh2yLrUE96es6O81kZCZgYZjhORfAEIMW
6EbnjCUOsNQgeI3wfHuAVd+ZJqe1nYh0ah7L5Buqys2gWLiBq+aS4DV3rEvhOZln75/TUomeHoXP
HHW2mDrj+UJXgFrFmETShVfLtW5Sf83bMcdi2SeDYD3bcHBw8H+qlYqXy+ZUdiwbZQ/qoeGhJ/L5
/I8rlcqrlvX1ZZqd1p6GhyKHdtttt00dGhoqVKoVHhkbuXP95s2n75njAoG7GxOw0lUHUOXa38G7
vobS4rcGPzOxK9xdxxS5tyfWP3E6uuthSflfvJGBi1rS7UwW+gMA9F/cAv7DEfEvtWz7xUzZf8kb
aXjRt8ToZUuoeOkA8bUMvpmp/Ks/ga850P6l7NIDLSJ3j0d+2km1azdLvlE7/mLf9a7zHb6NZf7G
3wXhjm5rFJ6s2bi9BM8a8RIIt9LI5/Nfbmtr+6byfEAQqtXKKECLyuXy76699tpVF1xwQW2Cwd6M
q9mJsq52/fgOEaktW7Zc2Nk55XP5fOHL++233+XxY2znZLq7BYKOEU0v1isDdwFg5bfbaOqBF2GK
cw67bVOx8fH3Ys4nr8by3gSOX+BNJEZ7W3v0Hy2+ZSZgsQCmh3+rc/VE173rlvPbi69/wQFqS+lU
M336NHjeXCoUO8mY62lK531GlV9BmdaXE/OJnJRtDAMyNUAkwIXRPh7OfwaHXthbH3Dn9WjYLvCT
3xMiBrMEkab+q35Gs6Z+hFRBEUmHWBgtk4L7Bq5l6vw8fvFw34TPscUKmGWXBlxJRJqXc2Jo2sDN
02fOfG1+LDcmE85tSqmbV69e/bcXvvCF2+JiEw5eZsKBOi4guzHoL126NDlnzpx3FgqFm57znOeM
cXe3wMKF2xclh2G/7V8kdFTUY/Dd+Wlx9hnvRVv7Z9h1jwIIGBz6Bs8856vgRS7oPP/JnAQ8eWK1
kIC5ohECnIBN96SdzPLnOjp1pN+VOQHZyss4nTiQ03J/iBYAEgwDMTZUJSkf54x7ApxMuJxVAfs1
D4AUIiVppHqtfnTd5/Cqr/QFa4jz933vPmbC4sUCCxbop8Afg8DelB2E4uWu+slz/KM+9qiz7rLn
m4P2uxNcdciwIEHEJJkliAdGNzJOPw777Veyo5AVMMteuIXBrYOnJdOJn0hHtNW82g99X98wa9as
dU1Oi3c4QEf9/IhMavTXB1XXVftxyp4JxaQbUcbFceS64zH1bcvrLiT8uhi5+h2cSi+kTOpomCJY
tABjhT9x17vesNcD1H86DLXwOArc1Vwz4XkXrpyB/sKJOPiAqaiU55GbOAJu4khyaX9CAgYAwQPg
A54CC1IQIgixCimJBNgrA4YUQRAcGHZaXeFVKuyXP2Jaz7oy5rrUvn34oq4UC/RT5I9hL8Ur7HO2
+tKplHG/ygd94AK3csNSlUqfJmpFDSJJIDBDcbLN4Ur555w586NYtsjd078Ty46xsdlnfthQ9vf3
vy/VkjpTAgtb2tqvQ31XlHHhQT2hG4icEPdKBD/DYvgXF9W0OgCFrR/bXTcWczHbuy4cR6AFGiu/
P4dm7P8jUaxeqZctWg0iH4B2Bn7xUjOl8yJOOK9hGHBl1EMqk6BK8REeKL0rcBAL+Sl8QxrhQJqn
0NNj0BP7/l0f7XRPfNVszd7LhNZzTTJzCAtzDI6Y0gokQYk0GAaABxifmathx1yi0F4JYjjMAAQB
rJmNZiIpQMaBZLAzRcKv/sktDX6s2nXeppjr2nfixSAs7ZagHgUs0Ljl/HZ5xEvmaSGX4rAFOQQt
L/9z9ynW3gkDfzwRM+Y8ATq+uNuvs7RbYh4p2nL5/xKX1yX7r3unTk09TephxdJxEDW5FkQwPnOp
EoRkC1ttKNY6MMseiphTq+UPS6U6VkdfW7JkiTN37tzJ912Ki1I9y2+ewq0Xt+Dkqb/A1K53YXTr
6Zj6sT/vSThxhzPjzT98D03d7+coFn7JMz7wSQDAY/87lWbN+F+0Zc6Bk3ZZlw0MGOQwlF/B6nWn
4cSLHtpn7qvJ8e35oNndCAdOFJp7/DsHYsqU56G15UVk6BRI5zmUTMwkpMOXUICpBvuRCJiwYz4F
7zPcIjn6Mw42Zgv/kwAhwGEjFVKGAQYx5XmscrGp5a5B3jsWs1rvwLQPFsed1966pvjz8OP5rXjv
2z9Anv9lHvb/F0fPuRSPP8I44jkaS5cCc2GAHn5SxYy7BbAQIDJi5DefMcn019FyyjTQQZXdWseN
EmXWXjUd+7srZSl/DqemX+60prpI1cKmjgQYGHZdwcXyJv7zP47G/O9XAYbdUsU6MMuezFCCmfXq
WNjOTLTVfOyPnUGkseo701ClU0Cf/QswT8m+Ra8xHW0/Qkv6SK7k+1GatjT4pQV7Jxihs3O2/vwU
3dn+eaRa5/PQ1uWY8ZFPtt328amVl556jnbT57MjDiI/C3hFTdKVLFhBtjnof+KLgXgtcfbaRdRd
4B62POJuMX79qoeBxlpeuvTb/T2NFxqIV8CRLwTkMZROtQIJoO6sFMBFFaWwE7OAEAJMIhhCw11n
InGKNIcAULCZJkVbt0Xd4YkAuIb7t5Rhqs9BS5uDEq7DtPbyxOKzQKPv5gxmv6m8m0IRPDs/Pq1V
nHnOB7lzyvmcwmG8ZXABjjt/8Q6fAQD7ONRI4HDiNb9H0rZf/8h0TfkEGeXzA9ccA+DB+uXbJcIJ
Te6GT1NaplGoXEStqWmsqkwQ9bthBAwjKZgLl2HB9yv75Lm0WAF7lrsw2mG9Vjx8hx7Av+YNKJV+
iIHquwCQKP7mqyad7IHQAHwN5TyAg+ZX99p98RIHNE855d9+xSSSX2dJgC4MoC/7Tlm9+g0ln37I
6Y5DgDJIKQWTkCCWMFrD7XSQG/0DDvrkT6PX2ePz6J0vMb+X6+4t/5tpGPZPxyHH/x50SnmXBzrq
MTHBktj6/SNFpvNlDqfmcmvrIT6pE1gmWwgSDB/EHuBXDFA1EBQ4q0CZHEQWi6ghWAwAIhQqABTU
NTdEjII2kgzAGCbAQBKzQwCSDs2c7vJg/02Y8aHfjn//vRILFmjQAo2T4eLmy74Nlb8PwO92ydXW
n4MeILf4DeTQtznTdiyhBPnQyi+pme1rReHyTxqR8pF0AQkSQ9tGzPQjH8AD128ELfD3mfMd937m
KXfDopPU1Kk/QWv6RaJW8DnZ4eLwA6aHorRrEajubgHMN1j1m2nI4FyA0zRj+smsqsxMZCiKiTKz
FJL9ikYpd31wiJ9a52UFzLKXLox3LlwA+n80Fx3pbjgdc6ELX0zy2KBX+919nEg/n1XOkGEFpz0B
r7ANIAaW7FkIOhaWFOXFXzXp5NcYBUVwCTV/BIfO/IFJtr8KSQ/wcoqEkCykAzaAZoNUm0Qltw5/
/d+3Yzd2Zp44LLQ0mKWDgI2XH0qtUy4C62PYFQuBggEvc4ECA0sNFgI7TIfuv2KOSDivNSn3xSTw
AhAdg2QnTLBrFhga0GUNJhYMEWyjJQSIRBT6G7fnWtRLmeN7sUXCVf9WfUMzgJhJGBgmOFKSSEiG
A4EUqDLyQLJYeWP5oPP76+teWEix+y9Ff+/bud3pQX54PR/0ns/G1j136rrcQu8JSuASZFrmAQqE
goKnhTnmkP+hVOb/MVIIhDsU5ultIO0ZnPDax7n4ymXIVa4D0Q0AdL2AendDi3EBnD9fOr9Y8GWd
cS9iN+EIr6AASYCAUHSkAW5tlCbshIULCUSG+n71KXYyXUKXFNgIEAmO9kljwBAZcFpSLfco33Xb
qlD8tR2BrIBZ9r0to8a60w+eQ1O6PsMJ8x4kWiXKWzdTvjLVO/jQx5CQKagxRSwcCBIMAKnMncGL
LN3Dg4fiVe29CMlUD3tZBRKSpCLOtBwLuMeSVzRgAoiC7eaDnZ+ZnQSgxKAcMOfr1/3oRcDCu+Nj
+a6fQncU2lFy5bfn6alTvojO9rkoqgF+fPNJOOVzw5NcNwEsDgb9aF3kkV+9kOaISzgjn8tOSzL4
s6oBWoFMTgEEAxE4LIaECAfxcDfr8aHA6Gscfp2CyxD9LNW/bVgbJgKzFALSEUCCGK6A44MLpRIl
/Hu4UnycMh137/ez39y45bOLK4F4rWAAAtQTTlwuO0N0tPaYdMfJKI+sQ+HRN2NWNwUiN6l4OUGS
Rg/k2JU9OpP4EoTrwpQ0aSaQcOC6ACVayfcZ7GsWBBLhhqUEAhuJhHsUJVJHcUv6LFLX3SPKte/o
QMh2r9awcT81tl32YprS9T2dbHsRuADSVc3SdaCNAgAm7+Rw8rKLogiDv164v2hLfYJRYTKQQhAZ
MKKd0aIdyplcwBe/wILFGgzbxNcKmOVJEi9G8crnQjqfIdbvRjrlwCsCtYKGkAfwnFkXkqkB1YKB
4ziNIBoDLYninh87CPcJr7cbbmYh/Jwilk4Q/iKQVgwoAyllPSnBRAM3MWRCoG9zn54286uojV4M
6jHjGvju9Pj1RX2FjT/aX8464CtM6iPkZogqwwO0bd1n9MnHnyFKv8/A9zWEgSmMMdoO/Qc2PlYA
0ebGiy0OQkurNzzIBx76eWhxPTt+kvyiByYHJIklO+MikPUdaji2PsWBSyOOb3iNaNfrhpUO/48Z
cBwBuOE3PECZIVLFrdC1f7Dv/Q3Lx5bxyz61Kbp8WyLRwXwDCtYtnVXfe6k+YP/Pcir5FiMJZHLM
Cu/GkT+qhe7LTOieH1jkgM7zsfaXJ9DsKT8wSfkKmArDeFpASJYUHFSbKOxJEHAgYmFObYLdRGse
E1UZ0iGWqZdwW/v1lP3tTfzXGxYA8HdJxIK6QYU/frETLzjuf6kz8xFyBKBGFciRRCTD+hDBUCAh
TgpfcxfCzoFDF4O/fTu3Te8gnVUkhFOfXARp8yDDzI4Q8HI5jBai7VNs8fKTHV2yl+BZRm+vxPz5
xh26/ETdNfV+lo4DVQS0r0EkG3aAdRACEcEiCxHArNhtcaCKb4f7vusas/BdFs4gYSN/bbdp61xI
ekzBkAznsagfp77eEw7kJgyvCQEwGzgtgqu5x5F+55G7l0nWWCsTfZddwDNmfZ6czP7AmGHFTL6v
4AoXznQRjsDhaTFgDNj3ylD+PeSIn+rU225oODIwiNjddPUJambb7ZzADPJKBiQECVFfqwJHK1bB
RyRegVAHpgj1txImGdb/k8IfJWYpiGpqHTz/QfJqy02a78BY9REc9OHR7d3iUgG0EbDORKHi1lU/
PrU6o+uzJp14M1IpcDmvONPmUHbkKu48+32Trm02QoYstl72Xp46/RIk3E74oxpwJIQEkWjkyOvY
bREC4Y7OYGMA1nV3CSFCR2oMgwzJdsdUh/+Ie1e+BXMXmuj67nAyNnzZ2ZRu/wpl2g+Dlw+23JZS
1N0uCIbBIEnCqDE9NHYU9v/g0E6fH+4W+HOXS6844gGRpGNJVZmDuG9doTjIAFWcaHM4N3oFpsz/
wD7JzrVYB2ZpYj4AIlbla7uFlA50vsZCJEEJWU8ACEZaGdY119dgSISD79ass9sRxDAbS6792UJu
a++GySqwdCCCeFLddgQJ3w2jgmBcR5RRJ4QBEoRS5er6GtbOZtLxUoAHvnYMHXr0JZjS+mqgCuiq
IhIOEcDJlAQB0Nng9XQ4/kgBQeRw0slQsuNVBvwqqt30T+7f9l0QXQfulVi2SPgHvedRjF79KhKt
v4dMHE7aZ0RJ4hS9h6BBPDMAbZhEkJHBDEngWEZh+DPMYTJH0GqLnDZJwwNfMMtX/hDzeqo80XVe
uhRYCgMsBLCwXiDtbPjhS+XUgy70Uokz2XHAqsBUKWskkhL5Sp4Hap8J6/94wokPLdCY3yNp8DeX
8PTWj8NUAb+kIRIyEt1AlMONiQWH+SYUilfjHoOCNP9AlwnMDIIQwhjBasyn1LQ34MQjbmKiN4J7
RWhSebswJqDRd9W7aOoBVxBGAT+nAOlEm7GyITQ6RRLBsBZOe6ebqJ5eZVy5w+dnyRIHmKfxnKve
iWTmODJZBSIHDJjoNtVFmAR0WaNWucwOMlbALE9K6LBXAgsMhn5zMpz0m6CLhiASTE2GnGP/yeHq
DIOZSEJXKqjg3wDCOp5dYNkiFzTPx+hv3sidLd3QeQUmh0SjvKZ+LArn7/VUcY7t1EyAEAKqpLF1
6EZMIwaz2YXwkgHmKWR/9y4knJ8jnWmHV1DEkORIh0JnxMxgwwCRw0yAkI3B2BDDaBguGTaGkEy/
GAcf9XtRvfErht78TSxZQkELq/c8ihX/9w86+vAjWDiGCDJwIswQgg2JYPtDhqSEQ4xEMFHwS8FA
H9Yl1xdVoiREA2Y3IahWGNBLVv4AC3q84H5Op3F1ZlE2Zt1Z9ACrf3IMtaX+n5kx7Uwt20DIMZmq
gZCSHQE4CUJl9PM4+rxhcKesr43FnxtaoJP3dx/qPffkHyGRPp38UQVjJEsZiH7dZXI8yz8KgjJz
/SLXv0rUcJqRMyMGQNKFl/cx5YDTRe7qCwwt+H747DY5muMCZ5b//ekEZaQyioWTMIg9Vzw+3kQC
bEAsHLwFhF+Dh3jS6NTcuRoEptHE5wDFbATVHTKjXmcHZsNOWqCYfRgz3/fP4Jmz7ssKmOXJCBoz
FfVFcJnYM8FydH0RmmLhKm64HxPaGCJi3/g46mVh38SFwQC5YwEJ1ksKv34VpTPXsvGUUCwhRUP9
KP65oZ7xcyIAbNiwTApk84/i/M8/FgwUO9piJHQNi0526X1fvhiplguAKsgvagjhRMW/HA7Adb02
HC7JEcLgFgwxhZmAEpJAqqrZ8Y1Jtn4D3u8JiXnfAPcm0NsrKVVYyyJFhLKBIWY2RJIkHIcMUiAk
QEKDa9VBVErr4JcG0NVyJpkglRAcS50PnScI2iDpcHbod4F47aB0ILou264+gVx8AylxOmXaHfZK
TOwZSCGZSDIzw3UdFMqj2Lbt6nrCwjgX0u2AFihsueoo1dX+N0q4s6FGfTC5EDIQXENorG8FN4oB
AwFmVxKBZFDCZpjZaApcqUQ0ZwkTVAiI1beRwygpZFq/nlj2zT97mL96XI9MRpBIs+aqdiTwaqAo
AOESCIIAQ9R4J8yI1ljBJFh45KcSp+Dhi1uABeUJO4Nw0LnDGbjmJaaz82jSJQ5C7LH1zPB1mWCA
lGCWPw++OVfG6/8sTx7CXoJnk/uab5D91clIJc6AKhiiaGBBPVpIjWhX9H+Nz4gUpd/d5WNSj5Ir
fvgqSrbfDKEzpLSEFLTd7Di26MXxb0VRTI6WHCRQq9yAO6CCouEdhSwXaNz1+ePoPRcuRarlAuiC
FtpnkkJGA260CM/gsPBXACIMhREA4uB7kYqK+mAthdIudN6HO+3r2Lb4I6AFHqZPJ7Np03dFsdQH
0eayk3CQTEpWXOFScS2VhntJlz8hhgov59Hy8dz51hezr5ZCtgKCdZDIYRA5lfolICmhiiUU8t8J
3uDSHQyQC/mAez6dFl1Tb0LXAW+ihCPhVTQFBRUycEkcXs8EiLAIJ15YDhIW4l05gv6Iiervj6YZ
nUtM2pkNlVckpAsZPhNMwRqeZsAPAqNwHIKTkRBtjoAroUyZNRdYKYKTdjiRCboN68CuBToQ3g9J
IClAUhCMD+N0tXiHH3N2cF7x+90b/Hua83IkW2ZC+4ZDf0QcW0ONlSNQNOYp35hE22y0Tz01EK7e
CZ6j+cEFSjkLCdIZl08TiwiwYYZ0JLz8CDblbwomAXOt+7IOzLLv3RcxeVdfRDIhyfM1i3D22/A4
4+wQxd1QPcFCA1A7T5qIwij530wzTupackUayteQUjZ0KX5Mqi8WUSwUhWiazmA4QpJfNlwsBQkU
kxWJRu6k0HsCSXEb0umZ5GV9COlyuPwuQodTz1g3AJMBBetUzOHCk+FQUEiMyyCECV0DGwdc1JiS
+g5v+81fMXPuBtC8Kmev+Rr7/sdY5e6C4jvgOPfh4kuH0HNHleM25+buDHW1fQRcAzg2oQz7RgVv
nDRki0Su/1844uObd5ggENZujRavf5lwE4cYPeKDHBcCwRonEIhNIMRS+GXjqrFf1AAeJ4rhNUxU
rz9GJ5O3AXo/UjVNQjr1uS+Fa3bBlpYaqYQEEpK9ap5M8Q7S4iYa3TpiOHM/DjrMw+MPHCkOPegQ
LvE56Ox8JaMK0h4TRQozrj8WiEkAFSbB7zXfftM3QfMKDbcU1HCRQ28nSCYWhgPzFV7bpvBz6KzD
eKYhJ0FIybfyRPVg3CsBMs6qn73UtLS/GqZkgkzG+N9DXSQ1kJJcy/4Rx5+zDTxn74rqLVbALJOE
0rZc+gaSLW8gXdIQQoIpHscHEW0Xb4xFHoOfNQbY2r9z8QKAf3TPgOvehpQ7FX5VQ5BEs3DFFkzq
8skcG4LqYU0DkZYojT2Ca3ofm7RINErT3/CzD1I6/R2WZgr7BQWSLsKlKIaIzaIBGBhiY8JxWcKV
BECzNkxaExNJEDeCmbHZPUmHCD4o2daCRH6RInotuFcaWnApgEsndsLTCRgSwAolR44+1aQyR8Er
GpAUgYRxI3mDw2U+1qBS+ZcMAEt3XoBbSybeyTBhPyqBenDQBIM6aaMg2xyjS3+sdZ67YXz/y+5g
EM7/5mg/6dwO6P1JVzUJKcc9F0HpNEMQ4LZLKhU2cEp088DWv/FBH+2bYHYxbIB7APxGDPSezTNa
vgPpdEEphggyOsjE1pZAglTNoCW5n3PGq45RX7j5fizuFeD5BiCNtd/qoIR8HVAhgMLnORI/1B32
eDsfCCPDI+5ofRG4W2Bhs5udTiCwys16n5ApkKoapvAiUiMOES7pSbBPkPhJcLAh23nDhhAt+5b5
jHNPdqktdTFE8IfI4xxFPVWh6aM+Fa6X1aLmA0tX70C8onG+h+nIQ/9MqZbnkFfVwQCDWJFubL0t
LpMcE62GcwxVTYI8dR167lBBevgk4pW95lw+eM5lLL0ppKuGpOMgzDGADlLiDTMMoFkKzYmUMMkO
xyQ7HAaR8XWJ4UiWrY5JtMhgxh81zDV1EYAMQl9EQrApG25re5W78VfHBEXOYW0aL3GCnZO7RX3d
huYpYL4C9RhK0MeDoBfxOOGKdNzAwHElCmOj5oHVN4I5SC6YiO7A9bb0XzmDjfcOQpmISQoOryiJ
4L4HmxQQoBij2SsAcF0Uw7Av1v/iGJFI/h0w+8OvakBIjoV3g2Us0pxIESMBrpa+rR/81wuMc8aV
OOijfUHR9hIH3CvDtEtC73wJDnaRNjMX/ApjYx9k4xgGGRgDiuYQYT/HMJzKEEkybZmTgkd5etg9
BZyYfcJLKNkxU2itwxhkGNKMhcS5HgluPOUCAn7NUCJzHEYOOQU9PQbRTuPd3QKYq/HI9w6lpDwL
usAcPbuIRdFDJ8dOmlCr3I/7H3kI6CabvGEdmGWfuq+gQ4EY/OkCbm89GrqgmRw5Lmo4zmzRdoo0
TswMAcUdiVeQrk7+TT8nJ3ESVF4hLPxEk4OhMDI4fgW9ue1gGEYjIeEXFOeyNwZfb5o1R30V81ed
x23tP2dd0DBMLILNsepCGZUbGTJIpiXDBXnVjezXbuFUZilWrBvCiYc/hlVPvAD773co0u6ZcFvn
ka4aaJ9Agoji4a5oqm+0cdqJO9WbAKzAA2MCgJ4wnBQkWXBy/ffnqLTzSsdUyMiwLRE3rkko6AyR
AlfLP8GbLy6AT588RLVwrkBPjym1Jt4rEpkM/KJiIZy66BBAQgCGDTuuxFh2A/7R8ofgcPN0Pez7
z68cI6ZN+RuScj+qVTSEExSVR045uG8abkaiXB2F5jej/S131e9DsGu0wfaFvOHg3gNwbwK04CaM
XfV3TOl6NXklDQHJ1Nh2i4LtSQL5dXBk42WGGAD5XumjlJwCEcp+/eTqC6cUWTFs17mfjYHrOiTc
8xi4P5wQGSycK0CkaPCqj1GytYX8nAKFhfbRBCMUMUMwoISgmrmS5/Wo4L3b5A0rYJZ9yEKDZf0u
t6a/AiiGEdSovYqLhIiJFcWELPrZsJ5UG+LCZAoWilf/1T+A034e6SElKMgl5yYdbIQtMT6cuJ1o
UtCowk0IyhXW8mHnPxo6vO3WazB01XmmberPyRQ1GRNkY0QDb5hVCEmaXVcSpORa7jaMlq/kRx+7
Aa/9bvOuuX8IP19CA1d+HJ1TfwxiAzJAuGhD4e5cYWiSSHrENTUf57/uezh56w42MJwrgB7lt8x6
N5zWFqiCIhJOPX2eG42kWJJEJacwOvLLCYV73ORhrkbv/AQMXQB4QSFzPcsyinsRIMmAkoKr/i+x
4N06cEpzNQA6oLc93f+cA68ymdb9hJdVLIQTPQNBKrwAwD6cDheqfCfWrjsHz/nMuphw7eL6z3QD
ZkL+mj8D8tX1uDFzzOnEnHprxgv+sYZA5yn0X9kCV54KrgY1dBRL3uRmB98kYgTACAGugdLJ1/A9
302D5lUC97XU4OGLW2hKy9uACqNeszzueQySNxKuhF8cM2PiN+F9te7LCphln7uv7OXvQHrKcaRL
CiQcZmryOtQkXA0hi61XGcCVaE08iIPGxrbrUh6JyOiv301TOi6AGlWAkEzBjJWIYKghnBwPydD4
+CNv78iCNOVa9o7wlxtNZsPjyid+8lae1vlz6JImNgJSEEehpCjkJ0hDtknyK1u4XPgCprzrt+PO
HwAWDzHmzzf1jScBGJr3E7Hhl8QH7/9DMmUWbKh+thyuCzILsAfKOAfz+98iQefVJu/yMFfjiu4U
J50PEtdgOCi7bVyeqPaMNRItEuWxP+KYj27YcXeH3sBBvPYtr6P29tnklYKwLbjugwLZNWzIkdDV
MkqFa2KiKEHz1EDhN9+jzJSTyeR8dlw3SFbh+ooDG62Q7HCRy92Byroz8JwLS/U1s92FiPHYj5ja
OwEhtjfgFIrmuMWOIyUYClnxTqTSU1ArayOEpOaIdD3TvZ6WX5/IBPWELEhDc6r1ABzWfhoYtwIv
dEGn10TflR+E2zGHdDEoXI5P5upCyBrIOFzJ/R6HvCWLJXbblP8Gdg3sGSteIGChAS9xONX6P4H7
ap6chuGQelyfmsKIvP3XXbeIBYv1uK0oloQD2NpfvoxaO39DXNXESgJcf3lm1JuM1wcRE1tbGqdo
seMGXRuC9ZoK/y74mcWxUNw8hbHeE82cAxbBVA2MJiYZpFyEbZyIiQlQQrZKWSjd0jI8dBKmvOu3
wdpMb9gifZ4CzVPBNhzEjbWquRq8xDFzPvBjKuSWQaQFG2NM3STUC44Jhg2nkhlM18dMEo+NsgQZ
rz16HtraDoXxNUCCo55EHA20ApACBI85V7li5zd8BYOISdAXw0WuWEgtdLvGAAxDIkNOrbYUR3zi
iWCt7rjg/W++/D2qdcpHSI8pwXCjyl9EC4hsNJLtDkbG7sTN95yB/S4s1dfM9pSENNw8DFF4SEGA
DI9d9MLJdoVBYJFMvrNhrVHPCg3eclQGQeNCx1GBfJTzGjRjTAJOx9uDb6Y1rnxPi8mkLgR8Jq73
nmm6nAQIQawrwGgucMZzbfKGFTDLPmSJBJERXu7tlGw9Dn7VgISMZxWPT6RoDik2jb/RlzSPb5zb
O19ibo9ObP7lEWLOzKvgGobWYe8grosThwvqUXEyEYCE02jj3TR+xcKMDCchUS5uwvq19wTCPD8I
P+E4wtreDpHALSTNNFJ+mHLH8XAlG+FodtscLuQvUu1vPqO4/weHwtZWoVDtoJN95KCYCb5aDLiB
p+GogCn4K2IhwAwmkUzJ/Tv3C4V2gmzBMP07Kc6LxBVNriH8p4GTklyqbMDn/vSn4P1Osnlob68E
9XDLaO8JorX1ZFIVBgnZcBxhODIIfREZxUJ5PwaAYK1uvkmv/tls0dX2I1IVNkyCo44ooZgyk0ay
RcKrLsGGx16P9323tE86TsyY2lpvUIzGXKD+RMpwpVTg3uC7r/dS5V8eiKTzUuIqSIS1jGg8Z3X3
FtR8NDJbOdqhpV5fJ4h9kOOegaHL2kDzFN6w4BU0ZfoBUJ4JtrmJSi1MfW4VJP+kBarFv+FX772/
3mbLYgXMsi/cFxOw1LQu6Z4Grl4MFJmMEMFMlWI2jGMpy83Zh2H4pllgKPYFZgrcGJPfmb4RwhxM
qmJYSFHv6Vd/WRP0uzMI9vQSAlQujkAi7A7YGIDGd2AnDSSAin8L5vVUgSVhN4Rg3yexP36DTGo/
8ioqyFAI20ExA9owC9JwWx2zuf8i0z7/64HjCp3bLrMUIGIzkhupt8ZHXPtFWFcVKDycpDdJSFeA
5qnkw5ceQq2JV5EpGBhuhKjq0amovDwDKuMyLF6so8y7CV93fvDqvqO+IJBMCECPqzuv32Oh4aaF
qRSWex3v+jO4W+DkIxlEXNu/9SeUSU2B8TUDol7zRBx0mnBdwYXyNmzZ9hac0lMOQsh7k7Aw12D+
fAlVewvgIUiOoXFrsxz184DnoeqtjEKyHnW8FiKdFspoigrLY48wM4PJAI6UiEdwo4erHhYlAb9m
uL19Fpz0KwFApOirUcFYvelVXbw4VmBuCIXaZeiBCTIjLVbALPuIhRLUYyrHH/hJJNsPIKUMpKh3
yGXmWCHxePlq/HfTpop1lyZiTmKpxMlwKXfNdWhpORa6oCAc2Zg+i4axiLL2tNHstgkeGbmecnQZ
iXZAQHOsYe+4E5GCYDygWA23qBgKOifQAu1kr/gipTJnQJeCTDHEBmwDMIRhkXZ4YONXcdA5Xw+7
c5jdH3jnBp9UWEBWL+rG+MExsKiEdRsm6VSykABAH5A5C4mWFtLGjC+wjcKSxJCO4NpYxax4vDcU
UTP5ZGWBwcAVs3Q6czpQZqIg9FUv1I4mJECwLObVfhF87YUuaJ4SG3/5frR2nAk/WvMJbEaYxs/h
WhTBr74dh52XC/fe2nPxijr4/99rjkRr64kwHlN9U8/Y82lgWLiEUqkPvzw3qN0492QXZX0uoMY1
26iHHKMwooamgeFfAaRZiPHPOI+7ZwwkmUTqnZll3zsJ6bbnEypGEMnGDRkXoTCQrkQl24eBrX8I
rv88676sgFn2nfuCwZ1fms4tmU8IlA1Binqz1fooEe96EBXqjA/j1cMtMfFq/MwGBzRP0d9/9VV0
dL4ZXtlndpx61DDaOiNaRyEBZtacapWo5O7ny6/5gGlLzWUoMEOAaFxzV+Kwx4NISlSrGzG88d7G
ivwC7fb98iSd6fgGdFETU701VOwEFdy0RGXsK5j1oW/Eegfu+VrFjKkZQIA4uBIiXBsiMCjYflOw
0kU9JoJMyWDjyPFuctG5LicT50iugYjqF5SjPPfgLWogI1CtXYN5X34iXGeaRDACZyaS7W9jp72T
tNIU3ajYbICDgmMBr5jD2GBvcC1f7+ORn3ZiWtv3oD2GoYYf5qDbCDNriA6Bivo/TH3PP8BLHMzr
2ctkhaUCREydrZ8jt8URzJqpaUYQOB4DuOBs+e/oQbA2edEnjuPW9POhPAOG5LjAhLumwEmCKtWN
+s6HPwbQVhYu2DATUZhQFD5nwQabQnCZpOu+yj9g2s8AzUIxjW9s3XiGARhQGiiba3HihaXwj8Ku
f1kBs+wblgaD3RGHf5LTHZ3QnqlvLUXx7S6iDEMCRUlwFAuTcHxqS/Vu40HmHRPonCo2XXo+2ru+
Cp33iciNynGbm9GCCdDGIJGSVKwU+dFtp+MNZ6VZqpNgKgAgaIJltyBOk2Sq6X/hlJ6gVx/mM654
f8pvS18OV0qwRtDiLxrzRLBvWaLVQa54JTJnfRO8zAXtzSx5bhg31G8haIh6zKoh9wRiCJfINwNo
p4EwiSYWbg0Lm9/86udzS+uhMJ4JtpUKwo80Pm9GQHvA1rErsdM9++Zq9H46zQ5/BKiwYSG4MUcB
C4pKozScNHG+eBMO+9QA8OcEiIw8uPMCznR2gZWGlNSobyNAw8BJOKhkH8fqg78SXNy9TBVnFsA8
jYHrD6PW1ncLUzQAnHrrMI65RSkFakWDfP6niMrj2jrfikRr0J4k2M4g5n4JEDBAGkTOlVjw/Qob
/69AAqBwd7LI6deNtCAyHkzamWpmTn8BmQqBSATZjxQTx3BaJaSEXyyxaf9u6KqteFkBs+wb9xV0
EWjtWzSNujo+BpQNa0geF0Ch8VmAMglT4zU0UrkCoi3INGvqt1DPZA9qwYLkh22XvohmdH2PVNUQ
w6mPCPENGKNX0JpZumBPF81Q/xvwwvNHsF/qNEq3uVBaU9NaW72I14TDcDEX9D7csMEBkRFvnPcu
ams9kfyiYibJMOFaDYONMeymHC4VlvOGTR8L0uNP3nPnFXV2X/atAymTfBFMmQ2xaOrsGrS6Qhps
+H4ceUEtTKLZ7pjS9T8OcmEYxqCRCMIUrKExoNlJE4rZO3DseXcGk4Ud9D0EAac9/zRqaT0eftUw
WDSWeGKuVJJgv2owOhTuV3Wfj3svaWfJ5xOKLMgR8X6PTAR2BMOQ4nz2Qpxyig8s3vXNQydlcbCF
Vho/Y+mkgmaTaHTQqE9ESLNME2qlB9F9/r/r0eEk3gx4RCTCeQQ1elkymKUjoGq+A7MYDOJc/maG
F8zT6vkyjbUsCvbChtCGoZWJNToeV+IRZtEayAy4XP4rZry+f+/XAS1WwCwxFhKIuDKl41OUSHWR
qhmIRjZgPdJRDy8Zw5QEK79XOalFYZFqQ4DizW6j4VrI3MxbL26hlta/IBnMnEGCGiFD1Fv4BIOL
ZnYks1YCpZHTcejH7wAAMurNBAlB4dQ7SoOOBnMDhuNIUxwbM2u3/hXMhDkbPKy5JMkZ8SWYIsOw
iGbg9XohSWDfMxjMfigI8Qzx3g26wboVzZr6GaQzKRhPM5iYGSbqU19v0KDBFe9PE4d1Fxis7e3g
jPN6RjHc3j4WPqyvqwXKw8PZXwVXcukO/kbnBynlGfejgGZiAw7Cfo3lneCuGXZSAsXCChz1mXuC
cGqPEQdl3oSWli7SVRN4NTTchiENJy1Rzv8Tsz5wU7ityl66r2CHALHt6o+greXVUEUV9TBsTHpE
rHEyEzx8A4uhwUzOwDUvhiuPIV00wbYBUVQPUXIGM1ICqvaQ992frAGBsezhf1Exn4MjRJiVFI9R
1ich3NhroOmcx5XBAVCEUuFngcNebJM3rIBZ9o37YsLChdy69fLpnKSPkS6yQJhKHY6SHLaNiAqF
WToEUwKGB64ClzdD5csQ4Yp3PNwYLTQwA76aMfSi6b9Ha3sHKaUhpKi7ptBFjItECqngpAQGhr+A
rg/chWWLXFz52RZKJV4g4MWHoIajCcRTQ6QBo6/GvJ5hbPhVEtRjsP/0s5DOHEF+zbCEiDoHBS7O
aHbaBLzy93DoeffVt1TZU7ohgIWMZctcTGt/F6EadmaITcsNwxhmI6VEaSyHzf1/DXQvnnQRrlN1
eG/hZEsnaaWjWi2O1qnqfQ+TkivFx/Hgmt/tMEEgcobDVx2AlHwVdCUIPVJj1I1qy4KUDAfQ3iIA
GhgSYBC3pM8N+5yE28kgNmkJjVE2f1nQf3Evn8+wVtBZ+aNTuLP1e0HBOclxVofCjEImDScjMTb8
MH78+B+CEDCxdvnDEEmHDEzU3zCo96u7f0NwwMXSDei5Q4FvSeL1P+hHxbsTSFEURiTw+Bac9XJ+
ijWPRmwXbQ7ab8mkQDn3b/x1412276EVMMu+ZOlCiZ4eU+xsuQAy3Qk2GrFtKsb/qTKYg1oWrpb+
gsM+9zi+9vsR5ErDcJLjG3SIYP2LSAhoH5xKvIzb219HqsQgKev2Ib5/WH3qanySU1yM5b+Hg877
P/AlSZxyno9Tj5mGhHsgoYZ6F/ImDQsyJBRQ9P4EgLBhgwJfkoSLL5NRwc4Z9RozDjZLdBIClUIO
D235v0DQl+5deGfhkiBEdNCjn0eydQaUMogCfY0kawCsIRLgivo7TrpgCNwr0RMPLQW9+5CUHwxb
4EbdOxrdZgMBNqAMUMK1WPD9yg5T50NnCJKfg9OWIc163J2O7qJmpmi/qsf6rg9rtzxUfn0gtWZO
JhNMIsYvfbLhREJysfwEctuuDV6vZ88Ha+6VmNejsLx7lj50/19TAmnSiiDC+GYsf4MMBY5Zaea+
7GeC67jOoP/iFtGWebXgGkAk4x3hw4UthiMlqrkihsNzXlEME2ATiwli3F/A9uLVpFvRq9Yrn40B
ksS++DnO6anucC86y38M20rqGeG+ugWwUGP9lGMg3fOhyxocNEYd/ydL8QlvMDFX6icAGF1/8eG8
619A8iAIpUHkxHvVhq0mwL5hImYgrNyNLBA3CRhrBbfDRW74z7jkZ/8TrEWtCQb1zo6TOZGRMIUg
bTu+gE8UhIKcBKFSHsO/Vz0Y7nioxNgV5/CU1sPYy4bd7RuLFEFzeUeiVrwQL/+fIfAREj17OejS
PIVVP3gO2jsuIlUx4GDti+pNd+vrRQKmCmhzcT2013DGwbYvj/7k+UinXky6bJhYRi6HTH1NkllK
iWquhsHRy8NZyQ76HsJg5bfbREt6AXENICHq3jq2ESkxa0baga5didO+0o9NvWkAFVT5TUhnMqQL
Yb/DeLyMDChJ0OU/4PgeDzzXAaD2/Dou0Lj9kzPpwCNvRyJ5LPyiJuHIJg0JW0cZDWeKg+y2H+KE
jy8B35IEnV4T/dcuIKd9NqmsNhR0h49qwINFNdKQaQfF0b/jmE9vCFP1fQBI6+RfK365ANdpI+UH
1WR1v0XxP4gJLnUgq5COpFphhIeL19f7TlqsA7PsC44jELHo6PimcJPtMKa+Jwdv120jEAhI10Gx
MIQHH7kb3C3QAyMh7oiCjAiXY4J0do7PVBvFYNFfvIl+NtztnVnDbXVQKtzPTxx6JnruqAZ/8EcG
v+HwqwEWOlyvaWx3ETiToINCilDxluD0/zcELJXo7hZw6VzA46gQu57xaMBwXUm5kWHc/0jQIgrz
99x9dYf7mV32gTaac9CvKOkmYAwgwnTBWIEwAxpuu+CS/2fMOuuf2/WIDNewaGr72yBTEppNPVhV
X78Lt8iUGXCpcBuO+9CmHafOd0sQsZi235uQbN0PxtMsopT8KP0wuG8sHQFUPIyOXgkGIb8i6E4h
eB7gwcDU0+053ComuCWaUPWDDvOYu2driOG6Wea6T+0nTnrx39E+5TjyywoU1gpGoe1QN41mbdxW
B9XcMn54+H+wpNsB0hoAuN2dz9Dj9qiMOvcDJqgKAUC10u/DQn4BIgb3ytKsMweMp5cALpjZ1Dej
jnno+gYx4zp11PdkMywyxKXaH3H4+waDOkSy2YfWgVn23n31SmC+wZbvn4j2tjfC5DUIDtd3Nkas
ZVw9W0CD0g506SrMuyQLviUJoJao0V1VU1GQENCGwY38dB6XZBDNmEXU/juWLmAMuy6xV9uKVRve
j1Pe7kc73ALQ6P1YK1i/AagChmV9a3qKZX6JcKtArXoDrZinEkOXHeUn3OcSKkBU9NpYg9cQCcnQ
v8Jrv1sCv2HPd8UNZtcCNE9R+brvUDLzPKicggxdCsc33iSGK5h1TaG/sBDMhMXNC/tzNbq7BWcS
byJ49UkjgRo7fwRNjYi4RqzM/2KnGZMLDXofk5xxPwxUOarVI4h6UgkQNQNOSxRHHsAB5z4MZoHj
yUPv/AS74vmEKtiwgDD18GGwQSUk/HIRBX9ZY4qyu9cxrLt77Bv7VWcfdTvaW44VOq8gHYfDjSeD
5sX1SZWBlIDvZc3g2NmY94kili1yQfN8bLnsKLjOXNZ5NoCInumoYo7BjIQUUOWsGRv5M2YSo7s7
POdonzP5OwbeRFHiTfOO49uFF00gX8FaoGRdqYHdbwcnO9+Kl3Vgln0GEdOUqV+FdB2q79sUZeZx
bKYZhr4ESfgFhbH81cELFBUAuGs2b+RqtQhAsDKNP+j6+lZ8tSAQLoo6IJAAmJjJYWgS2LThAzjl
c6sa2Wu9AgR2Tj7ledSaPgDK1yRE017MocoKclArVsy2saXRoZSLN5ObcklDQwqCEOCofoogYTxC
1b8u+Om9aawabgmz5Zffp3TbuVA5BQgnWm+r9+sPtj7RjBYHhdzFOOrs+4GlEgtiC/u9YePeTxz3
PGptORq+xxyKb1TgzUE/RA2ZIpTLj+DOdQ/ssMdg0AzYOCe97EVIZU4Dqgbgeo/LRgPboB0ljGau
+sGaIBY7AOC86EUnUiqxPytjgDCTE1G3emKSDmB4PY74wObo+dp14WIKdguYp7Dl0iPp8GNu5/bM
sVAFBUgn2EKHg6LD6FwNMwuHIV3JYyPvwMFnr8CSbgcnB45dZDLvhJtMwxgNEa3shtmWxGCwZqSI
8+W7cfTnhsevQYZh2GL2n+yVNYt44kj0LxMKVsONRVmcBqzZTYOqxXsx7Q0rwd20V11ILFbALPEB
coHGwKUnIpU5k3TFAEI2Qob1OFt8ry1NjguUsvfikI89FIS8gh2Ec6d+KYsqHmQkEDQvDDIRWdD4
1e3tynjri+kaTlpywT8HR3z61vFdG6YHEZq25MtALohNvf6HKN6eiQxRirmqH8J1N4yAlzjonS/h
JuZR0E6fouQSIURQ3OOmCFW9DStXrwqOtWBPBhiq7+hc7n23mL3fp6ByGog2M6R6gTYHrZU0J1KO
KIwtxz8HewKX2bQuEvQohBT4KMkEQZAe190dBBHpGdJEZflLLOjxdiVBQE/r/CAJB0JF6YJmnMAG
qfMJycXSRvx47R+DsXyFAQA68CgNkZRRE+LGtITrm1+T1m24+dzM7rsuYhBpMXLlO6mr4yG4OJZU
XkNIJ2xNFXX4CFtVhf0qnbTk4f4LMfO9fwUvcTC3RwNzNS55XRIJfACoAmHpQd0tRc+MEASjmUv6
8u2286YeA+4W+Pn7NpKheyEzAOt6Pi7H+m+O25WcYh8gopr303DB146ZVsAs+4RwgKSWzEWQCRm0
3ol1JYi2XdxuqxJNqNV+GvyxR3VG04O4nfbvBJygrEs0C1bTRHx8logPt83hkZFL0fn2X9Vn4Y1Q
mgGBdYs8DdCg+qZfsRquet9wSZQrXI+eOxQWLjWY3y1ZOs8BVBDyMmFA0hAIZIgSQE2vC8KhTLvd
2qe7W2BJ4Lyw7pffQbrlKpiST8Hm8yCKRDYsLWAwSYfJ47LYOvoBnH5BbTunwiBggem87VsdSNGZ
hAoEh9s5j++8EXTb9wrbzKaR3+wwQSAqal7+iy4kU28hlBmARL0ejet9BAEYUBLwvcvR06OApRJz
5wbit3XziWEHJB7XcipYjBJQijnpzMFxzz8c3C3ChIjJQ65RlxGap/DPH8yk0Wt+y11t1yDBGarV
DMiRBA7rjik0aVGvQ6nhZBwaHb4Q0z/wnUbLr2CdSZ511uloaTtQGF+TYBGZ9Ci6wIaZHVeikt+C
6vCfwz+MpgnMXIEeGOSLdwBO0G6KY8X6tJ3qRRfFwEkIePmNZv2/bw3DtzZ5wwqYZa8Js7vc4rXP
FYnkm0kXg00J4/to1cWl0YiUXUdwrdyHLZtvCb4U1RmFYbda4U6wR/XNEBFlejeJYKx5PTMrdjpc
lIqLMe2s88CLXMTXTYK8L4N7vjGbJF5G7CHIIjTjWwEZZkjH4VIub/rGgjqonh6DoXuPgys74atg
YcJwvfCZmRhIArLlzlCQ5W672J4eg3nzFG355SV0yH6fhSqBtXGZgiwNau7IQKRZJB0zMvI+dfR5
/5qwyHdptwSBS8fMOo0yrdPIKI1w/aZR5B123hCtxIXydTjlvOHJOniELyoBQOzf/h6k2qewrzXi
rezDzunMhllAcjVXxabNvxsXSgNApUqwX5k2TGwa7o3rQqgh00CbeU+QSLLCCYUsVJ9uEXb1d4LM
hwUagBTZ379bPO+gh9HZ8S5SZQ1lmEWwQwCN83kiiM45rmCZcrhvy+fM1HfFxCvmNJOJD9R31q5n
JnG8wFgDSWbP/9PkHVCCZ5uL5b+Qqeh642DExDucBHB8i1dmw0iRKemf45Rv54KyBpu88VTCJnE8
fe0X4zQ4Rld+BLeNSBnDJEVDZGj89uzBmo0Bkg680mKc8u3c+AEjDLttHv03OrtGkUl2QWmGNBSW
jW5vwsINfpFIOlwprMSDj308LKjW6Bn3hy4AaHnEnFM42ZIWfsmwIFHvmVjvlA7NMuVAe7fiJZ/t
Ax+YAOBh+tQOwKTYq2oIGY798doxAkskg7S73Q15zVO4+LMt9Kl53yKHPgE9pgApg7WphkniqE06
kYKTcXl48GvY/33XTTToBpP+4xgA/NbkfAFmaM1R0ktj12UCJAmofAW5/KLQfe0g/LnUYNG5Lqfl
+wEPxCSiK8EUrash6KIhUxLlkWtw0hcer58jB6FJdrANUGHqn2nSQAbYSPhFg47Oj2Ps0r+Ajv97
8AM921vxK05L4fXvfiulp3wO7annMcqAHtNMjiTBUUJkoziaCcTG50SrC2WyyBfejQM++Odwl+3g
OkZrgGsWHQZXvpZVkcGQ9UkLoiJmAGABUyGMFhaPm4iNI3y2r7ztPlz49gG0pPeH8g1H6UKNJxBh
+lDoLYXkaraMdX2Lw8mRXfuyAmbZN+6LtFz747dye9fLSOd1sPYVb8I7vjlq+C0B5TEqteuCLw6N
320jSAEfpcHLH0JL2yuBkgEL2ejM0MhqZALIMLNMADXlY3T0LUH91ZfF+CJeAFgaxGMymVMJLjNR
fbPAWBlOYxDO5+8O1ht+JQBAbBs5gWdNA4QINnUWsYazTAR4IF15BXdj15rNRpmbRMp97AfH6wMP
vgJO6hToIQUWDoQIkgzYRI4LYStYzW6bi2rua5j+vu5xg+52oT7SuO1bHXDpNYwywRgZdCkJ32jw
SUG0OCgNL8Fh5z0a3dfJz3mBcd553ck6lTyJdJkhSdRTyeuTFIRF4Ezwar8NLmh0n4PP4pCD79ZQ
YBgBFsGG19FswISxYa1BiWSG2qb8mUd/8Sv28ldg5vFBl/1HHjtAHjblEFPh1yPtvgEtLYcCAPtZ
HSxMBjVeHG1vQgg6DhrDAGkkOl2ullaiv/+cRseU+HWcK4AeQzPbzkEy41I1qyFkI/kifP5g2MBN
Cc7l1uJvN99bd/rNBM+2BJFPnzrzTkb7O4H/396dx8lVlXkD/z3n3tp6SzfZCBBWgRHBcQGd15Eh
0UGGV1EZSAuIIBCNBBEBUXx9tdOOOwzLiMQkLAkhCXQA2d2QDoIwIiBLMgEhAbJvnV5qr7r3PPPH
uVVdHbJ0QpB08/t+PvBHd6e77r1V5znLc55TslBXyUUqnQodcNJKqH6jj9Lm+Tj6omXRv+f0IacQ
6U0SYImiDcaObPwuEGh1hDRwujD66Wj9RmHhJwzS+WW4/vGnXEDaMtlhkSsxlLN/dAUnanPba2sk
uv1h6omF8Y0Wi/+O/Sa/5KaU3tCAuDWdm9uSKAcnAYVKwTs3G1NZEwIUnueZMFdIrM884L5Z75rT
JA4DBGpc8ELNib2q6mmQU8S8I3DyfxwATBO3f2grQaV6mGVrCBExxXvODA/e/wk0eEcj6Aqgno9K
klo0bygSTW0aBIg3+Mhl25Ga1BY1utto0Ba6z9W79z4OdXVjUCqFMMYVD5GaAxijShTaBzf6WrRk
O7X1ojVKr3yBwKhAw/5pXK19RBZ+ykg2/xoe//Pj7osDn3OwbFVZw1DhmdrRr2vEjUTZpUYQllSN
jWvL6C9jr9FPoLxxOcLNy+WwMS/Y+qZfY9ReX0N98mCU8iGKeQs1HjQ6swS1AUEA0QDxuCA+wkd3
egGeXvrh/uBVM4JVde+Xzqub4eGr0BwgnqtRZlUhlWNQ4CrPSx0QS92IKfdHpxVst3KJahDeB4Rw
Z37a6t7F2qXjKFXDGBRDFEpzorqHbHk4AqM3rbPNg7QH2HDDJIxofi/K6RAwXrX6eGWOqibxIqqn
YyF1Btp3A9rnFDDtiz5ky+oKG11qxculR4GS6+FLzVlLOqBLG8Cr99HV/ROMOuP+bU6lVdKOly3Y
H/HEoQiL0f5Q7T+BzI28rCDlefnevxSPvmiZqy4y2gWwMCoVrLXXVFOyKgyspppiOOTAyyBfmArA
uhHLEgEmuOQCt3bhAk7u3o+KKX9f47GJEpaAcsnCM/6A04AruwgsFL5n4TX4ku2Zpg2t7a6qyI6P
Z5H62KSoOK1Wdn9VK6hDLEzcQ1/vajzw0kP4sgITZdvJG0CIpT/fR+OxTwJZt4euZoStUIhLkFAg
BmtzP8anZ+agp9c851brpngnPIfLz3tJk6nDJSxa9wIrJcHcxJobiYkgsCqatoAYxM0YAIBnIEE+
dKUwxMDzPLeMpi52hf1T2GIRqq9GTIsv5eIarF/9Mzv+i9cCiLJot3zPLPIgE4NY74LPhvUjRiDM
hvA8D4FVxL1oCSwahRnxJMyFWLfuPtdvuH7bE8jT3BXF1vX8udSUyEncS2lZo5xWrdl64EZ26tcZ
pLufx16ff6w6oiaOwOhNmjDNRo3j94CS4g0LP5U5Ee1PvFB1ZYrKfRn0dd++7fl811Nv6U0/I+Wg
C55v1MBqdbaucmRJGGiswdfNm+7XUWd8Gzojtu2Nw1FKeAqfQiopsOpqNFZ7vNFIR1UBH2E2vLO6
mbgy5WW9Z4EQsKFUaghW9gBFqfeelPpCNKTOR/7mK/BK2xg3ymoPqq9rxfR9TabjiyZ/+58kWX4U
CZmIYneIMNDqxuj+TLzKbQs1JqJiPF25apqtBC+ZGGwz01ERZQp2NKDe+wRQgEpUVLn2zC+rqohD
y7gCU9pz0Wdx28kbIoqxLSdrLNUi5SBEpX5xzfBB3WZgg1zXRix+fe4bMhoFCizy0P5IgHxwH5AQ
V36jkhRjq8eMoP+ENVE3LBUUA0UpUASqaowHIz4qFUCMRAE0+jWhtWphNVHvIYxB+3KzEi+sO8aO
/+K1biSsMmDPXP/7xQJAEJcvKaK8F9FQkwlBppjVQjHj5iRtAJMSLZYexrumLoaqQevCbQeZ9nYL
VVM86qJlqvZZi4TAwFYLAVeqcKjCJUn6GobhNVFPie0kR2C0u9a+sPH6C1CXOlKCnIXx+4+jqG5X
jv5fTeKQECbhI7/pDzjo4teq9em2ulbQ4XVLa28sO/+5MJb6OIKMutOUo/6OtSHidT7y6efQs/rM
aD0pAKZs40Uvcv+wznwcCKs1VfvPZapMBBpPi+mCrui+D3tDoYss8B63dja68RWB7V+9r9YTQnUz
tVr1UCgqkiO+gbEHTEZm9iLxkIMXExSDg+H7RyCZaAQsxOaAslgY4w2Y66rdFqA2QDzlI5/NIt13
CvY/97fo7BxEhY9OD5gYJBr7zizHxo5BmA5hYl5lYQXVvU++kVxvRpes6KhdfdpGJ8BlGxqZAhTg
rrj20ODK9LEGMF5cM5l5+Mil+WhKd8sRjvs7fZnpkkpeCN+LudJjNWfn1J4jZtGfQWhEqnW/VN6w
5QoKdRU1RBBPuoyVbPYP2Jj5IQ6a3Jl3Mwg+pDXY5vsbsNgw91iNpz4kYc6irNBkgyel4jqsy3xL
D2i51p1lo4CGQLrv5ur09w4rhrifkULmRU00faRm9jSaiVW37Bn3DHLdG9BTWoAWd1VsfBjA6E0F
L3Un/L545SipS/0HbNm6RaFKi1ttxAaWxXGNsUAtsDl/26DWWgCoeo8ovI+77Lno94eqiMWh5XAz
Vq75Ig6/vDcKqrrN1ywS4JYr6sWzHwDygIVXqedePelZYdXUe8h1P4UPTX21Wk+wsv/olZUbcfC4
vMS8BAKtFh/f8gBN8US0nA+lrq4ZJvZZwHNBNxYCWgCKaVf9wxijlQSImpTsKFEzhPiC2AgfmU1/
wYrXz8F7Ll+yzYSNbYwgtMU/1aibsdPabQfRSQDwUz66N92N4y5Zu90EgajT4r8+89iwIXEEygUL
8UxUCUSjAyENQg01VReXQj4Lr3xllA26lYSGdht1YF7VNTOukXHjL9eguywKP4pK0dxMzREnuuXe
QtSej1op6mjVMz7iTS6ZKJd/Bps3Xo3xF7hqL9rpAxPC7d/DSa6qTO/sKWrgI18uaqohIdnSCn/5
spPKh+1/qCQam1HoKWsiEUOmZzX++NzdLpIO5sTtRe4qyuHDAjlXVFyuTmX7pIVCJVAkYgjzc3HQ
OYU3JpgQpxBpF0zzIO1WRqWuRV2yRcqBhYpxBxhi4Fl9tdOJqlZjcQ/p7Cps8O6EQPurY2yNm7YL
+gp/RFi01Z65qiImZfV9D5s3n4PDL352x+dtuWQG/7PjPygN9aMlKLupL1s9Sqs68hP4kHx4BwYc
4hgtlB36xIvIBmvgxd2YoDJPZaP/1FZLDIsxHoJQUcyFKGUCCdKBlPOhlK3CiOcOQowqjEhUzskV
BLawNkCszhMbU/R2/xS/umki3nO5K2s0mDWQyhldj1wyPoQeqygCCg+hQmx/8V4YhYQF9Xqy0enI
O04QCBtik+GJBzc1536P7wnicQNbCpBKeJLPr9JVm0/FqPNXA5A3ZoNW7rervIJ9pnxbS7nrxR/l
9u0FNnSNeLX4ZZTUMbAMi0IsrIawYQANBV7cwGv0pYwsstm70ZX+BOpbP4jxF9wKVamudW1vD5W2
GUAsVv1ivCbMSQh6y5qqT6BUekx70h8ov/ebz3uhnBpVCwlERJHL/s4dO9PmDXLzugUAv5B4UoNi
CHHPpjryjPsiCY2ZQjrA2u5bazskxBEY7arONh/SHnhrZp5qm1OnIyhCK3UPq/u9tjzWpDpRZ2ES
BsXcXBw9pbzjdOCoisEza57HceO7Ue+NRDFUeMbCb4oj23U59p58b7XQ6na50ZyUSp8TNHlQDbS6
Rhe9YmtVfd9HvrusXevvGzDNJVDoIh9YGIh8+ueKxDXQfAj1THXNApXzyhS2snfLlbvwpLaMiPTf
H1vZhyWVY1hCRSLpKeIGufzDZt3macEhX360Pyi171wPvH5MM/xEXKwbREp/oSaoaIBYs49i3x+C
w6Y8ss3p3P4RbFi/7JqxufrYyRoWVeACtCYTMCXTJ9melWHLvkeid+3zWLX8BBzZvq4aSLdHWqMX
Jxdgw3yLkXVfRcwAQQ7QMKwMFQdmOqqoeAZ+3KjnYp7kswHC4EkNy/djw+a7cPDUl94w5V1Jntl+
B00g7VY2pb6liWQTAEih/KwmcSL2Ozsz4lcXNae19C8IM1YTsRSgQNm/1hVQbh3c7j9pt1CV0qJp
r0pL3cuoT/wDwiCEGFETN5LJPYekbdRAX8bh5z+33W0NxABGg5k6jM76+mvywLBZZsNLieT7Nokt
JjSZbETYv35RW8eo2nB7IijlC1ifmVvzze18yN0RFMCkHnTf8gwkdTy8fEljjQmku+9F01k/jfYk
7bhRj9aLbML/mFRq2RkM2HSjqhYSc0fXv/eS5W88jmRCCG0zdknvjXJAcAHqkoeiVAzV87z+ZSDt
PzkXb9hIABhTSZxwm5JDAMaGEAB+0lPEgEJhKTb1XIPxn58ZVKe8JobbPtJkq9OHBmi32HfcMZpq
Uill3LlqlTldA4Wf8DUsLtPEuPPcFOk03cEMSZgfNeJzkmholFLW7YaOmxDW+LbgnSimaQYKpfl4
4Ldfxefnd283IG7xzgIE6OjwdEzrhXj9xtulqekyTcQmINXQ1F+tvVLk1rg4ZAMg0BUolp9BNvuE
FksPYv/JiwcErcoob7AnFlfON1t/XYPWycmAQjLarU+vPgsTLs2grc1kjzn43Tam+8ALgLBuI9Zn
Lsb4856Drth+8sZW3pWY2B5gw+wXtL7hHxQh1IcKYpDezO9s6H1Gm+u/H3XmWHWDAYx2PXhFLb2I
SvfMXyPVUI9M72x5PbtcDxnzdYjaAQUpakdfrsp3GbH6GHq7O3HUBUsH36McLRBR2Xzjowr8q8b8
BDI9f8PT40+BthlMW6Jo30EgdCMXiyeuOdQmYgcZW1JEKRwu+7oyoeOm/7RYiirJb7EY7wKqwZGt
Gd1w/XmSqu9UP2aAMIQYV52hMqKqZijWDLok2j+mArXqkgwEBn7SA3xoubQUpdJVePCJeWi9Oh8d
iWJ27TiWja6lT6ZOdcNAt2FJjbFqrUE540Yjy9eeg8NPej0682s7z2OaomOSp15yMjSECRTqI1Q/
6WPpy5dg72NGa2HTX9D8qfP67/lOHHMvUKA1jDoNjynwGF6avi/iyePN2MZxSFm15bJBECqsJ+gt
rIdvnsazm17GCZdlBz7vTh9YZHfq71e1ufXFVb88G6kR+0imr8tbuvHEYMJlL1QOtAy+NvvfEG8E
0n1rkQtPwL5nvrATwbqGe3+p5l8CDFxlTS9mwvQmwC6CNI+DnPL4oEaxxABG2+mVRmsG0jXzTlhA
N206xn+xJxkefdhvkJR6lEsKMTXZY5V/K4C1oSYaYmJlM7LpK6PjNHamIYZV+7AA3zeFUpftzXwa
EycGUDVoH8wHe4KBtitWNfwTfC/hykD5XnV06FKuFV5MUC6WUArudW32VtL7K2s20vqolu/8d4F/
l/rWQykbILQCYwRqq3OCiKojKWDFWgCeqmcM4gkDJDyUc9C+8iPI9MzDc323VIvxdlaz9na+EY6C
R+Lx695VTvnHAwWFiAcgtF6ThzUrfqK+vRANfRfh8K89us19cwOm31pt4rUbJpaTqSO1nAvV8xTx
Bh9LXp6GIy+7GplH/xF7nXpedUPdrja4tQkzIqsBzN7hL1I1LhgsspB2u+vnr0V73P7zf1JoTH1L
SkGPvzl3QvlDlz0dJX6UABhpwOna29uFp5cdj4//YInbutFa3sVOBlAOlgBhFMSTsPn0k5qRR5Fs
fLb/mPF2tkMMYLQrTQrQJnh+bDPqU22aLT6P/b9yCtK3jLEfGvUC4qhHsdhfXsdE5QNsVGsOKGui
PibZ4gbNxk7Avhc+C91ktt/br+34L3Ef8pfWv4aj6gpYt34qDr3spZ1bE4g2Rff5HzNioBZas+cr
GiGGIZL1vvb2zcNB57+23R61tIbobPMRO+Ve8+r1J+nYvX4oqbr3u3nIEhBYwHO1Zt2uLgv4vgd4
EMQhsDDp4rqgmL1DM33zcNDU/x447dVqd3qtayvTh+F+TZ9Fot4X2xcAItZv9pDpm6v54pPS3HKv
Np12406sH2qppW4SPE9gTRnxhqS3urstOPKS77sAeOxzu22kUPkdbW0GE2Aqleu3GL0AmGajWQEL
7I708mkepD0wK2d9CU1jxsurL7WWD/76064g9EYLEUXXzR8x+XBc+PzSf8bHr1zitgdMKe/Sn1vo
OnExr/EFa0vlsFLfPh3eg3dPTgNIs/kZUg0l7XHa2lw9wcd+9j40N8Zx5PlPJvX+A0pB4Y/w7f6a
L1hXcw5ufaeSJRaqQhEisZePvq6H9NmnzsVxV63ctakWAIvb4rBjj8J7pz5dnRIc7OgRAF74cbN3
yL6PIp8radPI9ykCFVcACNbCIpEQZHLr8OLio/ChRDcwTXdY7bv/WvzYsumf05H1n1Hfvt96OBCx
uHtPBwFQCCzi5nn05npEpdNo/JHg/j+/gCkze/t7/guNC1x482sd0esyfQvv1cbGk0w5W1Yv5mup
tFJvvP09+L+f+TEk/kMcOGl9dWp0u6MSAZbO2UsOSbwAT0aL1+xruusqbTrjUjf6mBKgrW3bmYZD
pf3RNoG0W5Oes9ZI4eqgYcrP+osPd3hYuBAy8Yzv6qbu3+Hd5z6Ozk4fEyfuekcjqn2MGTNi5qwR
yzQZG4++Yk6XrjgcH758NRZ2mK1vsCaiXRIvzDvUC+54VfQuNcVbAineqlKYq1Kcq1KapxIsUCnP
t2JvV+j9iq6OqzDpn1L9o4s32zi37dx2i6gWoVlz45nxdTfd4mfmd4jerya4LZDgdpXSghCFBWUU
b1esn/XPO/06O7b42bazk+iefiDyvzowob8+EPmbD8Sfrjhgm4GmYzfcky07HADw5x+NlEJHlwnv
slK8syTlexUbZ30QD//0OPx15snutU/a8d/WTh8KMStmfVP0TjV6t8qG+b/HpP1S7ns6PDqe0TM3
uTu+4K2/qWa/WE0n6NEft3j/PWPibnsvux3+rnbI5tl/Er1PsX7Og/3TokS0Gz7c0Qe5565DJLxj
OfQOlfItgSnPc0GrUAli81VK8wLoHWrCX5XNmlnf3eXAszuCV6UhUBWsnXNu7G/Xn+EXF1gJFlgJ
bleUbrMo36ai9yjWzZgT/fzON0yVgxS316i586uMa/Sj8kVv1bNSCFbMOEP0bjWF2wuiv1PpufUa
AMCTVx1c03AO5v65tJT07MeN3qeSmft73Hx2svZ7Q//9HZ0ttnjO/uh+8Ed47KeNUPXeWN5jN76X
t/hsycY5M0QfUGy+6ewBnzkaMvjA9tTgJRMD75krTrT1pevV6IFSLg5IgnDHQAgQhoGm6nzJa15K
xU+H+3zpof6pkt0wvbQrv0PEQjt9pJffEbQc9E3EGwTl3gBB6EkyLprPd2u6uBw9uDRqmHbhb0QZ
dNXeetvAhm8aKus6CrzVpYDcep+sj58KVVg/Fpd07yuazf6/aGpxeXRfBjm6FItVM98ndY1HS7pn
nf3T0rNwzpwCOiYNp31JrsjzugcORyE1Ex/9Vhr6za2fpt22E9PXg31eADQoviK2L4RXfNx9ned9
MYDRmwxe0QL/S9ecZvcbuQB+GZIvhy4hQauHFopAYTXUVLOPfO8z+tTi08N/+cnf8LfpRyDdVQf5
/09V5/vfFhNCHDoxjZ4bW2Hz7vQKI4owzGI9fols3SIcdfamKDHkzTUcAgXa357rrBTv7bxylCbj
H4MtKDQRaFA6B/tOyaEjGvkN9iTfSdH1dMW+ixJgVqWPD0/80dpdXsfcY8NX9Mz3/uTvqyOybd2j
t2idz0u2LNN0z2ZtPv/l6A9x39cQwznfPclTM2KQKWWzYe7pOGi/BVqnIfKhhXgedOBpexrzRJON
Pro3zELdmR/GEYc0m1Xz20xq5EeRSva9rVNNlfqIr//i/6AucSiKeYW1qolGg57ifKzOPowj6x+p
Nv5DWoc7VOuIUR9Agz8CXlLQ23ObO4ajw0Nrazjo4KVtBphkoQ+NlYb4Z7Dq9anlI6Yudll3wzix
YGcC/O78s+m1CXj4Y3Tv/bevs0ccgQ11izviOLK1ZNLzT9f6xHxI3krJGpdCbaPCgRaAUXi+Suh1
Y8PGm6S+cbH23PBb9OY22578f+Efv+ZKIOEbb/81pWIXIJ4AcumyxpMxpHtX69q1l+PYb3e/vaPD
3cgVRlaY4nkw9VYKuS4t6aVuKnDJTl7fBAORQLK3/kCyPffYQy+5YYf7xYbHaOzv/D5w5dJio9/1
pLFhIQ/AbQ/gvi8GMNrJbiAEUAOREnJ3nKEJnYcgEwrEQrwYEFVft+L+UwsgVISForSkPqthcLqm
85fhgK/dVh39YJJ9O3q0Nb3pcPTi6xo2NSX+FWEREGNgjCDT8yW899vdrrfbPvQb5com3Kf2GSH1
sWMUarQrPw37Td4Y1a8Md/K+BVh/3d7oyR5muzce757lRKZ0v0WKPZvS8XpvafWTSEMOpxDf9uDV
JhAJTffsixErz0M5V4YxnsRiMYSlgZ8ray1ggXjcQxgbZTOFBXrFdw7FuAtvg7aZaimhtyt4uSGJ
B4X0jG6ZhOSIMQjDIlLNPjKlG7DP1F8Pm+AFAIumeRBR01w6EamRB2Hzxmew3+Tp0A4PE9t3NvC4
KV+z//GqYy7Cke0lYIlyWustHPGNO2tDqenzL749o0DiCGzI994XuoCzZuYsba6fLEEu0ERzDH29
a7B+/UMyuvHzWidGXI0/i7qkBwvIpuzCcFXPN/H+i1+rjrr2mDWSCRYCDXqTXwAE4sd9zeZ68Grm
O1Hx2uGT6TXhPS4ltCl1GlAC0vZLrscxSXe6R19JarDm99jv0+t2WxYpDWbky+DFAEaD/9C0GWCh
S2DYPHsGWhomK0KI3+SjNzPHrMk+bA8YexG8ECiXA62LxyBxT3rSS6Sn9I3woK/8phq40Gr3mOBV
KWv01+n7IhF+GLYUWlPnIb3pErxv6gboKG+nptX2/IYvxIUXJlDX8G8mk54bHnjhM2/6CI6xn1o3
bNYHh9JojBjAaLCNfNSzTt/wSzTUfxlhABTjf9C+9He8oLhveNjIWTDBXsgUFY2NHjJ9XRJkv2Vb
vjwHgCuoO20a9rzMtOg4kXH+aZpAnSAO9PV1Ytx5Nw+7NHAsNFBYrDnmXySWsvXx5q/3aZvZ+cQN
jgiIGMCGRvBy6z8Pfns0PnjInWgYeSxyvUuRlh9g79PmI3fzZTbV8jMUehXJOqh4ilz2h3jir9P1
E79YUx117bGbWSeEaGsziMu5gFrkiiWs6bkIChl0IfwhY5LbT76u/BXk++b2Jb6webdkDDJ4EdGe
F7yiMjVrrxiD7pkrUJyrsu7mn+DeGXUAID2zb4TOVxRvUug8lfQtD+CVXx7d/+93c/2+3X597vV5
L195ghTnhdAOxcoZlw+J176rnvrJCNl8Syd654x0STTK4thEHIENt+AVpUivnD4BDfFb4fnPYvmG
T+q7L30B+reEdN2yCCPqjhOUgIKu1GL+Ym2afGd/4JsQ7vklhEYLANiWllM1Xm+kb9Nj+sr8K6sn
Gw+r5xlNh+49/hPiN3Ro02e6dktFESKiPauxc0VIzfrZZ0nXTc+atb84p/Kt2OKr3yfF2xaJ3qOS
vzUv6dk/xuNte1WD3u4sYPpWB2iF4N62OvTMWovCHMWm6UfUXv8w65AYqBpsvP8b6PnNXhx5EdHw
09ZmoBD0PXiEWTXne9COeHXou3bGhyV9Qw/0LkXfTX/G6hs/OqCHP5R0trkjPl675hToXYq1P7+q
+vVh2zHp9JG/5118kxPRO2IUVmFWXHuBBLcqsrOy2Hj9BbjwXYlq4BqKvXl1Z1zJ5usfRXn2cnTe
nByy17LT185DYYnonRLAemf+VPRWRe/03+J/rjys+vWOIZroULm21+4cZ4LbFauvOXlIjiJ36do5
dUhEwzt4uWm0J344Vgq3PoT87DxWXTN1i+8P3YYwyq70+hZcGUvf9tvarxER0dAk1TWg7uvfj55Z
a9Bzw11Y8Z9DL0ljuwEMgs7rGryujmeSXQvGD5vrIiJ6x1vWfgn6/utPyMw4sb/RHybTa5XrWHvn
aVh3x3eG1bUREb1jLb6uwaxfcD66p0/D4xe7UVclW2+4UBWoClbc/T2sfbaea0JERMOAt3L+D7zl
N08adqOurQaxV5N84kRERERERERERERERERERERERERERERERERERERERERERERERERERERERET0
5ugNyptAtHvx+Auiv0fAksn8rBExgBENsREWgxcRAxjRHh+sGLyI/m583gKi3RiwiIgjMKIhH7A4
+iJiACMaciMsBi8iBjCiPT5YMXgRMYARDcmAxeD1932OvMfEAEYMWAxeQ+YZ8N7SVjALkdhY8r7t
wV1sBi7iCIzY6A69hvadGpwZtIgBjBiwiEGLGMCIGLCIgYsYwIgYsBi0iBjAiMGKGLSIAYyIAYsY
uIgBjBi8iEGLiAGMGLiIgYuIAYwYvIhBixjAiBi4GLSIGMCIwYsYuIgYwIiBixi0iAGMiMFrzwgc
f697z6BFQwSr0RMDF0c2DFzEERgxeNFbFBDeqmfAoEUMYMTAxQA1ZJ4DgxYxgBGDF4PUkHoODFw0
zHANjBi8hnPDzqBFHIERAxcb8SHzPBi0iAGMGLwYpIbU82DgoncYTiEycA2dwMUGmveEiCMw2iOD
FxvjwT8X3isiBjA2kAxSQ+bZ8N4RMYCxgWSAGjLPhveTaJu4BsbAxSC1R3YteY+JOAIjZrQNlWfE
e07EAEaDCFxsLImIaNiMuoiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI
iIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI
iIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI
iIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI
iIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiLbu
fwG8VpiCBV1E0wAAAABJRU5ErkJggg==
INNO_EOF
sed -i 's#@drawable/ic_fg#@drawable/ic_logo#' app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml
rm -f app/src/main/res/drawable/ic_fg.xml
sed -i 's/versionCode = [0-9]*; versionName = "[^"]*"/versionCode = 7; versionName = "0.7"/' app/build.gradle.kts
cat > 'app/src/main/java/com/innomotion/app/ProjectActivity.kt' <<'INNO_EOF'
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
INNO_EOF
cat > 'app/src/main/java/com/innomotion/app/ProjectStore.kt' <<'INNO_EOF'
package com.innomotion.app

import android.content.Context
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** v = x, y (fractions of the canvas), scale, rotation, opacity. t is a source time. */
data class Key(val t: Long, val v: List<Float>, val ease: Int = 0)
val REST = listOf(0f, 0f, 1f, 0f, 1f)
val EASES = listOf("Linear", "Ease in", "Ease out", "Ease in out")

fun Clip.source(time: Long) = time - start + off

fun Clip.valuesAt(time: Long): List<Float> {
    if (keys.isEmpty()) return base
    val t = source(time)
    val next = keys.indexOfFirst { it.t > t }
    if (next == 0) return keys.first().v
    if (next < 0) return keys.last().v
    val a = keys[next - 1]; val b = keys[next]
    val q = (t - a.t).toFloat() / (b.t - a.t)
    val e = when (a.ease) { 1 -> q * q * q; 2 -> 1 - (1 - q) * (1 - q) * (1 - q); 3 -> q * q * (3 - 2 * q); else -> q }
    return List(5) { a.v[it] + (b.v[it] - a.v[it]) * e }
}

/** Times are milliseconds. off and beats are positions inside the source file. */
data class Clip(var uri: String, val type: String, var name: String,
    var start: Long, var len: Long, var off: Long, val max: Long, var beats: List<Long> = emptyList(),
    var base: List<Float> = REST, var keys: List<Key> = emptyList(), var fx: Int = 0, var vol: Float = 1f)

data class Project(val id: String, var name: String, val fps: Int, val aspect: String, var modified: Long,
    val clips: MutableList<Clip> = mutableListOf(), val old: List<Pair<String, String>> = emptyList())

class ProjectStore(context: Context) {
    private val dir = File(context.filesDir, "projects").apply { mkdirs() }
    private fun file(id: String) = AtomicFile(File(dir, "$id.json"))

    fun all(): List<Project> = dir.listFiles().orEmpty()
        .map { it.name.substringBefore(".json") }.distinct()
        .mapNotNull { load(it) }.sortedByDescending { it.modified }

    fun load(id: String): Project? = runCatching {
        val j = JSONObject(String(file(id).readFully()))
        val a = j.optJSONArray("clips") ?: JSONArray()
        val clips = MutableList(a.length()) { i ->
            val c = a.getJSONObject(i)
            val b = c.getJSONArray("beats")
            fun floats(x: JSONArray?) = if (x == null) REST else List(5) { x.getDouble(it).toFloat() }
            val k = c.optJSONArray("keys") ?: JSONArray()
            val keys = List(k.length()) { n -> k.getJSONObject(n).let { Key(it.getLong("t"), floats(it.getJSONArray("v")), it.getInt("e")) } }
            Clip(c.getString("uri"), c.getString("type"), c.getString("name"), c.getLong("start"),
                c.getLong("len"), c.getLong("off"), c.getLong("max"), List(b.length()) { b.getLong(it) }, floats(c.optJSONArray("base")), keys, c.optInt("fx"), c.optDouble("vol", 1.0).toFloat())
        }
        // Media imported in Stage 2, moved onto the timeline on first open.
        val m = j.optJSONArray("media") ?: JSONArray()
        val old = List(m.length()) { m.getJSONObject(it).getString("uri") to m.getJSONObject(it).getString("name") }
        Project(id, j.getString("name"), j.getInt("fps"), j.getString("aspect"), j.getLong("modified"), clips, old)
    }.getOrNull()

    fun save(p: Project) {
        p.modified = System.currentTimeMillis()
        val clips = JSONArray()
        p.clips.forEach { c ->
            clips.put(JSONObject().put("uri", c.uri).put("type", c.type).put("name", c.name).put("start", c.start)
                .put("len", c.len).put("off", c.off).put("max", c.max).put("beats", JSONArray(c.beats))
                .put("base", JSONArray(c.base)).put("fx", c.fx).put("vol", c.vol.toDouble())
                .put("keys", JSONArray(c.keys.map { JSONObject().put("t", it.t).put("v", JSONArray(it.v)).put("e", it.ease) })))
        }
        val j = JSONObject().put("version", 3).put("name", p.name).put("fps", p.fps)
            .put("aspect", p.aspect).put("modified", p.modified).put("clips", clips)
        if (p.clips.isEmpty()) j.put("media", JSONArray(p.old.map { JSONObject().put("uri", it.first).put("name", it.second) }))
        val f = file(p.id)
        val out = f.startWrite()
        try { out.write(j.toString().toByteArray()); f.finishWrite(out) }
        catch (e: Exception) { f.failWrite(out); throw e }
    }

    fun create(name: String, fps: Int, aspect: String) =
        Project(UUID.randomUUID().toString(), name, fps, aspect, 0).also { save(it) }

    fun duplicate(p: Project) {
        val c = create("${p.name} copy", p.fps, p.aspect)
        c.clips.addAll(p.clips.map { it.copy() })
        save(c)
    }

    fun delete(p: Project) = file(p.id).delete()
}
INNO_EOF
cat > 'app/src/main/java/com/innomotion/app/Stage.kt' <<'INNO_EOF'
package com.innomotion.app

import android.content.Context
import android.graphics.ImageDecoder
import android.graphics.SurfaceTexture
import android.media.MediaPlayer
import android.net.Uri
import android.view.*
import android.widget.FrameLayout
import android.widget.ImageView
import java.util.IdentityHashMap
import kotlin.math.*

/** Composites every live layer with its transform. Drag, pinch and twist edit the selected one. */
class Stage(context: Context, private val ratio: Float, private val clips: () -> List<Clip>) : FrameLayout(context) {
    private class Layer(var view: View? = null, var player: MediaPlayer? = null, var ready: Boolean = false, var fx: Int = 0)
    private val layers = IdentityHashMap<Clip, Layer>()
    private var time = 0L
    private var playing = false
    var onStart: () -> Unit = {}
    var onChange: (Float, Float, Float, Float) -> Unit = { _, _, _, _ -> }
    var onEnd: () -> Unit = {}
    private var px = 0f
    private var py = 0f
    private var span = 0f
    private var angle = 0f
    private var moved = false
    var selected: () -> Clip? = { null }
    private var handle = false
    private val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)

    /** Screen positions of the selected layer's corners. */
    private fun corners(): FloatArray? {
        val c = selected() ?: return null
        val v = layers[c]?.view ?: return null
        if (v.alpha == 0f || v.width == 0) return null
        var w = v.width.toFloat(); var h = v.height.toFloat(); var x = 0f; var y = 0f
        val pic = (v as? ImageView)?.drawable
        if (pic != null && pic.intrinsicWidth > 0) {
            val s = minOf(w / pic.intrinsicWidth, h / pic.intrinsicHeight)
            x = (w - pic.intrinsicWidth * s) / 2; y = (h - pic.intrinsicHeight * s) / 2
            w -= 2 * x; h -= 2 * y
        }
        val p = floatArrayOf(x, y, x + w, y, x + w, y + h, x, y + h)
        v.matrix.mapPoints(p)
        for (i in p.indices) p[i] += if (i % 2 == 0) v.left.toFloat() else v.top.toFloat()
        return p
    }

    override fun dispatchDraw(canvas: android.graphics.Canvas) {
        super.dispatchDraw(canvas)
        val p = corners() ?: return
        val d = resources.displayMetrics.density
        paint.color = -1; paint.strokeWidth = 2 * d
        for (i in 0 until 4) { val j = (i + 1) % 4; canvas.drawLine(p[i * 2], p[i * 2 + 1], p[j * 2], p[j * 2 + 1], paint) }
        for (i in 0 until 4) canvas.drawCircle(p[i * 2], p[i * 2 + 1], 7 * d, paint)
    }

    override fun onMeasure(w: Int, h: Int) {
        var width = MeasureSpec.getSize(w)
        var height = (width / ratio).toInt()
        if (height > MeasureSpec.getSize(h)) { height = MeasureSpec.getSize(h); width = (height * ratio).toInt() }
        super.onMeasure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY))
    }

    fun show(t: Long, play: Boolean) {
        time = t; playing = play
        val list = clips()
        // Keep only clips on screen or starting within a second, to save RAM.
        var videos = 0
        val wanted = list.filter { t >= it.start - 1000 && t < it.start + it.len }
            .filter { it.type != "video" || ++videos <= 3 }
        layers.keys.toList().filter { k -> wanted.none { it === k } }.forEach { drop(it) }
        wanted.forEach { c -> update(c, layers[c] ?: make(c), list.size - list.indexOfFirst { it === c }) }
        invalidate()
    }

    private fun update(c: Clip, l: Layer, order: Int) {
        val live = time >= c.start && time < c.start + c.len
        l.view?.let {
            val v = c.valuesAt(time).toMutableList()
            if (c.fx == 4) v[0] += 0.015f * sin(time / 18f)
            if (c.fx == 5) v[2] *= 1f + 0.08f * abs(sin(time / 160f))
            (it as? android.widget.TextView)?.let { t -> if (t.text.toString() != c.name) t.text = c.name; t.setTextColor(android.graphics.Color.parseColor(c.uri)) }
            if (c.type == "shape" && it.tag != c.uri + width) {
                it.tag = c.uri + width
                val side = (width * 0.3f).toInt()
                if (it.layoutParams.width != side) it.layoutParams = LayoutParams(side, side, Gravity.CENTER)
                it.background = android.graphics.drawable.GradientDrawable().apply {
                    shape = if (c.name == "Circle") android.graphics.drawable.GradientDrawable.OVAL else android.graphics.drawable.GradientDrawable.RECTANGLE
                    setColor(android.graphics.Color.parseColor(c.uri))
                }
            }
            if (l.fx != c.fx) { l.fx = c.fx; tint(it, c.fx) }
            it.translationZ = order.toFloat()
            it.translationX = v[0] * width; it.translationY = v[1] * height
            it.scaleX = v[2]; it.scaleY = v[2]; it.rotation = v[3]
            it.alpha = if (live) v[4] else 0f
        }
        val m = l.player ?: return
        if (!l.ready) return
        l.player?.setVolume(c.vol, c.vol)
        runCatching {
            val at = (time - c.start + c.off).toInt().coerceAtLeast(0)
            val drift = abs(m.currentPosition - at)
            if (playing && live) {
                if (drift > 350) m.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
                if (!m.isPlaying) m.start()
            } else {
                if (m.isPlaying) m.pause()
                if (drift > 15) m.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
            }
        }
    }

    /** 1 black and white, 2 sepia, 3 invert. */
    private fun tint(v: View, fx: Int) {
        val m = android.graphics.ColorMatrix()
        when (fx) {
            1 -> m.setSaturation(0f)
            2 -> { m.setSaturation(0f); m.postConcat(android.graphics.ColorMatrix().apply { setScale(1.2f, 1f, 0.7f, 1f) }) }
            3 -> m.set(floatArrayOf(-1f,0f,0f,0f,255f, 0f,-1f,0f,0f,255f, 0f,0f,-1f,0f,255f, 0f,0f,0f,1f,0f))
        }
        val paint = android.graphics.Paint().apply { colorFilter = android.graphics.ColorMatrixColorFilter(m) }
        if (v is TextureView) v.setLayerPaint(paint) else v.setLayerType(View.LAYER_TYPE_HARDWARE, paint)
    }

    private fun make(c: Clip): Layer {
        val l = Layer()
        layers[c] = l
        val uri = Uri.parse(c.uri)
        runCatching {
            when (c.type) {
                "audio" -> { l.player = MediaPlayer.create(context, uri); l.ready = l.player != null }
                "image" -> l.view = ImageView(context).apply {
                    setImageBitmap(ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { d, info, _ ->
                        d.setTargetSampleSize(maxOf(1, maxOf(info.size.width, info.size.height) / 960))
                    })
                }
                "text" -> l.view = android.widget.TextView(context).apply {
                    textSize = 32f; typeface = android.graphics.Typeface.DEFAULT_BOLD; gravity = Gravity.CENTER
                    layoutParams = LayoutParams(-2, -2, Gravity.CENTER)
                }
                "shape" -> l.view = View(context).apply { layoutParams = LayoutParams((this@Stage.width * 0.3f).toInt(), (this@Stage.width * 0.3f).toInt(), Gravity.CENTER) }
                else -> l.view = TextureView(context).apply {
                    isOpaque = false
                    surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                        override fun onSurfaceTextureAvailable(s: SurfaceTexture, w: Int, h: Int) {
                            runCatching {
                                l.player = MediaPlayer().apply {
                                    setDataSource(context, uri)
                                    setSurface(Surface(s))
                                    setOnPreparedListener {
                                        l.ready = true
                                        l.view?.let { v -> fit(v, it.videoWidth, it.videoHeight) }
                                        show(time, playing)
                                    }
                                    prepareAsync()
                                }
                            }
                        }
                        override fun onSurfaceTextureSizeChanged(s: SurfaceTexture, w: Int, h: Int) {}
                        override fun onSurfaceTextureUpdated(s: SurfaceTexture) {}
                        override fun onSurfaceTextureDestroyed(s: SurfaceTexture) = true
                    }
                }
            }
            l.view?.let { addView(it, it.layoutParams as? LayoutParams ?: LayoutParams(-1, -1, Gravity.CENTER)) }
        }
        return l
    }

    private fun fit(view: View, w: Int, h: Int) {
        if (w <= 0 || h <= 0) return
        val s = minOf(width / w.toFloat(), height / h.toFloat())
        view.layoutParams = LayoutParams((w * s).toInt(), (h * s).toInt(), Gravity.CENTER)
    }

    private fun drop(c: Clip) {
        val l = layers.remove(c) ?: return
        l.ready = false
        l.player?.release()
        l.view?.let { removeView(it) }
    }

    fun release() { layers.keys.toList().forEach { drop(it) } }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        val two = e.pointerCount > 1
        val x = if (two) (e.getX(0) + e.getX(1)) / 2 else e.x
        val y = if (two) (e.getY(0) + e.getY(1)) / 2 else e.y
        val s = if (two) hypot(e.getX(1) - e.getX(0), e.getY(1) - e.getY(0)) else 0f
        val a = if (two) Math.toDegrees(atan2(e.getY(1) - e.getY(0), e.getX(1) - e.getX(0)).toDouble()).toFloat() else 0f
        // Dragging a corner handle resizes around the layer's centre.
        if (e.actionMasked == MotionEvent.ACTION_DOWN) {
            val p = corners()
            val r = 24 * resources.displayMetrics.density
            handle = p != null && (0 until 4).any { hypot(x - p[it * 2], y - p[it * 2 + 1]) < r }
        }
        if (two) handle = false
        if (handle && e.actionMasked == MotionEvent.ACTION_MOVE) {
            val p = corners() ?: return true
            val cx = (p[0] + p[4]) / 2; val cy = (p[1] + p[5]) / 2
            val before = hypot(px - cx, py - cy)
            if (!moved) { moved = true; onStart() }
            if (before > 1) onChange(0f, 0f, hypot(x - cx, y - cy) / before, 0f)
            px = x; py = y
            return true
        }
        when (e.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                if (!moved && hypot(x - px, y - py) < 4 && !two) return true
                if (!moved) { moved = true; onStart() }
                var turn = a - angle
                if (turn > 180) turn -= 360
                if (turn < -180) turn += 360
                onChange((x - px) / width, (y - py) / height, if (span > 0 && s > 0) s / span else 1f, if (two) turn else 0f)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { if (moved) onEnd(); moved = false }
        }
        // Reset the reference point whenever fingers change, so layers don't jump.
        if (e.actionMasked == MotionEvent.ACTION_POINTER_UP) { val i = if (e.actionIndex == 0) 1 else 0; px = e.getX(i); py = e.getY(i); span = 0f }
        else { px = x; py = y; span = s; angle = a }
        return true
    }
}
INNO_EOF
cat > 'app/src/main/java/com/innomotion/app/Timeline.kt' <<'INNO_EOF'
package com.innomotion.app

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.View
import kotlin.math.abs

/** Fixed centre playhead, layers scroll under it, pinch to zoom. */
class Timeline(context: Context, private val clips: () -> List<Clip>) : View(context) {
    var time = 0L
    var selected: Clip? = null
    var onSeek: () -> Unit = {}
    var onSelect: () -> Unit = {}
    var beforeEdit: () -> Unit = {}
    var afterEdit: () -> Unit = {}

    private val d = resources.displayMetrics.density
    private var pxPerSec = 70 * d
    private var scrollRows = 0f
    private val rowH = 44 * d
    private val top = 26 * d
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var mode = 0 // 0 scroll, 1 move, 2 trim start, 3 trim end, 4 keyframe
    private var key: Key? = null
    private var edited = false
    private var drag = 0f
    private var origin = Clip("", "", "", 0, 0, 0, 0)

    private fun x(ms: Long) = width / 2f + (ms - time) * pxPerSec / 1000f
    private fun ms(px: Float) = (px * 1000f / pxPerSec).toLong()
    fun zoom(by: Float) { pxPerSec = (pxPerSec * by).coerceIn(15 * d, 600 * d); invalidate() }
    fun end() = clips().maxOfOrNull { it.start + it.len } ?: 0L

    override fun onDraw(c: Canvas) {
        c.drawColor(0xFF0B1020.toInt())
        clips().forEachIndexed { i, clip ->
            val y = top + i * rowH - scrollRows
            if (y < top - rowH || y > height) return@forEachIndexed
            val r = RectF(x(clip.start), y + 3 * d, x(clip.start + clip.len), y + rowH - 3 * d)
            paint.color = when (clip.type) { "audio" -> 0xFF0E6B55.toInt(); "image" -> 0xFF6B3FA0.toInt(); "text" -> 0xFF9A5B13.toInt(); "shape" -> 0xFF8C2F55.toInt(); else -> 0xFF0EA5E9.toInt() }
            c.drawRoundRect(r, 8 * d, 8 * d, paint)
            c.save(); c.clipRect(r)
            paint.color = -1; paint.textSize = 12 * d
            c.drawText("${clip.type.uppercase()}  ${clip.name}", maxOf(r.left, 0f) + 16 * d, r.top + 16 * d, paint)
            paint.color = 0xFFFFD84D.toInt()
            clip.beats.forEach { c.drawCircle(x(clip.start + it - clip.off), r.bottom - 7 * d, 4.5f * d, paint) }
            clip.keys.filter { it.t >= clip.off && it.t <= clip.off + clip.len }.forEach {
                val kx = x(clip.start + it.t - clip.off); val ky = r.bottom - 14 * d
                c.save(); c.rotate(45f, kx, ky)
                paint.color = 0xFF00FF9C.toInt(); c.drawRect(kx - 5 * d, ky - 5 * d, kx + 5 * d, ky + 5 * d, paint)
                c.restore()
            }
            c.restore()
            if (clip === selected) {
                paint.color = -1; paint.style = Paint.Style.STROKE; paint.strokeWidth = 2 * d
                c.drawRoundRect(r, 8 * d, 8 * d, paint)
                paint.style = Paint.Style.FILL
                c.drawRoundRect(r.left - 6 * d, r.top, r.left + 6 * d, r.bottom, 4 * d, 4 * d, paint)
                c.drawRoundRect(r.right - 6 * d, r.top, r.right + 6 * d, r.bottom, 4 * d, 4 * d, paint)
            }
        }
        clips().forEachIndexed { i, clip ->
            val y = top + i * rowH - scrollRows
            paint.color = if (clip === selected) 0xFF14B8A6.toInt() else 0xFF26282F.toInt()
            c.drawRoundRect(4 * d, y + 3 * d, 40 * d, y + rowH - 3 * d, 6 * d, 6 * d, paint)
            paint.color = -1; paint.textSize = 14 * d
            c.drawText(clip.type.take(1).uppercase(), 17 * d, y + 27 * d, paint)
        }
        paint.color = 0xFF0B1020.toInt(); c.drawRect(0f, 0f, width.toFloat(), top, paint)
        paint.color = 0xFF8A93B0.toInt(); paint.textSize = 10 * d
        var s = maxOf(0L, (time - ms(width / 2f)) / 1000)
        while (x(s * 1000) < width) { c.drawText("${s / 60}:%02d".format(s % 60), x(s * 1000), 12 * d, paint); s += if (pxPerSec < 40 * d) 5 else 1 }
        paint.color = 0xFFFFD84D.toInt()
        clips().forEach { clip -> clip.beats.forEach {
            val t = clip.start + it - clip.off
            if (t >= clip.start && t <= clip.start + clip.len) c.drawRect(x(t), 17 * d, x(t) + 2 * d, top, paint)
        } }
        paint.color = 0xFF00FF9C.toInt()
        c.drawRect(width / 2f - d, 0f, width / 2f + d, height.toFloat(), paint)
    }

    private fun clipAt(px: Float, py: Float): Clip? {
        if (py < top) return null
        val clip = clips().getOrNull(((py - top + scrollRows) / rowH).toInt()) ?: return null
        return clip.takeIf { px >= x(it.start) - 10 * d && px <= x(it.start + it.len) + 10 * d }
    }

    /** Snap to beats, clip edges and the playhead. */
    private fun snap(t: Long, me: Clip): Long {
        val points = clips().filter { it !== me }.flatMap { o ->
            listOf(o.start, o.start + o.len) + o.beats.map { o.start + it - o.off }
        } + time + 0L
        val best = points.minByOrNull { abs(it - t) } ?: t
        return if (abs(best - t) <= ms(8 * d)) best else t
    }

    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent): Boolean {
            val s = selected
            mode = if (s != null && clipAt(e.x, e.y) === s) when {
                abs(e.x - x(s.start)) < 18 * d -> 2
                abs(e.x - x(s.start + s.len)) < 18 * d -> 3
                else -> 1
            } else 0
            if (s != null) origin = s.copy()
            drag = 0f; edited = false
            key = null
            val row = clipAt(e.x, e.y)
            if (row != null && e.y > top + clips().indexOf(row) * rowH - scrollRows + rowH / 2) {
                key = row.keys.filter { abs(e.x - x(row.start + it.t - row.off)) < 12 * d }
                    .minByOrNull { abs(e.x - x(row.start + it.t - row.off)) }
                if (key != null) { mode = 4; selected = row; onSelect() }
            }
            return true
        }
        override fun onSingleTapUp(e: MotionEvent): Boolean {
            // A tap on the ruler moves the playhead.
            if (e.y < top) { time = (time + ms(e.x - width / 2f)).coerceIn(0, end()); onSeek(); return true }
            if (e.x < 44 * d) {
                selected = clips().getOrNull(((e.y - top + scrollRows) / rowH).toInt())
                onSelect(); invalidate(); return true
            }
            val k = key
            selected = clipAt(e.x, e.y) ?: selected.takeIf { k != null }
            val s = selected
            if (k != null && s != null) { time = s.start + k.t - s.off; onSeek() }
            onSelect(); invalidate(); return true
        }
        override fun onScroll(a: MotionEvent?, b: MotionEvent, dx: Float, dy: Float): Boolean {
            val s = selected
            if (mode == 0 || s == null) {
                time = (time + ms(dx)).coerceIn(0, end())
                scrollRows = (scrollRows + dy).coerceIn(0f, maxOf(0f, clips().size * rowH + top - height))
                onSeek()
            } else {
                if (!edited) { beforeEdit(); edited = true }
                drag -= dx
                val delta = ms(drag)
                when (mode) {
                    4 -> key?.let { k ->
                        var at = time + ms(b.x - width / 2f)
                        val near = (s.beats.map { s.start + it - s.off } + time).minByOrNull { abs(it - at) }
                        if (near != null && abs(near - at) <= ms(8 * d)) at = near
                        val moved = k.copy(t = s.source(at.coerceIn(s.start, s.start + s.len)))
                        if (s.keys.none { it !== k && abs(it.t - moved.t) < 15 }) {
                            s.keys = (s.keys.filter { it !== k } + moved).sortedBy { it.t }
                            key = moved
                        }
                    }
                    1 -> s.start = maxOf(0, snap(origin.start + delta, s))
                    2 -> {
                        val cut = (snap(origin.start + delta, s) - origin.start)
                            .coerceIn(maxOf(-origin.off, -origin.start), origin.len - 100)
                        s.start = origin.start + cut; s.off = origin.off + cut; s.len = origin.len - cut
                    }
                    3 -> s.len = (snap(origin.start + origin.len + delta, s) - s.start).coerceIn(100, origin.max - origin.off)
                }
            }
            invalidate()
            return true
        }
    })

    private val pinch = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScale(g: ScaleGestureDetector): Boolean {
            pxPerSec = (pxPerSec * g.scaleFactor).coerceIn(15 * d, 600 * d)
            invalidate(); return true
        }
    })

    override fun onTouchEvent(e: MotionEvent): Boolean {
        pinch.onTouchEvent(e)
        if (e.pointerCount == 1 && !pinch.isInProgress) gestures.onTouchEvent(e) else mode = 0
        if ((e.action == MotionEvent.ACTION_UP || e.action == MotionEvent.ACTION_CANCEL) && edited) { edited = false; afterEdit() }
        return true
    }
}
INNO_EOF
cat > 'app/src/main/res/drawable/i_backarrow.xml' <<'INNO_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24"><path android:fillColor="#FFFFFF" android:pathData="M11,5L4,12L11,19L12.5,17.5L8,13H20V11H8L12.5,6.5Z"/></vector>
INNO_EOF
cat > 'app/src/main/res/drawable/i_export.xml' <<'INNO_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24"><path android:fillColor="#FFFFFF" android:pathData="M12,3L18,9H14V15H10V9H6ZM5,17H19V20H5Z"/></vector>
INNO_EOF
cat > 'app/src/main/res/drawable/i_plus.xml' <<'INNO_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24"><path android:fillColor="#FFFFFF" android:pathData="M11,5h2v6h6v2h-6v6h-2v-6h-6v-2h6z"/></vector>
INNO_EOF
cat > 'app/src/main/res/drawable/i_minus.xml' <<'INNO_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24"><path android:fillColor="#FFFFFF" android:pathData="M5,11h14v2h-14z"/></vector>
INNO_EOF
cat > 'app/src/main/res/drawable/i_text.xml' <<'INNO_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24"><path android:fillColor="#FFFFFF" android:pathData="M4,4h16v4h-6v12h-4v-12h-6z"/></vector>
INNO_EOF
cat > 'app/src/main/res/drawable/i_shape.xml' <<'INNO_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="24dp" android:height="24dp" android:viewportWidth="24" android:viewportHeight="24"><path android:fillColor="#FFFFFF" android:pathData="M3,11h10v10h-10zM16,3a5,5 0,1 0,0.1 0z"/></vector>
INNO_EOF
rm -f stage4.sh stage5.sh editor.sh
git add -A
git commit -m "New editor"
git push
echo "DONE. Open the Actions tab."
