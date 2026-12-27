package com.innomotion.app

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import android.text.format.DateUtils
import android.widget.EditText
import com.innomotion.app.Ui.add
import com.innomotion.app.Ui.button
import com.innomotion.app.Ui.label
import com.innomotion.app.Ui.screen

class MainActivity : Activity() {
    private val store by lazy { ProjectStore(this) }

    override fun onResume() { super.onResume(); render() }

    private fun render() = screen().run {
        add(label("INNO MOTION", 28f, Ui.NEON))
        add(button("+ New project", true) { askName("New project", "Untitled") { name ->
            val prefs = getSharedPreferences("settings", MODE_PRIVATE)
            open(store.create(name, prefs.getInt("fps", 30), prefs.getString("aspect", "9:16")!!))
        } })
        add(button("Settings") { startActivity(Intent(this@MainActivity, SettingsActivity::class.java)) })
        add(label("Recent projects", 20f))
        val projects = store.all()
        if (projects.isEmpty()) add(label("No projects yet. Tap New project."))
        projects.forEach { p ->
            val card = button("${p.name}\n${p.aspect}, ${p.fps} fps, ${DateUtils.getRelativeTimeSpanString(p.modified)}") { open(p) }
            card.setOnLongClickListener { menu(p); true }
            add(card)
        }
        if (projects.isNotEmpty()) add(label("Hold a project to rename, duplicate or delete.", 13f))
    }

    private fun open(p: Project) = startActivity(Intent(this, ProjectActivity::class.java).putExtra("id", p.id))

    private fun menu(p: Project) {
        AlertDialog.Builder(this).setTitle(p.name).setItems(arrayOf("Rename", "Duplicate", "Delete")) { _, i ->
            when (i) {
                0 -> askName("Rename", p.name) { p.name = it; store.save(p); render() }
                1 -> { store.duplicate(p); render() }
                else -> AlertDialog.Builder(this).setMessage("Delete ${p.name}?")
                    .setPositiveButton("Delete") { _, _ -> store.delete(p); render() }
                    .setNegativeButton("Cancel", null).show()
            }
        }.show()
    }

    private fun askName(title: String, initial: String, done: (String) -> Unit) {
        val input = EditText(this).apply { setText(initial); selectAll(); setSingleLine() }
        AlertDialog.Builder(this).setTitle(title).setView(input)
            .setPositiveButton("OK") { _, _ -> done(input.text.toString().trim().ifEmpty { initial }) }
            .setNegativeButton("Cancel", null).show()
    }
}
