import 'package:appearance_repository/appearance_repository.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

part 'appearance_state.dart';

/// Controls global appearance preferences and persists user changes.
class AppearanceCubit extends Cubit<AppearanceState> {
  /// Creates an appearance cubit.
  factory({
    required AppearanceRepository appearanceRepository,
    AppearanceSettings initialSettings = const AppearanceSettings(),
  }) {
    return AppearanceCubit._(appearanceRepository, initialSettings);
  }

  new _(this._appearanceRepository, AppearanceSettings initialSettings)
    : _persistedSettings = initialSettings,
      super(
        AppearanceState(
          status: AppearanceStatus.success,
          settings: initialSettings,
        ),
      );

  final AppearanceRepository _appearanceRepository;
  AppearanceSettings _persistedSettings;
  Future<void> _saveQueue = Future<void>.value();
  int _saveRevision = 0;

  /// Reloads the appearance settings from storage.
  Future<void> load() async {
    if (isClosed) return;
    final revision = ++_saveRevision;
    emit(state.copyWith(status: AppearanceStatus.loading));
    final operation = _saveQueue.then((_) => _appearanceRepository.load());
    _saveQueue = operation.then<void>((_) {}, onError: (Object _) {});
    try {
      final settings = await operation;
      if (revision != _saveRevision) return;
      _persistedSettings = settings;
      if (isClosed) return;
      emit(
        AppearanceState(status: AppearanceStatus.success, settings: settings),
      );
    } on Object {
      if (isClosed || revision != _saveRevision) return;
      emit(state.copyWith(status: AppearanceStatus.failure));
    }
  }

  /// Updates the base font size, constrained to the supported range.
  Future<void> updateFontSize(double fontSize) async {
    final normalizedFontSize = fontSize.clamp(
      AppearanceSettings.minimumFontSize,
      AppearanceSettings.maximumFontSize,
    );
    await _save(state.settings.copyWith(fontSize: normalizedFontSize));
  }

  /// Updates the light, dark, or system theme mode.
  Future<void> updateThemeMode(AppThemeMode themeMode) async {
    await _save(state.settings.copyWith(themeMode: themeMode));
  }

  /// Updates the status photo layout.
  Future<void> updateStatusPhotoStyle(StatusPhotoStyle style) async {
    await _save(state.settings.copyWith(statusPhotoStyle: style));
  }

  /// Restores the default appearance settings.
  Future<void> reset() => _save(const AppearanceSettings());

  Future<void> _save(AppearanceSettings settings) async {
    if (isClosed || settings == state.settings) {
      return;
    }

    final revision = ++_saveRevision;
    emit(AppearanceState(status: AppearanceStatus.saving, settings: settings));
    final operation = _saveQueue.then(
      (_) => _appearanceRepository.save(settings),
    );
    _saveQueue = operation.catchError((Object _) {});

    try {
      await operation;
      _persistedSettings = settings;
      if (isClosed || revision != _saveRevision) {
        return;
      }
      emit(
        AppearanceState(status: AppearanceStatus.success, settings: settings),
      );
    } on Object {
      if (isClosed || revision != _saveRevision) {
        return;
      }
      emit(
        AppearanceState(
          status: AppearanceStatus.failure,
          settings: _persistedSettings,
        ),
      );
    }
  }
}
