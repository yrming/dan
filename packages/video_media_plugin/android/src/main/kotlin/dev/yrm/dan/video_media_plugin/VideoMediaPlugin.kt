package dev.yrm.dan.video_media_plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class VideoMediaPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
  private var applicationContext: Context? = null
  private var channel: MethodChannel? = null
  private var mediaExecutor: ExecutorService? = null
  private var thumbnailExecutor: ExecutorService? = null
  private val thumbnailGeneration = AtomicLong(0)
  private val mainHandler = Handler(Looper.getMainLooper())
  @Volatile private var disposed = false

  override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    disposed = false
    applicationContext = binding.applicationContext
    mediaExecutor = Executors.newSingleThreadExecutor()
    thumbnailExecutor = Executors.newSingleThreadExecutor()
    val methodChannel = MethodChannel(binding.binaryMessenger, "dev.yrm.dan/video_media")
    methodChannel.setMethodCallHandler(this)
    channel = methodChannel
  }

  override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
    disposed = true
    thumbnailGeneration.incrementAndGet()
    channel?.setMethodCallHandler(null)
    channel = null
    mediaExecutor?.shutdown()
    mediaExecutor = null
    thumbnailExecutor?.shutdown()
    thumbnailExecutor = null
    applicationContext = null
  }

  private fun postSuccess(result: MethodChannel.Result, payload: Any?) {
    if (disposed) {
      cleanupOrphanedFramesFile(payload)
      return
    }
    mainHandler.post {
      if (!disposed) {
        result.success(payload)
      } else {
        cleanupOrphanedFramesFile(payload)
      }
    }
  }

  private fun cleanupOrphanedFramesFile(payload: Any?) {
    val map = payload as? Map<*, *> ?: return
    val path = map["framesFilePath"] as? String ?: return
    runCatching { File(path).delete() }
  }

  private fun postError(result: MethodChannel.Result, code: String, message: String?) {
    mainHandler.post {
      if (!disposed) result.error(code, message, null)
    }
  }

  private fun submit(
    executorService: ExecutorService?,
    result: MethodChannel.Result,
    errorCode: String,
    work: () -> Any?,
  ) {
    if (disposed || executorService == null || executorService.isShutdown) {
      result.error("disposed", "Video media handler has been disposed.", null)
      return
    }
    try {
      executorService.execute {
        if (disposed) return@execute
        try {
          val payload = work()
          postSuccess(result, payload)
        } catch (e: Throwable) {
          postError(result, errorCode, e.message)
        }
      }
    } catch (_: RejectedExecutionException) {
      result.error("disposed", "Video media handler has been disposed.", null)
    }
  }

  override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
    when (call.method) {
      "getMetadata" -> {
        val path = call.argument<String>("path")
        if (path == null) {
          result.error("invalid_args", "Missing video path.", null)
          return
        }
        submit(mediaExecutor, result, "metadata_error") { readMetadata(path) }
      }

      "extractThumbnails" -> {
        val path = call.argument<String>("path")
        val timestamps = call.argument<List<Number>>("timestampsMs")?.map { it.toInt() }
        val maxHeight = call.argument<Number>("maxHeight")?.toInt()
        if (path == null || timestamps == null || maxHeight == null) {
          result.error("invalid_args", "Invalid thumbnail arguments.", null)
          return
        }
        val generation = thumbnailGeneration.incrementAndGet()
        submit(thumbnailExecutor, result, "thumbnail_error") {
          extractThumbnails(path, timestamps, maxHeight, generation)
        }
      }

      "extractRgbFrames" -> {
        val path = call.argument<String>("path")
        val startMs = call.argument<Number>("startMs")?.toInt()
        val endMs = call.argument<Number>("endMs")?.toInt()
        val fps = call.argument<Number>("fps")?.toInt()
        val maxDimension = call.argument<Number>("maxDimension")?.toInt()
        if (path == null || startMs == null || endMs == null || fps == null || maxDimension == null) {
          result.error("invalid_args", "Invalid frame extraction arguments.", null)
          return
        }
        val context = applicationContext
        if (context == null) {
          result.error("disposed", "Video media handler is not attached.", null)
          return
        }
        submit(mediaExecutor, result, "frame_error") {
          extractRgbFrames(context, path, startMs, endMs, fps, maxDimension)
        }
      }

      else -> result.notImplemented()
    }
  }

  private fun readMetadata(path: String): Map<String, Any?> {
    val retriever = MediaMetadataRetriever()
    try {
      retriever.setDataSource(path)
      val durationMs =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toIntOrNull() ?: 0
      val rawW =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
      val rawH =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
      val rotation =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
      val frameRate = resolveFrameRate(retriever, path, durationMs)

      val swap = rotation == 90 || rotation == 270
      val width = if (swap) rawH else rawW
      val height = if (swap) rawW else rawH
      if (durationMs <= 0 || width <= 0 || height <= 0) {
        throw IllegalStateException("Invalid video metadata.")
      }

      val payload = mutableMapOf<String, Any?>(
        "durationMs" to durationMs,
        "width" to width,
        "height" to height,
      )
      if (frameRate != null && frameRate.isFinite() && frameRate > 0) {
        payload["frameRate"] = frameRate
      }
      return payload
    } finally {
      retriever.release()
    }
  }

  private fun resolveFrameRate(
    retriever: MediaMetadataRetriever,
    path: String,
    durationMs: Int,
  ): Double? {
    val captureFps = retriever
      .extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)
      ?.toDoubleOrNull()
    if (captureFps != null && captureFps.isFinite() && captureFps > 0) return captureFps

    val extractor = MediaExtractor()
    try {
      extractor.setDataSource(path)
      for (i in 0 until extractor.trackCount) {
        val format = extractor.getTrackFormat(i)
        val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
        if (!mime.startsWith("video/")) continue
        if (format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
          val trackFps = runCatching { format.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble() }
            .getOrElse {
              runCatching { format.getFloat(MediaFormat.KEY_FRAME_RATE).toDouble() }.getOrNull()
            }
          if (trackFps != null && trackFps.isFinite() && trackFps > 0) return trackFps
        }
        break
      }
    } catch (_: Throwable) {
      // Fall through to frame-count heuristic below.
    } finally {
      runCatching { extractor.release() }
    }

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && durationMs > 0) {
      val frameCount = retriever
        .extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
        ?.toDoubleOrNull()
      if (frameCount != null && frameCount > 0) {
        val estimated = frameCount / (durationMs / 1000.0)
        if (estimated.isFinite() && estimated > 0) return estimated
      }
    }
    return null
  }

  private fun extractThumbnails(
    path: String,
    timestampsMs: List<Int>,
    maxHeight: Int,
    generation: Long,
  ): List<Map<String, Any>> {
    val retriever = MediaMetadataRetriever()
    try {
      retriever.setDataSource(path)
      val rawW =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
      val rawH =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
      val rotation =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
      val swap = rotation == 90 || rotation == 270
      val displayW = if (swap) rawH else rawW
      val displayH = if (swap) rawW else rawH

      val targetH = max(24, maxHeight)
      val targetW = if (displayW > 0 && displayH > 0) {
        max(24, (targetH.toDouble() * displayW / displayH).roundToInt())
      } else {
        targetH * 2
      }

      val results = ArrayList<Map<String, Any>>(timestampsMs.size)
      for (ts in timestampsMs) {
        if (disposed || thumbnailGeneration.get() != generation) break
        val timeUs = max(0, ts).toLong() * 1000L
        val bitmap = decodeScaledFrame(
          retriever = retriever,
          timeUs = timeUs,
          option = MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
          dstW = targetW,
          dstH = targetH,
        ) ?: continue
        try {
          val stream = ByteArrayOutputStream()
          bitmap.compress(Bitmap.CompressFormat.JPEG, 85, stream)
          results.add(
            mapOf(
              "timestampMs" to ts,
              "bytes" to stream.toByteArray(),
            ),
          )
        } finally {
          bitmap.recycle()
        }
      }
      return results
    } finally {
      retriever.release()
    }
  }

  private fun extractRgbFrames(
    context: Context,
    path: String,
    startMs: Int,
    endMs: Int,
    fps: Int,
    maxDimension: Int,
  ): Map<String, Any> {
    val retriever = MediaMetadataRetriever()
    val outputFile = File(context.cacheDir, "dan_video_rgb_${UUID.randomUUID()}.rgb")
    var succeeded = false
    try {
      retriever.setDataSource(path)
      val rawDurationMs =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toIntOrNull()
      val durationTotalMs = if (rawDurationMs != null && rawDurationMs > 0) rawDurationMs else endMs
      val rawW =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
      val rawH =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
      val rotation =
        retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
      val swap = rotation == 90 || rotation == 270
      val displayW = if (swap) rawH else rawW
      val displayH = if (swap) rawW else rawH
      if (displayW <= 0 || displayH <= 0) {
        throw IllegalStateException("Invalid video dimensions.")
      }

      val (targetW, targetH) = scaledEvenDimensions(displayW, displayH, max(32, maxDimension))
      val durationMs = max(1, endMs - startMs)
      val safeFps = max(1, fps)
      val stepMs = 1000.0 / safeFps.toDouble()
      val frameCount = max(1, (durationMs.toDouble() / stepMs).roundToInt())
      val maxTimeMs = max(startMs, min(endMs - 1, durationTotalMs - 1))

      val canvasBitmap = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
      val canvas = Canvas(canvasBitmap)
      val paint = Paint(Paint.FILTER_BITMAP_FLAG)
      val dstRect = Rect(0, 0, targetW, targetH)
      val pixels = IntArray(targetW * targetH)
      val rgbBuffer = ByteArray(targetW * targetH * 3)
      val extractedTimestamps = ArrayList<Int>(frameCount)

      try {
        BufferedOutputStream(FileOutputStream(outputFile)).use { out ->
          for (i in 0 until frameCount) {
            if (disposed) {
              throw IllegalStateException("Video media handler disposed during frame extraction.")
            }
            val requestedMs = min(maxTimeMs, startMs + (i * stepMs).roundToInt())
            val timeUs = max(0, requestedMs).toLong() * 1000L
            val decoded = decodeScaledFrame(
              retriever = retriever,
              timeUs = timeUs,
              option = MediaMetadataRetriever.OPTION_CLOSEST,
              dstW = targetW,
              dstH = targetH,
            ) ?: decodeScaledFrame(
              retriever = retriever,
              timeUs = timeUs,
              option = MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
              dstW = targetW,
              dstH = targetH,
            ) ?: continue

            try {
              canvasBitmap.eraseColor(Color.BLACK)
              canvas.drawBitmap(decoded, null, dstRect, paint)
            } finally {
              decoded.recycle()
            }

            canvasBitmap.getPixels(pixels, 0, targetW, 0, 0, targetW, targetH)
            var dstIdx = 0
            for (pixel in pixels) {
              rgbBuffer[dstIdx++] = ((pixel shr 16) and 0xFF).toByte()
              rgbBuffer[dstIdx++] = ((pixel shr 8) and 0xFF).toByte()
              rgbBuffer[dstIdx++] = (pixel and 0xFF).toByte()
            }
            out.write(rgbBuffer)
            extractedTimestamps.add(requestedMs)
          }
          out.flush()
        }
      } finally {
        canvasBitmap.recycle()
      }

      if (extractedTimestamps.isEmpty()) {
        throw IllegalStateException("No frames could be extracted from video.")
      }

      succeeded = true
      return mapOf(
        "width" to targetW,
        "height" to targetH,
        "timestampsMs" to extractedTimestamps,
        "framesFilePath" to outputFile.absolutePath,
      )
    } finally {
      retriever.release()
      if (!succeeded && outputFile.exists()) {
        outputFile.delete()
      }
    }
  }

  private fun decodeScaledFrame(
    retriever: MediaMetadataRetriever,
    timeUs: Long,
    option: Int,
    dstW: Int,
    dstH: Int,
  ): Bitmap? {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
      retriever.getScaledFrameAtTime(timeUs, option, dstW, dstH)
    } else {
      val raw = retriever.getFrameAtTime(timeUs, option) ?: return null
      if (raw.width == dstW && raw.height == dstH) {
        raw
      } else {
        val scaled = Bitmap.createScaledBitmap(raw, dstW, dstH, true)
        if (scaled != raw) raw.recycle()
        scaled
      }
    }
  }

  private fun scaledEvenDimensions(width: Int, height: Int, maxDimension: Int): Pair<Int, Int> {
    val longest = max(width, height)
    val scale = if (longest > maxDimension) maxDimension.toDouble() / longest.toDouble() else 1.0
    var w = max(2, (width * scale).roundToInt())
    var h = max(2, (height * scale).roundToInt())
    if (w > 2 && w % 2 != 0) w -= 1
    if (h > 2 && h % 2 != 0) h -= 1
    return Pair(w, h)
  }
}
