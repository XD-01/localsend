import { bundleManager, common, Want, wantConstant } from '@kit.AbilityKit';
import { i18n, intl } from '@kit.LocalizationKit';
import wantAgent, { WantAgent } from '@ohos.app.ability.wantAgent';
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit';
import { fileIo, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { systemShare } from '@kit.ShareKit';
import { window } from '@kit.ArkUI';
import { FlutterEngine, MethodChannel, MethodCall, MethodResult } from '@ohos/flutter_ohos';

const CHANNEL_NAME = 'org.localsend.localsend_app/localsend';
const LogTag = 'LocalSendBridge';
// DocumentViewPicker commonly completes with this generic I/O error when the
// user leaves the picker without selecting anything. Only select() maps it to
// cancellation; the same code from later fs operations remains an I/O error.
const PICKER_CANCEL_CODE = 13900042;
const EEXIST = 13900015;
// Linux/OHOS O_EXCL. fileIo.OpenMode does not expose it in the public enum,
// but open() forwards the flags to the kernel/provider. Together with CREATE
// it makes "create only when absent" atomic and prevents overwriting an
// existing destination after a failed or concurrent transfer.
const OPEN_EXCL = 0o200;

type ArgMap = Map<string, ESObject>;
type ResultMap = Map<string, ESObject>;

interface SharedFile {
  uri: string;
  name: string;
  size: number;
  lastModified: string | null;
}

interface DirectoryFile extends SharedFile {
  relativePath: string;
}

interface TransferTaskState {
  started: boolean;
  title: string;
  text: string;
}

interface SharedText {
  text: string;
}

interface SharedContent {
  files: SharedFile[];
  texts: string[];
}

interface PendingDirectory {
  uri: string;
  path: string;
  relativeDir: string;
}

interface FileNameParts {
  base: string;
  extension: string;
}

class BridgeError extends Error {
  readonly code: string;

  constructor(code: string, message: string) {
    super(message);
    this.name = 'BridgeError';
    this.code = code;
  }
}

function errorMessage(error: Object): string {
  const businessError = error as BusinessError;
  if (businessError && typeof businessError.message === 'string' && businessError.message.length > 0) {
    return `${businessError.code ?? ''} ${businessError.message}`.trim();
  }
  return String(error);
}

function errorCode(error: Object, fallback: string): string {
  const businessError = error as BusinessError;
  if (businessError && typeof businessError.code === 'number') {
    return `${fallback}_${businessError.code}`;
  }
  return fallback;
}

function argString(args: Object | null | undefined, key: string): string {
  if (args instanceof Map) {
    const value: ESObject = (args as ArgMap).get(key);
    if (typeof value === 'string') {
      return value;
    }
  }
  throw new BridgeError('INVALID_ARGUMENT', `Missing or invalid string argument: ${key}`);
}

function optionalArgString(args: Object | null | undefined, key: string): string | undefined {
  if (args instanceof Map) {
    const value: ESObject = (args as ArgMap).get(key);
    if (typeof value === 'string') {
      return value;
    }
  }
  return undefined;
}

function argBoolean(args: Object | null | undefined, key: string, fallback: boolean): boolean {
  if (args instanceof Map) {
    const value: ESObject = (args as ArgMap).get(key);
    if (typeof value === 'boolean') {
      return value;
    }
  }
  return fallback;
}

function argNumber(args: Object | null | undefined, key: string): number {
  if (args instanceof Map) {
    const value: ESObject = (args as ArgMap).get(key);
    if (typeof value === 'number' && Number.isFinite(value)) {
      return value;
    }
  }
  throw new BridgeError('INVALID_ARGUMENT', `Missing or invalid number argument: ${key}`);
}

function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  if (value && typeof value === 'object' && !(value instanceof Map) && !Array.isArray(value)) {
    return value as Record<string, Object>;
  }
  return null;
}

function fileInfoMap(uri: string, name: string, size: number, lastModified: string | null): ResultMap {
  return new Map<string, ESObject>([
    ['uri', uri],
    ['name', name],
    ['size', Math.max(0, Math.trunc(size))],
    ['lastModified', lastModified],
  ]);
}

function directoryFileMap(info: DirectoryFile): ResultMap {
  return new Map<string, ESObject>([
    ['uri', info.uri],
    ['name', info.name],
    ['size', info.size],
    ['lastModified', info.lastModified],
    ['relativePath', info.relativePath],
  ]);
}

function rfc3339FromSeconds(seconds: number): string | null {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return null;
  }
  try {
    return new Date(Math.trunc(seconds * 1000)).toISOString();
  } catch (_) {
    return null;
  }
}

