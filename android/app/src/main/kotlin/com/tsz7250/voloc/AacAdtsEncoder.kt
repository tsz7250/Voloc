package com.tsz7250.voloc

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer

/**
 * Streams PCM16 mono 16 kHz into an AAC-ADTS file. ADTS framing makes the
 * file byte-appendable across recording sessions — resuming a conversation
 * appends frames with identical headers (fixed sample rate / channels), so
 * one file per conversation stays valid.
 *
 * All methods run on the platform main thread via the method channel; the
 * encoder work is small per call (≤64 KB PCM) so this stays responsive.
 */
class AacAdtsEncoder {
    private var codec: MediaCodec? = null
    private var out: FileOutputStream? = null
    private var presentationUs = 0L

    fun begin(path: String) {
        val format = MediaFormat.createAudioFormat(
            MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, 1
        ).apply {
            setInteger(
                MediaFormat.KEY_AAC_PROFILE,
                MediaCodecInfo.CodecProfileLevel.AACObjectLC
            )
            setInteger(MediaFormat.KEY_BIT_RATE, BIT_RATE)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
        }
        val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        c.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        c.start()
        codec = c
        presentationUs = 0
        // Append mode: resumed sessions continue the same ADTS stream.
        out = FileOutputStream(File(path), true)
    }

    fun encode(pcm: ByteArray) {
        val c = codec ?: return
        val file = out ?: return
        var offset = 0
        while (offset < pcm.size) {
            val idx = c.dequeueInputBuffer(TIMEOUT_US)
            if (idx < 0) {
                drain(c, file, endOfStream = false)
                continue
            }
            val ib = c.getInputBuffer(idx) ?: continue
            ib.clear()
            val n = minOf(ib.remaining(), pcm.size - offset)
            ib.put(pcm, offset, n)
            c.queueInputBuffer(idx, 0, n, presentationUs, 0)
            presentationUs += n * 1_000_000L / (SAMPLE_RATE * 2)
            offset += n
            drain(c, file, endOfStream = false)
        }
    }

    fun finish() {
        val c = codec ?: run {
            out?.close()
            out = null
            return
        }
        val file = out
        try {
            if (file != null) {
                var spins = 0
                var idx = c.dequeueInputBuffer(TIMEOUT_US)
                while (idx < 0 && spins < 100) {
                    drain(c, file, endOfStream = false)
                    idx = c.dequeueInputBuffer(TIMEOUT_US)
                    spins++
                }
                if (idx >= 0) {
                    c.queueInputBuffer(
                        idx, 0, 0, presentationUs,
                        MediaCodec.BUFFER_FLAG_END_OF_STREAM
                    )
                    drain(c, file, endOfStream = true)
                }
            }
        } finally {
            try {
                c.stop()
            } catch (_: Exception) {}
            try {
                c.release()
            } catch (_: Exception) {}
            try {
                out?.close()
            } catch (_: Exception) {}
            codec = null
            out = null
        }
    }

    private fun drain(c: MediaCodec, file: FileOutputStream, endOfStream: Boolean) {
        val info = MediaCodec.BufferInfo()
        var spins = 0
        while (spins < 1000) {
            val idx = c.dequeueOutputBuffer(info, if (endOfStream) TIMEOUT_US else 0)
            when {
                idx == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream) return
                    spins++
                }
                idx >= 0 -> {
                    if (info.size > 0) {
                        val ob = c.getOutputBuffer(idx)
                        if (ob != null) {
                            ob.position(info.offset)
                            ob.limit(info.offset + info.size)
                            file.write(adtsHeader(info.size))
                            val frame = ByteArray(info.size)
                            ob.get(frame)
                            file.write(frame)
                        }
                    }
                    c.releaseOutputBuffer(idx, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
            }
        }
    }

    /// 7-byte ADTS header for one raw AAC frame of [size] bytes
    /// (MPEG-4, AAC-LC, 16 kHz = frequency index 8, mono, VBR fullness).
    private fun adtsHeader(size: Int): ByteArray {
        val frameLen = size + 7
        return byteArrayOf(
            0xFF.toByte(),
            0xF1.toByte(), // MPEG-4, layer 0, no CRC
            ((1 shl 6) or (8 shl 2) or 0).toByte(), // profile LC, 16 kHz, ch high bit
            (((1 and 3) shl 6) or (frameLen shr 11)).toByte(),
            ((frameLen shr 3) and 0xFF).toByte(),
            (((frameLen and 7) shl 5) or 0x1F).toByte(), // fullness 0x7FF high bits
            0xFC.toByte() // fullness low bits, one frame per ADTS packet
        )
    }

    private companion object {
        const val SAMPLE_RATE = 16000
        const val BIT_RATE = 48000
        const val TIMEOUT_US = 10_000L
    }
}
