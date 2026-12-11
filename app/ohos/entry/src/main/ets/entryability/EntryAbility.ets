import { AbilityConstant, Want } from '@kit.AbilityKit';
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { LocalSendBridge } from '../bridge/LocalSendBridge';

export default class EntryAbility extends FlutterAbility {
  private localSendBridge: LocalSendBridge | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onCreate(want, launchParam);
    if (this.localSendBridge === null) {
      this.localSendBridge = new LocalSendBridge(this.context);
    }
    this.localSendBridge.acceptWant(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onNewWant(want, launchParam);
    this.localSendBridge?.acceptWant(want);
  }

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine);
    GeneratedPluginRegistrant.registerWith(flutterEngine);
    if (this.localSendBridge === null) {
      this.localSendBridge = new LocalSendBridge(this.context);
    }
    this.localSendBridge.configure(flutterEngine);
  }

  onDestroy(): void {
    this.localSendBridge?.release();
    this.localSendBridge = null;
    super.onDestroy();
  }
}
