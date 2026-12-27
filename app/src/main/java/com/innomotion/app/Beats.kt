package com.innomotion.app

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.nio.ByteOrder

/** Offline beat finder: marks sudden jumps in loudness. Checks up to 5 minutes. */
object Beats {
    fun find(context: Context, uri: String): List<Long> {
        val ex = MediaExtractor()
        ex.setDataSource(context, Uri.parse(uri), null)
        val track = (0 until ex.trackCount).first { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("audio/") }
        val format = ex.getTrackFormat(track)
        ex.selectTrack(track)
        val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(format, null, null, 0)
        codec.start()
        var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val window = 1024
        val energy = ArrayList<Float>()
        var sum = 0f
        var n = 0
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var idle = 0
        try {
            while (idle < 500 && energy.size * window < rate * 300L) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(5000)
                    if (i >= 0) {
                        val size = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (size < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                        else { codec.queueInputBuffer(i, 0, size, ex.sampleTime, 0); ex.advance() }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 5000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    rate = codec.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = codec.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (o >= 0) {
                    idle = 0
                    val buffer = codec.getOutputBuffer(o)!!
                    buffer.position(info.offset); buffer.limit(info.offset + info.size)
                    val pcm = buffer.order(ByteOrder.nativeOrder()).asShortBuffer()
                    var k = 0
                    while (k < pcm.limit()) {
                        val v = pcm.get(k) / 32768f
                        sum += v * v; n++; k += channels
                        if (n == window) { energy.add(sum / window); sum = 0f; n = 0 }
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                } else idle++
            }
        } finally { codec.release(); ex.release() }
        val beats = ArrayList<Long>()
        for (i in 1 until energy.size - 1) {
            val near = energy.subList(maxOf(0, i - 43), minOf(energy.size, i + 43))
            val t = i * window * 1000L / rate
            if (energy[i] > near.average() * 1.4 && energy[i] >= energy[i - 1] && energy[i] >= energy[i + 1] &&
                energy[i] > 0.002f && (beats.isEmpty() || t - beats.last() > 280)) beats.add(t)
        }
        return beats
    }
}
