import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif

public final class VideoMediaPlugin: NSObject, FlutterPlugin {
  private var channel: FlutterMethodChannel?

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let messenger = registrar.messenger()
    #elseif os(macOS)
    let messenger = registrar.messenger
    #endif
    let channel = FlutterMethodChannel(
      name: "dev.yrm.dan/video_media",
      binaryMessenger: messenger
    )
    let instance = VideoMediaPlugin()
    instance.channel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    channel?.setMethodCallHandler(nil)
    channel = nil
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "getMetadata":
      guard let path = args["path"] as? String else {
        result(
          FlutterError(
            code: "invalid_args",
            message: "Missing video path.",
            details: nil
          )
        )
        return
      }
      Task(priority: .userInitiated) {
        do {
          let payload = try await Self.readMetadata(path: path)
          await MainActor.run { result(payload) }
        } catch {
          await MainActor.run {
            result(
              FlutterError(
                code: "metadata_error",
                message: error.localizedDescription,
                details: nil
              )
            )
          }
        }
      }

    case "extractThumbnails":
      guard
        let path = args["path"] as? String,
        let timestamps = args["timestampsMs"] as? [Int],
        let maxHeight = args["maxHeight"] as? Int
      else {
        result(
          FlutterError(
            code: "invalid_args",
            message: "Invalid thumbnail arguments.",
            details: nil
          )
        )
        return
      }
      Task(priority: .userInitiated) {
        do {
          let payload = try await Self.extractThumbnails(
            path: path,
            timestampsMs: timestamps,
            maxHeight: maxHeight
          )
          await MainActor.run { result(payload) }
        } catch {
          await MainActor.run {
            result(
              FlutterError(
                code: "thumbnail_error",
                message: error.localizedDescription,
                details: nil
              )
            )
          }
        }
      }

    case "extractRgbFrames":
      guard
        let path = args["path"] as? String,
        let startMs = args["startMs"] as? Int,
        let endMs = args["endMs"] as? Int,
        let fps = args["fps"] as? Int,
        let maxDimension = args["maxDimension"] as? Int
      else {
        result(
          FlutterError(
            code: "invalid_args",
            message: "Invalid frame extraction arguments.",
            details: nil
          )
        )
        return
      }
      Task(priority: .userInitiated) {
        do {
          let payload = try await Self.extractRgbFrames(
            path: path,
            startMs: startMs,
            endMs: endMs,
            fps: fps,
            maxDimension: maxDimension
          )
          await MainActor.run { result(payload) }
        } catch {
          await MainActor.run {
            result(
              FlutterError(
                code: "frame_error",
                message: error.localizedDescription,
                details: nil
              )
            )
          }
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func readMetadata(path: String) async throws -> [String: Any] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let (duration, videoTracks) = try await asset.load(.duration, .tracks)
    let seconds = CMTimeGetSeconds(duration)
    guard seconds.isFinite, seconds > 0 else {
      throw NSError(
        domain: "VideoMedia",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Invalid video duration."]
      )
    }
    guard let track = videoTracks.first(where: { $0.mediaType == .video }) else {
      throw NSError(
        domain: "VideoMedia",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "No video track found."]
      )
    }
    let (naturalSize, preferredTransform, nominalFrameRate) = try await track.load(
      .naturalSize,
      .preferredTransform,
      .nominalFrameRate
    )
    let displaySize = displaySizeFor(
      naturalSize: naturalSize,
      preferredTransform: preferredTransform
    )
    var payload: [String: Any] = [
      "durationMs": Int((seconds * 1000.0).rounded()),
      "width": Int(displaySize.width.rounded()),
      "height": Int(displaySize.height.rounded()),
    ]
    if nominalFrameRate > 0 {
      payload["frameRate"] = Double(nominalFrameRate)
    }
    return payload
  }

