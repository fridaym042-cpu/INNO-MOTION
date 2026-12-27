package com.innomotion.app

import android.content.Context
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Times are milliseconds. off and beats are positions inside the source file. */
data class Clip(val uri: String, val type: String, val name: String,
    var start: Long, var len: Long, var off: Long, val max: Long, var beats: List<Long> = emptyList())

data class Project(val id: String, var name: String, val fps: Int, val aspect: String, var modified: Long,
    val clips: MutableList<Clip> = mutableListOf(), val old: List<Pair<String, String>> = emptyList())

class ProjectStore(context: Context) {
    private val dir = File(context.filesDir, "projects").apply { mkdirs() }
    private fun file(id: String) = AtomicFile(File(dir, "$id.json"))

    fun all(): List<Project> = dir.listFiles().orEmpty()
        .map { it.name.substringBefore(".json") }.distinct()
        .mapNotNull { load(it) }.sortedByDescending { it.modified }

    fun load(id: String): Project? = runCatching {
        val j = JSONObject(String(file(id).readFully()))
        val a = j.optJSONArray("clips") ?: JSONArray()
        val clips = MutableList(a.length()) { i ->
            val c = a.getJSONObject(i)
            val b = c.getJSONArray("beats")
            Clip(c.getString("uri"), c.getString("type"), c.getString("name"), c.getLong("start"),
                c.getLong("len"), c.getLong("off"), c.getLong("max"), List(b.length()) { b.getLong(it) })
        }
        // Media imported in Stage 2, moved onto the timeline on first open.
        val m = j.optJSONArray("media") ?: JSONArray()
        val old = List(m.length()) { m.getJSONObject(it).getString("uri") to m.getJSONObject(it).getString("name") }
        Project(id, j.getString("name"), j.getInt("fps"), j.getString("aspect"), j.getLong("modified"), clips, old)
    }.getOrNull()

    fun save(p: Project) {
        p.modified = System.currentTimeMillis()
        val clips = JSONArray()
        p.clips.forEach { c ->
            clips.put(JSONObject().put("uri", c.uri).put("type", c.type).put("name", c.name).put("start", c.start)
                .put("len", c.len).put("off", c.off).put("max", c.max).put("beats", JSONArray(c.beats)))
        }
        val j = JSONObject().put("version", 3).put("name", p.name).put("fps", p.fps)
            .put("aspect", p.aspect).put("modified", p.modified).put("clips", clips)
        if (p.clips.isEmpty()) j.put("media", JSONArray(p.old.map { JSONObject().put("uri", it.first).put("name", it.second) }))
        val f = file(p.id)
        val out = f.startWrite()
        try { out.write(j.toString().toByteArray()); f.finishWrite(out) }
        catch (e: Exception) { f.failWrite(out); throw e }
    }

    fun create(name: String, fps: Int, aspect: String) =
        Project(UUID.randomUUID().toString(), name, fps, aspect, 0).also { save(it) }

    fun duplicate(p: Project) {
        val c = create("${p.name} copy", p.fps, p.aspect)
        c.clips.addAll(p.clips.map { it.copy() })
        save(c)
    }

    fun delete(p: Project) = file(p.id).delete()
}
