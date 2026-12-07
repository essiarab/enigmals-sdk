package com.essiarab.enigmals.media

import android.content.Context
import android.graphics.Matrix
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import org.webrtc.GlShader
import org.webrtc.GlUtil
import org.webrtc.RendererCommon
import org.webrtc.TextureBufferImpl
import org.webrtc.VideoFrame
import org.webrtc.VideoProcessor
import org.webrtc.VideoSink
import org.webrtc.YuvConverter
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.atomic.AtomicReference

/**
 * The background blur of a call's camera (app-shell-calls.md 9.4): a step between the camera and the
 * call's video source (`VideoSource.setVideoProcessor`), off by default. Each camera frame (an OpenGL
 * texture, on the camera's own GL thread) is drawn three ways on the GPU: small and blurred twice
 * (the background), and whole (the person), mixed by the selfie model's mask in a shader. The mask
 * is made 12 to 15 times a second on a thread of its own (SelfieSegmenter, LiteRT on the CPU) from a
 * 256 x 256 copy of the frame turned upright, and reused in between. Until the first mask, and for
 * good on a phone too slow for 15 masks a second (BlurPacer), the whole frame is blurred: the
 * background is never sent sharp while the blur is on. A frame that is not a texture (no camera does
 * that today) is blurred whole by scaling it down and up.
 *
 * The engine owns it: [enabled] follows `setBlur`, [onWholeFrame] tells it once that the phone blurs
 * the whole frame ("Background blur isn't available on this device, so your whole picture is
 * blurred."), [release] when the camera stops for good.
 */
class BlurProcessor(context: Context) : VideoProcessor {
    private val app = context.applicationContext

    @Volatile
    var enabled = false

    /** Told once, on the model's thread, when the whole frame is blurred for the rest of the call. */
    @Volatile
    var onWholeFrame: (() -> Unit)? = null

    @Volatile
    private var sink: VideoSink? = null
    private val pacer = BlurPacer()
    private val mask = AtomicReference<FloatArray?>(null)
    private var gl: BlurGl? = null
    private var modelThread: HandlerThread? = null
    private var modelHandler: Handler? = null
    private var segmenter: SelfieSegmenter? = null

    override fun setSink(sink: VideoSink?) {
        this.sink = sink
    }

    override fun onCapturerStarted(success: Boolean) = Unit

    override fun onCapturerStopped() = Unit

    override fun onFrameCaptured(frame: VideoFrame) {
        val out = sink ?: return
        if (!enabled) {
            out.onFrame(frame)
            return
        }
        val buffer = frame.buffer
        if (buffer !is VideoFrame.TextureBuffer) {
            val blurred = BlurGeometry.softSize(buffer.width, buffer.height).let { (w, h) ->
                buffer.cropAndScale(0, 0, buffer.width, buffer.height, w, h)
            }
            val back = blurred.cropAndScale(0, 0, blurred.width, blurred.height, buffer.width, buffer.height)
            blurred.release()
            val outFrame = VideoFrame(back, frame.rotation, frame.timestampNs)
            out.onFrame(outFrame)
            outFrame.release()
            return
        }
        val renderer = gl ?: BlurGl(Handler(Looper.myLooper()!!)).also { gl = it }
        val now = SystemClock.elapsedRealtime()
        val ask = synchronized(pacer) { pacer.shouldAsk(now) }
        if (ask) {
            val pixels = renderer.modelInput(buffer, frame.rotation, SEGMENT_SIDE)
            modelHandler().post { segment(pixels) }
        }
        val whole = synchronized(pacer) { pacer.wholeFrame }
        val result = renderer.blur(buffer, frame.rotation, if (whole) null else mask.getAndSet(null), whole)
        val outFrame = VideoFrame(result, frame.rotation, frame.timestampNs)
        out.onFrame(outFrame)
        outFrame.release()
    }

    private fun modelHandler(): Handler = modelHandler ?: HandlerThread("enigmals-blur-model").let { thread ->
        thread.start()
        modelThread = thread
        Handler(thread.looper).also { modelHandler = it }
    }

