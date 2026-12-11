import 'package:flutter/material.dart';
import 'package:localsend_app/util/native/channel/android_channel.dart' as android_channel;
import 'package:localsend_app/util/native/channel/ohos_channel.dart';
import 'package:localsend_app/util/native/ohos_platform.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/widget/dialogs/cannot_open_file_dialog.dart';
import 'package:localsend_isolates/model/file_type.dart';
import 'package:logging/logging.dart';
import 'package:open_file/open_file.dart';
import 'package:permission_handler/permission_handler.dart';

final _logger = Logger('OpenFile');

/// Opens the selected file which is stored on the device.
Future<void> openFile(
  BuildContext context,
  FileType fileType,
  String filePath, {
  void Function()? onDeleteTap,
}) async {
  if ((fileType == FileType.apk || filePath.toLowerCase().endsWith('.apk')) && checkPlatform([TargetPlatform.android])) {
    await Permission.requestInstallPackages.request();
  }

  if (isOhosPlatform) {
    var opened = false;
    try {
      final uri = Uri.tryParse(filePath)?.hasScheme == true ? filePath : await getOhosUriForPath(filePath);
      opened = await openOhosDocument(uri);
    } catch (e) {
      _logger.warning('Could not open OHOS file: $filePath', e);
    }
    if (!opened && context.mounted) {
      await CannotOpenFileDialog.open(context, filePath, onDeleteTap);
    }
    return;
  }

  if (filePath.startsWith('content://')) {
    await android_channel.openContentUri(uri: filePath);
    return;
  }

  final fileOpenResult = await OpenFile.open(filePath);
  if (fileOpenResult.type != ResultType.done && context.mounted) {
    await CannotOpenFileDialog.open(context, filePath, onDeleteTap);
  }
}
