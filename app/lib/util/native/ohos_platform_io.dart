import 'dart:io';

import 'package:flutter/foundation.dart';

bool get isOhosPlatform => !kIsWeb && Platform.operatingSystem == 'ohos';
