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