    /** On the model's thread: one mask. */
    private fun segment(pixels: ByteBuffer) {
        val started = SystemClock.elapsedRealtime()
        val result = try {
            val model = segmenter ?: SelfieSegmenter.create(app).also { segmenter = it }
            model.segment(pixels)
        } catch (failure: Exception) {
            // LiteRT could not load or run the model on this phone: the whole frame, as the web does
            synchronized(pacer) { pacer.failed() }
            onWholeFrame?.invoke()
            return
        }
        mask.set(result)
        val slow = synchronized(pacer) { pacer.done(SystemClock.elapsedRealtime() - started) }
        if (slow) onWholeFrame?.invoke()
    }

    /** Lets the GL objects, the model and its thread go (the camera stopped for good). */
    fun release() {
        gl?.let { renderer -> renderer.handler.post { renderer.release() } }
        gl = null
        modelHandler?.post {
            segmenter?.close()
            segmenter = null
        }
        modelThread?.quitSafely()
        modelThread = null
        modelHandler = null
    }

    private companion object {
        /** The model's picture (the web's selfie_segmenter: 256 x 256). */
        const val SEGMENT_SIDE = 256
    }
}

/** The blur's geometry, apart for the JVM tests. */
object BlurGeometry {
    /** The blurred copy is drawn this many times smaller each way. */
    const val SHRINK = 4

    /**
     * The place in the camera's buffer (OpenGL's texture space, 0…1, origin bottom-left) of a place
     * in the upright picture, for a frame that turns [rotation] degrees clockwise to stand upright.
     * As `[a, b, c, d, e, f]`: buffer = (a·x + b·y + e, c·x + d·y + f).
     */
    fun bufferFromUpright(rotation: Int): FloatArray = when (((rotation % 360) + 360) % 360) {
        90 -> floatArrayOf(0f, -1f, 1f, 0f, 1f, 0f)
        180 -> floatArrayOf(-1f, 0f, 0f, -1f, 1f, 1f)
        270 -> floatArrayOf(0f, 1f, -1f, 0f, 0f, 1f)
        else -> floatArrayOf(1f, 0f, 0f, 1f, 0f, 0f)
    }

    /** The upright picture's place of a place in the buffer: the inverse of [bufferFromUpright]. */
    fun uprightFromBuffer(rotation: Int): FloatArray = bufferFromUpright(360 - rotation)

    fun apply(m: FloatArray, x: Float, y: Float): Pair<Float, Float> = (m[0] * x + m[1] * y + m[4]) to (m[2] * x + m[3] * y + m[5])

    /** The small size of a frame blurred whole on the CPU (a frame that is not a texture). */
    fun softSize(width: Int, height: Int): Pair<Int, Int> = (width / 16).coerceAtLeast(2) to (height / 16).coerceAtLeast(2)

    /** The model's mask as bytes for a luminance texture. */
    fun maskBytes(mask: FloatArray, out: ByteBuffer) {
        out.clear()
        for (v in mask) out.put((v.coerceIn(0f, 1f) * 255f + 0.5f).toInt().toByte())
        out.flip()
    }
}

/** The GL half of BlurProcessor: on the camera's GL thread only, whose EGL context is current. */
private class BlurGl(val handler: Handler) {
    private val quad: FloatBuffer = GlUtil.createFloatBuffer(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
    private val uvs: FloatBuffer = GlUtil.createFloatBuffer(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f))
    private val programs = HashMap<String, GlShader>()
    private val yuv = YuvConverter()
    private val frameBuffer = IntArray(1).also { GLES20.glGenFramebuffers(1, it, 0) }[0]
    private var small = Target(0, 0)
    private var smallB = Target(0, 0)
    private var model = Target(0, 0)
    private var maskTexture = 0
    private var maskSide = 0
    private var maskBytes: ByteBuffer? = null
    private var hasMask = false
    private val free = ArrayDeque<Target>()
    private var outW = 0
    private var outH = 0

    private class Target(val width: Int, val height: Int) {
        val texture: Int = if (width == 0) 0 else GlUtil.generateTexture(GLES20.GL_TEXTURE_2D).also {
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, width, height, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, null)
        }

