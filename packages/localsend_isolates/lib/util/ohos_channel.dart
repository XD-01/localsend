import 'package:flutter/services.dart';

const _methodChannel = MethodChannel('org.localsend.localsend_app/localsend');

class OhosCreatedFile {
  final String uri;

  /// An owned writable file descriptor. Ownership is transferred to Rust, which
  /// closes it after the upload/download attempt. Dart must not close it.
  final int fileDescriptor;

  const OhosCreatedFile({
    required this.uri,
    required this.fileDescriptor,
  });
}

class OhosCopiedFile {
  final String uri;
  final String? name;

  const OhosCopiedFile({required this.uri, this.name});
}

/// Opens [uri] read-only and returns its file descriptor.
///
/// The descriptor intentionally remains open when this method returns.
/// Ownership is transferred to Rust, which closes it after reading; Dart must
/// not close it.
Future<int> getOhosFileDescriptor({required String uri}) async {
  final fileDescriptor = await _invokeInt('getFileDescriptor', {'uri': uri});
  if (fileDescriptor == null) {
    throw StateError('OHOS returned no file descriptor for $uri');
  }
  return fileDescriptor;
}

/// Creates a file in [parentUri] and returns its document URI and open
/// writable descriptor.
///
/// The descriptor is owned by Rust after this call and must not be closed by
/// Dart.
Future<OhosCreatedFile> createOhosFile({
  required String parentUri,
  required String fileName,
}) async {
  final result = await _invokeMap('createFile', {
    'parentUri': parentUri,
    'fileName': fileName,
  });
  final uri = _string(result, 'uri');
  final fileDescriptor = _int(result, 'fd');
  if (uri == null || fileDescriptor == null) {
    throw const FormatException('Invalid createFile result from OHOS bridge');
  }
  return OhosCreatedFile(uri: uri, fileDescriptor: fileDescriptor);
}

/// Opens an existing OHOS document for writing and truncates it.
///
/// The returned descriptor is owned by Rust after this call and must not be
/// closed by Dart.
Future<int> openOhosFileForWriting({required String uri}) async {
  final fileDescriptor = await _invokeInt('openFileForWriting', {'uri': uri});
  if (fileDescriptor == null) {
    throw StateError('OHOS returned no file descriptor for $uri');
  }
  return fileDescriptor;
}

/// Creates [directoryName] below [parentUri].
///
/// Newer native implementations return the child document URI. `null` means
/// that the bridge only confirms success; callers must derive the child URI
/// themselves.
Future<String?> createOhosDirectory({
  String? parentUri,
  String? documentUri,
  required String directoryName,
}) async {
  final result = await _invoke<Object?>('createDirectory', {
    'parentUri': parentUri,
    'documentUri': documentUri,
    'directoryName': directoryName,
  });
  if (result == null) {
    return null;
  }
  if (result is String) {
    return result.isEmpty ? null : result;
  }
  if (result is Map) {
    return _string(result, 'uri') ?? _string(result, 'documentUri');
  }
  throw FormatException('Unexpected createDirectory result: ${result.runtimeType}');
}

Future<bool> persistOhosUri({required String uri}) async {
  return await _invoke<bool>('persistUri', {'uri': uri}) ?? false;
}

Future<bool> saveOhosToGallery({
  required String path,
  required String fileName,
  required bool isImage,
}) async {
  return await _invoke<bool>('saveToGallery', {
        'path': path,
        'fileName': fileName,
        'isImage': isImage,
      }) ??
      false;
}

/// Copies a fully received cache file into an OHOS document directory.
///
/// [relativePath] is the sanitized directory portion below [parentUri]; the
/// native implementation creates it recursively when needed.
Future<OhosCopiedFile> copyOhosToDirectory({
  required String sourcePath,
  required String parentUri,
  required String fileName,
  String? relativePath,
}) async {
  final result = await _invokeMap('copyToDirectory', {
    'sourcePath': sourcePath,
    'parentUri': parentUri,
    'fileName': fileName,
    'relativePath': relativePath,
  });
  final uri = _string(result, 'uri');
  if (uri == null) {
    throw const FormatException('Invalid copyToDirectory result from OHOS bridge: uri is required');
  }
  return OhosCopiedFile(uri: uri, name: _string(result, 'name'));
}

Future<void> startOhosTransferTask({
  required String title,
  required String text,
}) async {
  await _invoke<void>('startTransferTask', {'title': title, 'text': text});
}

Future<void> updateOhosTransferTask({
  required String title,
  required String text,
}) async {
  await _invoke<void>('updateTransferTask', {'title': title, 'text': text});
}

Future<void> stopOhosTransferTask() async {
  await _invoke<void>('stopTransferTask');
}

Future<T?> _invoke<T>(String method, [Object? arguments]) async {
  return await _methodChannel.invokeMethod<T>(method, arguments);
}

/// Closes a descriptor that could not be handed to Rust. Never throws during
/// error cleanup. Do not call this after invoking a Rust transfer method.
Future<void> closeOhosFdBestEffort(int fd) async {
  try {
    await _invoke<void>('closeFd', {'fd': fd});
  } catch (_) {
    // The original transfer error is more useful than cleanup failure.
  }
}

Future<int?> _invokeInt(String method, [Object? arguments]) async {
  final result = await _invoke<Object?>(method, arguments);
  return _intValue(result);
}

Future<Map> _invokeMap(String method, [Object? arguments]) async {
  final result = await _invoke<Object?>(method, arguments);
  if (result is Map) {
    return result;
  }
  throw FormatException('Expected Map from $method, got ${result.runtimeType}');
}

String? _string(Map map, String key) {
  final value = map[key];
  return value is String && value.isNotEmpty ? value : null;
}

int? _int(Map map, String key) {
  return _intValue(map[key]);
}

int? _intValue(Object? value) {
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
