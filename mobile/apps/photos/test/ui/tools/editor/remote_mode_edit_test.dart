import "dart:io";

import "package:flutter/services.dart";
import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:flutter_test/flutter_test.dart";
import "package:photos/core/configuration.dart";
import "package:photos/db/files_db.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/module/download/file.dart";
import "package:photos/ui/tools/editor/remote_mode_edit.dart";
import "package:shared_preferences/shared_preferences.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel("plugins.flutter.io/path_provider");

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp("remote_mode_edit_");
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({Configuration.userIDKey: 1});
    await Configuration.instance.init(await SharedPreferences.getInstance());
  });

  tearDownAll(() async {
    await (await FilesDB.instance.sqliteAsyncDB).close();
    messenger.setMockMethodCallHandler(paths, null);
    await directory.delete(recursive: true);
  });

  test(
    "an edit saved to the sandbox can be stored as a pending upload",
    () async {
      final edit = await saveEditToAppSandbox(
        title: "clip_edited.mp4",
        extension: ".mp4",
        fileType: FileType.video,
        write: (target) => target.writeAsBytes([1, 2, 3]),
      );
      // The editors copy these from the original before inserting.
      edit
        ..collectionID = 42
        ..creationTime = 1700000000000000;

      edit.generatedID = await FilesDB.instance.insertAndGetId(edit);

      final stored = await FilesDB.instance.getFile(edit.generatedID!);
      expect(stored!.localID, edit.localID);
      expect(stored.isSharedMediaToAppSandbox, isTrue);
      expect(stored.collectionID, 42);
      expect(stored.uploadedFileID, isNull);
      expect(await File(getSharedMediaFilePath(stored)).readAsBytes(), [
        1,
        2,
        3,
      ]);
    },
  );
}
