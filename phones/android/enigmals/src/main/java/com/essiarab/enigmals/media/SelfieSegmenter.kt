package com.essiarab.enigmals.media

import android.content.Context
import com.essiarab.enigmals.R
import com.google.ai.edge.litert.CompiledModel
import com.google.ai.edge.litert.TensorBuffer
import java.io.File
import java.nio.ByteBuffer

/**
 * The selfie segmentation model the website's blur uses (MediaPipe's `selfie_segmenter.tflite`,
 * client `mediapipe/`, the same bytes in res/raw), run by Google's LiteRT on the phone's CPU: one
 * confidence mask, how likely each place of the picture is the person. Everything is in the app: no
 * download and nothing of Google Play services, so it runs on a phone without them too.
 *
 * Made and used on one thread (the blur's model thread). Not thread-safe.
 */
class SelfieSegmenter private constructor(private val model: CompiledModel) {
    private val inputs: List<TensorBuffer> = model.createInputBuffers()
    private val outputs: List<TensorBuffer> = model.createOutputBuffers()

    /** The model's picture: [width] x [height], RGB. */
    val width: Int
    val height: Int
    private val pixels: FloatArray

    init {
        // A square RGB picture, [1, side, side, 3]: the web's model is 256 x 256
        val side = SegmenterMath.side(inputs[0].readFloat().size)
        width = side
        height = side
        pixels = FloatArray(width * height * 3)
    }

    /**
     * The mask of a picture given as RGBA bytes, [width] x [height], its rows bottom-up as OpenGL
     * reads them (glReadPixels). Returns one value 0…1 per place, rows bottom-up too.
     */
    fun segment(rgba: ByteBuffer): FloatArray {
        SegmenterMath.toModelInput(rgba, width, height, pixels)
        inputs[0].writeFloat(pixels)
        model.run(inputs, outputs)
        return SegmenterMath.flipRows(outputs[0].readFloat(), width, height)
    }

    fun close() {
        inputs.forEach { it.close() }
        outputs.forEach { it.close() }
        model.close()
    }

    companion object {
        private const val FILE = "selfie_segmenter.tflite"

        /** Loads the model (LiteRT reads it from a file: res/raw is copied once to the app's own storage). */
        fun create(context: Context): SelfieSegmenter {
            val file = File(context.noBackupFilesDir, FILE)
            val bytes = context.resources.openRawResource(R.raw.enigmals_selfie_segmenter).use { it.readBytes() }
            if (!file.exists() || file.length() != bytes.size.toLong()) file.writeBytes(bytes)
            return SelfieSegmenter(CompiledModel.create(file.absolutePath, CompiledModel.Options.CPU))
        }
    }
}

/** The model's input and output arithmetic, apart for the JVM tests. */
object SegmenterMath {
    /**
     * RGBA bytes with their rows bottom-up (OpenGL's order) into the model's RGB floats 0…1 with
     * their rows top-down (an image's order).
     */
    fun toModelInput(rgba: ByteBuffer, width: Int, height: Int, out: FloatArray) {
        var o = 0
        for (row in height - 1 downTo 0) {
            var i = row * width * 4
            for (x in 0 until width) {
                out[o++] = (rgba.get(i).toInt() and 0xff) / 255f
                out[o++] = (rgba.get(i + 1).toInt() and 0xff) / 255f
                out[o++] = (rgba.get(i + 2).toInt() and 0xff) / 255f
                i += 4
            }
        }
    }

    /** The side of a square RGB input of [floats] values. */
    fun side(floats: Int): Int = Math.round(Math.sqrt(floats / 3.0)).toInt()

    /** The model's mask, rows top-down, turned bottom-up for an OpenGL texture. */
    fun flipRows(mask: FloatArray, width: Int, height: Int): FloatArray {
        val out = FloatArray(width * height)
        for (row in 0 until height) System.arraycopy(mask, row * width, out, (height - 1 - row) * width, width)
        return out
    }
}