function safeFileName(fileName: string): string {
  const base = fileName.split('/').pop()?.split('\\').pop() ?? fileName;
  return base.replace(/[\u0000-\u001f]/g, '_');
}

function splitExtension(fileName: string): FileNameParts {
  const dot = fileName.lastIndexOf('.');
  if (dot > 0 && dot < fileName.length - 1) {
    return { base: fileName.substring(0, dot), extension: fileName.substring(dot) };
  }
  return { base: fileName, extension: '' };
}

function childUri(parentUri: string, name: string): string {
  // Preserve the URI scheme/authority, existing percent-encoding and query.
  // Document providers differ in whether they accept the resulting URI
  // directly; callers can fall back to FileUri.path for local documents.
  const queryIndex = parentUri.indexOf('?');
  const suffix = queryIndex >= 0 ? parentUri.substring(queryIndex) : '';
  const base = queryIndex >= 0 ? parentUri.substring(0, queryIndex) : parentUri;
  const trimmed = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  return `${trimmed}/${encodeURIComponent(safeFileName(name))}${suffix}`;
}

export class LocalSendBridge {
  private readonly ability: common.UIAbilityContext;
  private channel: MethodChannel | null = null;
  private urlChannel: MethodChannel | null = null;
  private readonly sharedFiles: SharedFile[] = [];
  private readonly sharedTexts: SharedText[] = [];
  private wantChain: Promise<void> = Promise.resolve();
  private transfer: TransferTaskState = { started: false, title: 'LocalSend', text: '' };
  private wantAgentObject: WantAgent | null = null;
  private lastWindow: window.Window | null = null;

  constructor(ability: common.UIAbilityContext) {
    this.ability = ability;
  }

