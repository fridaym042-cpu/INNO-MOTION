package com.innomotion.app

import android.app.Activity
import android.content.Intent
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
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
    private lateinit var video: VideoView
    private lateinit var image: ImageView
    private lateinit var clock: TextView
    private lateinit var playButton: TextView
    private var player: MediaPlayer? = null
    private var videoUri = ""
    private var imageUri = ""
    private val audio = java.util.IdentityHashMap<Clip, MediaPlayer>()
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
        video = VideoView(this)
        image = ImageView(this)
        clock = label("", 13f, Ui.NEON)
        timeline = Timeline(this) { p.clips }
        timeline.onSeek = { pause(); sync() }
        timeline.beforeEdit = { pause(); remember() }
        timeline.afterEdit = { changed() }
        val preview = FrameLayout(this).apply {
            setBackgroundColor(0xFF000000.toInt())
            addView(video, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
            addView(image, FrameLayout.LayoutParams(-1, -1))
        }
        video.setOnPreparedListener { player = it; sync() }
        video.setOnErrorListener { _, _, _ -> toast("This video can't be played"); true }
        playButton = tool("Play") { if (playing) pause() else play() }
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Ui.BG) }
        root.addView(bar(tool("Back") { finish() }, clock, tool("+ Add") { pick() }))
        root.addView(preview, LinearLayout.LayoutParams(-1, 0, 1f))
        root.addView(bar(tool("Undo") { swap(undo, redo) }, tool("Redo") { swap(redo, undo) },
            tool("-1f") { step(-1) }, playButton, tool("+1f") { step(1) }))
        root.addView(timeline, LinearLayout.LayoutParams(-1, dp(230)))
        root.addView(HorizontalScrollView(this).apply {
            addView(bar(tool("Split") { split() }, tool("Duplicate") { edit { c ->
                p.clips.add(p.clips.indexOf(c), c.copy(start = c.start + c.len)) } },
                tool("Delete") { edit { p.clips.remove(it); timeline.selected = null } },
                tool("Layer up") { edit { move(it, -1) } }, tool("Layer down") { edit { move(it, 1) } },
                tool("Auto beats") { beats() }))
        })
        setContentView(root)
        if (p.clips.isEmpty()) p.old.forEach { add(Uri.parse(it.first), it.second) }
        sync()
    }

    private fun tool(s: String, onTap: () -> Unit) = button(s, false, onTap).apply {
        textSize = 13f; gravity = Gravity.CENTER; setPadding(dp(12), dp(10), dp(12), dp(10))
    }

    private fun bar(vararg views: View) = LinearLayout(this).apply {
        gravity = Gravity.CENTER
        setPadding(dp(4), dp(4), dp(4), dp(4))
        views.forEach { addView(it, LinearLayout.LayoutParams(-2, -2).apply { marginStart = dp(3); marginEnd = dp(3) }) }
    }

    private fun play() {
        if (p.clips.isEmpty()) return
        if (timeline.time >= timeline.end()) timeline.time = 0
        playing = true; playButton.text = "Pause"
        last = SystemClock.elapsedRealtime()
        handler.post(tick)
    }

    private fun pause() {
        if (!playing) return
        playing = false; playButton.text = "Play"
        handler.removeCallbacks(tick)
        sync()
    }

    private fun step(frames: Int) {
        pause()
        timeline.time = (timeline.time + frames * 1000L / p.fps).coerceIn(0, timeline.end())
        sync()
    }

    /** Preview shows the front-most picture layer. Layer compositing comes in Stage 4. */
    private fun sync() {
        val t = timeline.time
        fun live(c: Clip) = t >= c.start && t < c.start + c.len
        val top = p.clips.firstOrNull { it.type != "audio" && live(it) }
        image.visibility = if (top?.type == "image") View.VISIBLE else View.GONE
        video.visibility = if (top?.type == "video") View.VISIBLE else View.INVISIBLE
        if (top?.type == "image" && imageUri != top.uri) runCatching {
            image.setImageBitmap(ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, Uri.parse(top.uri))) { dec, info, _ ->
                dec.setTargetSampleSize(maxOf(1, maxOf(info.size.width, info.size.height) / 960))
            })
            imageUri = top.uri
        }
        if (top?.type == "video") {
            if (videoUri != top.uri) { videoUri = top.uri; player = null; video.setVideoURI(Uri.parse(top.uri)) }
            else player?.let { follow(it, (t - top.start + top.off).toInt()) }
        } else player?.let { runCatching { if (it.isPlaying) it.pause() } }
        p.clips.filter { it.type == "audio" }.forEach { c ->
            if (live(c)) {
                val m = audio[c] ?: runCatching { MediaPlayer.create(this, Uri.parse(c.uri)) }.getOrNull()
                    ?.also { audio[c] = it } ?: return@forEach
                follow(m, (t - c.start + c.off).toInt())
            } else audio[c]?.let { if (it.isPlaying) it.pause() }
        }
        clock.text = "%d:%05.2f".format(t / 60000, t % 60000 / 1000f)
        timeline.invalidate()
    }

    private fun follow(m: MediaPlayer, at: Int) {
        runCatching {
            val drift = Math.abs(m.currentPosition - at)
            if (!playing) {
                if (m.isPlaying) m.pause()
                if (drift > 15) m.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
            } else {
                if (drift > 350) m.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
                if (!m.isPlaying) m.start()
            }
        }
    }

    private fun snapshot() = p.clips.map { it.copy() }
    private fun remember() { undo.add(snapshot()); if (undo.size > 30) undo.removeAt(0); redo.clear() }

    private fun changed() {
        audio.values.forEach { it.release() }; audio.clear()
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
        if (::timeline.isInitialized) { pause(); audio.values.forEach { it.release() }; audio.clear() }
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        // The video surface is rebuilt after leaving the app.
        videoUri = ""
        if (::timeline.isInitialized) sync()
    }

    private fun toast(s: String) = Toast.makeText(this, s, Toast.LENGTH_SHORT).show()
}
