package dev.voidspace.tubevault

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Zero-bloat hardware-accelerated audio converter using Android's built-in
 * MediaExtractor + MediaCodec (AAC-LC 320 kbps) + MediaMuxer (.m4a).
 */
object AudioConverter {
    private const val WAIT_TIMEOUT_US = 2_000L

    fun convertToM4a(inputPath: String, outputPath: String, bitrateBps: Int = 320_000): String {
        val inputFile = File(inputPath)
        require(inputFile.exists()) { "Input file does not exist: $inputPath" }
        val outputFile = File(outputPath)
        outputFile.parentFile?.mkdirs()
        if (outputFile.exists()) outputFile.delete()

        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            extractor.setDataSource(inputPath)
            var audioTrackIndex = -1
            var inputFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    inputFormat = fmt
                    break
                }
            }
            require(audioTrackIndex >= 0 && inputFormat != null) {
                "No audio track found in $inputPath"
            }

            extractor.selectTrack(audioTrackIndex)
            val inputMime = inputFormat.getString(MediaFormat.KEY_MIME)!!
            val sampleRate = inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val channelCount = inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2)
            val isRawPcm = inputMime == MediaFormat.MIMETYPE_AUDIO_RAW

            // Configure AAC-LC encoder (320 kbps target)
            val encFormat = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                sampleRate,
                channelCount,
            ).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrateBps)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 64 * 1024)
            }

            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            try {
                encoder.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            } catch (e: Exception) {
                throw IllegalArgumentException(
                    "Device AAC encoder rejected $sampleRate Hz / $channelCount ch audio (${e.message}).",
                    e,
                )
            }
            encoder.start()

            if (!isRawPcm) {
                decoder = MediaCodec.createDecoderByType(inputMime)
                decoder.configure(inputFormat, null, null, 0)
                decoder.start()
            }

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            var muxerTrackIndex = -1

            val encBufferInfo = MediaCodec.BufferInfo()
            val decBufferInfo = MediaCodec.BufferInfo()

            val pcmEncoding = if (inputFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                inputFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                AudioFormat.ENCODING_PCM_16BIT
            }

            var extractorDone = false
            var decoderDone = isRawPcm
            var encoderInputDone = false
            var encoderDone = false
            var totalBytesRead = 0L
            var lastPtsUs = 0L
            val bytesPerSample = when (pcmEncoding) {
                AudioFormat.ENCODING_PCM_8BIT -> 1
                AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
                AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4
                else -> 2
            }
            val sourceChannels = inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val bytesPerFrame = sourceChannels * bytesPerSample
            val rawReadBuffer = ByteBuffer.allocateDirect(64 * 1024).order(ByteOrder.LITTLE_ENDIAN)

            fun drainEncoder(initialTimeoutUs: Long): Boolean {
                var didWork = false
                var waitUs = initialTimeoutUs
                while (true) {
                    val outIdx = encoder.dequeueOutputBuffer(encBufferInfo, waitUs)
                    waitUs = 0L // Wait at most once; drain all remaining ready packets immediately.
                    when {
                        outIdx == MediaCodec.INFO_TRY_AGAIN_LATER -> return didWork
                        outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(!muxerStarted) { "Muxer format changed twice" }
                            muxerTrackIndex = muxer.addTrack(encoder.outputFormat)
                            muxer.start()
                            muxerStarted = true
                            didWork = true
                        }
                        outIdx >= 0 -> {
                            didWork = true
                            val outBuf = encoder.getOutputBuffer(outIdx)
                            if (encBufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                                encBufferInfo.size = 0
                            }
                            if (encBufferInfo.size > 0 && muxerStarted && outBuf != null) {
                                val safePts = maxOf(lastPtsUs, encBufferInfo.presentationTimeUs)
                                encBufferInfo.presentationTimeUs = safePts
                                lastPtsUs = safePts
                                outBuf.position(encBufferInfo.offset)
                                outBuf.limit(encBufferInfo.offset + encBufferInfo.size)
                                muxer.writeSampleData(muxerTrackIndex, outBuf, encBufferInfo)
                            }
                            encoder.releaseOutputBuffer(outIdx, false)
                            if (encBufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                                encoderDone = true
                                return true
                            }
                        }
                        else -> return didWork
                    }
                }
            }

            fun feedPcmBufferToEncoder(src: ByteBuffer, ptsUs: Long, isEos: Boolean) {
                val origStart = src.position()
                val origLimit = src.limit()
                var sentEosFlag = false
                try {
                    while (src.hasRemaining() || (isEos && !sentEosFlag)) {
                        val encInIdx = encoder.dequeueInputBuffer(0L)
                        if (encInIdx < 0) {
                            if (!drainEncoder(0L)) {
                                drainEncoder(WAIT_TIMEOUT_US)
                            }
                            continue
                        }
                        val encInBuf = encoder.getInputBuffer(encInIdx)!!
                        encInBuf.clear()
                        val beforePos = src.position()
                        val chunkLen = minOf(encInBuf.remaining(), src.remaining())
                        if (chunkLen > 0) {
                            src.limit(beforePos + chunkLen)
                            encInBuf.put(src)
                            src.limit(origLimit)
                        } else if (src.hasRemaining()) {
                            encoder.queueInputBuffer(encInIdx, 0, 0, ptsUs, 0)
                            if (!drainEncoder(0L)) drainEncoder(WAIT_TIMEOUT_US)
                            continue
                        }
                        val sendEos = isEos && !src.hasRemaining()
                        val chunkPts = ptsUs + ((beforePos - origStart) / (channelCount * 2L)) * 1_000_000L / sampleRate
                        encoder.queueInputBuffer(
                            encInIdx,
                            0,
                            chunkLen,
                            chunkPts,
                            if (sendEos) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0,
                        )
                        if (sendEos) {
                            sentEosFlag = true
                            encoderInputDone = true
                            return
                        }
                    }
                } finally {
                    src.limit(origLimit)
                }
            }

            val emptyBuffer = ByteBuffer.allocateDirect(0)

            while (!encoderDone) {
                var didWork = false
                if (isRawPcm && !encoderInputDone) {
                    didWork = true
                    rawReadBuffer.clear()
                    val sampleSize = extractor.readSampleData(rawReadBuffer, 0)
                    if (sampleSize < 0) {
                        val ptsUs = (totalBytesRead / bytesPerFrame.coerceAtLeast(1)) * 1_000_000L / sampleRate
                        emptyBuffer.clear()
                        feedPcmBufferToEncoder(emptyBuffer, ptsUs, isEos = true)
                    } else {
                        val ptsUs = (totalBytesRead / bytesPerFrame.coerceAtLeast(1)) * 1_000_000L / sampleRate
                        rawReadBuffer.limit(sampleSize)
                        val pcmBuf = if (pcmEncoding == AudioFormat.ENCODING_PCM_16BIT && sourceChannels == channelCount) {
                            rawReadBuffer
                        } else {
                            ByteBuffer.wrap(normalizeToPcm16(rawReadBuffer, pcmEncoding, sourceChannels, channelCount))
                        }
                        totalBytesRead += sampleSize
                        feedPcmBufferToEncoder(pcmBuf, ptsUs, isEos = false)
                        extractor.advance()
                    }
                } else if (!isRawPcm) {
                    // Saturate decoder input queue before draining output.
                    while (!extractorDone) {
                        val decInIdx = decoder!!.dequeueInputBuffer(0L)
                        if (decInIdx < 0) break
                        didWork = true
                        val decInBuf = decoder.getInputBuffer(decInIdx)!!
                        val sampleSize = extractor.readSampleData(decInBuf, 0)
                        if (sampleSize < 0) {
                            decoder.queueInputBuffer(
                                decInIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            extractorDone = true
                        } else {
                            decoder.queueInputBuffer(
                                decInIdx, 0, sampleSize, extractor.sampleTime.coerceAtLeast(0L), 0,
                            )
                            extractor.advance()
                        }
                    }

                    // Drain up to 16 ready decoder outputs directly into encoder (zero ByteArray copy).
                    var decDrained = 0
                    while (!decoderDone && decDrained < 16) {
                        val decOutIdx = decoder!!.dequeueOutputBuffer(decBufferInfo, 0L)
                        if (decOutIdx >= 0) {
                            didWork = true
                            decDrained++
                            val decOutBuf = decoder.getOutputBuffer(decOutIdx)
                            val eos = decBufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            if (decBufferInfo.size > 0 && decOutBuf != null) {
                                decOutBuf.position(decBufferInfo.offset)
                                decOutBuf.limit(decBufferInfo.offset + decBufferInfo.size)
                                feedPcmBufferToEncoder(decOutBuf, decBufferInfo.presentationTimeUs, isEos = eos)
                            } else if (eos) {
                                emptyBuffer.clear()
                                feedPcmBufferToEncoder(emptyBuffer, decBufferInfo.presentationTimeUs, isEos = true)
                            }
                            decoder.releaseOutputBuffer(decOutIdx, false)
                            if (eos) decoderDone = true
                        } else if (decOutIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                            didWork = true
                        } else {
                            break
                        }
                    }
                }

                if (drainEncoder(0L)) {
                    didWork = true
                }
                if (!didWork) {
                    // Nothing ready on either codec; wait briefly so we don't busy-spin CPU.
                    drainEncoder(WAIT_TIMEOUT_US)
                }
            }

            if (!muxerStarted) {
                throw IllegalStateException("Audio conversion produced no encoded frames for $inputPath")
            }
            muxer.stop()
            muxerStarted = false
            if (!outputFile.exists() || outputFile.length() == 0L) {
                throw IllegalStateException("Audio conversion produced an empty output file for $inputPath")
            }
            return outputPath
        } finally {
            try { extractor.release() } catch (_: Exception) {}
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try {
                if (muxerStarted) muxer?.stop()
                muxer?.release()
            } catch (_: Exception) {}
        }
    }

    /** Normalizes 8/16/24/32-bit or float PCM into little-endian 16-bit PCM (mono/stereo). */
    private fun normalizeToPcm16(
        src: ByteBuffer,
        pcmEncoding: Int,
        srcChannels: Int,
        dstChannels: Int,
    ): ByteArray {
        val len = src.remaining()
        if (pcmEncoding == AudioFormat.ENCODING_PCM_16BIT && srcChannels == dstChannels) {
            val out = ByteArray(len)
            src.get(out)
            return out
        }

        val bytesPerSample = when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_8BIT -> 1
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 3
            AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 4
            else -> 2
        }
        val frameCount = len / (srcChannels * bytesPerSample).coerceAtLeast(1)
        val out = ByteBuffer.allocate(frameCount * dstChannels * 2).order(ByteOrder.LITTLE_ENDIAN)

        for (f in 0 until frameCount) {
            for (ch in 0 until dstChannels) {
                val srcCh = ch.coerceAtMost(srcChannels - 1)
                val pos = (f * srcChannels + srcCh) * bytesPerSample
                val sample: Short = when (pcmEncoding) {
                    AudioFormat.ENCODING_PCM_8BIT -> {
                        val u = src.get(pos).toInt() and 0xFF
                        ((u - 128) shl 8).toShort()
                    }
                    AudioFormat.ENCODING_PCM_24BIT_PACKED -> {
                        val b1 = src.get(pos + 1).toInt() and 0xFF
                        val b2 = src.get(pos + 2).toInt()
                        ((b2 shl 8) or b1).toShort()
                    }
                    AudioFormat.ENCODING_PCM_32BIT -> {
                        (src.getInt(pos) shr 16).toShort()
                    }
                    AudioFormat.ENCODING_PCM_FLOAT -> {
                        val fl = src.getFloat(pos).coerceIn(-1f, 1f)
                        (fl * 32767f).toInt().toShort()
                    }
                    else -> src.getShort(pos)
                }
                out.putShort(sample)
            }
        }
        return out.array()
    }
}
