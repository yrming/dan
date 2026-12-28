import 'dart:async';

import 'package:dan/app/navigation/routes.dart';
import 'package:dan/app/theme/theme.dart';
import 'package:dan/app/view/app_subpage_app_bar.dart';
import 'package:dan/app/widgets/widgets.dart';
import 'package:dan/l10n/l10n.dart';
import 'package:dan/login/bloc/login_bloc.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';

/// Renders the login experience and dispatches user actions.
class LoginView extends StatelessWidget {
  /// Creates a login view.
  const new({this.onClose, super.key});

  /// Optional callback used by a full-screen add-account presentation.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final isInProgress = context.select<LoginBloc, bool>(
      (bloc) => bloc.state.isInProgress,
    );
    return PopScope(
      canPop: !isInProgress,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: onClose == null
            ? null
            : AppSubpageAppBar(
                title: context.l10n.addAccountPageTitle,
                toolbarHeight: context.appSizing.appBarToolbarHeight,
                showBottomDivider: false,
                automaticallyImplyLeading: false,
                leading: IconButton(
                  tooltip: context.l10n.addAccountCloseLabel,
                  onPressed: isInProgress ? null : onClose,
                  icon: const Icon(Icons.close),
                ),
              ),
        body: SafeArea(
          child: BlocBuilder<LoginBloc, LoginState>(
            builder: (context, state) {
              return LayoutBuilder(
                builder: (context, constraints) {
                  final sizing = context.appSizing;
                  final verticalInset = sizing.scaled(AppSpacing.xxl);
                  final minimumHeight = constraints.maxHeight > verticalInset
                      ? constraints.maxHeight - verticalInset
                      : 0.0;
                  return SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsetsDirectional.symmetric(
                      horizontal: sizing.scaled(AppSpacing.lg),
                      vertical: sizing.scaled(AppSpacing.lg),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: sizing.scaled(420),
                          minHeight: minimumHeight,
                        ),
                        child: IntrinsicHeight(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Spacer(),
                              _Brand(
                                logoLabel: context.l10n.loginBrandLogoLabel,
                                tagline: context.l10n.loginTagline,
                              ),
                              const Spacer(),
                              _OAuthOptions(state: state),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const new({required this.logoLabel, required this.tagline});

  final String logoLabel;
  final String tagline;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final sizing = context.appSizing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DanLogo(
          color: colorScheme.onSurface,
          semanticLabel: logoLabel,
          size: sizing.scaled(96),
        ),
        SizedBox(height: sizing.scaled(AppSpacing.lg)),
        Semantics(
          header: true,
          child: Text(
            tagline,
            style: context.appTypography.brandTagline,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class _OAuthOptions extends StatelessWidget {
  const new({required this.state});

  final LoginState state;

  @override
  Widget build(BuildContext context) {
    final isOAuthInProgress =
        state.status == LoginSubmissionStatus.oauthInProgress;
    final error = _submissionError(context, state);
    final sizing = context.appSizing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) ...[
          _SubmissionError(message: error),
          SizedBox(height: sizing.scaled(AppSpacing.md)),
        ],
        FilledButton.icon(
          onPressed: state.isInProgress
              ? null
              : () =>
                    context.read<LoginBloc>().add(const LoginOAuthRequested()),
          icon: isOAuthInProgress
              ? _ProgressIndicator(
                  semanticLabel: context.l10n.loginOAuthSubmittingLabel,
                )
              : const Icon(Remix.shield_keyhole_line),
          label: Text(context.l10n.loginOAuthButtonLabel),
        ),
        SizedBox(height: sizing.scaled(AppSpacing.sm)),
        const _LoginConsent(),
      ],
    );
  }
}

class _LoginConsent extends StatefulWidget {
  const new();

  @override
  State<_LoginConsent> createState() => _LoginConsentState();
}

class _LoginConsentState extends State<_LoginConsent> {
  late final TapGestureRecognizer _agreementRecognizer;
  late final TapGestureRecognizer _privacyRecognizer;

  @override
  void initState() {
    super.initState();
    _agreementRecognizer = TapGestureRecognizer()
      ..onTap = () {
        if (!mounted) return;
        unawaited(context.pushNamed<void>(AppRouteName.publicUserAgreement));
      };
    _privacyRecognizer = TapGestureRecognizer()
      ..onTap = () {
        if (!mounted) return;
        unawaited(context.pushNamed<void>(AppRouteName.publicPrivacyPolicy));
      };
  }

  @override
  void dispose() {
    _agreementRecognizer.dispose();
    _privacyRecognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = context.l10n.loginConsentNotice;
    final agreementLabel = context.l10n.settingsUserAgreementLabel;
    final privacyLabel = context.l10n.settingsPrivacyPolicyLabel;
    final agreementStart = notice.indexOf(agreementLabel);
    final privacyStart = notice.indexOf(privacyLabel);

    if (agreementStart < 0 || privacyStart < 0) {
      return Text(
        notice,
        style: context.appTypography.loginConsent,
        textAlign: TextAlign.center,
      );
    }

    final links = [
      (
        start: agreementStart,
        end: agreementStart + agreementLabel.length,
        label: agreementLabel,
        recognizer: _agreementRecognizer,
      ),
      (
        start: privacyStart,
        end: privacyStart + privacyLabel.length,
        label: privacyLabel,
        recognizer: _privacyRecognizer,
      ),
    ]..sort((a, b) => a.start.compareTo(b.start));

    if (links[0].end > links[1].start) {
      return Text(
        notice,
        style: context.appTypography.loginConsent,
        textAlign: TextAlign.center,
      );
    }

    final consentStyle = context.appTypography.loginConsent;
    final linkStyle = consentStyle.copyWith(
      decoration: TextDecoration.underline,
      decorationColor: consentStyle.color,
      decorationStyle: TextDecorationStyle.solid,
    );

    return Text.rich(
      TextSpan(
        style: consentStyle,
        children: [
          TextSpan(text: notice.substring(0, links[0].start)),
          TextSpan(
            text: links[0].label,
            style: linkStyle,
            recognizer: links[0].recognizer,
          ),
          TextSpan(text: notice.substring(links[0].end, links[1].start)),
          TextSpan(
            text: links[1].label,
            style: linkStyle,
            recognizer: links[1].recognizer,
          ),
          TextSpan(text: notice.substring(links[1].end)),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}

class _ProgressIndicator extends StatelessWidget {
  const new({required this.semanticLabel});

  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final sizing = context.appSizing;
    return Semantics(
      label: semanticLabel,
      child: SizedBox.square(
        dimension: sizing.scaled(16),
        child: CircularProgressIndicator(
          color: Theme.of(context).colorScheme.onPrimary,
          strokeWidth: sizing.scaled(2),
        ),
      ),
    );
  }
}

class _SubmissionError extends StatelessWidget {
  const new({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: context.appTypography.errorMessage,
        textAlign: TextAlign.center,
      ),
    );
  }
}

String? _submissionError(BuildContext context, LoginState state) {
  final status = state.status;
  return switch (status) {
    LoginSubmissionStatus.apiFailure =>
      state.errorMessage ?? context.l10n.loginApiFailure,
    LoginSubmissionStatus.storageFailure => context.l10n.loginStorageFailure,
    LoginSubmissionStatus.oauthDenied => context.l10n.loginOAuthDenied,
    LoginSubmissionStatus.oauthFailure => context.l10n.loginOAuthFailure,
    LoginSubmissionStatus.failure => context.l10n.loginGenericFailure,
    LoginSubmissionStatus.initial ||
    LoginSubmissionStatus.oauthInProgress ||
    LoginSubmissionStatus.success => null,
  };
}
