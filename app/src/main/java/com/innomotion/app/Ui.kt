package com.innomotion.app

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.content.res.ColorStateList
import android.view.View
import android.widget.*

object Ui {
    val BG = Color.parseColor("#070B17")
    val CARD = Color.parseColor("#111A2E")
    val NEON = Color.parseColor("#00FF9C")

    fun Activity.dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    fun Activity.screen(): LinearLayout {
        window.statusBarColor = BG
        window.navigationBarColor = BG
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(16), dp(16), dp(16))
        }
        setContentView(ScrollView(this).apply { setBackgroundColor(BG); isFillViewport = true; addView(col) })
        return col
    }

    fun LinearLayout.add(v: View) {
        val m = (8 * resources.displayMetrics.density).toInt()
        addView(v, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = m })
    }

    fun Activity.label(s: String, size: Float = 15f, color: Int = Color.WHITE) = TextView(this).apply {
        text = s; textSize = size; setTextColor(color)
        if (size > 18) typeface = Typeface.DEFAULT_BOLD
    }

    fun Activity.button(s: String, primary: Boolean = false, onTap: () -> Unit) =
        label(s, 16f, if (primary) BG else Color.WHITE).apply {
            setPadding(dp(16), dp(16), dp(16), dp(16))
            val shape = GradientDrawable().apply { setColor(if (primary) NEON else CARD); cornerRadius = dp(12).toFloat() }
            background = RippleDrawable(ColorStateList.valueOf(0x5500FF9C), shape, null)
            setOnClickListener { onTap() }
        }
}
