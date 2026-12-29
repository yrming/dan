import 'dart:async';
import 'dart:developer';

import 'package:appearance_repository/appearance_repository.dart';
import 'package:authentication_repository/authentication_repository.dart';
import 'package:dan/app/app.dart';
import 'package:dan/appearance/appearance.dart';
import 'package:dan/authentication/authentication.dart';
import 'package:dan/bootstrap.dart';
import 'package:dan/status/status.dart';
import 'package:direct_message_repository/direct_message_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:status_repository/status_repository.dart';
import 'package:user_repository/user_repository.dart';
import 'package:video_gif_repository/video_gif_repository.dart';
import 'package:video_media_plugin/video_media_plugin.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await bootstrap(() async {
    final appBuildInfo = await AppBuildInfo.load();

    final configuration = FanfouConfiguration.fromEnvironment();
    final clientFactory = FanfouAuthenticationClientFactory(
      consumerKey: configuration.consumerKey,
      consumerSecret: configuration.consumerSecret,
    );
    final sessionStorage = !kIsWeb
        ? SecureAuthenticationSessionStorage()
        : SharedPreferencesAuthenticationSessionStorage();
    final authenticationRepository = AuthenticationRepository(
      clientFactory: clientFactory.call,
      sessionStorage: sessionStorage,
    );
    final statusRepository = StatusRepository(
      clientFactory: authenticationRepository.createClientForActiveAccount,
      activeAccountIdProvider: () =>
          authenticationRepository.currentAuthentication.activeAccount?.id,
    );
    final directMessageRepository = DirectMessageRepository(
      clientFactory: authenticationRepository.createClientForActiveAccount,
      activeAccountIdProvider: () =>
          authenticationRepository.currentAuthentication.activeAccount?.id,
    );
    final userRepository = UserRepository.fanfou(
      clientFactory: authenticationRepository.createClientForActiveAccount,
    );
    final oauthAuthorizationService = FlutterWebOAuthAuthorizationService();
    final statusImageActionsService = DefaultStatusImageActionsService();
    final imagePicker = ImagePicker();
    final statusPhotoPicker = DefaultStatusPhotoPicker(imagePicker);
    final statusVideoPicker = DefaultStatusVideoPicker(imagePicker);
    const videoGifRepository = VideoGifRepository(
      mediaClient: MethodChannelVideoMediaClient(),
    );
    final appearanceRepository = AppearanceRepository(
      storage: SharedPreferencesAppearanceSettingsStorage(),
    );
    AppearanceSettings initialAppearanceSettings;
    try {
      initialAppearanceSettings = await appearanceRepository.load();
    } on Object catch (error, stackTrace) {
      if (kDebugMode) {
        log(
          'Unable to restore appearance settings.',
          error: error,
          stackTrace: stackTrace,
        );
      }
      initialAppearanceSettings = const AppearanceSettings();
    }

    return _AppResourceScope(
      onDispose: () {
        clientFactory.close();
        unawaited(authenticationRepository.close());
        unawaited(statusRepository.close());
        unawaited(directMessageRepository.close());
      },
      child: App(
        appBuildInfo: appBuildInfo,
        appearanceRepository: appearanceRepository,
        authenticationRepository: authenticationRepository,
        initialAppearanceSettings: initialAppearanceSettings,
        oauthAuthorizationService: oauthAuthorizationService,
        statusImageActionsService: statusImageActionsService,
        statusPhotoPicker: statusPhotoPicker,
        statusVideoPicker: statusVideoPicker,
        videoGifRepository: videoGifRepository,
        statusRepository: statusRepository,
        statusDraftRepository: StatusDraftRepository.local(
          directory: getApplicationSupportDirectory,
        ),
        directMessageRepository: directMessageRepository,
        userRepository: userRepository,
      ),
    );
  });
}

class _AppResourceScope extends StatefulWidget {
  const new({required this.onDispose, required this.child});

  final VoidCallback onDispose;
  final Widget child;

  @override
  State<_AppResourceScope> createState() => _AppResourceScopeState();
}

class _AppResourceScopeState extends State<_AppResourceScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
