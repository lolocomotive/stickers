package de.loicezt.stickers.audio

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.min

/**
 * Writes Opus packets to an Ogg file (RFC 7845).
 *
 * Unlike with MediaMuxer, the file has exactly the duration of the sound, and no gaps in its timestamps, which WhatsApp
 * for iOS rejects.
 */
object OggOpus {
    private const val MAX_SEGMENTS = 255
    private const val MAX_PACKETS = 50
    private const val SERIAL = 0x5354494B

    private const val FIRST_PAGE = 2
    private const val LAST_PAGE = 4

    /**
     * Returns a mono file of [sampleCount] samples at 48 kHz.
     *
     * [preSkip] is the number of samples decoders must drop at the start, so the [packets] must hold at least
     * [preSkip] + [sampleCount] samples.
     */
    fun mux(packets: List<ByteArray>, preSkip: Int, sampleCount: Int): ByteArray {
        val end = preSkip + sampleCount.toLong()
        require(packets.sumOf { samplesIn(it) } >= end) { "Not enough samples" }

        val head = ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN)
        // Version and channel count, then the sample rate, gain and channel mapping.
        head.put("OpusHead".toByteArray()).put(1).put(1)
        head.putShort(preSkip.toShort()).putInt(48000).putShort(0).put(0)
        val vendor = "stickers".toByteArray()
        val tags = ByteBuffer.allocate(16 + vendor.size).order(ByteOrder.LITTLE_ENDIAN)
        tags.put("OpusTags".toByteArray()).putInt(vendor.size).put(vendor).putInt(0)

        val output = ByteArrayOutputStream()
        var sequence = 0
        writePage(output, listOf(head.array()), 0, sequence++, FIRST_PAGE)
        writePage(output, listOf(tags.array()), 0, sequence++, 0)

        // The position of a page is that after its last packet. It is lower at the end, which cuts the padding.
        var position = 0L
        var page = mutableListOf<ByteArray>()
        var segments = 0
        for (packet in packets) {
            if (position >= end) break
            val needed = packet.size / 255 + 1
            if (segments + needed > MAX_SEGMENTS || page.size == MAX_PACKETS) {
                writePage(output, page, position, sequence++, 0)
                page = mutableListOf()
                segments = 0
            }
            page.add(packet)
            segments += needed
            position += samplesIn(packet)
        }
        writePage(output, page, min(position, end), sequence, LAST_PAGE)
        return output.toByteArray()
    }

    /** Number of samples at 48 kHz in an Opus [packet], according to its first bytes (RFC 6716, section 3.1). */
    fun samplesIn(packet: ByteArray): Int {
        if (packet.isEmpty()) return 0
        val toc = packet[0].toInt() and 0xFF
        val config = toc shr 3
        val frame = when {
            config < 12 -> intArrayOf(480, 960, 1920, 2880)[config and 3]
            config < 16 -> intArrayOf(480, 960)[config and 1]
            else -> 120 shl (config and 3)
        }
        return frame * when (toc and 3) {
            0 -> 1
            1, 2 -> 2
            else -> if (packet.size > 1) packet[1].toInt() and 0x3F else 0
        }
    }

    private fun writePage(
        output: ByteArrayOutputStream,
        packets: List<ByteArray>,
        position: Long,
        sequence: Int,
        flags: Int
    ) {
        // The size of each packet, as a sum of bytes ending with one below 255.
        val lacing = packets.flatMap { packet -> List(packet.size / 255) { 255 } + packet.size % 255 }
        val page = ByteBuffer.allocate(27 + lacing.size + packets.sumOf { it.size }).order(ByteOrder.LITTLE_ENDIAN)
        page.put("OggS".toByteArray()).put(0).put(flags.toByte())
        page.putLong(position).putInt(SERIAL).putInt(sequence)
        // The checksum, computed while it's 0.
        page.putInt(0).put(lacing.size.toByte())
        for (size in lacing) page.put(size.toByte())
        for (packet in packets) page.put(packet)
        page.putInt(22, checksum(page.array()))
        output.write(page.array())
    }

    private val checksumTable = IntArray(256) {
        var value = it shl 24
        repeat(8) { value = (value shl 1) xor (if (value < 0) 0x04C11DB7 else 0) }
        value
    }

    private fun checksum(bytes: ByteArray): Int {
        var value = 0
        for (byte in bytes) {
            value = (value shl 8) xor checksumTable[(value ushr 24) xor (byte.toInt() and 0xFF)]
        }
        return value
    }
}
