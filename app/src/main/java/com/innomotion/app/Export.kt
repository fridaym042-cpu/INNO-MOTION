package com.innomotion.app

import android.app.Activity
import android.app.AlertDialog
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.*
import java.io.File

/** Basic export: video cuts joined in timeline order, plus the first audio layer. */
object Export {
    fun run(activity: Activity, p: Project) {
        if (Build.VERSION.SDK_INT < 29) return show(activity, "Export needs Android 10 or newer")
        val videos = p.clips.filter { it.type == "video" }.sortedBy { it.start }
        if (videos.isEmpty()) return show(activity, "Add a video first")
        val (w, h) = when (p.aspect) { "16:9" -> 1280 to 720; "1:1" -> 720 to 720; else -> 720 to 1280 }
        val size = Effects(emptyList(), listOf(Presentation.createForWidthAndHeight(w, h, Presentation.LAYOUT_SCALE_TO_FIT)))
        fun item(c: Clip, length: Long) = MediaItem.Builder().setUri(Uri.parse(c.uri))
            .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder()
                .setStartPositionMs(c.off).setEndPositionMs(c.off + length).build()).build()
        val music = p.clips.firstOrNull { it.type == "audio" }
        val sequences = mutableListOf(EditedMediaItemSequence(videos.map {
            EditedMediaItem.Builder(item(it, it.len)).setEffects(size).setRemoveAudio(music != null).build()
        }))
        if (music != null) {
            val length = minOf(music.len, videos.sumOf { it.len })
            sequences.add(EditedMediaItemSequence(listOf(EditedMediaItem.Builder(item(music, length)).setRemoveVideo(true).build())))
        }
        val temp = File(activity.cacheDir, "export.mp4")
        temp.delete()
        val waiting = AlertDialog.Builder(activity).setMessage("Exporting... keep the app open").setCancelable(false).show()
        val listener = object : Transformer.Listener {
            override fun onCompleted(composition: Composition, result: ExportResult) {
                val saved = runCatching {
                    val values = ContentValues().apply {
                        put(MediaStore.Video.Media.DISPLAY_NAME, "inno_" + System.currentTimeMillis() + ".mp4")
                        put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                        put(MediaStore.Video.Media.RELATIVE_PATH, "Movies/InnoMotion")
                    }
                    val out = activity.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)!!
                    activity.contentResolver.openOutputStream(out)!!.use { o -> temp.inputStream().use { it.copyTo(o) } }
                }
                waiting.dismiss()
                show(activity, if (saved.isSuccess) "Saved in Movies/InnoMotion" else "Couldn't save the video")
            }
            override fun onError(composition: Composition, result: ExportResult, error: ExportException) {
                waiting.dismiss()
                show(activity, "Export failed: " + error.errorCodeName)
            }
        }
        runCatching {
            Transformer.Builder(activity).setVideoMimeType(MimeTypes.VIDEO_H264).addListener(listener).build()
                .start(Composition.Builder(sequences).build(), temp.absolutePath)
        }.onFailure { waiting.dismiss(); show(activity, "Export failed: " + it.message) }
    }

    private fun show(activity: Activity, text: String) {
        AlertDialog.Builder(activity).setMessage(text).setPositiveButton("OK", null).show()
    }
}
