import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:photos/core/errors.dart';
import 'package:photos/core/event_bus.dart';
import 'package:photos/events/collection_updated_event.dart';
import 'package:photos/main.dart' as app;
import 'package:photos/models/file/file.dart';
import 'package:photos/module/upload/service/file_uploader.dart';
import 'package:photos/service_locator.dart';
import 'package:photos/services/sync/local_sync_service.dart';
import 'package:photos/services/sync/remote_sync_service.dart';
import 'package:photos/services/sync/sync_service.dart';
import 'package:photos/settings/backup_settings.dart';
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
    app.isProcessBg = true;
  });

  setUp(() async => prefs.clear());

  test(
    'direct automatic triggers stop, selected uploads still update the gallery',
    () async {
      await backupSettings.setRemoteMode(true);
      // No account or database is initialized: automatic triggers must do no IO.
      await RemoteSyncService.instance.sync();
      await RemoteSyncService.instance.sync(silently: true);
      final selected = EnteFile()..localID = 'selected-photo';
      final event = Bus.instance.on<CollectionUpdatedEvent>().first;
      final uploaded = await RemoteSyncService.instance.uploadSelectedFile(
        selected,
        42,
      );
      expect(uploaded.uploadedFileID, 555);
      final update = await event;
      expect(update.collectionID, 42);
      expect(update.updatedFiles.single.localID, 'selected-photo');
      expect(update.updatedFiles.single.uploadedFileID, 555);
      expect(backupSettings.remoteMode, isTrue);
    },
  );

  test(
    'remote mode persists without changing folder or network preferences',
    () async {
      expect(backupSettings.remoteMode, isFalse);
      await backupSettings.setBackupVideos(false);
      await backupSettings.setBackupOverMobileData(true);
      await backupSettings.setRemoteMode(true);
      final reloaded = BackupSettings(prefs);
      expect(reloaded.remoteMode, isTrue);
      expect(reloaded.shouldBackupVideos(), isFalse);
      expect(reloaded.shouldBackupOverMobileData(), isTrue);
      await reloaded.setRemoteMode(false);
      expect(backupSettings.remoteMode, isFalse);
    },
  );

  test(
    'automatic sync stops, manual sync works once, turning off resumes',
    () async {
      final service = SyncService.forTesting(
        localSyncService: _Local(),
        remoteSyncService: _Remote(),
        preferences: prefs,
      );
      expect(await service.sync(), isTrue);
      await backupSettings.setRemoteMode(true);
      expect(await service.sync(), isFalse);
      expect(await service.sync(manual: true), isTrue);
      expect(backupSettings.remoteMode, isTrue);
      expect(await service.sync(), isFalse);
      await backupSettings.setRemoteMode(false);
      expect(await service.sync(), isTrue);
    },
  );

  test(
    'manual request survives enabling remote mode during an automatic pass',
    () async {
      final local = _Local()..pending = Completer<void>();
      final service = SyncService.forTesting(
        localSyncService: local,
        remoteSyncService: _Remote(),
        preferences: prefs,
      );
      final automatic = service.sync();
      await backupSettings.setRemoteMode(true);
      final manual = service.sync(manual: true);
      local.pending!.complete();
      expect(await automatic, isFalse);
      expect(await manual, isTrue);
      expect(await service.sync(), isFalse);
    },
  );

  test(
    'pausing automatic uploads does not stop selected uploads; logout does',
    () async {
      final remote = _Remote()..paused = true;
      final service = SyncService.forTesting(
        localSyncService: _Local(),
        remoteSyncService: remote,
        preferences: prefs,
      );
      expect(service.shouldStopSync(), isTrue);
      expect(service.shouldStopSync(manual: true), isFalse);
      service.stopSync();
      expect(service.shouldStopSync(manual: true), isTrue);
    },
  );
}

class _Local extends Fake implements LocalSyncService {
  Completer<void>? pending;

  @override
  Future<void> sync() async => pending?.future;

  @override
  bool hasCompletedFirstImportOrBypassed() => true;

  @override
  Future<bool> syncAll() async => true;
}

class _Uploader extends Fake implements FileUploader {
  @override
  Future<EnteFile> forceUpload(EnteFile file, int collectionID) async {
    return EnteFile()
      ..localID = file.localID
      ..collectionID = collectionID
      ..uploadedFileID = 555;
  }
}

class _Remote extends Fake implements RemoteSyncService {
  bool paused = false;

  @override
  bool get isAutomaticSyncPaused => paused;

  @override
  Future<void> sync({bool silently = false, bool manual = false}) async {
    if (backupSettings.remoteMode && !manual) {
      throw SyncStopRequestedError();
    }
  }
}
