package mx.tildea.chispa

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.ModelDownloadListener
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import java.io.File
import java.io.IOException
import java.io.FileOutputStream

/**
 * Grabación PCM 16 kHz mono a WAV y transcripción del archivo con el reconocedor de voz del sistema
 * (en el dispositivo cuando existe, como en los Pixel). Principio: el audio se guarda antes de transcribir.
 */
class Voz(private val ctx: Context) {
    private val rate = 16000
    private var recorder: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    private var file: File? = null
    private var startedAt = 0L

    @SuppressLint("MissingPermission") // MainActivity pide RECORD_AUDIO antes de llamar.
    fun start(): String {
        check(recorder == null) { "Ya está grabando" }
        val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val rec = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT, min * 4)
        check(rec.state == AudioRecord.STATE_INITIALIZED) { "No se pudo abrir el micrófono" }
        val out = File(ctx.cacheDir, "dictado-${System.currentTimeMillis()}.wav")
        recorder = rec
        file = out
        running = true
        startedAt = System.currentTimeMillis()
        GrabacionService.start(ctx)
        rec.startRecording()
        thread = Thread {
            FileOutputStream(out).use { fos ->
                fos.write(ByteArray(44)) // cabecera WAV, se completa al detener
                val buf = ByteArray(min)
                while (running) {
                    val n = rec.read(buf, 0, buf.size)
                    if (n > 0) fos.write(buf, 0, n)
                }
            }
        }.also { it.start() }
        return out.path
    }

    /** Detiene y devuelve {path, ms}. */
    fun stop(): Map<String, Any> {
        val rec = recorder ?: error("No está grabando")
        running = false
        thread?.join()
        rec.stop()
        rec.release()
        recorder = null
        val f = file!!
        Audio.writeWavHeader(f, rate)
        GrabacionService.stop(ctx)
        return mapOf("path" to f.path, "ms" to (System.currentTimeMillis() - startedAt))
    }

    fun cancel() {
        if (recorder != null) stop()
        file?.delete()
    }

    /**
     * Transcribe un WAV propio (PCM 16 kHz mono). Necesita Android 13+ (EXTRA_AUDIO_SOURCE).
     * Prefiere el reconocedor en el dispositivo con un paquete de idioma instalado; si no hay paquete,
     * pide descargarlo y mientras tanto usa el reconocedor en línea. Llamar en el hilo principal.
     */
    fun transcribe(path: String, lang: String, done: (String?, String?) -> Unit) {
        if (Build.VERSION.SDK_INT < 33) return done(null, "Se necesita Android 13 o superior")
        if (!SpeechRecognizer.isRecognitionAvailable(ctx)) return done(null, "No hay reconocedor de voz")
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(ctx)) {
            return run(SpeechRecognizer.createSpeechRecognizer(ctx), path, lang, done)
        }
        val probe = SpeechRecognizer.createOnDeviceSpeechRecognizer(ctx)
        probe.checkRecognitionSupport(intent(lang), ctx.mainExecutor, object : RecognitionSupportCallback {
            override fun onSupportResult(s: RecognitionSupport) {
                // Reutilizar `probe`: destruirlo y crear otro desconecta el servicio y la nueva sesión
                // muere con ERROR_SERVER_DISCONNECTED (11), visto en el Pixel 10.
                fun norm(l: String) = l.replace('_', '-')
                fun best(langs: List<String>) = langs.firstOrNull { it.equals(lang, true) }
                    ?: langs.firstOrNull { it.equals("es-US", true) && lang.startsWith("es") }
                    ?: langs.firstOrNull { it.startsWith(lang.substringBefore('-') + "-", true) }
                val installed = s.installedOnDeviceLanguages.map(::norm)
                val supported = s.supportedOnDeviceLanguages.map(::norm)
                Log.i("Chispa", "Instalados: $installed; soportados: $supported")
                best(installed)?.let { return run(probe, path, it, done) }
                val sup = best(supported) ?: run {
                    probe.destroy()
                    return run(SpeechRecognizer.createSpeechRecognizer(ctx), path, lang, done)
                }
                // El paquete existe pero no está instalado: descargarlo y transcribir al terminar.
                val dl = probe
                if (Build.VERSION.SDK_INT >= 34) {
                    dl.triggerModelDownload(intent(sup), ctx.mainExecutor, object : ModelDownloadListener {
                        override fun onProgress(p: Int) { Log.i("Chispa", "Descargando $sup: $p%") }
                        override fun onSuccess() = run(dl, path, sup, done)
                        override fun onScheduled() {
                            dl.destroy()
                            done(null, "Descarga del paquete de voz $sup programada; reintenta cuando termine")
                        }
                        override fun onError(e: Int) {
                            dl.destroy()
                            done(null, "No se pudo descargar el paquete de voz $sup ($e)")
                        }
                    })
                } else {
                    dl.triggerModelDownload(intent(sup))
                    Handler(Looper.getMainLooper()).postDelayed({ dl.destroy() }, 10_000)
                    done(null, "Descargando el paquete de voz $sup; reintenta en unos minutos")
                }
            }

            override fun onError(e: Int) {
                probe.destroy()
                Log.w("Chispa", "checkRecognitionSupport falló ($e); uso el reconocedor en línea")
                run(SpeechRecognizer.createSpeechRecognizer(ctx), path, lang, done)
            }
        })
    }

    /** Sube el volumen de grabaciones bajas (sin AGC) hasta ~-3 dB de pico, con ganancia máxima x8. */
    private fun normalize(pcm: ByteArray): ByteArray {
        var peak = 1
        for (i in 0 until pcm.size - 1 step 2) {
            val v = (pcm[i].toInt() and 0xff) or (pcm[i + 1].toInt() shl 8)
            peak = maxOf(peak, kotlin.math.abs(v))
        }
        val gain = minOf(8.0, 23000.0 / peak)
        if (gain <= 1.05) return pcm
        val out = ByteArray(pcm.size)
        for (i in 0 until pcm.size - 1 step 2) {
            val v = (pcm[i].toInt() and 0xff) or (pcm[i + 1].toInt() shl 8)
            val g = (v * gain).toInt().coerceIn(-32768, 32767)
            out[i] = g.toByte(); out[i + 1] = (g shr 8).toByte()
        }
        return out
    }

    private fun intent(lang: String) = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, lang)
    }

    private fun run(sr: SpeechRecognizer, path: String, lang: String, done: (String?, String?) -> Unit) {
        val pipe = ParcelFileDescriptor.createPipe()
        val pcm = File(path).readBytes().copyOfRange(44, File(path).length().toInt())
        Thread {
            try {
                // Al ritmo real (tramos de 100 ms): si el audio llega de golpe, SODA recibe "fin de audio"
                // antes de procesarlo y solo transcribe la primera palabra (visto en el Pixel 10).
                // shortcut: transcribir tarda lo mismo que el audio; probar 2x si las notas largas se sienten lentas.
                val data = normalize(pcm)
                val chunk = rate * 2 / 10
                ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use { out ->
                    var i = 0
                    while (i < data.size) {
                        val n = minOf(chunk, data.size - i)
                        out.write(data, i, n)
                        i += n
                        Thread.sleep(100)
                    }
                }
            } catch (e: IOException) {
                // El reconocedor cerró el pipe (error o fin de sesión): no es fatal.
                Log.w("Chispa", "Pipe de audio cerrado: ${e.message}")
            }
        }.start()

        val text = StringBuilder()
        var finished = false
        fun finish(err: String?) {
            if (finished) return
            finished = true
            sr.destroy()
            pipe[0].close()
            done(text.toString().trim().takeIf { err == null || it.isNotEmpty() }, err)
        }
        fun take(b: Bundle?) {
            b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                ?.takeIf { it.isNotBlank() }?.let { text.append(it.trim()).append(". ") }
        }
        sr.setRecognitionListener(object : RecognitionListener {
            override fun onSegmentResults(b: Bundle) = take(b)
            override fun onEndOfSegmentedSession() = finish(null)
            override fun onResults(b: Bundle?) { take(b); finish(null) }
            override fun onError(e: Int) {
                when (e) {
                    // En sesión segmentada, un tramo sin voz no termina la sesión: el vigilante o el fin la cierran.
                    SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT ->
                        Log.i("Chispa", "Tramo sin voz reconocida ($e)")
                    SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED, SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                        finish("Falta el paquete de voz para $lang")
                    else -> finish("Error del reconocedor ($e)")
                }
            }
            override fun onReadyForSpeech(p: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(v: Float) {}
            override fun onBufferReceived(b: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(b: Bundle?) {}
            override fun onEvent(t: Int, b: Bundle?) {}
        })
        // Vigilante: si el reconocedor no avisa el fin, cerrar al terminar el audio + margen.
        val ms = pcm.size / (rate * 2L) * 1000
        Handler(Looper.getMainLooper()).postDelayed({ finish(null) }, ms + 15_000)
        sr.startListening(intent(lang).apply {
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, pipe[0])
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, rate)
            // La sesión dura lo que dure el audio, en segmentos, en vez de cortarse en el primer silencio.
            putExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION, RecognizerIntent.EXTRA_AUDIO_SOURCE)
        })
    }
}
