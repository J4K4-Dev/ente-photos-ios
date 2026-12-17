import 'package:dio/dio.dart';
import 'package:ente_components/ente_components.dart';
import 'package:ente_strings/ente_strings.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:photos/ente_theme_data.dart';
import 'package:photos/module/upload/service/file_uploader.dart';
import 'package:photos/service_locator.dart';
import 'package:photos/settings/backup_settings.dart';
import 'package:photos/ui/settings/backup/backup_settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUpAll(() async {
    FileUploader.instance = _Uploader();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ServiceLocator.instance.init(
      prefs,
      Dio(),
      Dio(),
      Dio(),
      PackageInfo(
        appName: 'Photos',
        packageName: 'photos',
        version: '1',
        buildNumber: '1',
      ),
    );
    // Initialize feature flags outside the widget test's fake timer zone.
    flagService;
  });

  for (final locale in ['en', 'de']) {
    testWidgets(
      'remote mode toggles persist and manual sync stays available ($locale)',
      (tester) async {
        await prefs.clear();
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: lightThemeData.copyWith(platform: TargetPlatform.iOS),
            locale: Locale(locale),
            localizationsDelegates: StringsLocalizations.localizationsDelegates,
            supportedLocales: StringsLocalizations.supportedLocales,
            home: const BackupSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.widgetWithText(MenuComponent, 'Remote mode');
        final toggle = find.descendant(
          of: row,
          matching: find.byType(CupertinoSwitch),
        );
        expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<CupertinoSwitch>(toggle).value, isTrue);
        expect(BackupSettings(prefs).remoteMode, isTrue);
        final syncNow = find.text(
          locale == 'en' ? 'Sync now' : 'Jetzt synchronisieren',
        );
        expect(syncNow, findsOneWidget);
        // The sync service is not initialized here, so the sync fails.
        await tester.tap(syncNow);
        await tester.pumpAndSettle();
        expect(find.textContaining('Sync did not complete'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(backupSettings.remoteMode, isFalse);
        expect(tester.widget<CupertinoSwitch>(toggle).value, isFalse);
      },
    );
  }
}

class _Uploader extends Fake implements FileUploader {}