  private static func extractThumbnails(
    path: String,
    timestampsMs: [Int],
    maxHeight: Int
  ) async throws -> [[String: Any]] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 80, timescale: 1000)
    generator.requestedTimeToleranceAfter = CMTime(value: 80, timescale: 1000)

    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    if let track = videoTracks.first {
      let (naturalSize, preferredTransform) = try await track.load(
        .naturalSize,
        .preferredTransform
      )
      let displaySize = displaySizeFor(
        naturalSize: naturalSize,
        preferredTransform: preferredTransform
      )
      if displaySize.height > 0 && displaySize.width > 0 {
        let clampedHeight = max(24, maxHeight)
        let scaledWidth = max(
          24,
          Int((Double(clampedHeight) * Double(displaySize.width / displaySize.height)).rounded())
        )
        generator.maximumSize = CGSize(width: scaledWidth, height: clampedHeight)
      }
    } else {
      generator.maximumSize = CGSize(width: maxHeight * 2, height: maxHeight)
    }

    var results: [[String: Any]] = []
    results.reserveCapacity(timestampsMs.count)

    for ts in timestampsMs {
      try Task.checkCancellation()
      let time = CMTime(value: Int64(max(0, ts)), timescale: 1000)
      if let cgImage = try? await generator.image(at: time).image,
         let jpegData = encodeJpeg(cgImage: cgImage, quality: 0.85) {
        results.append([
          "timestampMs": ts,
          "bytes": FlutterStandardTypedData(bytes: jpegData),
        ])
      }
    }
    return results
  }

  private static func extractRgbFrames(
    path: String,
    startMs: Int,
    endMs: Int,
    fps: Int,
    maxDimension: Int
  ) async throws -> [String: Any] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let duration = try await asset.load(.duration)
    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    guard let track = videoTracks.first else {
      throw NSError(
        domain: "VideoMedia",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "No video track found."]
      )
    }
    let (naturalSize, preferredTransform) = try await track.load(
      .naturalSize,
      .preferredTransform
    )
    let displaySize = displaySizeFor(
      naturalSize: naturalSize,
      preferredTransform: preferredTransform
    )
    let srcW = max(1, Int(displaySize.width.rounded()))
    let srcH = max(1, Int(displaySize.height.rounded()))
    let (targetW, targetH) = scaledEvenDimensions(
      width: srcW,
      height: srcH,
      maxDimension: max(32, maxDimension)
    )

    let durationMs = max(1, endMs - startMs)
    let safeFps = max(1, fps)
    let stepMs = 1000.0 / Double(safeFps)
    let frameCount = max(1, Int((Double(durationMs) / stepMs).rounded()))
    let assetDurationMs = Int((CMTimeGetSeconds(duration) * 1000.0).rounded())
    let clampedAssetEndMs = assetDurationMs > 0 ? assetDurationMs - 1 : endMs - 1
    let maxTimeMs = max(startMs, min(endMs - 1, clampedAssetEndMs))

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    generator.maximumSize = CGSize(width: targetW, height: targetH)

    let fallbackGenerator = AVAssetImageGenerator(asset: asset)
    fallbackGenerator.appliesPreferredTrackTransform = true
    fallbackGenerator.requestedTimeToleranceBefore = CMTime(value: 200, timescale: 1000)
    fallbackGenerator.requestedTimeToleranceAfter = CMTime(value: 200, timescale: 1000)
    fallbackGenerator.maximumSize = CGSize(width: targetW, height: targetH)

    let outputURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("dan_video_rgb_\(UUID().uuidString).rgb")
    FileManager.default.createFile(atPath: outputURL.path, contents: nil)
    let fileHandle = try FileHandle(forWritingTo: outputURL)
    var succeeded = false
    defer {
      try? fileHandle.close()
      if !succeeded {
        try? FileManager.default.removeItem(at: outputURL)
      }
    }

    let pixelCount = targetW * targetH
    var rgbaBuffer = [UInt8](repeating: 0, count: pixelCount * 4)
    var rgbBuffer = [UInt8](repeating: 0, count: pixelCount * 3)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    var extractedTimestamps: [Int] = []
    extractedTimestamps.reserveCapacity(frameCount)

    for index in 0..<frameCount {
      try Task.checkCancellation()
      let requestedMs = min(maxTimeMs, startMs + Int((Double(index) * stepMs).rounded()))
      let cmTime = CMTime(value: Int64(max(0, requestedMs)), timescale: 1000)

      let cgImage: CGImage
      if let exact = try? await generator.image(at: cmTime).image {
        cgImage = exact
      } else {
        cgImage = try await fallbackGenerator.image(at: cmTime).image
      }

      try autoreleasepool {
        let drawn = rgbaBuffer.withUnsafeMutableBytes { rawPtr -> Bool in
          guard let baseAddress = rawPtr.baseAddress,
                let context = CGContext(
                  data: baseAddress,
                  width: targetW,
                  height: targetH,
                  bitsPerComponent: 8,
                  bytesPerRow: targetW * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
                )
          else {
            return false
          }
          context.interpolationQuality = .high
          context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
          return true
        }
        guard drawn else {
          throw NSError(
            domain: "VideoMedia",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Failed to rasterize video frame."]
          )
        }

        var srcIdx = 0
        var dstIdx = 0
        while dstIdx < rgbBuffer.count {
          rgbBuffer[dstIdx] = rgbaBuffer[srcIdx]
          rgbBuffer[dstIdx + 1] = rgbaBuffer[srcIdx + 1]
          rgbBuffer[dstIdx + 2] = rgbaBuffer[srcIdx + 2]
          srcIdx += 4
          dstIdx += 3
        }
        try fileHandle.write(contentsOf: Data(rgbBuffer))
        extractedTimestamps.append(requestedMs)
      }
    }

    succeeded = true
    return [
      "width": targetW,
      "height": targetH,
      "timestampsMs": extractedTimestamps,
      "framesFilePath": outputURL.path,
    ]
  }

  private static func displaySizeFor(
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform
  ) -> CGSize {
    let transformed = naturalSize.applying(preferredTransform)
    return CGSize(width: abs(transformed.width), height: abs(transformed.height))
  }

  private static func scaledEvenDimensions(
    width: Int,
    height: Int,
    maxDimension: Int
  ) -> (Int, Int) {
    let longest = max(width, height)
    let scale = longest > maxDimension ? Double(maxDimension) / Double(longest) : 1.0
    var w = max(2, Int((Double(width) * scale).rounded()))
    var h = max(2, Int((Double(height) * scale).rounded()))
    if w > 2 && w % 2 != 0 { w -= 1 }
    if h > 2 && h % 2 != 0 { h -= 1 }
    return (w, h)
  }

  private static func encodeJpeg(cgImage: CGImage, quality: CGFloat) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      data,
      UTType.jpeg.identifier as CFString,
      1,
      nil
    ) else {
      return nil
    }
    let options: [CFString: Any] = [
      kCGImageDestinationLossyCompressionQuality: quality,
    ]
    CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      return nil
    }
    return data as Data
  }
}
