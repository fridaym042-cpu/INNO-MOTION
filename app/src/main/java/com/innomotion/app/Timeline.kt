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
            c.drawRoundRect(4 * d, y + 3 * d, 58 * d, y + rowH - 3 * d, 6 * d, 6 * d, paint)
            paint.color = -1; paint.textSize = 11 * d
            c.drawText(clip.type.replaceFirstChar { it.uppercase() } + if (clip.group != 0) " G${clip.group}" else "", 8 * d, y + 27 * d, paint)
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
        val points = clips().filter { it !== me && (me.group == 0 || it.group != me.group) }.flatMap { o ->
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
            if (e.x < 60 * d) {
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
                    1 -> {
                        var shift = maxOf(0, snap(origin.start + delta, s)) - s.start
                        val mates = if (s.group == 0) listOf(s) else clips().filter { it.group == s.group }
                        shift = maxOf(shift, -mates.minOf { it.start })
                        mates.forEach { it.start += shift }
                    }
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
