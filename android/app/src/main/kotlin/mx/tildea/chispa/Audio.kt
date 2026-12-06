package mx.tildea.chispa

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.RandomAccessFile

/** Conversión WAV (PCM 16 kHz mono) ⇄ AAC en .m4a. El .m4a pesa ~16x menos y se reproduce en todos lados. */
object Audio {
    private const val RATE = 16000
    private const val TIMEOUT = 10_000L

    fun wavToM4a(wav: File, out: File) {
        val pcm = wav.readBytes().let { it.copyOfRange(44, it.size) }
        val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, RATE, 1).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 32_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
        }
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        codec.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
        val mux = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var track = -1
        val info = MediaCodec.BufferInfo()
        var pos = 0
        var inputDone = false
        try {
            while (true) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(TIMEOUT)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        buf.clear()
                        val n = minOf(buf.remaining() and 1.inv(), pcm.size - pos)
                        buf.put(pcm, pos, n)
                        val pts = pos / 2L * 1_000_000L / RATE
                        pos += n
                        inputDone = pos >= pcm.size
                        codec.queueInputBuffer(i, 0, n, pts, if (inputDone) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                    }
                }
                val o = codec.dequeueOutputBuffer(info, TIMEOUT)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    track = mux.addTrack(codec.outputFormat)
                    mux.start()
                } else if (o >= 0) {
                    val b = codec.getOutputBuffer(o)!!
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && track >= 0) {
                        b.position(info.offset)
                        b.limit(info.offset + info.size)
                        mux.writeSampleData(track, b, info)
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        } finally {
            codec.stop(); codec.release()
            if (track >= 0) mux.stop()
            mux.release()
        }
    }

    /** Decodifica cualquier audio (m4a, ogg…) a WAV PCM 16 bits para el reconocedor. */
    fun toWav(src: File, out: File) {
        if (src.name.endsWith(".wav")) { src.copyTo(out, overwrite = true); return }
        val ex = MediaExtractor()
        ex.setDataSource(src.path)
        val t = (0 until ex.trackCount).first { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)!!.startsWith("audio/") }
        ex.selectTrack(t)
        val fmt = ex.getTrackFormat(t)
        val dec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
        dec.configure(fmt, null, null, 0)
        dec.start()
        val pcm = ByteArrayOutputStream()
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        try {
            while (true) {
                if (!inputDone) {
                    val i = dec.dequeueInputBuffer(TIMEOUT)
                    if (i >= 0) {
                        val n = ex.readSampleData(dec.getInputBuffer(i)!!, 0)
                        if (n < 0) {
                            dec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            dec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = dec.dequeueOutputBuffer(info, TIMEOUT)
                if (o >= 0) {
                    val b = dec.getOutputBuffer(o)!!
                    val arr = ByteArray(info.size)
                    b.position(info.offset)
                    b.get(arr)
                    pcm.write(arr)
                    dec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            val outFmt = dec.outputFormat
            val rate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val ch = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            // shortcut: solo se esperan audios propios (16 kHz mono); otros formatos requerirían remuestrear.
            if (rate != RATE || ch != 1) Log.w("Chispa", "Audio $rate Hz x$ch: el reconocedor espera 16 kHz mono")
        } finally {
            dec.stop(); dec.release(); ex.release()
        }
        out.outputStream().use { it.write(ByteArray(44)); pcm.writeTo(it) }
        writeWavHeader(out, RATE)
    }

    fun writeWavHeader(f: File, rate: Int) {
        val data = (f.length() - 44).toInt()
        RandomAccessFile(f, "rw").use { raf ->
            fun le32(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte(), (v shr 16).toByte(), (v shr 24).toByte())
            fun le16(v: Int) = byteArrayOf(v.toByte(), (v shr 8).toByte())
            raf.seek(0)
            raf.write("RIFF".toByteArray()); raf.write(le32(36 + data)); raf.write("WAVE".toByteArray())
            raf.write("fmt ".toByteArray()); raf.write(le32(16)); raf.write(le16(1)); raf.write(le16(1))
            raf.write(le32(rate)); raf.write(le32(rate * 2)); raf.write(le16(2)); raf.write(le16(16))
            raf.write("data".toByteArray()); raf.write(le32(data))
        }
    }
}
