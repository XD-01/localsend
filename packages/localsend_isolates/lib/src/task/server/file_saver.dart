import 'dart:io';

import 'package:gal/gal.dart';
import 'package:localsend_isolates/rust/api/filename.dart' as rust_filename;
import 'package:localsend_isolates/util/android_channel.dart' as android_channel;
import 'package:localsend_isolates/util/content_uri_helper.dart';
import 'package:localsend_isolates/util/file_path_helper.dart';
import 'package:localsend_isolates/util/ohos_channel.dart' as ohos_channel;
import 'package:localsend_isolates/util/platform_uri.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final _logger = Logger('FileSaver');

/// Where an incoming file should be written to.
/// The actual writing is done by the Rust server which receives either a
/// plain file [path] or a writable [fileDescriptor] (Android SAF or OHOS
/// document).
class FileSaveTarget {
  /// The path to write the file to. `null` when [fileDescriptor] is used.
  final String? path;

  /// A writable file descriptor owned by Rust after it is passed to the
  /// server. Dart does not close it. `null` when [path] is used.
  final int? fileDescriptor;

  /// The filesystem path, Android content URI or OHOS document URI of the
  /// destination, used for the history and to locate the file after writing.
  final String displayPath;

  FileSaveTarget({
    required this.path,
    required this.fileDescriptor,
    required this.displayPath,
  });
}

/// Prepares the destination for an incoming file with [fileName].
///
/// When [saveToGallery] is true, the file is first written to the
/// [cacheDirectory]; call [saveCachedFileToGallery] after the file has been
/// written.
///
/// On Android, destinations that cannot be written directly (SAF content URIs
/// and SD cards) are created via the Storage Access Framework and a writable
/// file descriptor is returned instead of a path. OHOS `file://` document
/// directories use the equivalent native create/open bridge. Ordinary
/// filesystem paths on both platforms keep using [path].
Future<FileSaveTarget> prepareFileSaveTarget({
  required String destinationDirectory,
  required String cacheDirectory,
  required String fileName,
  required bool saveToGallery,
  required Set<String> createdDirectories,
  Map<String, String>? ohosDirectoryUris,
  int? androidSdkInt,
}) async {
  final parentDirectory = saveToGallery ? cacheDirectory : destinationDirectory;

  final (destinationPath, documentUri, finalName) = await digestFilePathAndPrepareDirectory(
    parentDirectory: parentDirectory,
    fileName: fileName,
    createdDirectories: createdDirectories,
    ohosDirectoryUris: ohosDirectoryUris,
  );

  if (!saveToGallery && isOhosOperatingSystem && documentUri != null) {
    _logger.info('Using OHOS document storage to save file to $documentUri as $finalName');
    final createdFile = await ohos_channel.createOhosFile(
      parentUri: documentUri,
      fileName: finalName,
    );
    return FileSaveTarget(
      path: null,
      // Ownership transfers to Rust; Dart does not close this descriptor.
      fileDescriptor: createdFile.fileDescriptor,
      displayPath: createdFile.uri,
    );
  }

  // When saveToGallery is enabled, the cache directory is used so SAF is not needed
  if (!saveToGallery && androidSdkInt != null) {
    String? parentUri;
    if (documentUri != null || destinationPath.startsWith('content://')) {
      parentUri = documentUri ?? destinationPath;
    } else {
      final sdCardPath = getSdCardPath(destinationPath);
      if (sdCardPath != null) {
        final uriString = ContentUriHelper.encodeTreeUri(sdCardPath.path.parentPath());
        parentUri = 'content://com.android.externalstorage.documents/tree/${sdCardPath.sdCardId}:$uriString';
      }
    }

    if (parentUri != null) {
      _logger.info('Using SAF to save file to $parentUri as $finalName');
      final createdFile = await android_channel.createFileAndroid(
        parentUri: parentUri,
        fileName: finalName,
      );
      return FileSaveTarget(
        path: null,
        fileDescriptor: createdFile.fileDescriptor,
        displayPath: createdFile.uri,
      );
    }
  }

  return FileSaveTarget(
    path: destinationPath,
    fileDescriptor: null,
    displayPath: destinationPath,
  );
}

/// Prepares [target] for another attempt at the same file, e.g. after the
/// previous attempt was rejected because of a checksum mismatch.
///
/// The destination is kept, so the file is overwritten instead of being
/// created a second time under a numbered name.
Future<FileSaveTarget> reopenFileSaveTarget(FileSaveTarget target) async {
  final path = target.path;
  if (path != null) {
    // The server opens (and truncates) the path itself.
    return target;
  }

  // The descriptor of the previous attempt was consumed by Rust, so the
  // Android SAF / OHOS document has to be opened again. Ownership of the new
  // descriptor also transfers to Rust; Dart does not close it.
  _logger.info('Reopening ${target.displayPath}');
  final fileDescriptor = isOhosOperatingSystem
      ? await ohos_channel.openOhosFileForWriting(uri: target.displayPath)
      : await android_channel.openFileForWritingAndroid(uri: target.displayPath);
  return FileSaveTarget(
    path: null,
    fileDescriptor: fileDescriptor,
    displayPath: target.displayPath,
  );
}

