import AVFoundation
import CoreGraphics
import Flutter
import ImageIO
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var videoMediaHandler: VideoMediaChannelHandler?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let handler = VideoMediaChannelHandler()
    handler.register(messenger: engineBridge.applicationRegistrar.messenger())
    videoMediaHandler = handler
  }
}

private final class VideoMediaChannelHandler {
  private let queue = DispatchQueue(label: "dev.yrm.dan.video_media", qos: .userInitiated)
  private var channel: FlutterMethodChannel?

  func register(messenger: FlutterBinaryMessenger) {
    let methodChannel = FlutterMethodChannel(
      name: "dev.yrm.dan/video_media",
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    channel = methodChannel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "getMetadata":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "invalid_args", message: "Missing video path.", details: nil))
        return
      }
      queue.async {
        do {
          let payload = try self.readMetadata(path: path)
          DispatchQueue.main.async { result(payload) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "metadata_error", message: error.localizedDescription, details: nil))
          }
        }
      }

    case "extractThumbnails":
      guard
        let path = args["path"] as? String,
        let timestamps = args["timestampsMs"] as? [Int],
        let maxHeight = args["maxHeight"] as? Int
      else {
        result(FlutterError(code: "invalid_args", message: "Invalid thumbnail arguments.", details: nil))
        return
      }
      queue.async {
        do {
          let payload = try self.extractThumbnails(
            path: path,
            timestampsMs: timestamps,
            maxHeight: maxHeight
          )
          DispatchQueue.main.async { result(payload) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "thumbnail_error", message: error.localizedDescription, details: nil))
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
        result(FlutterError(code: "invalid_args", message: "Invalid frame extraction arguments.", details: nil))
        return
      }
      queue.async {
        do {
          let payload = try self.extractRgbFrames(
            path: path,
            startMs: startMs,
            endMs: endMs,
            fps: fps,
            maxDimension: maxDimension
          )
          DispatchQueue.main.async { result(payload) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "frame_error", message: error.localizedDescription, details: nil))
          }
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func readMetadata(path: String) throws -> [String: Any] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let seconds = CMTimeGetSeconds(asset.duration)
    guard seconds.isFinite, seconds > 0 else {
      throw NSError(domain: "VideoMedia", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid video duration."])
    }
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw NSError(domain: "VideoMedia", code: 2, userInfo: [NSLocalizedDescriptionKey: "No video track found."])
    }
    let displaySize = displaySizeFor(track: track)
    var payload: [String: Any] = [
      "durationMs": Int((seconds * 1000.0).rounded()),
      "width": Int(displaySize.width.rounded()),
      "height": Int(displaySize.height.rounded()),
    ]
    if track.nominalFrameRate > 0 {
      payload["frameRate"] = Double(track.nominalFrameRate)
    }
    return payload
  }

  private func extractThumbnails(
    path: String,
    timestampsMs: [Int],
    maxHeight: Int
  ) throws -> [[String: Any]] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = CMTime(value: 80, timescale: 1000)
    generator.requestedTimeToleranceAfter = CMTime(value: 80, timescale: 1000)

    if let track = asset.tracks(withMediaType: .video).first {
      let displaySize = displaySizeFor(track: track)
      if displaySize.height > 0 && displaySize.width > 0 {
        let clampedHeight = max(24, maxHeight)
        let scaledWidth = max(24, Int((Double(clampedHeight) * Double(displaySize.width / displaySize.height)).rounded()))
        generator.maximumSize = CGSize(width: scaledWidth, height: clampedHeight)
      }
    } else {
      generator.maximumSize = CGSize(width: maxHeight * 2, height: maxHeight)
    }

    var results: [[String: Any]] = []
    results.reserveCapacity(timestampsMs.count)

    for ts in timestampsMs {
      autoreleasepool {
        let time = CMTime(value: Int64(max(0, ts)), timescale: 1000)
        if let cgImage = try? generator.copyCGImage(at: time, actualTime: nil),
           let jpegData = encodeJpeg(cgImage: cgImage, quality: 0.85) {
          results.append([
            "timestampMs": ts,
            "bytes": FlutterStandardTypedData(bytes: jpegData),
          ])
        }
      }
    }
    return results
  }

  private func extractRgbFrames(
    path: String,
    startMs: Int,
    endMs: Int,
    fps: Int,
    maxDimension: Int
  ) throws -> [String: Any] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw NSError(domain: "VideoMedia", code: 2, userInfo: [NSLocalizedDescriptionKey: "No video track found."])
    }
    let displaySize = displaySizeFor(track: track)
    let srcW = max(1, Int(displaySize.width.rounded()))
    let srcH = max(1, Int(displaySize.height.rounded()))
    let (targetW, targetH) = scaledEvenDimensions(width: srcW, height: srcH, maxDimension: max(32, maxDimension))

    let durationMs = max(1, endMs - startMs)
    let safeFps = max(1, fps)
    let stepMs = 1000.0 / Double(safeFps)
    let frameCount = max(1, Int((Double(durationMs) / stepMs).rounded()))
    let assetDurationMs = Int((CMTimeGetSeconds(asset.duration) * 1000.0).rounded())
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
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    var extractedTimestamps: [Int] = []
    extractedTimestamps.reserveCapacity(frameCount)

    for index in 0..<frameCount {
      let requestedMs = min(maxTimeMs, startMs + Int((Double(index) * stepMs).rounded()))
      let cmTime = CMTime(value: Int64(max(0, requestedMs)), timescale: 1000)

      try autoreleasepool {
        let cgImage: CGImage
        if let exact = try? generator.copyCGImage(at: cmTime, actualTime: nil) {
          cgImage = exact
        } else {
          cgImage = try fallbackGenerator.copyCGImage(at: cmTime, actualTime: nil)
        }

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
          throw NSError(domain: "VideoMedia", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to rasterize video frame."])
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

  private func displaySizeFor(track: AVAssetTrack) -> CGSize {
    let transformed = track.naturalSize.applying(track.preferredTransform)
    return CGSize(width: abs(transformed.width), height: abs(transformed.height))
  }

  private func scaledEvenDimensions(width: Int, height: Int, maxDimension: Int) -> (Int, Int) {
    let longest = max(width, height)
    let scale = longest > maxDimension ? Double(maxDimension) / Double(longest) : 1.0
    var w = max(2, Int((Double(width) * scale).rounded()))
    var h = max(2, Int((Double(height) * scale).rounded()))
    if w > 2 && w % 2 != 0 { w -= 1 }
    if h > 2 && h % 2 != 0 { h -= 1 }
    return (w, h)
  }

  private func encodeJpeg(cgImage: CGImage, quality: CGFloat) -> Data? {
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
