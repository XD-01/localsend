// Keep web builds free of dart:io while allowing official Flutter SDKs, whose
// TargetPlatform enum has no ohos value, to compile the same call sites.
export 'ohos_platform_stub.dart' if (dart.library.io) 'ohos_platform_io.dart';
