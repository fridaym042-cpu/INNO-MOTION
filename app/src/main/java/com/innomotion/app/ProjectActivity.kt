package com.innomotion.app

import android.app.Activity
import android.os.Bundle
import com.innomotion.app.Ui.add
import com.innomotion.app.Ui.button
import com.innomotion.app.Ui.label
import com.innomotion.app.Ui.screen

class ProjectActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val p = ProjectStore(this).load(intent.getStringExtra("id") ?: "") ?: return finish()
        screen().run {
            add(button("Back to projects") { finish() })
            add(label(p.name, 24f, Ui.NEON))
            add(label("${p.aspect} canvas at ${p.fps} fps"))
            add(label("Media import and preview arrive in Stage 2."))
        }
    }
}
