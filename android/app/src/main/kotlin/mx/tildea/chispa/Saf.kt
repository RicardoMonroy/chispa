package mx.tildea.chispa

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import androidx.documentfile.provider.DocumentFile
import java.io.File

/**
 * Operaciones de archivos sobre una carpeta SAF (árbol). Rutas relativas con "/"; "" es la raíz.
 * shortcut: cada llamada recorre la ruta con findFile (una consulta por segmento); cachear ids si las libretas crecen a cientos de notas.
 */
class Saf(private val ctx: Context, root: String) {
    private val tree: DocumentFile = DocumentFile.fromTreeUri(ctx, Uri.parse(root))
        ?: throw IllegalArgumentException("Carpeta inválida: $root")

    private fun segments(path: String) = path.split('/').filter { it.isNotEmpty() }

    fun find(path: String): DocumentFile? {
        var cur: DocumentFile = tree
        for (s in segments(path)) cur = cur.findFile(s) ?: return null
        return cur
    }

    private fun dir(path: String, create: Boolean): DocumentFile {
        var cur: DocumentFile = tree
        for (s in segments(path)) {
            cur = cur.findFile(s)?.takeIf { it.isDirectory }
                ?: if (create) cur.createDirectory(s) ?: error("No se pudo crear $s") else error("No existe: $path")
        }
        return cur
    }

    fun list(path: String): List<Map<String, Any>> =
        dir(path, false).listFiles().mapNotNull { f ->
            f.name?.let { mapOf("name" to it, "isDir" to f.isDirectory) }
        }

    fun readTexts(path: String, suffix: String): Map<String, String> {
        val d = find(path)?.takeIf { it.isDirectory } ?: return emptyMap()
        val out = HashMap<String, String>()
        for (f in d.listFiles()) {
            val name = f.name ?: continue
            if (f.isFile && name.endsWith(suffix)) out[name] = readDoc(f)
        }
        return out
    }

    fun read(path: String): String = readDoc(find(path) ?: error("No existe: $path"))

    private fun readDoc(f: DocumentFile): String =
        ctx.contentResolver.openInputStream(f.uri)!!.use { it.readBytes().toString(Charsets.UTF_8) }

    /** "wt" trunca y escribe. shortcut: no es atómico como el rename de escritorio; aceptable para notas cortas. */
    fun write(path: String, text: String) = writeBytes(path, text.toByteArray(Charsets.UTF_8), "text/markdown")

    fun importFile(src: String, path: String) = writeBytes(path, File(src).readBytes(), "audio/wav")

    private fun writeBytes(path: String, bytes: ByteArray, mime: String) {
        val parent = dir(path.substringBeforeLast('/', ""), true)
        val name = path.substringAfterLast('/')
        val doc = parent.findFile(name) ?: parent.createFile(mime, name) ?: error("No se pudo crear $path")
        // Algunos proveedores agregan extensión según el MIME ("nota.md.md"): se corrige.
        if (doc.name != name) doc.renameTo(name)
        ctx.contentResolver.openOutputStream(doc.uri, "wt")!!.use { it.write(bytes) }
    }

    fun exportFile(path: String, dst: String) {
        val f = find(path) ?: error("No existe: $path")
        ctx.contentResolver.openInputStream(f.uri)!!.use { input -> File(dst).outputStream().use { input.copyTo(it) } }
    }

    fun mkdir(path: String) { dir(path, true) }

    fun exists(path: String) = find(path) != null

    fun move(path: String, to: String) {
        val src = find(path) ?: error("No existe: $path")
        val oldName = src.name // leerlo antes: tras mover, el documento original ya no responde
        val from = find(path.substringBeforeLast('/', ""))!!
        val dest = dir(to.substringBeforeLast('/', ""), true)
        val newName = to.substringAfterLast('/')
        if (path.substringBeforeLast('/', "") == to.substringBeforeLast('/', "")) {
            // Misma carpeta: es renombrar (sirve también para carpetas, que no se pueden copiar).
            DocumentsContract.renameDocument(ctx.contentResolver, src.uri, newName)
                ?: error("No se pudo renombrar $path")
            return
        }
        val moved = try {
            DocumentsContract.moveDocument(ctx.contentResolver, src.uri, from.uri, dest.uri)
        } catch (_: Exception) {
            null
        }
        if (moved != null) {
            // DocumentFile.fromSingleUri(...).renameTo no está soportado: se renombra con DocumentsContract.
            if (oldName != newName) DocumentsContract.renameDocument(ctx.contentResolver, moved, newName)
            return
        }
        // El proveedor no soporta mover: copiar y luego borrar el original (solo archivos).
        if (src.isDirectory) error("El almacenamiento no permite mover la carpeta $path")
        val bytes = ctx.contentResolver.openInputStream(src.uri)!!.use { it.readBytes() }
        writeBytes(to, bytes, src.type ?: "application/octet-stream")
        src.delete()
    }
}
