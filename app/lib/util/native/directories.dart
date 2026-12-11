import 'dart:io' show Directory, FileSystemException, Platform;

import 'package:flutter/foundation.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart';
import 'package:localsend_app/util/native/channel/ohos_channel.dart';
import 'package:localsend_app/util/native/ohos_platform.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart' as path;

final _logger = Logger('Directories');

Future<String> getDefaultDestinationDirectory() async {
  if (isOhosPlatform) {
    try {
      final downloads = await getOhosDownloadsDirectory();
      if (downloads != null && downloads.isNotEmpty) {
        return downloads;
      }
    } catch (e) {
      _logger.warning('Could not get OHOS downloads directory', e);
    }
    try {
      final filesDirectory = await getOhosFilesDirectory();
      if (filesDirectory != null && filesDirectory.isNotEmpty) {
        return '$filesDirectory/Downloads';
      }
    } catch (e) {
      _logger.warning('Could not get OHOS files directory', e);
    }
    return (await Directory.systemTemp.createTemp('localsend-downloads-')).path;
  }

  if (defaultTargetPlatform == TargetPlatform.android) {
    return await getDownloadsDirectoryAndroid() ?? '/storage/emulated/0/Download';
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return (await path.getApplicationDocumentsDirectory()).path;
  }

  var downloadDir = await path.getDownloadsDirectory();
  if (downloadDir == null) {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      downloadDir = Directory('${Platform.environment['HOMEPATH']}/Downloads');
      if (!downloadDir.existsSync()) {
        downloadDir = Directory(Platform.environment['HOMEPATH']!);
      }
    } else {
      downloadDir = Directory('${Platform.environment['HOME']}/Downloads');
      if (!downloadDir.existsSync()) {
        downloadDir = Directory(Platform.environment['HOME']!);
      }
    }
  }
  try {
    // Downloads may be a link, including the macOS sandbox Downloads folder.
    return (await downloadDir.resolveSymbolicLinks()).replaceAll('\\', '/');
  } on FileSystemException {
    // Keep the path from the platform provider if it cannot be resolved.
  }
  return downloadDir.path.replaceAll('\\', '/');
}

Future<String> getCacheDirectory() async {
  if (isOhosPlatform) {
    try {
      final cacheDirectory = await getOhosCacheDirectory();
      if (cacheDirectory != null && cacheDirectory.isNotEmpty) {
        final dir = Directory(cacheDirectory);
        await dir.create(recursive: true);
        return dir.path;
      }
    } catch (e) {
      _logger.warning('Could not get OHOS cache directory, using path_provider fallback', e);
    }
  }

  final dir = await path.getTemporaryDirectory();
  await dir.create(recursive: true);
  return dir.path;
}