/// Moves a file that has been written to the cache directory into the
/// OS gallery (Photos/Videos).
///
/// If the gallery rejects the file (unsupported format, missing permission,
/// not enough space, ...), the cached file is moved to [destinationDirectory]
/// as fallback. At this point the file is already fully received and the
/// sender was already told success, so failing the transfer would lose it.
///
/// Returns (savedToGallery, filePath):
/// - savedToGallery: true if saved to gallery, false if saved to directory
/// - filePath: absolute path or OHOS document URI (null when saved to gallery)
Future<(bool, String?)> saveCachedFileToGallery({
  required String cachedPath,
  required String destinationDirectory,
  required String fileName,
  required bool isImage,
  required Set<String> createdDirectories,
  Map<String, String>? ohosDirectoryUris,
}) async {
  if (isOhosOperatingSystem) {
    var savedToGallery = false;
    try {
      savedToGallery = await ohos_channel.saveOhosToGallery(
        path: cachedPath,
        fileName: fileName.fileName,
        isImage: isImage,
      );
    } catch (e, st) {
      // A rejected dialog, an unsupported format or a missing bridge method
      // must not discard the fully received cache file.
      _logger.warning('OHOS gallery save failed; using the destination directory instead', e, st);
    }

    if (savedToGallery) {
      await _deleteCachedFile(cachedPath);
      return (true, null);
    }

    final fallbackUri = await _copyCachedOhosFileToDestination(
      cachedPath: cachedPath,
      destinationDirectory: destinationDirectory,
      fileName: fileName,
    );
    if (fallbackUri != null) {
      await _deleteCachedFile(cachedPath);
      return (false, fallbackUri);
    }
  } else {
    try {
      isImage ? await Gal.putImage(cachedPath) : await Gal.putVideo(cachedPath);
    } on GalException catch (e) {
      _logger.warning('Could not save to gallery (${e.type.name}), moving to destination directory', e);
      return _moveCachedFileToPath(
        cachedPath: cachedPath,
        destinationDirectory: destinationDirectory,
        fileName: fileName,
        createdDirectories: createdDirectories,
      );
    }

    await _deleteCachedFile(cachedPath);
    return (true, null);
  }

  // This path is used when OHOS gallery saving was rejected and the selected
  // destination is an ordinary sandbox path rather than a document URI.
  return _moveCachedFileToPath(
    cachedPath: cachedPath,
    destinationDirectory: destinationDirectory,
    fileName: fileName,
    createdDirectories: createdDirectories,
    ohosDirectoryUris: ohosDirectoryUris,
  );
}

Future<(bool, String?)> _moveCachedFileToPath({
  required String cachedPath,
  required String destinationDirectory,
  required String fileName,
  required Set<String> createdDirectories,
  Map<String, String>? ohosDirectoryUris,
}) async {
  final (fallbackPath, _, _) = await digestFilePathAndPrepareDirectory(
    parentDirectory: destinationDirectory,
    fileName: fileName,
    createdDirectories: createdDirectories,
    ohosDirectoryUris: ohosDirectoryUris,
  );

  _logger.info('Moving file from $cachedPath to $fallbackPath');
  await File(cachedPath).rename(fallbackPath);
  return (false, fallbackPath);
}

Future<String?> _copyCachedOhosFileToDestination({
  required String cachedPath,
  required String destinationDirectory,
  required String fileName,
}) async {
  if (!isOhosDocumentUri(destinationDirectory)) {
    return null;
  }

  final components = sanitizeRelativeName(fileName);
  final directoryParts = components.take(components.length - 1).toList();
  final copied = await ohos_channel.copyOhosToDirectory(
    sourcePath: cachedPath,
    parentUri: destinationDirectory,
    fileName: components.last,
    relativePath: directoryParts.isEmpty ? null : directoryParts.join('/'),
  );
  return copied.uri;
}

Future<void> _deleteCachedFile(String cachedPath) async {
  try {
    await File(cachedPath).delete();
  } catch (e) {
    _logger.warning('Could not delete cached file after saving it', e);
  }
}

/// Turns the peer-supplied [fileName] into a relative name that stays inside
/// the destination directory.
///
/// Protocol v2 lets a name carry directory components, for folder transfers.
/// The peer chooses them, so they get the same treatment as the base name:
/// `..` and absolute names are refused outright rather than rewritten, since a
/// name that tries to leave the destination is not a name to guess at, and
/// every remaining component is sanitized. Without that, only the base name
/// was checked and a directory could still be named `con`, end in a dot or
/// carry control characters.
///
/// Throws `'Path traversal detected'` when the name tries to leave the
/// destination.
List<String> sanitizeRelativeName(String fileName) {
  final parts = p.split(fileName);

  final components = <String>[];
  for (final part in parts) {
    // `p.split` keeps the root of an absolute name ('/', 'C:\\', ...) as the
    // first component, so this catches absolute names as well.
    if (part == '..' || p.rootPrefix(part).isNotEmpty) {
      throw 'Path traversal detected';
    }
    // A '.' component (and the empty ones `p.split` can produce) addresses the
    // directory it is in, so it simply drops out.
    if (part == '.' || part.isEmpty) {
      continue;
    }
    components.add(rust_filename.sanitizeFileName(name: part));
  }

  // Everything collapsed, e.g. the name was empty or just '.'.
  if (components.isEmpty) {
    components.add(rust_filename.sanitizeFileName(name: ''));
  }

  return components;
}

