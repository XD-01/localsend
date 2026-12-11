import 'dart:io';

// Flutter-OH exposes an OHOS TargetPlatform value, but some Dart test/VM embeddings
// do not provide the convenience `isOhosOperatingSystem` getter. The operating system
// string works consistently across the supported OHOS Dart versions.
bool get isOhosOperatingSystem => Platform.operatingSystem == 'ohos';

/// Whether [path] identifies a document/provider URI that Rust cannot open as
/// a regular filesystem path and that therefore needs a native file
/// descriptor.
///
/// Android only supports SAF `content://` URIs. On OHOS, absolute sandbox
/// paths stay regular paths, while document and provider URIs (including
/// `file://`, `datashare://` and `content://`) must be resolved by the native
/// bridge. Do not treat every Android `file://` URI as a SAF URI.
bool requiresNativeFileDescriptor(String? path) {
  if (path == null || path.isEmpty) {
    return false;
  }
  if (Platform.isAndroid) {
    return path.startsWith('content://');
  }
  if (isOhosOperatingSystem) {
    if (path.startsWith('/')) {
      return false;
    }
    return Uri.tryParse(path)?.hasScheme ?? false;
  }
  return false;
}

/// Whether [path] is an OHOS document URI backed by the `file://` hierarchy.
bool isOhosDocumentUri(String? path) {
  return isOhosOperatingSystem && path?.startsWith('file://') == true;
}

/// Appends [name] to a hierarchical OHOS document [parentUri].
///
/// The existing URI prefix and its percent-encoding are preserved. Only the
/// new path component is encoded, and an existing query/fragment is retained.
/// This function does not convert the URI to a filesystem path.
String appendOhosDocumentUriComponent(String parentUri, String name) {
  final parsed = Uri.parse(parentUri);
  if (!parsed.hasScheme) {
    throw ArgumentError.value(parentUri, 'parentUri', 'Expected an OHOS document URI');
  }

  var pathEnd = parentUri.length;
  final queryIndex = parentUri.indexOf('?');
  if (queryIndex != -1 && queryIndex < pathEnd) {
    pathEnd = queryIndex;
  }
  final fragmentIndex = parentUri.indexOf('#');
  if (fragmentIndex != -1 && fragmentIndex < pathEnd) {
    pathEnd = fragmentIndex;
  }

  var pathPrefix = parentUri.substring(0, pathEnd);
  if (pathPrefix.endsWith('/')) {
    pathPrefix = pathPrefix.substring(0, pathPrefix.length - 1);
  }
  final suffix = parentUri.substring(pathEnd);
  return '$pathPrefix/${Uri.encodeComponent(name)}$suffix';
}
