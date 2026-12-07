package mx.tildea.chispa

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File

/** ¿Es algo compartido desde otra app (Grabadora del Pixel, notas, navegador…)? */
fun esCompartido(i: Intent?) = i?.action == Intent.ACTION_SEND || i?.action == Intent.ACTION_SEND_MULTIPLE

/**
 * Copia a caché lo compartido. Devuelve {audio: ruta local?, text: texto?}; vacío si no trae audio ni texto.
 * La Grabadora comparte el audio, la transcripción (.txt) o ambos a la vez (SEND_MULTIPLE).
 */
@Suppress("DEPRECATION") // getParcelable*Extra(name, Class) es de API 33; minSdk es menor.
fun leerCompartido(ctx: Context, i: Intent): Map<String, Any?> {
    val uris: List<Uri> = if (i.action == Intent.ACTION_SEND) {
        listOfNotNull(i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
    } else {
        i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
    }
    var audio: String? = null
    val textos = mutableListOf<String>()
    i.getStringExtra(Intent.EXTRA_TEXT)?.takeIf { it.isNotBlank() }?.let(textos::add)
    for (uri in uris) {
        val type = ctx.contentResolver.getType(uri) ?: ""
        val name = nombre(ctx, uri) ?: ""
        when {
            audio == null && (type.startsWith("audio/") || name.matches(Regex(".*\\.(m4a|mp3|wav|ogg|opus|aac)$", RegexOption.IGNORE_CASE))) -> {
                val ext = name.substringAfterLast('.', "").ifEmpty { "m4a" }.lowercase()
                val out = File(ctx.cacheDir, "compartido-${System.currentTimeMillis()}.$ext")
                ctx.contentResolver.openInputStream(uri)!!.use { input -> out.outputStream().use { input.copyTo(it) } }
                audio = out.path
            }
            type.startsWith("text/") || name.endsWith(".txt", ignoreCase = true) ->
                ctx.contentResolver.openInputStream(uri)!!.use { textos.add(it.readBytes().decodeToString()) }
        }
    }
    val text = textos.joinToString("\n\n").trim()
    if (audio == null && text.isEmpty()) return emptyMap()
    return mapOf("audio" to audio, "text" to text.ifEmpty { null })
}

private fun nombre(ctx: Context, uri: Uri): String? =
    ctx.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    }
