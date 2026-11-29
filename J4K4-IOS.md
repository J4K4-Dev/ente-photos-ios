# Ente J4K4 for iOS

Personal fork of [Ente Photos](https://github.com/ente-io/ente), based on
`photos-v1.3.70`. The upstream AGPL license and copyright notices are retained.
This is not an official Ente release.

The app installs beside the official Ente Photos app. Each installation has
its own account, keychain, database, photo cache, and backup settings. It does
not add account switching or change the self-hosted server.

- Display name: **Ente J4K4**
- Bundle ID: `dev.j4k4.ente.photos`
- Apple team: `5UY97HW88N`
- App Store Connect app: `6840654818`
- Server passed at build time: `https://ente.j4k4.dev`
- Custom iOS URL scheme: `entej4k4` (does not claim the official `ente` scheme)
- App groups: `group.dev.j4k4.ente.photos.{EnteMemoryWidget,ShareExtension,NotificationServiceExtension}`

Upstream associated domains were removed: this fork must not claim Ente's
official website links. Its widgets and extensions have independent identifiers
and shared containers. No server credentials are included in the source or app.

## Build on macOS

Use Flutter **3.47.8**, Rust, CocoaPods, and a release Xcode (the initial build
uses Xcode **27.2**). See `mobile/apps/photos/README.md` for upstream prerequisites.

```sh
export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
(cd mobile && flutter pub get --enforce-lockfile)
(cd rust && cargo codegen frb photos)
cd mobile/apps/photos
dart run rive_native:setup --clean --platform ios
flutter build ios --simulator --debug --no-codesign \
  --dart-define=endpoint=https://ente.j4k4.dev
```

Always pass the endpoint define, including when regenerating the release
configuration; without it, upstream defaults to Ente Cloud. The welcome screen
shows the configured self-hosted hostname.

## TestFlight release

Install the connected App Store Connect key on the Mac through Amp signing.
The commands use `ASC_KEY_PATH`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, and `APPLE_TEAM_ID`;
never commit their private values. Obtain a fresh build number from App Store
Connect before each upload. TestFlight builds expire after 90 days.

```sh
BUILD_NUMBER=1 # Replace with the next unused App Store Connect build number.
flutter build ios --release --config-only --no-codesign \
  --build-name=1.3.70 --build-number="$BUILD_NUMBER" \
  --dart-define=endpoint=https://ente.j4k4.dev

xcodebuild archive \
  -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath build/ios/archive/EnteJ4K4-signed.xcarchive \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" MARKETING_VERSION=1.3.70
```

Verify `codesign -d --entitlements :-` and the embedded provisioning profile for
the archived app and each extension before uploading. The main app must have all
three app groups, push notifications, and increased memory limit; each extension
must have its corresponding group. Each signed application identifier must begin
with `5UY97HW88N.dev.j4k4.ente.photos`.

Create an export-options plist outside the source tree containing:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>5UY97HW88N</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
```

Then export/upload once:

```sh
xcodebuild -exportArchive \
  -archivePath build/ios/archive/EnteJ4K4-signed.xcarchive \
  -exportPath build/ios/export-signed -exportOptionsPlist "$EXPORT_OPTIONS_PLIST" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$ASC_KEY_PATH" \
  -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "$ASC_ISSUER_ID"
```

Cloud signing can take several minutes for the many embedded frameworks. Follow
the distribution logs rather than restarting an active export. After upload,
wait for Apple processing, set What to Test, and assign the build and tester to
an internal TestFlight group. An upload alone does not make a build installable.

## One-time Apple setup

The three app groups above must be registered in Apple Developer. Associate the
main App ID with all three; each widget with the EnteMemoryWidget group;
ShareExtension with the ShareExtension group; and NotificationServiceExtension
with the NotificationServiceExtension group. Jakob completed these assignments
on 2026-11-29. The public App Store Connect API does not expose this association.

Before those assignments, automatic development provisioning returned a generic
authentication error despite working API access. Afterward, the signed archive
and all six app/extension entitlement checks passed. Do not bypass this setup
with an unsigned archive: the attempted unsigned export generated profiles
without app-group or push entitlements and was stopped before upload.
