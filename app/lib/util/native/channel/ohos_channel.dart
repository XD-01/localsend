import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

const _methodChannel = MethodChannel('org.localsend.localsend_app/localsend');
final _logger = Logger('OhosChannel');

class OhosFileInfo {
  final String uri;
  final String name;
  final int size;
  final String? lastModified;
  final String? relativePath;

  const OhosFileInfo({
    required this.uri,
    required this.name,
    required this.size,
    required this.lastModified,
    this.relativePath,
  });
}

class OhosPickDirectoryResult {
  final String directoryUri;
  final List<OhosFileInfo> files;

  const OhosPickDirectoryResult({
    required this.directoryUri,
    required this.files,
  });
}

class OhosSharedContent {
  final List<OhosFileInfo> files;
  final List<String> texts;

  const OhosSharedContent({required this.files, required this.texts});
}

class OhosDeviceInfo {
  final String model;
  final String name;

  const OhosDeviceInfo({
    required this.model,
    required this.name,
  });
}

class OhosVersionInfo {
  final String version;
  final String buildNumber;

  const OhosVersionInfo({
    required this.version,
    required this.buildNumber,
  });
}

class OhosCreatedFile {
  final String uri;
  final int fileDescriptor;

  const OhosCreatedFile({
    required this.uri,
    required this.fileDescriptor,
  });
}

Future<OhosDeviceInfo> getOhosDeviceInfo() async {
  final result = await _invokeMap('getDeviceInfo');
  if (result == null) {
    throw const FormatException('Expected device info from OHOS bridge');
  }
  return OhosDeviceInfo(
    model: _string(result, 'model') ?? '',
    name: _string(result, 'name') ?? '',
  );
}

Future<String?> getOhosFilesDirectory() => _invokeString('getFilesDirectory');

Future<String?> getOhosCacheDirectory() => _invokeString('getCacheDirectory');

Future<String?> getOhosDownloadsDirectory() => _invokeString('getDownloadsDirectory');

Future<OhosVersionInfo?> getOhosVersion() async {
  final result = await _invokeMap('getVersion');
  if (result == null) {
    return null;
  }
  return OhosVersionInfo(
    version: _string(result, 'version') ?? '',
    buildNumber: _string(result, 'buildNumber') ?? '',
  );
}

Future<bool> getOhosSystemAnimationsEnabled() async {
  return await _invokeMethod<bool>('getSystemAnimationsEnabled') ?? true;
}

Future<void> setOhosKeepScreenOn(bool enabled) async {
  await _invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
}

Future<List<OhosFileInfo>?> pickOhosFiles() async {
  try {
    final result = await _invokeMethod<List>('pickFiles');
    return result?.whereType<Map>().map(_parseFileInfo).toList();
  } on PlatformException catch (e) {
    if (_isCancellation(e)) {
      return null;
    }
    rethrow;
  }
}

Future<List<OhosFileInfo>?> pickOhosMedia() async {
  try {
    final result = await _invokeMethod<List>('pickMedia');
    return result?.whereType<Map>().map(_parseFileInfo).toList();
  } on PlatformException catch (e) {
    if (_isCancellation(e)) {
      return null;
    }
    rethrow;
  }
}

Future<OhosPickDirectoryResult?> pickOhosDirectory() async {
  try {
    final result = await _invokeMap('pickDirectory');
    if (result == null) {
      return null;
    }

    final files = result['files'];
    return OhosPickDirectoryResult(
      directoryUri: _string(result, 'directoryUri') ?? '',
      files: files is List ? files.whereType<Map>().map(_parseFileInfo).toList() : const [],
    );
  } on PlatformException catch (e) {
    if (_isCancellation(e)) {
      return null;
    }
    // In particular, FOLDER_PICKER_UNSUPPORTED must remain visible to the UI.
    rethrow;
  }
}

Future<String?> pickOhosDirectoryPath() async {
  try {
    return await _invokeString('pickDirectoryPath');
  } on PlatformException catch (e) {
    if (_isCancellation(e)) {
      return null;
    }
    rethrow;
  }
}

Future<int?> getOhosFileDescriptor(String uri) async {
  return await _invokeMethod<int>('getFileDescriptor', {'uri': uri});
}

Future<OhosFileInfo> getOhosFileInfo(String uri) async {
  final result = await _invokeMap('getFileInfo', {'uri': uri});
  if (result == null) {
    throw FormatException('Expected file info for $uri');
  }
  return _parseFileInfo(result);
}

Future<void> closeOhosFd(int fd) async {
  await _invokeMethod<void>('closeFd', {'fd': fd});
}

Future<String> getOhosUriForPath(String path) async {
  final uri = await _invokeString('getUriForPath', {'path': path});
  if (uri == null) {
    throw FormatException('Expected a file URI for $path');
  }
  return uri;
}

