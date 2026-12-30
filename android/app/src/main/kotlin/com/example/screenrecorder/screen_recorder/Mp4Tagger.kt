package com.example.screenrecorder.screen_recorder

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel

/**
 * Guarda título, artista, álbum y portada dentro de un M4A, en el formato
 * estándar que leen Android y los demás reproductores.
 *
 * Los M4A que crea Android no traen dónde poner esos datos, y la librería de
 * Dart solo sabe reemplazarlos si ya existen: por eso se perdían al reinstalar.
 *
 * Nunca toca el audio: agrega un índice (moov) nuevo al final y marca el
 * anterior como espacio libre. Si se interrumpe a la mitad, la canción sigue
 * sirviendo con el índice anterior.
 */
object Mp4Tagger {
    private const val MAX_MOOV = 64 * 1024 * 1024

    private class Box(val type: String, val data: ByteArray)

    private class TopBox(val type: String, val start: Long, val size: Long, val headerSize: Int)

    /** true si ya trae artista y portada. */
    fun hasTags(file: FileChannel): Boolean {
        val items = tagItems(readMoov(file, findMoov(file)))
        return items.any { it.type == "\u00A9ART" } && items.any { it.type == "covr" }
    }

    /**
     * Un valor null (o vacío) quita ese dato, menos el álbum: null lo deja como
     * está. Lo demás que traiga se conserva.
     * [reader] y [writer] son el mismo archivo: Android da un canal para cada
     * cosa cuando lo abre MediaStore.
     */
    fun write(
        reader: FileChannel,
        writer: FileChannel,
        title: String?,
        artist: String?,
        album: String?,
        cover: ByteArray?
    ) {
        val top = findMoov(reader)
        val moov = readMoov(reader, top)
        val replaced = mutableSetOf("\u00A9nam", "\u00A9ART", "covr")
        if (album != null) replaced.add("\u00A9alb")

        val items = tagItems(moov).filter { it.type !in replaced }.toMutableList()
        fun addText(type: String, value: String?) {
            if (!value.isNullOrBlank()) items.add(Box(type, dataBox(1, value.toByteArray(Charsets.UTF_8))))
        }
        addText("\u00A9nam", title)
        addText("\u00A9ART", artist)
        addText("\u00A9alb", album)
        imageType(cover)?.let { items.add(Box("covr", dataBox(it, cover!!))) }

        val udta = moov.firstOrNull { it.type == "udta" }?.let { parse(it.data) }.orEmpty()
            .filter { it.type != "meta" }
        val meta = ByteArray(4) + box("hdlr", HANDLER) + box("ilst", join(items))
        val newUdta = Box("udta", join(udta + Box("meta", meta)))
        val newMoov = box("moov", join(moov.filter { it.type != "udta" } + newUdta))

        val end = reader.size()
        try {
            writeFully(writer, ByteBuffer.wrap(newMoov), end)
            writer.force(true)
        } catch (e: IOException) {
            writer.truncate(end)
            throw e
        }
        writeFully(writer, ByteBuffer.wrap("free".toByteArray(Charsets.ISO_8859_1)), top.start + 4)
        writer.force(true)
    }

    private val HANDLER = ByteArray(8) + "mdirappl".toByteArray(Charsets.ISO_8859_1) + ByteArray(9)

    private fun findMoov(file: FileChannel): TopBox {
        val length = file.size()
        var position = 0L
        var moov: TopBox? = null
        while (position + 8 <= length) {
            val header = read(file, position, minOf(16L, length - position).toInt())
            var size = header.int.toLong() and 0xFFFFFFFFL
            val typeBytes = ByteArray(4).also { header.get(it) }
            var headerSize = 8
            if (size == 1L) {
                if (header.remaining() < 8) throw IOException("MP4 incompleto")
                size = header.long
                headerSize = 16
            }
            // Tamaño 0 = "hasta el final": agregar algo después lo rompería.
            if (size < headerSize || size > length - position) throw IOException("Estructura MP4 no compatible")
            val type = String(typeBytes, Charsets.ISO_8859_1)
            if (type == "moof") throw IOException("MP4 fragmentado no compatible")
            if (type == "moov") moov = TopBox(type, position, size, headerSize)
            position += size
        }
        if (position != length) throw IOException("MP4 con datos sobrantes")
        return moov ?: throw IOException("MP4 sin índice")
    }

    private fun readMoov(file: FileChannel, box: TopBox): List<Box> {
        val length = box.size - box.headerSize
        if (length > MAX_MOOV) throw IOException("Índice MP4 demasiado grande")
        return parse(read(file, box.start + box.headerSize, length.toInt()).array())
    }

    private fun tagItems(moov: List<Box>): List<Box> {
        val udta = moov.firstOrNull { it.type == "udta" } ?: return emptyList()
        val meta = parse(udta.data).firstOrNull { it.type == "meta" } ?: return emptyList()
        if (meta.data.size < 4) return emptyList()
        val ilst = parse(meta.data.copyOfRange(4, meta.data.size)).firstOrNull { it.type == "ilst" }
        return ilst?.let { parse(it.data) }.orEmpty()
    }

    private fun parse(data: ByteArray): List<Box> {
        val boxes = mutableListOf<Box>()
        val buffer = ByteBuffer.wrap(data)
        while (buffer.remaining() >= 8) {
            val size = buffer.int
            val type = String(ByteArray(4).also { buffer.get(it) }, Charsets.ISO_8859_1)
            if (size < 8 || size - 8 > buffer.remaining()) throw IOException("Caja MP4 inválida")
            boxes.add(Box(type, ByteArray(size - 8).also { buffer.get(it) }))
        }
        // udta puede terminar con cuatro ceros; cualquier otra cosa es raro.
        while (buffer.hasRemaining()) if (buffer.get() != 0.toByte()) throw IOException("Caja MP4 inválida")
        return boxes
    }

    private fun box(type: String, data: ByteArray): ByteArray =
        ByteBuffer.allocate(8 + data.size)
            .putInt(8 + data.size)
            .put(type.toByteArray(Charsets.ISO_8859_1))
            .put(data)
            .array()

    private fun join(boxes: List<Box>): ByteArray {
        val output = ByteArrayOutputStream()
        for (item in boxes) output.write(box(item.type, item.data))
        return output.toByteArray()
    }

    private fun dataBox(dataType: Int, value: ByteArray): ByteArray =
        box("data", ByteBuffer.allocate(8 + value.size).putInt(dataType).putInt(0).put(value).array())

    /** 13 = JPEG, 14 = PNG. Otros formatos no caben en el estándar. */
    private fun imageType(image: ByteArray?): Int? = when {
        image == null || image.size < 4 -> null
        image[0] == 0xFF.toByte() && image[1] == 0xD8.toByte() -> 13
        image[0] == 0x89.toByte() && image[1] == 'P'.code.toByte() -> 14
        else -> null
    }

    private fun read(file: FileChannel, position: Long, length: Int): ByteBuffer {
        val buffer = ByteBuffer.allocate(length)
        while (buffer.hasRemaining()) {
            if (file.read(buffer, position + buffer.position()) < 0) throw IOException("Archivo incompleto")
        }
        buffer.flip()
        return buffer
    }

    private fun writeFully(file: FileChannel, buffer: ByteBuffer, position: Long) {
        while (buffer.hasRemaining()) file.write(buffer, position + buffer.position())
    }
}
