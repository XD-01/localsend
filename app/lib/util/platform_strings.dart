import 'package:flutter/foundation.dart';
import 'package:localsend_app/util/native/ohos_platform.dart';

extension TargetPlatformExt on TargetPlatform {
  String get humanName {
    if (isOhosPlatform) {
      return 'HarmonyOS';
    }
    switch (this) {
      case TargetPlatform.android:
        return 'Android';
      case TargetPlatform.fuchsia:
        return 'Fuchsia';
      case TargetPlatform.iOS:
        return 'iOS';
      case TargetPlatform.linux:
        return 'Linux';
      case TargetPlatform.macOS:
        return 'macOS';
      case TargetPlatform.windows:
        return 'Windows';
      default:
        // Required for exhaustiveness with Flutter-OH; unreachable on the
        // official SDK because all known values are handled above.
        return 'HarmonyOS';
    }
  }
}