Future<OhosCreatedFile> createOhosFile({
  required String parentUri,
  required String fileName,
}) async {
  final result = await _invokeMap('createFile', {
    'parentUri': parentUri,
    'fileName': fileName,
  });
  if (result == null) {
    throw const FormatException('Expected created file info from OHOS bridge');
  }
  final uri = _string(result, 'uri');
  final fd = _int(result, 'fd');
  if (uri == null || fd == null) {
    throw const FormatException('Invalid createFile result from OHOS bridge');
  }
  return OhosCreatedFile(uri: uri, fileDescriptor: fd);
}

Future<int?> openOhosFileForWriting(String uri) async {
  return await _invokeMethod<int>('openFileForWriting', {'uri': uri});
}

Future<void> createOhosDirectory({
  String? parentUri,
  String? documentUri,
  required String directoryName,
}) async {
  await _invokeMethod<void>('createDirectory', {
    'parentUri': parentUri,
    'documentUri': documentUri,
    'directoryName': directoryName,
  });
}

Future<bool> persistOhosUri(String uri) async {
  return await _invokeMethod<bool>('persistUri', {'uri': uri}) ?? false;
}

Future<bool> saveOhosToGallery({
  required String path,
  required String fileName,
  required bool isImage,
}) async {
  return await _invokeMethod<bool>('saveToGallery', {
        'path': path,
        'fileName': fileName,
        'isImage': isImage,
      }) ??
      false;
}

Future<bool> openOhosDocument(String uri) async {
  return await _invokeMethod<bool>('openDocument', {'uri': uri}) ?? false;
}

Future<void> startOhosTransferTask({
  required String title,
  required String text,
}) async {
  await _invokeMethod<void>('startTransferTask', {'title': title, 'text': text});
}

Future<void> updateOhosTransferTask({
  String? title,
  String? text,
}) async {
  await _invokeMethod<void>('updateTransferTask', {
    'title': title,
    'text': text,
  });
}

Future<void> stopOhosTransferTask() async {
  await _invokeMethod<void>('stopTransferTask');
}

/// The native side consumes and removes pending shared files and texts.
Future<OhosSharedContent> consumeOhosSharedContent() async {
  try {
    final result = await _invokeMap('consumeSharedContent');
    final files = result?['files'];
    final texts = result?['texts'];
    return OhosSharedContent(
      files: files is List ? files.whereType<Map>().map(_parseFileInfo).toList() : const [],
      texts: texts is List ? texts.whereType<String>().where((text) => text.trim().isNotEmpty).toList() : const [],
    );
  } catch (e, stackTrace) {
    _logger.warning('Could not consume OHOS shared content', e, stackTrace);
    return const OhosSharedContent(files: [], texts: []);
  }
}

/// Backwards-compatible file-only view for callers that do not handle text.
Future<List<OhosFileInfo>> consumeOhosSharedFiles() async {
  final content = await consumeOhosSharedContent();
  return content.files;
}

/// Alias for callers that explicitly poll the initial share queue.
Future<List<OhosFileInfo>> getInitialOhosSharedFiles() => consumeOhosSharedFiles();

/// Optional on OHOS. The current bridge may not implement system date patterns;
/// callers should fall back to intl when this returns null.
Future<({String? datePattern, String? timePattern})> getOhosDateTimePatterns() async {
  String? datePattern;
  String? timePattern;
  try {
    datePattern = await _invokeMethod<String>('getDateFormat');
  } on MissingPluginException {
    // No OHOS bridge implementation; both values use the intl fallback.
  } catch (e) {
    _logger.fine('Could not get OHOS date pattern: $e');
  }
  try {
    timePattern = await _invokeMethod<String>('getTimeFormat');
  } on MissingPluginException {
    // No OHOS bridge implementation; both values use the intl fallback.
  } catch (e) {
    _logger.fine('Could not get OHOS time pattern: $e');
  }
  return (datePattern: datePattern, timePattern: timePattern);
}

bool _isCancellation(PlatformException error) {
  return error.code == 'CANCELED' || error.code == 'CANCELLED';
}

Future<T?> _invokeMethod<T>(String method, [Object? arguments]) async {
  return await _methodChannel.invokeMethod<T>(method, arguments);
}

Future<Map?> _invokeMap(String method, [Object? arguments]) async {
  final result = await _invokeMethod<Object>(method, arguments);
  if (result == null) {
    return null;
  }
  if (result is Map) {
    return result;
  }
  throw FormatException('Expected Map from $method, got ${result.runtimeType}');
}

Future<String?> _invokeString(String method, [Object? arguments]) async {
  final result = await _invokeMethod<String>(method, arguments);
  return result?.trim().isEmpty == true ? null : result;
}

OhosFileInfo _parseFileInfo(Map raw) {
  final map = raw;
  final uri = _string(map, 'uri');
  final name = _string(map, 'name');
  if (uri == null || name == null) {
    throw const FormatException('Invalid OHOS file info: uri and name are required');
  }
  return OhosFileInfo(
    uri: uri,
    name: name,
    size: _int(map, 'size') ?? 0,
    lastModified: _string(map, 'lastModified'),
    relativePath: _string(map, 'relativePath'),
  );
}

String? _string(Map map, String key) {
  final value = map[key];
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return null;
}

int? _int(Map map, String key) {
  final value = map[key];
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}
