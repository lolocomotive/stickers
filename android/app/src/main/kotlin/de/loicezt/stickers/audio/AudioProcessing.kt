package de.loicezt.stickers.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** Processing of mono samples between -1 and 1. */
object AudioProcessing {
    /** Loudness of the sounds in the sample app of WhatsApp, in LUFS. */
    private const val TARGET_LOUDNESS = -16.0

    /** More would mostly amplify the noise of sounds that are almost silent. */
    private const val MAX_GAIN_DB = 24.0

    /** How far above [MAX_PEAK] the loudest parts may get before they are limited, which is audible if it's too much. */
    private const val MAX_LIMITING_DB = 8.0

    /** -1 dB, as encoding can make peaks higher. */
    private const val MAX_PEAK = 0.891f

    /**
     * Changes the speed without changing the pitch, by overlapping parts of the sound (WSOLA).
     *
     * Each part is moved a bit to where it continues the previous one best.
     */
    fun changeSpeed(input: FloatArray, sampleRate: Int, speed: Double): FloatArray {
        if (speed == 1.0 || input.isEmpty()) return input
        val hop = sampleRate * 15 / 1000
        val window = hop * 2
        val search = sampleRate * 12 / 1000
        val fade = FloatArray(window) { (.5 - .5 * cos(2 * PI * it / window)).toFloat() }
        // So that parts can start before and end after the sound.
        val padding = window + search
        val padded = FloatArray(input.size + 2 * padding).also { input.copyInto(it, padding) }
        val output = FloatArray((input.size / speed).roundToInt())

        var position = padding
        for (part in 0..output.size / hop) {
            if (part > 0) {
                val target = min(padding + (part * hop * speed).roundToInt(), padding + input.size)
                val next = min(position + hop, padding + input.size)
                position = bestMatch(padded, next, target, search, hop)
            }
            val start = part * hop
            for (i in 0 until min(window, output.size - start)) {
                // The first part has no previous one to overlap with.
                val weight = if (part == 0 && i < hop) 1f else fade[i]
                output[start + i] += padded[position + i] * weight
            }
        }
        return output
    }

    /** The position within [search] of [target] where [length] samples are the most similar to those at [reference]. */
    private fun bestMatch(samples: FloatArray, reference: Int, target: Int, search: Int, length: Int): Int {
        var best = target
        var bestScore = Float.NEGATIVE_INFINITY
        // Skipping samples is enough to align the waves, and much faster.
        for (candidate in target - search..target + search step 2) {
            var product = 0f
            var energy = 1e-6f
            for (i in 0 until length step 4) {
                val sample = samples[candidate + i]
                product += sample * samples[reference + i]
                energy += sample * sample
            }
            val score = product / sqrt(energy)
            if (score > bestScore) {
                bestScore = score
                best = candidate
            }
        }
        return best
    }

    /** Converts between sample rates with a windowed sinc filter. */
    fun resample(input: FloatArray, from: Int, to: Int): FloatArray {
        if (from == to) return input
        val crossings = 16
        val resolution = 512
        val kernel = FloatArray(crossings * resolution + 2) {
            val x = it.toDouble() / resolution
            when {
                it == 0 -> 1f
                x >= crossings -> 0f
                else -> (sin(PI * x) / (PI * x) * (.5 + .5 * cos(PI * x / crossings))).toFloat()
            }
        }
        val step = from.toDouble() / to
        // Removes the frequencies the lower rate can't represent.
        val cutoff = min(1.0, to.toDouble() / from)
        val reach = crossings / cutoff
        return FloatArray((input.size.toLong() * to / from).toInt()) {
            val center = it * step
            var sum = 0f
            for (i in max(0, ceil(center - reach).toInt())..min(input.size - 1, floor(center + reach).toInt())) {
                sum += input[i] * kernel[(abs(i - center) * cutoff * resolution).roundToInt()]
            }
            (sum * cutoff).toFloat()
        }
    }

    /** Gives [samples], at 48 kHz, the same loudness as other stickers, without clipping. */
    fun normalize(samples: FloatArray) {
        val loudness = loudness(samples) ?: return
        var peak = 0f
        for (sample in samples) peak = max(peak, abs(sample))
        val gain = min(
            10.0.pow(min(TARGET_LOUDNESS - loudness, MAX_GAIN_DB) / 20),
            MAX_PEAK / peak * 10.0.pow(MAX_LIMITING_DB / 20)
        ).toFloat()
        for (i in samples.indices) samples[i] *= gain
        if (peak * gain > MAX_PEAK) limit(samples)
    }

    /** Turns the volume down smoothly around the peaks above [MAX_PEAK]. */
    private fun limit(samples: FloatArray) {
        val block = 240
        val count = samples.size / block + 1
        // The gain at the start of each block, which is interpolated in between.
        val gains = FloatArray(count + 1) { 1f }
        for (b in 0 until count) {
            var peak = MAX_PEAK
            for (i in b * block until min((b + 1) * block, samples.size)) peak = max(peak, abs(samples[i]))
            val allowed = MAX_PEAK / peak
            gains[b] = min(gains[b], allowed)
            gains[b + 1] = min(gains[b + 1], allowed)
        }
        // Recovers slowly, and starts going down before the peak.
        for (b in 1..count) gains[b] = min(gains[b], gains[b - 1] * 1.04f)
        for (b in count - 1 downTo 0) gains[b] = min(gains[b], gains[b + 1] * 1.4f)
        for (i in samples.indices) {
            val b = i / block
            val t = (i % block) / block.toFloat()
            samples[i] *= gains[b] + (gains[b + 1] - gains[b]) * t
        }
    }

    /** The integrated loudness of [samples], at 48 kHz, in LUFS (ITU-R BS.1770). Null if they are silent. */
    fun loudness(samples: FloatArray): Double? {
        if (samples.isEmpty()) return null
        // Energy of each 100 ms after the filters matching how loud frequencies are perceived.
        val step = 4800
        val energies = DoubleArray((samples.size + step - 1) / step)
        val shelf = Biquad(1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585)
        val highPass = Biquad(1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621)
        for (i in samples.indices) {
            val value = highPass.process(shelf.process(samples[i].toDouble()))
            energies[i / step] += value * value
        }
        fun toLoudness(power: Double) = -0.691 + 10 * log10(power)

        // Overlapping blocks of 400 ms, or the whole sound if it's shorter. Silence is ignored.
        val blocks = if (samples.size < 4 * step) {
            listOf(energies.sum() / samples.size)
        } else {
            (0..samples.size / step - 4).map { b -> (0..3).sumOf { energies[b + it] } / (4 * step) }
        }.filter { it > 0 && toLoudness(it) > -70 }
        if (blocks.isEmpty()) return null
        // So are the parts that are much quieter than the others.
        val threshold = toLoudness(blocks.average()) - 10
        return toLoudness(blocks.filter { toLoudness(it) > threshold }.average())
    }

    private class Biquad(
        private val b0: Double,
        private val b1: Double,
        private val b2: Double,
        private val a1: Double,
        private val a2: Double
    ) {
        private var z1 = 0.0
        private var z2 = 0.0

        fun process(x: Double): Double {
            val y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    /** Fades the first [fadeIn] and the last [fadeOut] samples, so that cutting them doesn't click. */
    fun fadeEdges(samples: FloatArray, fadeIn: Int, fadeOut: Int) {
        for (i in 0 until min(fadeIn, samples.size)) samples[i] *= i / fadeIn.toFloat()
        for (i in 0 until min(fadeOut, samples.size)) samples[samples.size - 1 - i] *= i / fadeOut.toFloat()
    }
}
