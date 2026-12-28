# Dan

A nimble Fanfou client.

## Photo uploads

Only JPG, JPEG, PNG, and GIF uploads are accepted; selection and upload validate
both the filename extension and file signature. JPG/JPEG/PNG are limited to
4 MiB (4,194,304 bytes), and GIF to 3 MiB (3,145,728 bytes), matching Fanfou's
website. Files within their limit that contain no EXIF/GPS/text metadata are uploaded
unchanged. JPEG and PNG uploads containing EXIF/GPS, XMP, IPTC, or comment
metadata have that metadata stripped before upload (losslessly for upright
files, or after baking EXIF orientation for rotated JPEGs). Oversized JPG/PNG
are converted to JPEG with reduced quality and, if needed, smaller dimensions.
Oversized GIFs are re-encoded and resized as needed while retaining animation
frames, timing, and loop count. Metadata stripping and compression run in a
background isolate.
The original file is preserved, and temporary upload copies are removed after
success or failure. JPEG conversion flattens transparency onto white.
Unsupported formats (including HEIC and WebP) and files that cannot be prepared
are not uploaded; the composer keeps the draft for replacement or retry.

## Local configuration

Copy the example build configuration and replace its placeholder values:

```sh
cp config/fanfou.example.json config/fanfou.local.json
```

Run or build the app with the local configuration:

```sh
flutter run --dart-define-from-file=config/fanfou.local.json
```

`config/fanfou.local.json` is ignored by Git. These values are compiled into
the application binary and can still be extracted by someone with access to
the built app; build-time injection prevents accidental source-control leaks,
not reverse engineering.

Fanfou's API and OAuth services use HTTPS. Production clients are pinned to the
official `api.fanfou.com` and `fanfou.com` hosts, and the application does not
enable platform clear-text transport exceptions.

Fanfou's OAuth verifier still canonicalizes official endpoint URLs with the
legacy `http` scheme when checking OAuth 1.0a HMAC signatures. The local SDK
handles that server-side compatibility rule only while constructing the
signature base string; every network request and browser authorization URL
continues to use HTTPS.

## OAuth callback

The browser-based OAuth 1.0a flow uses this application callback:

```text
dev.yrm.dan://oauth/callback
```

Android registers the scheme in `AndroidManifest.xml`; iOS and macOS receive
it through their system authentication sessions. The callback's target,
temporary request token, and verifier are validated before an access token is
accepted. An unfinished request-token secret remains in memory only and is
discarded when authorization completes, is cancelled, or is restarted.

Sign-in uses browser-based OAuth 1.0a only; the app does not collect or store
Fanfou passwords.

## Authentication persistence

On iOS and Android, authentication persistence splits non-sensitive account
metadata from OAuth secrets:

- Non-sensitive account profiles and the active account identifier are stored
  as a versioned JSON document (v2) under `dan.authentication.accounts` in
  `SharedPreferencesAsync` so account metadata remains easy to inspect in
  Flutter DevTools.
- Sensitive OAuth credentials (`token` and `tokenSecret`) are stored under
  `dan.authentication.sessions` in `flutter_secure_storage` (iOS Keychain with
  `first_unlock_this_device`, excluded from backups/migrations; Android
  Keystore AES-GCM + RSA-OAEP with `resetOnError: true`) and cached in memory
  after first load.
- Existing v1 single-document plaintext data in `dan.authentication.accounts`
  is migrated automatically on startup: tokens are written to secure storage
  first, then scrubbed from `SharedPreferencesAsync` as v2 metadata.
- On iOS, a `SharedPreferencesAsync` initialization marker detects fresh
  reinstalls and clears any leftover Keychain sessions.

On macOS (local development only), `SharedPreferencesAuthenticationSessionStorage`
keeps the v1 single-document `SharedPreferencesAsync` format to avoid unsigned
local keychain prompts. Android application backups remain disabled.
