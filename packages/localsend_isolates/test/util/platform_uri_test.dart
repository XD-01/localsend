import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_isolates/util/platform_uri.dart';

void main() {
  group('OHOS document URI construction', () {
    test('preserves the URI authority and query while appending a segment', () {
      final uri = appendOhosDocumentUriComponent(
        'file://docs/storage/Users/currentUser/Documents?foo=bar',
        'My Folder',
      );
      expect(uri, 'file://docs/storage/Users/currentUser/Documents/My%20Folder?foo=bar');
    });

    test('does not duplicate a trailing slash', () {
      final uri = appendOhosDocumentUriComponent('file://docs/Documents/', 'a');
      expect(uri, 'file://docs/Documents/a');
    });
  });

  // requiresNativeFileDescriptor and isOhosDocumentUri depend on dart:io's
  // operatingSystem. The host test VM is not OHOS; Android behavior is covered
  // by the existing file saver tests. Device-specific URI behavior must be
  // exercised on an OHOS device.
}
