import path from 'path'
import { injectNativeModules } from './tools/flutter-hvigor-plugin';

const flutterProjectPath = path.resolve(__dirname, 'app')

injectNativeModules(__dirname, flutterProjectPath)
