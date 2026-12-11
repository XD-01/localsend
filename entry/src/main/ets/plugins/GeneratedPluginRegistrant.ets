import { FlutterEngine, Log } from '@ohos/flutter_ohos';
import PhotoManagerPlugin from 'photo_manager';

/**
 * Generated file. Do not edit.
 * This file is based on the OHOS plugins in app/.flutter-plugins-dependencies.
 * It is checked in so a fresh DevEco checkout can resolve EntryAbility without
 * first running Flutter's code generation.
 */

const TAG = "GeneratedPluginRegistrant";

export class GeneratedPluginRegistrant {
  static registerWith(flutterEngine: FlutterEngine) {
    try {
      flutterEngine.getPlugins()?.add(new PhotoManagerPlugin());
    } catch (e) {
      Log.e(TAG, "Tried to register plugins with FlutterEngine (" + flutterEngine + ") failed.");
      Log.e(TAG, "Received exception while registering", e);
    }
  }
}
