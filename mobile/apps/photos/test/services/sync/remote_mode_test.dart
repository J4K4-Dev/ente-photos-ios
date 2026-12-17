import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:photos/core/configuration.dart';
import 'package:photos/core/errors.dart';
import 'package:photos/core/event_bus.dart';
import 'package:photos/db/files_db.dart';
import 'package:photos/events/collection_updated_event.dart';
import 'package:photos/main.dart' as app;
import 'package:photos/models/file/file.dart';
import 'package:photos/module/upload/service/file_uploader.dart';
import 'package:photos/service_locator.dart';
import 'package:photos/services/collections_service.dart';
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

  test('selected uploads update the gallery in remote mode', () async {
    await backupSettings.setRemoteMode(true);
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
  });

  test(
    'automatic remote sync downloads without preparing uploads in remote mode',
    () async {
      app.isProcessBg = false;
      addTearDown(() => app.isProcessBg = true);
      await prefs.setBool('isFirstRemoteSyncDone', true);
      final steps = <String>[];
      final service = RemoteSyncService.forTesting(
        filesDB: _FilesDB(),
        configuration: _Config(steps),
        collectionsService: _Collections(steps),
      )..init(prefs);
      // Both fakes record their step and stop the sync there.
      Future<List<String>> run({bool manual = false}) async {
        steps.clear();
        await expectLater(
          service.sync(manual: manual),
          throwsA(isA<UnauthorizedError>()),
        );
        return List.of(steps);
      }

      expect(await run(), ['prepare uploads']);
      await backupSettings.setRemoteMode(true);
      expect(await run(), ['download']);
      expect(await run(manual: true), ['prepare uploads']);
    },
  );

  test('only manual remote syncs report download failures', () async {
    app.isProcessBg = false;
    addTearDown(() => app.isProcessBg = true);
    // Tests run in debug mode, which otherwise counts as an internal user.
    await prefs.setBool('ls.internal_user_disabled', true);
    final collections = _Collections([])
      ..error = const FormatException('bad metadata');
    final service = RemoteSyncService.forTesting(
      filesDB: _FilesDB(),
      configuration: _Config([]),
      collectionsService: collections,
    )..init(prefs);
    await service.sync();
    await expectLater(
      service.sync(manual: true),
      throwsA(isA<FormatException>()),
    );
  });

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

  test('remote mode keeps automatic syncs running', () async {
    final remote = _Remote();
    final service = SyncService.forTesting(
      localSyncService: _Local(),
      remoteSyncService: remote,
      preferences: prefs,
    );
    await backupSettings.setRemoteMode(true);
    expect(await service.sync(), isTrue);
    expect(remote.calls, [false, false]);
    expect(await service.sync(manual: true), isTrue);
    expect(remote.calls, [false, false, true, true]);
  });

  test(
    'manual request survives enabling remote mode during an automatic pass',
    () async {
      final local = _Local()..pending = Completer<void>();
      final remote = _Remote();
      final service = SyncService.forTesting(
        localSyncService: local,
        remoteSyncService: remote,
        preferences: prefs,
      );
      final automatic = service.sync();
      await backupSettings.setRemoteMode(true);
      final manual = service.sync(manual: true);
      local.pending!.complete();
      expect(await automatic, isTrue);
      expect(await manual, isTrue);
      expect(remote.calls, [false, false, true, true]);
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
  final calls = <bool>[];

  @override
  bool get isAutomaticSyncPaused => paused;

  @override
  Future<void> sync({bool silently = false, bool manual = false}) async {
    calls.add(manual);
  }
}

class _FilesDB extends Fake implements FilesDB {}

class _Config extends Fake implements Configuration {
  _Config(this.steps);
  final List<String> steps;

  @override
  bool hasConfiguredAccount() => true;

  // Upload preparation starts by reading the user ID.
  @override
  int? getUserID() {
    steps.add('prepare uploads');
    throw UnauthorizedError();
  }
}

class _Collections extends Fake implements CollectionsService {
  _Collections(this.steps);
  final List<String> steps;
  Object error = UnauthorizedError();

  @override
  bool hasSyncedCollections() => true;

  @override
  Future<void> sync() async {
    steps.add('download');
    throw error;
  }
}