/// If the name is already occupied, appends a number to the file name.
Future<(String, String?, String)> digestFilePathAndPrepareDirectory({
  required String parentDirectory,
  required String fileName,
  required Set<String> createdDirectories,
  Map<String, String>? ohosDirectoryUris,
}) async {
  final components = sanitizeRelativeName(fileName);
  fileName = components.join('/');

  if (isOhosDocumentUri(parentDirectory)) {
    return _prepareOhosDocumentDestination(
      rootUri: parentDirectory,
      components: components,
      createdDirectories: createdDirectories,
      directoryUris: ohosDirectoryUris,
    );
  }

  if (parentDirectory.startsWith('content://')) {
    final String documentUri;
    if (fileName.contains('/')) {
      try {
        await android_channel.createMissingDirectoriesAndroid(parentUri: parentDirectory, fileName: fileName, createdDirectories: createdDirectories);
      } catch (e) {
        _logger.warning('Could not create missing directories', e);
      }
      documentUri = ContentUriHelper.convertTreeUriToDocumentUri(treeUri: parentDirectory, suffix: fileName.parentPath());
    } else {
      // root directory
      documentUri = ContentUriHelper.convertTreeUriToDocumentUri(treeUri: parentDirectory, suffix: null);
    }

    // destinationUri is for the history
    // documentUri is for SAF to save the file, it should point to the parent directory
    final destinationUri = ContentUriHelper.convertTreeUriToDocumentUri(treeUri: parentDirectory, suffix: fileName);
    return (destinationUri, documentUri, p.basename(fileName));
  }

  final actualFileName = components.last;
  final dir = p.joinAll([parentDirectory, ...components.take(components.length - 1)]);

  if (components.length > 1) {
    // Second gate: the components above cannot escape on their own, but the
    // resulting directory is what is about to be created.
    if (!p.isWithin(parentDirectory, dir)) {
      throw 'Path traversal detected';
    }
  }

  // The destination directory may not exist anymore, e.g. because it was deleted
  // or is on a drive that is no longer mounted. This also creates the
  // sub-directories of a folder transfer. Errors are propagated so that the
  // caller fails the upload instead of writing to a path that cannot be opened.
  Directory(dir).createSync(recursive: true);

  String destinationPath;
  int counter = 1;
  do {
    destinationPath = counter == 1 ? p.join(dir, actualFileName) : p.join(dir, actualFileName.withCount(counter));
    counter++;
  } while (await FileSystemEntity.type(destinationPath, followLinks: false) != FileSystemEntityType.notFound);
  return (destinationPath, null, p.basename(destinationPath));
}

Future<(String, String?, String)> _prepareOhosDocumentDestination({
  required String rootUri,
  required List<String> components,
  required Set<String> createdDirectories,
  Map<String, String>? directoryUris,
}) async {
  var parentUri = rootUri;
  var relativeDirectory = '';
  for (var i = 0; i < components.length - 1; i++) {
    final directoryName = components[i];
    relativeDirectory = relativeDirectory.isEmpty ? directoryName : '$relativeDirectory/$directoryName';
    final cachedUri = directoryUris?[relativeDirectory];

    if (cachedUri != null) {
      parentUri = cachedUri;
      continue;
    }

    if (!createdDirectories.contains(relativeDirectory)) {
      final createdUri = await ohos_channel.createOhosDirectory(
        parentUri: parentUri,
        directoryName: directoryName,
      );
      parentUri = createdUri ?? appendOhosDocumentUriComponent(parentUri, directoryName);
      createdDirectories.add(relativeDirectory);
    } else {
      // Another file already created this directory. Prefer the URI returned
      // by that call; otherwise derive the same child from its actual parent.
      parentUri = appendOhosDocumentUriComponent(parentUri, directoryName);
    }
    directoryUris?[relativeDirectory] = parentUri;
  }

  final finalName = components.last;
  // createFile performs collision handling natively and may choose a numbered
  // name. Its returned URI/name is authoritative for display and history.
  return (appendOhosDocumentUriComponent(parentUri, finalName), parentUri, finalName);
}

final _sdCardPathRegex = RegExp(r'^/storage/([A-Fa-f0-9]{4}-[A-Fa-f0-9]{4})/(.*)$');

class SdCardPath {
  final String sdCardId;
  final String path;

  SdCardPath(this.sdCardId, this.path);
}

/// Checks if the [path] is on the SD card and returns the SD card path.
/// Returns `null` if the [path] is not on the SD card.
/// Only works on Android.
SdCardPath? getSdCardPath(String path) {
  final match = _sdCardPathRegex.firstMatch(path);
  if (match == null) {
    return null;
  }
  return SdCardPath(match.group(1)!, match.group(2)!);
}
