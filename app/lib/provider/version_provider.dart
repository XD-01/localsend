import 'package:localsend_app/util/native/channel/ohos_channel.dart';
import 'package:localsend_app/util/native/ohos_platform.dart';
import 'package:logging/logging.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:refena_flutter/refena_flutter.dart';

final _logger = Logger('VersionProvider');
const _fallbackVersion = '1.19.0';
const _fallbackBuildNumber = '65';

class VersionData {
  final String version;
  final String buildNumber;
  final String combinedString;

  VersionData({
    required this.version,
    required this.buildNumber,
  }) : combinedString = '$version ($buildNumber)';
}

Future<VersionData> getAppVersion() async {
  if (isOhosPlatform) {
    try {
      final info = await getOhosVersion();
      if (info != null && info.version.isNotEmpty && info.buildNumber.isNotEmpty) {
        return VersionData(version: info.version, buildNumber: info.buildNumber);
      }
      _logger.warning('OHOS bridge returned an incomplete app version');
    } catch (e, stackTrace) {
      _logger.warning('Could not get OHOS app version, using fallback', e, stackTrace);
    }
    return VersionData(version: _fallbackVersion, buildNumber: _fallbackBuildNumber);
  }

  final info = await PackageInfo.fromPlatform();
  return VersionData(
    version: info.version,
    buildNumber: info.buildNumber,
  );
}

final versionProvider = FutureProvider((ref) async {
  return await getAppVersion();
}, debugLabel: 'VersionProvider');
