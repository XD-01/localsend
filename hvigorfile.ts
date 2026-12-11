import path from 'path'
import { appTasks } from '@ohos/hvigor-ohos-plugin';
import { flutterHvigorPlugin } from './tools/flutter-hvigor-plugin';

const flutterProjectPath = path.resolve(__dirname, 'app')

export default {
    system: appTasks,  /* Built-in plugin of Hvigor. It cannot be modified. */
    plugins:[flutterHvigorPlugin(flutterProjectPath, 0, __dirname)]
}
