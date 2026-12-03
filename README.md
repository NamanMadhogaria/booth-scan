# Booth Scan

Booth Scan is an offline-first badge scanner built with Flutter. It supports QR codes, printed text recognition, gallery import, review, local storage, and CSV export. The repository contains the Android project, iOS project, and PWA.

## Run locally

Install Flutter and run `flutter pub get`, `flutter analyze`, and `flutter test`.

Run `flutter run` on an Android device or emulator. Building for iOS requires macOS and Xcode. Set up signing with your Apple Developer team to build an IPA for distribution.

## Build the PWA

Run the following commands from the project root:

```text
npm ci --prefix web_tools --ignore-scripts
node web_tools/prepare.mjs
dart run sqflite_common_ffi_web:setup
flutter build web --no-web-resources-cdn
node web_tools/package-offline.mjs
node web_tools/preview.mjs
```

Open http://localhost:8080. Visit the app online once to cache the scanner assets before testing offline.

## Optional Google Sheets sync

The app can use a compatible Booth Scan sync backend. Set `PUBLIC_SHEETS_SYNC_URL`, `PUBLIC_DEFAULT_SHEET_ID`, and `PUBLIC_DEFAULT_SHEET_NAME` as Dart build defines for an approved destination. For the PWA, use `/v6/public/sync` as the sync URL and forward that route from your HTTPS host to the backend. For local preview, set `BOOTH_PWA_SYNC_URL` to the backend's HTTPS public sync endpoint. Keep signing files and backend credentials outside the repository.
