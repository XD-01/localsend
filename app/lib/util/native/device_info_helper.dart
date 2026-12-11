import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:localsend_app/util/native/channel/ohos_channel.dart';
import 'package:localsend_app/util/native/ohos_platform.dart';
import 'package:localsend_isolates/model/device.dart';
import 'package:localsend_isolates/model/device_info_result.dart';
import 'package:logging/logging.dart';
// ignore: implementation_imports
import 'package:slang/src/builder/model/enums.dart';
// ignore: implementation_imports
import 'package:slang/src/builder/utils/string_extensions.dart';

final _logger = Logger('DeviceInfoHelper');

Future<DeviceInfoResult> getDeviceInfo() async {
  final plugin = DeviceInfoPlugin();
  final DeviceType deviceType;
  String? deviceModel;
  int? androidSdkInt;

  if (kIsWeb) {
    deviceType = DeviceType.web;
    final deviceInfo = await plugin.webBrowserInfo;
    deviceModel = deviceInfo.browserName.humanName;
  } else {
    if (isOhosPlatform || defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
      deviceType = DeviceType.mobile;
    } else {
      deviceType = DeviceType.desktop;
    }

    if (isOhosPlatform) {
      try {
        final info = await getOhosDeviceInfo();
        deviceModel = info.model.isNotEmpty ? info.model : info.name;
      } catch (e, stackTrace) {
        _logger.warning('Could not get OHOS device model', e, stackTrace);
        deviceModel = 'HarmonyOS';
      }
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      final deviceInfo = await plugin.androidInfo;
      deviceModel = deviceInfo.brand.toCase(CaseStyle.pascal);
      androidSdkInt = deviceInfo.version.sdkInt;
    } else if (defaultTargetPlatform == TargetPlatform.iOS) {
      final deviceInfo = await plugin.iosInfo;
      deviceModel = deviceInfo.localizedModel;
    } else if (defaultTargetPlatform == TargetPlatform.linux) {
      deviceModel = 'Linux';
    } else if (defaultTargetPlatform == TargetPlatform.macOS) {
      deviceModel = 'macOS';
    } else if (defaultTargetPlatform == TargetPlatform.windows) {
      deviceModel = 'Windows';
    } else if (defaultTargetPlatform == TargetPlatform.fuchsia) {
      deviceModel = 'Fuchsia';
    }
  }

  return DeviceInfoResult(
    deviceType: deviceType,
    deviceModel: deviceModel,
    androidSdkInt: androidSdkInt,
  );
}

Future<String?> getDeviceName() async {
  if (defaultTargetPlatform == TargetPlatform.android) {
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      final name = info.name.trim();
      if (name.isNotEmpty) {
        return name;
      }
      final model = info.model.trim();
      return model.isEmpty ? null : model;
    } catch (e, stackTrace) {
      _logger.warning('Could not get Android device name', e, stackTrace);
      return null;
    }
  }

  if (isOhosPlatform) {
    try {
      final info = await getOhosDeviceInfo();
      if (info.name.isNotEmpty) {
        return info.name;
      }
      return info.model.isEmpty ? null : info.model;
    } catch (e, stackTrace) {
      _logger.warning('Could not get OHOS device name', e, stackTrace);
      return null;
    }
  }

  if (defaultTargetPlatform == TargetPlatform.macOS) {
    final result = await Process.run('scutil', ['--get', 'ComputerName']);
    return result.stdout.toString().trim();
  }

  return Platform.localHostname;
}

extension on BrowserName {
  String? get humanName {
    switch (this) {
      case BrowserName.firefox:
        return 'Firefox';
      case BrowserName.samsungInternet:
        return 'Samsung Internet';
      case BrowserName.opera:
        return 'Opera';
      case BrowserName.msie:
        return 'Internet Explorer';
      case BrowserName.edge:
        return 'Microsoft Edge';
      case BrowserName.chrome:
        return 'Google Chrome';
      case BrowserName.safari:
        return 'Safari';
      case BrowserName.unknown:
        return null;
    }
  }
}
