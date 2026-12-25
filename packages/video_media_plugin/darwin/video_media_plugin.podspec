Pod::Spec.new do |s|
  s.name             = 'video_media_plugin'
  s.version          = '0.1.0'
  s.summary          = 'Native video metadata, thumbnail, and RGB frame extraction plugin.'
  s.description      = 'Shared iOS/macOS AVFoundation implementation for video-to-GIF extraction.'
  s.homepage         = 'https://github.com/yrming/dan'
  s.license          = { :type => 'MIT' }
  s.author           = { 'Dan' => 'dev@yrm.dev' }
  s.source           = { :path => '.' }
  s.source_files     = 'video_media_plugin/Sources/video_media_plugin/**/*.swift'
  s.swift_version    = '5.9'

  s.ios.deployment_target = '16.0'
  s.osx.deployment_target = '13.0'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
end
