package com.innomotion.app

import android.app.Activity
import android.os.Bundle
import com.innomotion.app.Ui.add
import com.innomotion.app.Ui.button
import com.innomotion.app.Ui.label
import com.innomotion.app.Ui.screen

class SettingsActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) { super.onCreate(savedInstanceState); render() }

    private fun render() {
        val prefs = getSharedPreferences("settings", MODE_PRIVATE)
        val fps = prefs.getInt("fps", 30)
        val aspect = prefs.getString("aspect", "9:16")!!
        screen().run {
            add(button("Back") { finish() })
            add(label("Defaults for new projects", 20f, Ui.NEON))
            add(button("Frame rate: $fps fps") {
                prefs.edit().putInt("fps", listOf(24, 30, 60, 90, 120).let { it[(it.indexOf(fps) + 1) % it.size] }).apply(); render()
            })
            add(button("Canvas: $aspect") {
                val next = mapOf("9:16" to "16:9", "16:9" to "1:1").getOrDefault(aspect, "9:16")
                prefs.edit().putString("aspect", next).apply(); render()
            })
        }
    }
}
