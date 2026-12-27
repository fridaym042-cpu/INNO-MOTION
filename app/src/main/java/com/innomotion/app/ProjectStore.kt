package com.innomotion.app

import android.content.Context
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

data class Media(val uri: String, val type: String, val name: String)

data class Project(val id: String, var name: String, val fps: Int, val aspect: String, var modified: Long,
    val media: MutableList<Media> = mutableListOf())

/** One JSON file per project. AtomicFile keeps the old copy if the app dies mid-write. */
class ProjectStore(context: Context) {
    private val dir = File(context.filesDir, "projects").apply { mkdirs() }
    private fun file(id: String) = AtomicFile(File(dir, "$id.json"))

    fun all(): List<Project> = dir.listFiles().orEmpty()
        .map { it.name.substringBefore(".json") }.distinct()
        .mapNotNull { load(it) }.sortedByDescending { it.modified }

    fun load(id: String): Project? = runCatching {
        val j = JSONObject(String(file(id).readFully()))
        val a = j.optJSONArray("media") ?: JSONArray()
        val media = MutableList(a.length()) { a.getJSONObject(it).let { m -> Media(m.getString("uri"), m.getString("type"), m.getString("name")) } }
        Project(id, j.getString("name"), j.getInt("fps"), j.getString("aspect"), j.getLong("modified"), media)
    }.getOrNull()

    fun save(p: Project) {
        p.modified = System.currentTimeMillis()
        val j = JSONObject().put("version", 1).put("name", p.name).put("fps", p.fps)
            .put("aspect", p.aspect).put("modified", p.modified)
        j.put("media", JSONArray(p.media.map { JSONObject().put("uri", it.uri).put("type", it.type).put("name", it.name) }))
        val f = file(p.id)
        val out = f.startWrite()
        try { out.write(j.toString().toByteArray()); f.finishWrite(out) }
        catch (e: Exception) { f.failWrite(out); throw e }
    }

    fun create(name: String, fps: Int, aspect: String) =
        Project(UUID.randomUUID().toString(), name, fps, aspect, 0).also { save(it) }

    fun duplicate(p: Project) {
        val c = create("${p.name} copy", p.fps, p.aspect)
        c.media.addAll(p.media)
        save(c)
    }
    fun delete(p: Project) = file(p.id).delete()
}
