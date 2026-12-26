# Security Policy

## Public Client Identifiers vs Private Secrets

Leviathan is a Flutter Android client for the third-party ANIMEIN API. Anything compiled into an APK can be extracted from the binary, including values passed with `--dart-define`. User data is protected by Cloud Firestore security rules (`firestore.rules`).

| Category | Items | Status in This Repository |
| :--- | :--- | :--- |
| Public Firebase config | Android `apiKey`, `projectId`, `appId`, `messagingSenderId`, `storageBucket`, Google OAuth Web Client ID | Committed in [firebase_options.dart](lib/firebase_options.dart) and [google-services.json](android/app/google-services.json); public by design on mobile clients. |
| ANIMEIN account | `ANIMEIN_USERNAME` / `ANIMEIN_EMAIL`, `ANIMEIN_PASSWORD` | Not committed, but **embedded in the built APK**. Use a dedicated account and do not treat it as secret. |
| Release signing material | `*.jks`, `*.keystore`, `android/key.properties`, `android/local.properties` | Excluded via [.gitignore](.gitignore) and [android/.gitignore](android/.gitignore). Never tracked in Git. |
| Backend & Firebase admin secrets | Service account JSON | Never stored in this client repository. |

> [!IMPORTANT]
> **Notice for forks and custom builds**
>
> - Always configure your own Firebase project (`flutterfire configure` + `android/app/google-services.json`) and your own ANIMEIN account instead of shipping builds tied to someone else's project.
> - Restrict your Google Cloud Android API key to your `applicationId` and release certificate SHA-1.
> - Remove debug SHA-1 OAuth clients before publishing builds to external users so re-signed debug APKs cannot use production OAuth clients.

## Firestore Isolation Model

User data (`saved`, `watch_progress`, and `watch_history`) is stored under `users/{uid}` and governed by [firestore.rules](firestore.rules):

- Every read and write requires an authenticated owner (`request.auth.uid == uid`).
- Allowed fields, string lengths, HTTPS URL formats, and progress bounds (`positionSeconds <= durationSeconds`) are validated at the rule boundary.
- A catch-all deny rule blocks access to any unspecified collection or path.

## Supported Versions

Security fixes apply to the latest release on `main`. When building directly from source, pull the latest commits and rebuild with `--obfuscate --split-debug-info`.

## Scope

| In Scope | Out of Scope |
| :--- | :--- |
| Flutter client code in `lib/`, local download path confinement (`leviathan_downloads`), WebView embed host filtering, Android native platform channels in `MainActivity.kt` & `NetworkSecurityGuard.kt`, and `firestore.rules`. | Upstream third-party media hosts and the ANIMEIN API. |

## Reporting a Vulnerability

Please do not open a public GitHub issue for vulnerabilities that could expose user data, bypass access control, or compromise signing keys.

Report issues privately through **GitHub Security Advisories** in this repository, including:

- App version and Android version
- Steps to reproduce and affected file or flow
- Expected behavior versus observed behavior (plus redacted logs or screen recording if helpful)