  configure(flutterEngine: FlutterEngine): void {
    this.channel = new MethodChannel(flutterEngine.dartExecutor.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        this.dispatch(call.method, call.args as Object | null | undefined)
          .then((value: ESObject): void => result.success(value))
          .catch((error: Object): void => {
            console.error(`${LogTag}: ${call.method} failed: ${errorMessage(error)}`);
            const coded = error as BridgeError;
            const code = coded && typeof coded.code === 'string' ? coded.code : errorCode(error, 'METHOD_FAILED');
            result.error(code, errorMessage(error), null);
          });
      },
    });

    // url_launcher's platform interface is a plain MethodChannel and has no
    // OHOS implementation in the current dependency set.
    this.urlChannel = new MethodChannel(flutterEngine.dartExecutor.getBinaryMessenger(), 'plugins.flutter.io/url_launcher');
    this.urlChannel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        const url = optionalArgString(call.args as Object | null | undefined, 'url');
        if ((call.method === 'launch' || call.method === 'launchUrl') && url) {
          this.openExternalUrl(url)
            .then((opened: boolean): void => result.success(opened))
            .catch((error: Object): void => result.error('LAUNCH_URL_FAILED', errorMessage(error), null));
        } else if (call.method === 'canLaunch') {
          result.success(!!url && (url.startsWith('https://') || url.startsWith('http://')));
        } else if (call.method === 'closeWebView') {
          result.success(null);
        } else {
          result.notImplemented();
        }
      },
    });
  }

  release(): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.urlChannel?.setMethodCallHandler(null);
    this.urlChannel = null;
  }

  acceptWant(want: Want | undefined): void {
    if (!want || want.action !== 'ohos.want.action.sendData') {
      return;
    }
    this.wantChain = this.wantChain
      .then(async (): Promise<void> => {
        const shared = await this.parseSharedWant(want);
        for (const file of shared.files) {
          if (!this.sharedFiles.some((item: SharedFile): boolean => item.uri === file.uri)) {
            this.sharedFiles.push(file);
          }
        }
        for (const text of shared.texts) {
          if (text.length > 0 && !this.sharedTexts.some((item: SharedText): boolean => item.text === text)) {
            this.sharedTexts.push({ text });
          }
        }
      })
      .catch((error: Object): void => {
        console.error(`${LogTag}: parse shared want failed: ${errorMessage(error)}`);
      });
  }

  private async dispatch(method: string, args: Object | null | undefined): Promise<ESObject> {
    switch (method) {
      case 'getDeviceInfo':
        return this.getDeviceInfo();
      case 'getFilesDirectory':
        return this.ensureDirectory(this.ability.filesDir);
      case 'getCacheDirectory':
        return this.ensureDirectory(this.ability.cacheDir);
      case 'getDownloadsDirectory':
        return this.ensureDirectory(`${this.ability.filesDir}/Downloads`);
      case 'getVersion':
        return await this.getVersion();
      case 'getDateFormat':
        return this.getDateTimePattern(false);
      case 'getTimeFormat':
        return this.getDateTimePattern(true);
      case 'getSystemAnimationsEnabled':
      case 'isAnimationsEnabled':
        return true;
      case 'setKeepScreenOn':
        return await this.setKeepScreenOn(argBoolean(args, 'enabled', true));
      case 'pickFiles':
        return await this.pickFiles();
      case 'pickMedia':
        return await this.pickMedia();
      case 'pickDirectory':
        return await this.pickDirectory();
      case 'pickDirectoryPath':
        return await this.pickDirectoryPath();
      case 'getFileDescriptor':
        return await this.openFd(argString(args, 'uri'), fileIo.OpenMode.READ_ONLY);
      case 'createFile':
        return await this.createFile(argString(args, 'parentUri'), argString(args, 'fileName'));
      case 'openFileForWriting':
        return await this.openFd(argString(args, 'uri'),
          fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      case 'createDirectory':
        return await this.createDirectory(
          optionalArgString(args, 'parentUri') ?? argString(args, 'documentUri'),
          argString(args, 'directoryName'));
      case 'activateUri':
        return await this.activateUri(argString(args, 'uri'));
      case 'persistUri':
        return await this.persistUri(argString(args, 'uri'));
      case 'copyToDirectory':
        return await this.copyToDirectory(
          argString(args, 'sourcePath'),
          argString(args, 'parentUri'),
          argString(args, 'fileName'),
          optionalArgString(args, 'relativePath'));
      case 'saveToGallery':
        return await this.saveToGallery(
          argString(args, 'path'),
          argString(args, 'fileName'),
          argBoolean(args, 'isImage', true));
      case 'openDocument':
      case 'openContentUri':
        return await this.openDocument(argString(args, 'uri'));
      case 'scanFile':
        // Media-store scanning is an Android concept. Gallery saving already
        // inserts the asset through the system dialog on HarmonyOS.
        return true;
      case 'startTransferTask':
        return await this.startTransferTask(
          optionalArgString(args, 'title') ?? 'LocalSend',
          optionalArgString(args, 'text') ?? '');
      case 'updateTransferTask':
        return await this.updateTransferTask(
          optionalArgString(args, 'title') ?? this.transfer.title,
          optionalArgString(args, 'text') ?? this.transfer.text);
      case 'stopTransferTask':
        return await this.stopTransferTask();
      case 'getInitialSharedFiles':
      case 'consumeSharedFiles':
        return await this.consumeSharedFiles();
      case 'consumeSharedContent':
        return await this.consumeSharedContent();
      case 'getFileInfo':
        return await this.statToFileInfo(argString(args, 'uri'));
      case 'closeFd':
        await this.closeFd(argNumber(args, 'fd'));
        return null;
      case 'getUriForPath':
        return new fileUri.FileUri(argString(args, 'path')).toString();
      default:
        throw new BridgeError('NOT_IMPLEMENTED', `Method not implemented: ${method}`);
    }
  }

  private getDeviceInfo(): ResultMap {
    let model = '';
    let name = '';
    try {
      model = deviceInfo.productModel || '';
    } catch (error) {
      console.warn(`${LogTag}: device model unavailable: ${errorMessage(error)}`);
    }
    try {
      name = deviceInfo.marketName || model || deviceInfo.productModel || '';
    } catch (error) {
      console.warn(`${LogTag}: device name unavailable: ${errorMessage(error)}`);
    }
    return new Map<string, ESObject>([['model', model], ['name', name]]);
  }

  private async getVersion(): Promise<ResultMap> {
    let version = '';
    let buildNumber = '';
    try {
      const info = await bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      version = info.versionName ?? '';
      buildNumber = `${info.versionCode ?? ''}`;
    } catch (error) {
      console.warn(`${LogTag}: bundle version unavailable: ${errorMessage(error)}`);
    }
    return new Map<string, ESObject>([['version', version], ['buildNumber', buildNumber]]);
  }

  private getDateTimePattern(time: boolean): string | null {
    if (!time) {
      // Dart's intl locale data provides the date pattern on this SDK.
      return null;
    }
    try {
      const locale = i18n.System.getSystemLocale();
      const options: intl.DateTimeOptions = { hour: 'numeric', minute: '2-digit' };
      const resolved = new intl.DateTimeFormat(locale, options).resolvedOptions();
      const hourCycle = resolved.hourCycle ?? '';
      return hourCycle.startsWith('h11') || hourCycle.startsWith('h12') ? 'h:mm a' : 'HH:mm';
    } catch (error) {
      console.warn(`${LogTag}: system date pattern unavailable: ${errorMessage(error)}`);
      return null;
    }
  }

  private async ensureDirectory(path: string): Promise<string> {
    try {
      const exists = await fileIo.access(path);
      if (!exists) {
        await fileIo.mkdir(path, true);
      }
      return path;
    } catch (error) {
      throw new Error(`Cannot prepare directory ${path}: ${errorMessage(error)}`);
    }
  }

  private async setKeepScreenOn(enabled: boolean): Promise<null> {
    try {
      const win = this.lastWindow ?? await window.getLastWindow(this.ability);
      this.lastWindow = win;
      await win.setWindowKeepScreenOn(enabled);
    } catch (error) {
      // Window availability depends on the ability lifecycle. The transfer can
      // continue even if this optional UI setting cannot be applied.
      console.warn(`${LogTag}: setKeepScreenOn(${enabled}) failed: ${errorMessage(error)}`);
    }
    return null;
  }

  private createDocumentPicker(): picker.DocumentViewPicker {
    return new picker.DocumentViewPicker(this.ability);
  }

  private isPickerCancellation(error: Object): boolean {
    const businessError = error as BusinessError;
    if (businessError && businessError.code === PICKER_CANCEL_CODE) {
      return true;
    }
    const message = errorMessage(error).toLowerCase();
    return message.includes('cancel');
  }

  private async pickFiles(): Promise<Array<ResultMap> | null> {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 500;
    let pickerSucceeded = false;
    try {
      const uris = await this.createDocumentPicker().select(options);
      pickerSucceeded = true;
      if (!uris || uris.length === 0) {
        return null;
      }
      const result: ResultMap[] = [];
      for (const uri of uris) {
        const info = await this.statToFileInfo(uri);
        result.push(fileInfoMap(info.uri, info.name, info.size, info.lastModified));
      }
      return result;
    } catch (error) {
      if (!pickerSucceeded && this.isPickerCancellation(error)) {
        return null;
      }
      if (error instanceof BridgeError) {
        throw new BridgeError(error.code, error.message);
      }
      throw new BridgeError('PICK_FILES_FAILED', errorMessage(error));
    }
  }

  private async pickMedia(): Promise<Array<ResultMap> | null> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
      options.maxSelectNumber = 500;
      const result = await new photoAccessHelper.PhotoViewPicker().select(options);
      if (!result.photoUris || result.photoUris.length === 0) {
        return null;
      }
      const files: ResultMap[] = [];
      for (const uri of result.photoUris) {
        // Picker grants temporary read access; no READ_IMAGEVIDEO ACL needed.
        const info = await this.statToFileInfo(uri);
        files.push(fileInfoMap(info.uri, info.name, info.size, info.lastModified));
      }
      return files;
    } catch (error) {
      if (this.isPickerCancellation(error)) {
        return null;
      }
      throw new BridgeError('PICK_MEDIA_FAILED', errorMessage(error));
    }
  }

  private folderSelectionSupported(): boolean {
    try {
      return canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection');
    } catch (_) {
      return false;
    }
  }

  private isFolderUnsupported(error: Object): boolean {
    const businessError = error as BusinessError;
    if (businessError && businessError.code === 801) {
      return true;
    }
    const message = errorMessage(error).toLowerCase();
    return message.includes('selectmode') ||
      (message.includes('folder') && (message.includes('not support') || message.includes('unsupported')));
  }

  private async pickDirectoryPath(): Promise<string | null> {
    const picked = await this.pickDirectory(true);
    if (picked === null || typeof picked === 'string') {
      return picked as string | null;
    }
    return picked.get('directoryUri') as string;
  }

  private async pickDirectory(onlyPath: boolean = false): Promise<ResultMap | string | null> {
    if (!this.folderSelectionSupported()) {
      throw new BridgeError('FOLDER_PICKER_UNSUPPORTED', 'This device does not support folder selection');
    }
    const options = new picker.DocumentSelectOptions();
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    options.maxSelectNumber = 1;
    let pickerSucceeded = false;
    try {
      const uris = await this.createDocumentPicker().select(options);
      pickerSucceeded = true;
      if (!uris || uris.length === 0) {
        return null;
      }
      const directoryUri = uris[0];
      await this.tryPersist(directoryUri);
      if (onlyPath) {
        return directoryUri;
      }
      const rootName = await this.documentName(directoryUri);
      const files = await this.listDirectoryRecursively(directoryUri, rootName);
      return new Map<string, ESObject>([
        ['directoryUri', directoryUri],
        ['files', files],
      ]);
    } catch (error) {
      if (error instanceof BridgeError) {
        throw new BridgeError(error.code, error.message);
      }
      if (!pickerSucceeded && this.isPickerCancellation(error)) {
        return null;
      }
      if (!pickerSucceeded && this.isFolderUnsupported(error)) {
        throw new BridgeError('FOLDER_PICKER_UNSUPPORTED', 'Folder selection is not supported on this device');
      }
      throw new BridgeError('PICK_DIRECTORY_FAILED', errorMessage(error));
    }
  }

  private async documentName(uri: string): Promise<string> {
    try {
      const name = new fileUri.FileUri(uri).name;
      if (name) {
        return safeFileName(name);
      }
    } catch (_) {
      // Fall through to stat and URI parsing.
    }
    try {
      const path = new fileUri.FileUri(uri).path;
      const base = path.split('/').filter((part: string): boolean => part.length > 0).pop();
      if (base) {
        return safeFileName(base);
      }
    } catch (_) {
      // Some document URIs cannot be converted to a sandbox-like path.
    }
    const decoded = decodeURIComponent(uri.split('?')[0]);
    return safeFileName(decoded.split('/').filter((part: string): boolean => part.length > 0).pop() ?? 'Folder');
  }

  private async statToFileInfo(uri: string, preferredName?: string): Promise<SharedFile> {
    let name = preferredName ?? '';
    let size = 0;
    let modified: string | null = null;
    try {
      if (!name) {
        name = new fileUri.FileUri(uri).name;
      }
    } catch (_) {
      name = '';
    }
    let opened: fileIo.File | null = null;
    try {
      // fs.open(URI) and fs.stat(fd) are available on the supported API 17
      // baseline; fs.stat(URI) itself only gained URI support much later.
      opened = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
      const stat = await fileIo.stat(opened.fd);
      size = stat.size;
      modified = rfc3339FromSeconds(stat.mtime);
      if (!name) {
        const pathName = new fileUri.FileUri(uri).path.split('/').pop();
        name = pathName ?? '';
      }
    } catch (error) {
      console.warn(`${LogTag}: stat failed for ${uri}: ${errorMessage(error)}`);
    } finally {
      if (opened !== null) {
        try {
          await fileIo.close(opened.fd);
        } catch (_) {
          // Metadata-only descriptor cleanup is best effort.
        }
      }
    }
    if (!name) {
      name = decodeURIComponent(uri.split('?')[0].split('/').pop() ?? 'file');
    }
    return { uri, name: safeFileName(name), size, lastModified: modified };
  }

  private async listDirectoryRecursively(rootUri: string, rootName: string): Promise<ResultMap[]> {
    const output: ResultMap[] = [];
    const rootPath = this.pathForUri(rootUri);
    const root: PendingDirectory = { uri: rootUri, path: rootPath, relativeDir: rootName };
    const pending: PendingDirectory[] = [root];
    const visited = new Set<string>();

    while (pending.length > 0) {
      const entry = pending.pop();
      if (!entry) {
        continue;
      }
      if (visited.has(entry.uri)) {
        continue;
      }
      visited.add(entry.uri);
      const uri = entry.uri;
      const path = entry.path;
      const relativeDir = entry.relativeDir;
      let names: string[];
      try {
        names = await fileIo.listFile(path);
      } catch (pathError) {
        try {
          names = await fileIo.listFile(uri);
        } catch (uriError) {
          throw new Error(`Cannot list selected directory ${uri}: ${errorMessage(uriError)} (path error: ${errorMessage(pathError)})`);
        }
      }
      for (const name of names) {
        if (!name || name === '.' || name === '..') {
          continue;
        }
        const childPath = `${path.replace(/\/$/, '')}/${name}`;
        const child = childUri(uri, name);
        let childStat: fileIo.Stat;
        try {
          childStat = await this.statEntry(child, childPath);
        } catch (error) {
          console.warn(`${LogTag}: skip unreadable child ${child}: ${errorMessage(error)}`);
          continue;
        }
        const relativePath = `${relativeDir}/${name}`;
        if (childStat.isDirectory()) {
          const childDirectory: PendingDirectory = { uri: child, path: childPath, relativeDir: relativePath };
          pending.push(childDirectory);
        } else if (childStat.isFile()) {
          const info: DirectoryFile = {
            uri: child,
            name,
            size: childStat.size,
            lastModified: rfc3339FromSeconds(childStat.mtime),
            relativePath,
          };
          output.push(directoryFileMap(info));
        }
      }
    }
    return output;
  }

  private async statEntry(uri: string, path: string): Promise<fileIo.Stat> {
    try {
      return await fileIo.stat(path);
    } catch (pathError) {
      let opened: fileIo.File | null = null;
      try {
        opened = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
        return await fileIo.stat(opened.fd);
      } catch (openError) {
        // Newer systems accept a document URI directly in stat(). Keep this
        // final fallback for API 22+ where it is supported.
        try {
          return await fileIo.stat(uri);
        } catch (_) {
          throw new Error(`Cannot stat ${uri}: ${errorMessage(openError)}`);
        }
      } finally {
        if (opened !== null) {
          try {
            await fileIo.close(opened.fd);
          } catch (_) {
            // Best-effort cleanup.
          }
        }
      }
    }
  }

  private async openFd(uriOrPath: string, mode: number): Promise<number> {
    if (!uriOrPath) {
      throw new Error('INVALID_ARGUMENT: uri is required');
    }
    await this.activatePersistedUri(uriOrPath);
    try {
      // The returned fd is intentionally not closed here. Ownership transfers
      // to Rust, which closes it after the upload/download completes.
      const file = await fileIo.open(uriOrPath, mode);
      return file.fd;
    } catch (error) {
      throw new Error(`OPEN_FAILED: ${errorMessage(error)}`);
    }
  }

  private pathForUri(uriOrPath: string): string {
    if (!uriOrPath.startsWith('file://')) {
      return uriOrPath;
    }
    return new fileUri.FileUri(uriOrPath).path;
  }

  private async createFile(parentUri: string, fileName: string): Promise<ResultMap> {
    await this.activatePersistedUri(parentUri);
    const cleanName = safeFileName(fileName);
    const parentPath = this.pathForUri(parentUri);
    const nameParts = splitExtension(cleanName);
    const base = nameParts.base;
    const extension = nameParts.extension;

    // Try the document path first and then the child document URI. Both use
    // CREATE|EXCL, so an existing item is never opened and truncated. A name
    // collision is the only error that advances to the next numbered name.
    let lastError: Object | null = null;
    const createMode = fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | OPEN_EXCL;
    for (let index = 0; index < 1000; index++) {
      const candidate = index === 0 ? cleanName : `${base} (${index + 1})${extension}`;
      const candidatePath = `${parentPath.replace(/\/$/, '')}/${candidate}`;
      const candidateUri = childUri(parentUri, candidate);
      let opened: fileIo.File | null = null;
      let createdUri = candidateUri;
      try {
        opened = await fileIo.open(candidatePath, createMode);
        try {
          createdUri = fileUri.getUriFromPath(opened.path || candidatePath);
        } catch (uriError) {
          console.warn(`${LogTag}: cannot derive URI for created file; using document URI: ${errorMessage(uriError)}`);
        }
      } catch (pathError) {
        if ((pathError as BusinessError).code === EEXIST) {
          continue;
        }
        try {
          opened = await fileIo.open(candidateUri, createMode);
        } catch (uriError) {
          lastError = uriError as Object;
          if ((uriError as BusinessError).code === EEXIST) {
            continue;
          }
          break;
        }
      }
      if (opened !== null) {
        return new Map<string, ESObject>([['uri', createdUri], ['fd', opened.fd]]);
      }
    }
    throw new BridgeError('CREATE_FAILED', `Cannot create unique file: ${lastError ? errorMessage(lastError) : 'name collision limit reached'}`);
  }

  private async createDirectory(parentUri: string, directoryName: string): Promise<string> {
    const name = safeFileName(directoryName);
    if (!name || name === '.' || name === '..') {
      throw new Error('INVALID_ARGUMENT: directoryName is invalid');
    }
    await this.activatePersistedUri(parentUri);
    const child = childUri(parentUri, name);
    const parentPath = this.pathForUri(parentUri);
    const path = `${parentPath.replace(/\/$/, '')}/${name}`;
    try {
      await fileIo.mkdir(path, false);
      return child;
    } catch (error) {
      if ((error as BusinessError).code === EEXIST) {
        try {
          if ((await fileIo.stat(path)).isDirectory()) {
            return child;
          }
          throw new BridgeError('CREATE_DIRECTORY_FAILED', `A file named ${name} already exists`);
        } catch (statError) {
          if (statError instanceof BridgeError) {
            throw new BridgeError(statError.code, statError.message);
          }
          // The provider may reject path stat; try the same URI once below.
        }
      }
      try {
        await fileIo.mkdir(child, false);
        return child;
      } catch (uriError) {
        if ((uriError as BusinessError).code === EEXIST) {
          try {
            if ((await this.statEntry(child, path)).isDirectory()) {
              return child;
            }
          } catch (_) {
            // Fall through to the reported creation error.
          }
        }
        throw new BridgeError('CREATE_DIRECTORY_FAILED', errorMessage(uriError));
      }
    }
  }

  private async activateUri(uri: string): Promise<boolean> {
    try {
      await fileShare.activatePermission([{
        uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE,
      }]);
      return true;
    } catch (error) {
      console.warn(`${LogTag}: activateUri failed: ${errorMessage(error)}`);
      return false;
    }
  }

  private async activatePersistedUri(uri: string): Promise<void> {
    // Activation is only meaningful for a previously persisted document URI.
    // Failure is non-fatal: a freshly granted Picker URI is already active.
    if (uri.startsWith('file://')) {
      await this.activateUri(uri);
    }
  }

  private async copyToDirectory(
    sourcePath: string,
    parentUri: string,
    fileName: string,
    relativePath?: string,
  ): Promise<ResultMap> {
    let directoryUri = parentUri;
    const parts = relativePath?.split('/').filter((part: string): boolean => part.length > 0) ?? [];
    for (const part of parts) {
      directoryUri = await this.createDirectory(directoryUri, part);
    }
    const created = await this.createFile(directoryUri, fileName);
    const targetFd = created.get('fd') as number;
    try {
      await fileIo.copyFile(sourcePath, targetFd);
    } finally {
      // createFile transferred this descriptor to the caller normally; here
      // the copy is synchronous and no Rust consumer takes ownership.
      await fileIo.close(targetFd);
    }
    return created;
  }

  private async tryPersist(uri: string): Promise<void> {
    try {
      await fileShare.persistPermission([{
        uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE,
      }]);
    } catch (error) {
      // Persistence is optional and may require a restricted ACL. The current
      // Picker grant remains usable for this session.
      console.warn(`${LogTag}: persistPermission failed (non-fatal): ${errorMessage(error)}`);
    }
  }

  private async persistUri(uri: string): Promise<boolean> {
    try {
      await fileShare.persistPermission([{
        uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE,
      }]);
      return true;
    } catch (error) {
      console.warn(`${LogTag}: persistUri failed: ${errorMessage(error)}`);
      return false;
    }
  }

  private async saveToGallery(path: string, fileName: string, isImage: boolean): Promise<boolean> {
    try {
      const cleanName = safeFileName(fileName);
      const dot = cleanName.lastIndexOf('.');
      const extension = dot > 0 && dot < cleanName.length - 1 ? cleanName.substring(dot + 1) : (isImage ? 'jpg' : 'mp4');
      const title = dot > 0 ? cleanName.substring(0, dot) : cleanName;
      const helper = photoAccessHelper.getPhotoAccessHelper(this.ability);
      const config: photoAccessHelper.PhotoCreationConfig = {
        title,
        fileNameExtension: extension,
        photoType: isImage ? photoAccessHelper.PhotoType.IMAGE : photoAccessHelper.PhotoType.VIDEO,
      };
      const targetUris = await helper.showAssetsCreationDialog([path], [config]);
      if (!targetUris || targetUris.length === 0) {
        console.info(`${LogTag}: gallery creation canceled or rejected by user`);
        return false;
      }
      const target = await fileIo.open(targetUris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        await fileIo.copyFile(path, target.fd);
      } finally {
        await fileIo.close(target.fd);
      }
      return true;
    } catch (error) {
      console.error(`${LogTag}: saveToGallery failed: ${errorMessage(error)}`);
      return false;
    }
  }

  private async openDocument(uri: string): Promise<boolean> {
    try {
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION,
      };
      await this.ability.startAbility(want);
      return true;
    } catch (error) {
      console.warn(`${LogTag}: openDocument failed: ${errorMessage(error)}`);
      return false;
    }
  }

  private async openExternalUrl(url: string): Promise<boolean> {
    try {
      await this.ability.startAbility({ action: 'ohos.want.action.viewData', uri: url });
      return true;
    } catch (error) {
      console.warn(`${LogTag}: openExternalUrl failed: ${errorMessage(error)}`);
      return false;
    }
  }

  private async ensureWantAgent(): Promise<WantAgent> {
    if (this.wantAgentObject) {
      return this.wantAgentObject;
    }
    const launchWant: Want = {
      bundleName: this.ability.abilityInfo.bundleName,
      abilityName: 'EntryAbility',
    };
    const wants: Want[] = [launchWant];
    const actionFlags: wantAgent.WantAgentFlags[] = [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG];
    const info: wantAgent.WantAgentInfo = {
      wants,
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags,
    };
    this.wantAgentObject = await wantAgent.getWantAgent(info);
    return this.wantAgentObject;
  }

  private async startTransferTask(title: string, text: string): Promise<null> {
    this.transfer.title = title;
    this.transfer.text = text;
    if (this.transfer.started) {
      return await this.updateTransferTask(title, text);
    }
    try {
      const agent = await this.ensureWantAgent();
      // API 12+ UIAbility overload returns the system notification controller.
      await backgroundTaskManager.startBackgroundRunning(this.ability, ['dataTransfer'], agent);
      this.transfer.started = true;
    } catch (error) {
      // Some devices reject continuous tasks for this scenario. Keep the Method
      // Channel contract callable; transfers still work while the app is alive.
      console.warn(`${LogTag}: startTransferTask unavailable: ${errorMessage(error)}`);
      this.transfer.started = false;
    }
    return null;
  }

  private async updateTransferTask(title: string, text: string): Promise<null> {
    this.transfer.title = title;
    this.transfer.text = text;
    // The public continuous-task API does not expose a stable notification
    // content update across supported SDK versions. start/stop remain safe;
    // repeated start is intentionally not used as a substitute for update.
    console.info(`${LogTag}: transfer notification update requested: ${title} / ${text}`);
    return null;
  }

  private async stopTransferTask(): Promise<null> {
    try {
      // Always issue stop: the system may own the task after process/lifecycle
      // transitions even when the in-memory started flag is false.
      await backgroundTaskManager.stopBackgroundRunning(this.ability);
    } catch (error) {
      console.warn(`${LogTag}: stopTransferTask failed (non-fatal): ${errorMessage(error)}`);
    } finally {
      this.transfer.started = false;
    }
    return null;
  }

  private async consumeSharedFiles(): Promise<Array<ResultMap>> {
    const shared = await this.consumeSharedContent();
    const files: Array<ResultMap> = shared.get('files') as Array<ResultMap>;
    return files;
  }

  private async consumeSharedContent(): Promise<ResultMap> {
    // onCreate parses asynchronously. Wait for the initial parse so a Dart
    // startup poll cannot observe an empty queue before getSharedData resolves.
    await this.wantChain;
    const files = this.sharedFiles.splice(0, this.sharedFiles.length);
    const texts = this.sharedTexts.splice(0, this.sharedTexts.length);
    const fileMaps: ResultMap[] = [];
    for (const file of files) {
      fileMaps.push(fileInfoMap(file.uri, file.name, file.size, file.lastModified));
    }
    return new Map<string, ESObject>([
      ['files', fileMaps],
      ['texts', texts.map((item: SharedText): string => item.text)],
    ]);
  }

  private async parseSharedWant(want: Want): Promise<SharedContent> {
    const uris = new Set<string>();
    const texts = new Set<string>();
    try {
      const sharedData = await systemShare.getSharedData(want);
      for (const record of sharedData.getRecords()) {
        if (record.uri) {
          uris.add(record.uri);
        }
        if (record.content && record.content.trim().length > 0) {
          texts.add(record.content.trim());
        }
      }
    } catch (error) {
      console.warn(`${LogTag}: getSharedData failed; falling back to Want URI fields: ${errorMessage(error)}`);
    }
    if (typeof want.uri === 'string' && want.uri.length > 0) {
      uris.add(want.uri);
    }
    const parameters = asRecord(want.parameters as Object | undefined);
    if (parameters) {
      for (const key of ['ability.params.stream', 'uris', 'uri', 'fileUris']) {
        const value = parameters[key];
        if (typeof value === 'string') {
          uris.add(value);
        } else if (Array.isArray(value)) {
          const items: Object[] = value as Object[];
          for (const item of items) {
            if (typeof item === 'string') {
              uris.add(item);
            }
          }
        }
      }
      for (const key of ['content', 'text', 'ability.params.text']) {
        const value = parameters[key];
        if (typeof value === 'string' && value.trim().length > 0) {
          texts.add(value.trim());
        }
      }
    }

    const files: SharedFile[] = [];
    for (const uri of uris) {
      try {
        await this.activateSharedUri(uri);
        files.push(await this.statToFileInfo(uri));
      } catch (error) {
        console.warn(`${LogTag}: ignoring unreadable shared URI ${uri}: ${errorMessage(error)}`);
      }
    }
    return { files, texts: Array.from(texts) };
  }

  private async closeFd(fd: number): Promise<void> {
    if (!Number.isInteger(fd) || fd < 0) {
      return;
    }
    try {
      await fileIo.close(fd);
    } catch (error) {
      console.warn(`${LogTag}: close fd ${fd} failed: ${errorMessage(error)}`);
    }
  }

  private async activateSharedUri(uri: string): Promise<void> {
    try {
      await fileShare.activatePermission([{
        uri,
        operationMode: fileShare.OperationMode.READ_MODE,
      }]);
    } catch (error) {
      // Fresh shares are already granted by the sender. Activation is only
      // needed for persisted grants and is best-effort here.
      console.info(`${LogTag}: shared URI activation skipped: ${errorMessage(error)}`);
    }
  }
}