        fun delete() {
            if (texture != 0) GLES20.glDeleteTextures(1, intArrayOf(texture), 0)
        }
    }

    private fun program(key: String, fragment: String): GlShader = programs.getOrPut(key) { GlShader(VERTEX, fragment) }

    private fun frameProgram(type: VideoFrame.TextureBuffer.Type, body: String, key: String): GlShader =
        if (type == VideoFrame.TextureBuffer.Type.OES) program("oes-$key", OES_HEADER + body) else program("rgb-$key", RGB_HEADER + body)

    private fun into(target: Target) {
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, frameBuffer)
        GLES20.glFramebufferTexture2D(GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0, GLES20.GL_TEXTURE_2D, target.texture, 0)
        GLES20.glViewport(0, 0, target.width, target.height)
    }

    private fun draw(shader: GlShader) {
        shader.setVertexAttribArray("in_pos", 2, quad)
        shader.setVertexAttribArray("in_uv", 2, uvs)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
    }

    private fun bindFrame(shader: GlShader, buffer: VideoFrame.TextureBuffer, unit: Int) {
        val target = if (buffer.type == VideoFrame.TextureBuffer.Type.OES) GLES11Ext.GL_TEXTURE_EXTERNAL_OES else GLES20.GL_TEXTURE_2D
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0 + unit)
        GLES20.glBindTexture(target, buffer.textureId)
        GLES20.glUniform1i(shader.getUniformLocation("frame"), unit)
        GLES20.glUniformMatrix4fv(shader.getUniformLocation("tex_mat"), 1, false, RendererCommon.convertMatrixFromAndroidGraphicsMatrix(buffer.transformMatrix), 0)
    }

    private fun bind2d(shader: GlShader, name: String, texture: Int, unit: Int) {
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0 + unit)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, texture)
        GLES20.glUniform1i(shader.getUniformLocation(name), unit)
    }

    private fun place(shader: GlShader, name: String, m: FloatArray) {
        GLES20.glUniform2f(shader.getUniformLocation("${name}_x"), m[0], m[1])
        GLES20.glUniform2f(shader.getUniformLocation("${name}_y"), m[2], m[3])
        GLES20.glUniform2f(shader.getUniformLocation("${name}_o"), m[4], m[5])
    }

    /** The frame, upright, [side] x [side], read back as RGBA rows bottom-up for the model. */
    fun modelInput(buffer: VideoFrame.TextureBuffer, rotation: Int, side: Int): ByteBuffer {
        if (model.width != side) {
            model.delete()
            model = Target(side, side)
        }
        val shader = frameProgram(buffer.type, UPRIGHT_FRAGMENT, "upright")
        into(model)
        shader.useProgram()
        bindFrame(shader, buffer, 0)
        place(shader, "src", BlurGeometry.bufferFromUpright(rotation))
        draw(shader)
        val pixels = ByteBuffer.allocateDirect(side * side * 4).order(ByteOrder.nativeOrder())
        GLES20.glReadPixels(0, 0, side, side, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, pixels)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        return pixels
    }

    /** The frame with its background blurred by [newMask] (or the last one); [whole]: all of it blurred. */
    fun blur(buffer: VideoFrame.TextureBuffer, rotation: Int, newMask: FloatArray?, whole: Boolean): VideoFrame.Buffer {
        val w = buffer.width
        val h = buffer.height
        if (w != outW || h != outH) resize(w, h)
        if (newMask != null) uploadMask(newMask)

        // The background: small, then blurred across and down, twice
        val copy = frameProgram(buffer.type, COPY_FRAGMENT, "copy")
        into(small)
        copy.useProgram()
        bindFrame(copy, buffer, 0)
        draw(copy)
        val gauss = program("gauss", GAUSS_FRAGMENT)
        repeat(2) {
            for ((from, to, step) in listOf(Triple(small, smallB, floatArrayOf(1.5f / small.width, 0f)), Triple(smallB, small, floatArrayOf(0f, 1.5f / small.height)))) {
                into(to)
                gauss.useProgram()
                bind2d(gauss, "src", from.texture, 0)
                GLES20.glUniform2f(gauss.getUniformLocation("step"), step[0], step[1])
                draw(gauss)
            }
        }

        // The person sharp over it, by the mask
        val target = free.removeFirstOrNull() ?: Target(w, h)
        val mix = frameProgram(buffer.type, MIX_FRAGMENT, "mix")
        into(target)
        mix.useProgram()
        bindFrame(mix, buffer, 0)
        bind2d(mix, "blurred", small.texture, 1)
        bind2d(mix, "mask", if (hasMask) maskTexture else small.texture, 2)
        GLES20.glUniform1f(mix.getUniformLocation("use_mask"), if (hasMask && !whole) 1f else 0f)
        place(mix, "up", BlurGeometry.uprightFromBuffer(rotation))
        draw(mix)
        GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
        // Not on the bus before the GPU is done with it: the encoder reads it on another context
        GLES20.glFinish()
        return TextureBufferImpl(w, h, VideoFrame.TextureBuffer.Type.RGB, target.texture, Matrix(), handler, yuv) {
            handler.post { if (target.width == outW && target.height == outH) free.addLast(target) else target.delete() }
        }
    }

    private fun resize(w: Int, h: Int) {
        outW = w
        outH = h
        free.forEach { it.delete() }
        free.clear()
        small.delete()
        smallB.delete()
        small = Target((w / BlurGeometry.SHRINK).coerceAtLeast(1), (h / BlurGeometry.SHRINK).coerceAtLeast(1))
        smallB = Target(small.width, small.height)
    }

    private fun uploadMask(values: FloatArray) {
        val side = Math.round(Math.sqrt(values.size.toDouble())).toInt()
        if (maskTexture == 0 || side != maskSide) {
            if (maskTexture != 0) GLES20.glDeleteTextures(1, intArrayOf(maskTexture), 0)
            maskTexture = GlUtil.generateTexture(GLES20.GL_TEXTURE_2D)
            maskSide = side
            maskBytes = ByteBuffer.allocateDirect(side * side)
        }
        val bytes = maskBytes!!
        BlurGeometry.maskBytes(values, bytes)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTexture)
        GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
        GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, side, side, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, bytes)
        hasMask = true
    }

    fun release() {
        programs.values.forEach { it.release() }
        programs.clear()
        free.forEach { it.delete() }
        free.clear()
        small.delete()
        smallB.delete()
        model.delete()
        if (maskTexture != 0) GLES20.glDeleteTextures(1, intArrayOf(maskTexture), 0)
        GLES20.glDeleteFramebuffers(1, intArrayOf(frameBuffer), 0)
        yuv.release()
    }

    private companion object {
        const val VERTEX = """
attribute vec4 in_pos;
attribute vec2 in_uv;
varying vec2 uv;
void main() {
  gl_Position = in_pos;
  uv = in_uv;
}
"""
        const val OES_HEADER = """#extension GL_OES_EGL_image_external : require
precision mediump float;
uniform samplerExternalOES frame;
uniform mat4 tex_mat;
varying vec2 uv;
vec4 camera(vec2 p) { return texture2D(frame, (tex_mat * vec4(p, 0.0, 1.0)).xy); }
"""
        const val RGB_HEADER = """precision mediump float;
uniform sampler2D frame;
uniform mat4 tex_mat;
varying vec2 uv;
vec4 camera(vec2 p) { return texture2D(frame, (tex_mat * vec4(p, 0.0, 1.0)).xy); }
"""
        const val COPY_FRAGMENT = """
void main() { gl_FragColor = camera(uv); }
"""
        const val UPRIGHT_FRAGMENT = """
uniform vec2 src_x;
uniform vec2 src_y;
uniform vec2 src_o;
void main() { gl_FragColor = camera(vec2(dot(src_x, uv), dot(src_y, uv)) + src_o); }
"""
        const val GAUSS_FRAGMENT = """precision mediump float;
uniform sampler2D src;
uniform vec2 step;
varying vec2 uv;
void main() {
  vec4 c = texture2D(src, uv) * 0.2270270270;
  c += (texture2D(src, uv + step * 1.3846153846) + texture2D(src, uv - step * 1.3846153846)) * 0.3162162162;
  c += (texture2D(src, uv + step * 3.2307692308) + texture2D(src, uv - step * 3.2307692308)) * 0.0702702703;
  gl_FragColor = c;
}
"""
        const val MIX_FRAGMENT = """
uniform sampler2D blurred;
uniform sampler2D mask;
uniform float use_mask;
uniform vec2 up_x;
uniform vec2 up_y;
uniform vec2 up_o;
void main() {
  vec2 q = vec2(dot(up_x, uv), dot(up_y, uv)) + up_o;
  float person = use_mask * smoothstep(0.35, 0.75, texture2D(mask, q).r);
  gl_FragColor = mix(texture2D(blurred, uv), camera(uv), person);
}
"""
    }
}
