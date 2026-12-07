package mx.tildea.chispa

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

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
        var rate = RATE
        var ch = 1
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
            rate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            ch = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        } finally {
            dec.stop(); dec.release(); ex.release()
        }
        // Audio ajeno (la Grabadora del Pixel graba a 48 kHz estéreo): el reconocedor espera 16 kHz mono.
        // shortcut: todo en memoria (~6 MB por minuto a 48 kHz estéreo); usar streaming si llegan audios de horas.
        val mono = if (rate == RATE && ch == 1) pcm.toByteArray() else mono16k(pcm.toByteArray(), rate, ch)
        out.outputStream().use { it.write(ByteArray(44)); it.write(mono) }
        writeWavHeader(out, RATE)
    }

    /** PCM de 16 bits intercalado → mono a 16 kHz: promedia canales; al bajar de frecuencia promedia cada ventana (filtra el aliasing), al subir interpola. */
    fun mono16k(src: ByteArray, rate: Int, ch: Int): ByteArray {
        val sb = ByteBuffer.wrap(src).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val frames = sb.remaining() / ch
        val m = FloatArray(frames) { f -> var s = 0f; for (c in 0 until ch) s += sb.get(f * ch + c); s / ch }
        val n = (frames.toLong() * RATE / rate).toInt()
        val step = rate.toDouble() / RATE
        val out = ByteBuffer.allocate(n * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until n) {
            val x = i * step
            val v = if (step > 1) {
                val a = x.toInt()
                val b = minOf(((i + 1) * step).toInt(), frames).coerceAtLeast(a + 1)
                var s = 0f
                for (j in a until b) s += m[j]
                s / (b - a)
            } else {
                val j = x.toInt()
                val f = (x - j).toFloat()
                m[j] + ((if (j + 1 < frames) m[j + 1] else m[j]) - m[j]) * f
            }
            out.putShort(v.toInt().coerceIn(-32768, 32767).toShort())
        }
        return out.array()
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
