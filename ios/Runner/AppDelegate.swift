import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    excludeStatusDraftsFromBackup()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }

  private func excludeStatusDraftsFromBackup() {
    let fileManager = FileManager.default
    guard let appSupportDirectory = try? fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    ) else {
      return
    }
    var draftsDirectory = appSupportDirectory.appendingPathComponent(
      "status_drafts",
      isDirectory: true
    )
    do {
      try fileManager.createDirectory(
        at: draftsDirectory,
        withIntermediateDirectories: true
      )
      var resourceValues = URLResourceValues()
      resourceValues.isExcludedFromBackup = true
      try draftsDirectory.setResourceValues(resourceValues)
    } catch {
      #if DEBUG
      NSLog("Failed to exclude status drafts from backup: \(error)")
      #endif
    }
  }
}
