import 'package:dan/status/services/status_video_picker.dart';
import 'package:image_picker/image_picker.dart';

/// Opens the system gallery to pick a single video for GIF creation.
class DefaultStatusVideoPicker implements StatusVideoPicker {
  /// Creates a video picker backed by [ImagePicker].
  new(this._imagePicker);

  final ImagePicker _imagePicker;

  @override
  Future<String?> pickVideo() async {
    try {
      final file = await _imagePicker.pickVideo(source: ImageSource.gallery);
      if (file == null) return null;
      if (file.path.isEmpty) throw const StatusVideoPickFailure();
      return file.path;
    } on StatusVideoPickFailure {
      rethrow;
    } on Object {
      throw const StatusVideoPickFailure();
    }
  }
}
