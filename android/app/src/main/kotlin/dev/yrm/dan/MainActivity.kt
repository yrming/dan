package dev.yrm.dan

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
  private var videoMediaHandler: VideoMediaChannelHandler? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val handler = VideoMediaChannelHandler(applicationContext)
    handler.register(flutterEngine.dartExecutor.binaryMessenger)
    videoMediaHandler = handler
  }

  override fun onDestroy() {
    videoMediaHandler?.dispose()
    videoMediaHandler = null
    super.onDestroy()
  }
}
