package mx.tildea.chispa

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        const val ACTION_DICTAR = "mx.tildea.chispa.DICTAR"
        private const val REQ_TREE = 41
        private const val REQ_MIC = 42
    }

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pendingTree: MethodChannel.Result? = null
    private var pendingMic: MethodChannel.Result? = null
    private var voz: Voz? = null
    private var player: MediaPlayer? = null
    private var playing: String? = null
    private var appChannel: MethodChannel? = null
    /** Se abrió desde el widget, el tile o el atajo "Dictar" y Dart aún no lo consumió. */
    private var dictarPending = false
    /** Intent de "Compartir" que Dart aún no consumió. */
    private var sharePending: Intent? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        dictarPending = intent?.action == ACTION_DICTAR
        if (esCompartido(intent)) sharePending = intent

        MethodChannel(messenger, "chispa/saf").setMethodCallHandler { call, result ->
            when (call.method) {
                "pickTree" -> {
                    pendingTree = result
                    startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), REQ_TREE)
                }
                "canAccess" -> {
                    val root = call.argument<String>("root")!!
                    result.success(contentResolver.persistedUriPermissions.any {
                        it.uri.toString() == root && it.isReadPermission && it.isWritePermission
                    })
                }
                else -> io.execute {
                    try {
                        val saf = Saf(this, call.argument<String>("root")!!)
                        val path = call.argument<String>("path") ?: ""
                        val value: Any? = when (call.method) {
                            "list" -> saf.list(path)
                            "readTexts" -> saf.readTexts(path, call.argument<String>("suffix")!!)
                            "read" -> saf.read(path)
                            "write" -> saf.write(path, call.argument<String>("text")!!).let { null }
                            "mkdir" -> saf.mkdir(path).let { null }
                            "exists" -> saf.exists(path)
                            "move" -> saf.move(path, call.argument<String>("to")!!).let { null }
                            "exportFile" -> saf.exportFile(path, call.argument<String>("dst")!!).let { null }
                            "importFile" -> saf.importFile(call.argument<String>("src")!!, path).let { null }
                            else -> throw UnsupportedOperationException(call.method)
                        }
                        main.post { result.success(value) }
                    } catch (e: Exception) {
                        main.post { result.error("saf", e.message ?: e.toString(), null) }
                    }
                }
            }
        }

        MethodChannel(messenger, "chispa/voz").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "requestMic" -> {
                        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                            result.success(true)
                        } else {
                            pendingMic = result
                            // Notificaciones: para ver "Grabando idea…" del servicio en primer plano (opcional).
                            val perms = if (Build.VERSION.SDK_INT >= 33)
                                arrayOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.POST_NOTIFICATIONS)
                            else arrayOf(Manifest.permission.RECORD_AUDIO)
                            requestPermissions(perms, REQ_MIC)
                        }
                    }
                    "start" -> result.success((voz ?: Voz(this).also { voz = it }).start())
                    "stop" -> result.success(voz!!.stop())
                    "cancel" -> { voz?.cancel(); result.success(null) }
                    "transcribe" -> Voz(this).transcribe(
                        call.argument<String>("path")!!, call.argument<String>("lang") ?: "es-MX",
                    ) { text, err ->
                        if (text != null) result.success(text) else result.error("voz", err, null)
                    }
                    "encode", "toWav" -> io.execute {
                        try {
                            val src = java.io.File(call.argument<String>("path")!!)
                            val out = java.io.File(cacheDir, src.nameWithoutExtension + if (call.method == "encode") ".m4a" else "-pcm.wav")
                            if (call.method == "encode") Audio.wavToM4a(src, out) else Audio.toWav(src, out)
                            main.post { result.success(out.path) }
                        } catch (e: Exception) {
                            main.post { result.error("audio", e.message ?: e.toString(), null) }
                        }
                    }
                    "cacheDir" -> result.success(cacheDir.path)
                    "takeDictar" -> { result.success(dictarPending); dictarPending = false }
                    "takeShare" -> {
                        val i = sharePending
                        sharePending = null
                        if (i == null) result.success(null) else io.execute {
                            try {
                                val r = leerCompartido(this, i)
                                main.post { result.success(r) }
                            } catch (e: Exception) {
                                main.post { result.error("compartir", e.message ?: e.toString(), null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("voz", e.message ?: e.toString(), null)
            }
        }
        MethodChannel(messenger, "chispa/audio").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "play" -> {
                        val key = call.argument<String>("root") + "|" + call.argument<String>("path")
                        if (playing != key) {
                            player?.release()
                            val uri = Saf(this, call.argument<String>("root")!!).find(call.argument<String>("path")!!)?.uri
                                ?: error("No existe el audio")
                            player = MediaPlayer().apply { setDataSource(this@MainActivity, uri); prepare() }
                            playing = key
                        }
                        player!!.start()
                        result.success(player!!.duration)
                    }
                    "pause" -> { player?.pause(); result.success(null) }
                    "stop" -> { player?.release(); player = null; playing = null; result.success(null) }
                    "state" -> result.success(
                        player?.let { mapOf("pos" to it.currentPosition, "dur" to it.duration, "playing" to it.isPlaying) },
                    )
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("audio", e.message ?: e.toString(), null)
            }
        }
        appChannel = MethodChannel(messenger, "chispa/app")
    }

    override fun onDestroy() {
        player?.release()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == ACTION_DICTAR) appChannel?.invokeMethod("dictar", null)
        if (esCompartido(intent)) {
            sharePending = intent
            appChannel?.invokeMethod("compartir", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_TREE) return
        val uri: Uri? = data?.data
        if (resultCode == Activity.RESULT_OK && uri != null) {
            contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
            pendingTree?.success(uri.toString())
        } else {
            pendingTree?.success(null)
        }
        pendingTree = null
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_MIC) return
        val mic = permissions.indexOf(Manifest.permission.RECORD_AUDIO)
        pendingMic?.success(mic >= 0 && grantResults.getOrNull(mic) == PackageManager.PERMISSION_GRANTED)
        pendingMic = null
    }
}
