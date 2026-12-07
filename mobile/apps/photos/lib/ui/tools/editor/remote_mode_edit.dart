import "dart:io";

import "package:logging/logging.dart";
import "package:photos/core/configuration.dart";
import "package:photos/core/constants.dart";
import "package:photos/models/file/file.dart";
import "package:photos/models/file/file_type.dart";
import "package:photos/services/collections_service.dart";
import "package:photos/services/sync/remote_sync_service.dart";
import "package:uuid/uuid.dart";

final _logger = Logger("RemoteModeEdit");

/// In Remote mode, edits stay out of the device photo library: they are
/// written to the app sandbox, like media shared into the app, and the
/// uploader deletes that copy once the upload succeeds.
Future<EnteFile> saveEditToAppSandbox({
  required String title,
  required String extension,
  required FileType fileType,
  required Future<void> Function(File target) write,
}) async {
  final sandboxID = const Uuid().v4() + extension;
  await write(
    File(Configuration.instance.getSharedMediaDirectory() + "/" + sandboxID),
  );
  final now = DateTime.now().microsecondsSinceEpoch;
  return EnteFile()
    ..localID = sharedMediaIdentifier + sandboxID
    ..title = title
    ..fileType = fileType
    // FilesDB requires both; a library save gets them from the new asset.
    // Editors replace the creation time with the original's.
    ..creationTime = now
    ..modificationTime = now
    ..metadataVersion = -1;
}

/// The original's album, or Uncategorized when that album does not accept
/// uploads, such as for a local-only original or someone else's album.
Future<int> remoteModeEditCollectionID(EnteFile original) async {
  final collectionID = original.collectionID;
  if (collectionID != null &&
      CollectionsService.instance.allowUpload(collectionID)) {
    return collectionID;
  }
  return (await CollectionsService.instance.getUncategorizedCollection()).id;
}

/// Uploads an edit saved by [saveEditToAppSandbox] and inserted into FilesDB.
/// A failed upload stays queued for Sync now.
Future<void> uploadRemoteModeEdit(EnteFile file) async {
  try {
    await RemoteSyncService.instance.uploadSelectedFile(
      file,
      file.collectionID!,
    );
  } catch (e, s) {
    _logger.warning("Failed to upload edited file", e, s);
  }
}
