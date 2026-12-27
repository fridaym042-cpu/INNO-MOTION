package com.innomotion.app

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.view.Gravity
import android.view.View
import android.widget.*
import com.innomotion.app.Ui.add
import com.innomotion.app.Ui.button
import com.innomotion.app.Ui.dp
import com.innomotion.app.Ui.label
import com.innomotion.app.Ui.screen

class ProjectActivity : Activity() {
    private val store by lazy { ProjectStore(this) }
    private lateinit var p: Project
    private lateinit var video: VideoView
    private lateinit var image: ImageView
    private lateinit var seek: SeekBar
    private lateinit var time: TextView
    private lateinit var list: LinearLayout
    private val handler = Handler(Looper.getMainLooper())
    private val tick = object : Runnable {
        override fun run() {
            if (video.visibility == View.VISIBLE && video.duration > 0) {
                seek.max = video.duration
                seek.progress = video.currentPosition
                time.text = "%.2f / %.2f s".format(video.currentPosition / 1000f, video.duration / 1000f)
            }
            handler.postDelayed(this, 100)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        p = store.load(intent.getStringExtra("id") ?: "") ?: return finish()
        video = VideoView(this)
        image = ImageView(this)
        seek = SeekBar(this)
        time = label("No media selected", 13f)
        list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val preview = FrameLayout(this).apply {
            setBackgroundColor(0xFF000000.toInt())
            addView(video, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
            addView(image, FrameLayout.LayoutParams(-1, -1))
        }
        screen().run {
            add(button("Back to projects") { finish() })
            add(label("${p.name}  (${p.aspect}, ${p.fps} fps)", 20f, Ui.NEON))
            addView(preview, LinearLayout.LayoutParams(-1, resources.displayMetrics.heightPixels * 2 / 5))
            add(seek)
            add(time)
            add(button("Play / Pause") { if (video.isPlaying) video.pause() else video.start() })
            add(button("+ Import media", true) { pick() })
            add(list)
        }
        video.setOnErrorListener { _, _, _ -> toast("This file can't be played"); true }
        seek.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(s: SeekBar, v: Int, fromUser: Boolean) { if (fromUser) video.seekTo(v) }
            override fun onStartTrackingTouch(s: SeekBar) {}
            override fun onStopTrackingTouch(s: SeekBar) {}
        })
        render()
    }

    override fun onResume() { super.onResume(); if (::video.isInitialized) handler.post(tick) }
    override fun onPause() {
        handler.removeCallbacks(tick)
        if (::video.isInitialized) video.pause()
        super.onPause()
    }

    private fun pick() {
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("video/*", "image/*", "audio/*"))
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true), 1)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 1 || resultCode != RESULT_OK || data == null) return
        val clip = data.clipData
        val uris = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOfNotNull(data.data)
        uris.forEach { uri ->
            runCatching {
                contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val type = contentResolver.getType(uri)!!.substringBefore('/')
                p.media.add(Media(uri.toString(), type, nameOf(uri)))
            }.onFailure { toast("Couldn't import a file") }
        }
        store.save(p)
        render()
    }

    private fun nameOf(uri: Uri): String = contentResolver.query(uri, null, null, null, null)?.use {
        if (it.moveToFirst()) it.getString(it.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME)) else null
    } ?: "Media"

    private fun render() {
        list.removeAllViews()
        p.media.forEach { m ->
            val b = button("${m.type}: ${m.name}") { show(m) }
            b.setOnLongClickListener {
                AlertDialog.Builder(this).setMessage("Remove ${m.name} from this project?")
                    .setPositiveButton("Remove") { _, _ -> p.media.remove(m); store.save(p); recreate() }
                    .setNegativeButton("Cancel", null).show()
                true
            }
            list.add(b)
        }
    }

    private fun show(m: Media) {
        runCatching {
            val uri = Uri.parse(m.uri)
            video.stopPlayback()
            seek.progress = 0
            if (m.type == "image") {
                video.visibility = View.INVISIBLE
                image.visibility = View.VISIBLE
                // Decode small to save RAM.
                image.setImageBitmap(ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { d, info, _ ->
                    d.setTargetSampleSize(maxOf(1, maxOf(info.size.width, info.size.height) / dp(400)))
                })
                time.text = m.name
            } else {
                image.visibility = View.GONE
                video.visibility = View.VISIBLE
                video.setVideoURI(uri)
                video.start()
            }
        }.onFailure { toast("File is missing or unreadable") }
    }

    private fun toast(s: String) = Toast.makeText(this, s, Toast.LENGTH_SHORT).show()
}
