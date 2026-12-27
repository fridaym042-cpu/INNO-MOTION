package com.innomotion.app

import android.content.Context
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** v = x, y (fractions of the canvas), scale, rotation, opacity. t is a source time. */
data class Key(val t: Long, val v: List<Float>, val ease: Int = 0)
val REST = listOf(0f, 0f, 1f, 0f, 1f)
val EASES = listOf("Linear", "Ease in", "Ease out", "Ease in out")

fun Clip.source(time: Long) = time - start + off

fun Clip.valuesAt(time: Long): List<Float> {
    if (keys.isEmpty()) return base
    val t = source(time)
    val next = keys.indexOfFirst { it.t > t }
    if (next == 0) return keys.first().v
    if (next < 0) return keys.last().v
    val a = keys[next - 1]; val b = keys[next]
    val q = (t - a.t).toFloat() / (b.t - a.t)
    val e = when (a.ease) { 1 -> q * q * q; 2 -> 1 - (1 - q) * (1 - q) * (1 - q); 3 -> q * q * (3 - 2 * q); else -> q }
    return List(5) { a.v[it] + (b.v[it] - a.v[it]) * e }
}

/** Times are milliseconds. off and beats are positions inside the source file. */
data class Clip(var uri: String, val type: String, var name: String,
    var start: Long, var len: Long, var off: Long, val max: Long, var beats: List<Long> = emptyList(),
    var base: List<Float> = REST, var keys: List<Key> = emptyList(), var fx: Int = 0, var vol: Float = 1f, var group: Int = 0)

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
            fun floats(x: JSONArray?) = if (x == null) REST else List(5) { x.getDouble(it).toFloat() }
            val k = c.optJSONArray("keys") ?: JSONArray()
            val keys = List(k.length()) { n -> k.getJSONObject(n).let { Key(it.getLong("t"), floats(it.getJSONArray("v")), it.getInt("e")) } }
            Clip(c.getString("uri"), c.getString("type"), c.getString("name"), c.getLong("start"),
                c.getLong("len"), c.getLong("off"), c.getLong("max"), List(b.length()) { b.getLong(it) }, floats(c.optJSONArray("base")), keys, c.optInt("fx"), c.optDouble("vol", 1.0).toFloat(), c.optInt("group"))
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
                .put("len", c.len).put("off", c.off).put("max", c.max).put("beats", JSONArray(c.beats))
                .put("base", JSONArray(c.base)).put("fx", c.fx).put("vol", c.vol.toDouble()).put("group", c.group)
                .put("keys", JSONArray(c.keys.map { JSONObject().put("t", it.t).put("v", JSONArray(it.v)).put("e", it.ease) })))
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
