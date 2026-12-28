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

  // Keep in sync with StatusDraftStorage.draftsDirectoryName in
  // packages/status_draft_storage/lib/src/status_draft_storage.dart.
  private static let statusDraftsDirectoryName = "status_drafts"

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
      Self.statusDraftsDirectoryName,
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
