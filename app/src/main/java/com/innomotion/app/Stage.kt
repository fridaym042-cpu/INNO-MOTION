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
