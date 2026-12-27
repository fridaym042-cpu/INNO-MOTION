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
val FX = listOf(
    "Warm" to floatArrayOf(1f, 1.15f, 1f, .85f, 0f),
    "Cool" to floatArrayOf(1f, .85f, 1f, 1.15f, 0f),
    "Vivid" to floatArrayOf(1.6f, 1f, 1f, 1f, 0f),
    "Faded" to floatArrayOf(.7f, 1f, 1f, 1f, 25f),
    "Bright" to floatArrayOf(1f, 1f, 1f, 1f, 40f),
    "Dark" to floatArrayOf(1f, .7f, .7f, .7f, 0f),
    "High contrast" to floatArrayOf(1.1f, 1.4f, 1.4f, 1.4f, -45f),
    "Soft" to floatArrayOf(.9f, .85f, .85f, .85f, 30f),
    "Golden hour" to floatArrayOf(1.2f, 1.2f, 1.05f, .75f, 8f),
    "Teal and orange" to floatArrayOf(1.3f, 1.15f, .95f, 1.1f, -8f),
    "Neon pink" to floatArrayOf(1.4f, 1.25f, .8f, 1.15f, 0f),
    "Cyber blue" to floatArrayOf(1.3f, .75f, 1f, 1.35f, 0f),
    "Toxic green" to floatArrayOf(1.2f, .8f, 1.3f, .75f, 0f),
    "Blood red" to floatArrayOf(.5f, 1.4f, .7f, .7f, 0f),
    "Purple haze" to floatArrayOf(1f, 1.1f, .75f, 1.3f, 0f),
    "Sunset" to floatArrayOf(1.3f, 1.3f, .9f, .8f, 0f),
    "Ice" to floatArrayOf(.6f, .9f, 1.05f, 1.25f, 15f),
    "Vintage" to floatArrayOf(.6f, 1.1f, 1f, .8f, 15f),
    "Noir" to floatArrayOf(0f, 1.5f, 1.5f, 1.5f, -60f),
    "Silver" to floatArrayOf(0f, 1.1f, 1.1f, 1.15f, 20f),
    "Dream" to floatArrayOf(1.3f, 1.05f, 1f, 1.1f, 35f),
    "Moody" to floatArrayOf(.75f, .8f, .85f, .95f, -10f),
    "Forest" to floatArrayOf(1.1f, .85f, 1.15f, .85f, -5f),
    "Candy" to floatArrayOf(1.8f, 1.1f, 1f, 1.15f, 10f))
val MOTION = listOf("Spin", "Swing", "Bounce", "Flicker", "Wobble", "Drift", "Heartbeat", "Slow zoom", "Earthquake", "Float")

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
            val motion = c.fx - 6 - FX.size
            if (motion >= 0) when (MOTION[motion]) {
                "Spin" -> v[3] += (time % 2000) * 0.18f
                "Swing" -> v[3] += 10f * sin(time / 300f)
                "Bounce" -> v[1] -= 0.05f * abs(sin(time / 200f))
                "Flicker" -> v[4] *= if ((time / 80) % 2 == 0L) 1f else 0.35f
                "Wobble" -> v[3] += 4f * sin(time / 60f)
                "Drift" -> v[0] += 0.08f * sin(time / 900f)
                "Heartbeat" -> v[2] *= 1f + 0.15f * maxOf(0f, sin(time / 110f))
                "Slow zoom" -> v[2] *= 1f + (time - c.start) / 20000f
                "Earthquake" -> { v[0] += 0.04f * sin(time / 14f); v[1] += 0.03f * sin(time / 11f) }
                "Float" -> v[1] += 0.03f * sin(time / 500f)
            }
            (it as? android.widget.TextView)?.let { t -> if (t.text.toString() != c.name) t.text = c.name; t.setTextColor(android.graphics.Color.parseColor(c.uri)) }
            if (c.type == "shape" && it.tag != c.uri + width) {
                it.tag = c.uri + width
                val side = (width * 0.3f).toInt()
                if (it.layoutParams.width != side) it.layoutParams = LayoutParams(side, side, Gravity.CENTER)
                val g = android.graphics.drawable.GradientDrawable()
                val color = android.graphics.Color.parseColor(c.uri)
                if (c.name == "Circle" || c.name == "Ring") g.shape = android.graphics.drawable.GradientDrawable.OVAL
                if (c.name == "Rounded") g.cornerRadius = side * 0.2f
                if (c.name == "Ring") g.setStroke(side / 10, color) else g.setColor(color)
                it.background = if (c.name == "Line") android.graphics.drawable.InsetDrawable(g, 0, (side * 0.45f).toInt(), 0, (side * 0.45f).toInt()) else g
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
        FX.getOrNull(fx - 6)?.second?.let { a ->
            m.setSaturation(a[0])
            m.postConcat(android.graphics.ColorMatrix(floatArrayOf(a[1],0f,0f,0f,a[4], 0f,a[2],0f,0f,a[4], 0f,0f,a[3],0f,a[4], 0f,0f,0f,1f,0f)))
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
