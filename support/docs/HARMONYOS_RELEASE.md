# HarmonyOS NEXT 适配与上架清单

本文件记录 LocalSend 鸿蒙版的构建边界、权限用途和发布前必做事项。它不是华为审核通过的保证；最终以 AppGallery Connect（AGC）检测和审核意见为准。

## 1. 技术方案

- Flutter-OH：`3.41.9+ohos-1.0.4`（Dart 3.11.5）。鸿蒙包必须使用 Flutter-OH；Dart 业务代码已避免直接引用 `TargetPlatform.ohos`，官方 Flutter 可用于 Dart 静态检查和单元测试，但本仓库只保留 HarmonyOS 宿主工程。
- 原生工程：仓库根目录（`AppScope`、`entry`、`hvigor`、`build-profile.json5`），Stage 模型，`runtimeOS: HarmonyOS`；`compatibleSdkVersion 5.1.0(18)`，`targetSdkVersion 26.0.0`。编译须使用包含 API 26 ArkUI 声明的 SDK（Flutter-OH 3.41 引擎 HAR 引用了 API 24+ 接口）。最低兼容版本与编译/目标版本不是同一概念，上架前仍须用 AGC 兼容性检测确认 API 18 设备可用。
- 网络、TLS、设备发现、HTTP/Web 传输与文件校验：继续使用 `packages/core` 的 Rust 实现，`full` features 未裁剪。
- 原生桥：`org.localsend.localsend_app/localsend`，负责 Picker、URI/fd、目录授权、图库、分享、长时任务、窗口与系统 URL。
- Rust 动态库：`lib/rust_lib_localsend_app.so`，由 `support/scripts/build_harmonyos_rust.sh` 交叉编译，放入 `entry/libs/<abi>/`。
- 最低 ABI：`arm64-v8a`；模拟器/2in1 按需增加 `x86_64`。手机是否保留 `armeabi-v7a` 由目标设备与 AGC 兼容性测试决定。

## 2. 构建

在仓库根目录执行。不要使用上游官方 Flutter 构建鸿蒙宿主。仓库根目录是 DevEco Stage 工程，Flutter/Dart 应用位于 `app/`；Android/iOS/桌面/Web 宿主、CLI、服务端、fastlane 和其他平台发布脚本已移除，只保留 HarmonyOS 应用所需的 Flutter/Dart、Rust 与 vendored 依赖。直接用 DevEco Studio 打开仓库根目录，Flutter SDK 与 HarmonyOS SDK 在 `local.properties`/DevEco SDK Manager 中配置。

```bash
export PATH="$PWD/.tooling/flutter_oh/bin:$PATH" # 或你安装的 Flutter-OH
export OHOS_NDK_HOME=/path/to/command-line-tools/sdk/default/openharmony/native
export DEVECO_SDK_HOME=/path/to/command-line-tools/sdk
export NODE_HOME=/path/to/command-line-tools/tool/node
export PATH="$NODE_HOME/bin:/path/to/command-line-tools/bin:$PATH"

(cd app && flutter pub get)
(cd app && dart run build_runner build) # 仅在模型或 i18n 变更后
OHOS_ABIS=arm64-v8a BUILD_MODE=release support/scripts/build_harmonyos_rust.sh
cd ..
./hvigorw --mode module -p module=entry@default -p product=default -p buildMode=release -p TARGET_PLATFORM=ohos-arm64 assembleHap
./hvigorw assembleApp -p product=default -p buildMode=release -p TARGET_PLATFORM=ohos-arm64
```

`flutter build app` 生成用于 AGC 的 APP 包；HAP 主要用于真机调试。未配置发布签名时产物不能直接安装到普通设备，也不能作为已签名上架包。不要把 `.p12`、`.p7b`、`.cer`、`.csr`、密码或发布 Profile 提交到仓库。

### 可复现工具链记录

2026-12 验证结果：

- Flutter-OH tag `3.41.9+ohos-1.0.4`。
- Rust 1.92.0 已成功编译 `aarch64-unknown-linux-ohos`，保留 HTTP/TLS/组播/WebRTC 全部 features；产物为 `entry/libs/arm64-v8a/librust_lib_localsend_app.so`。
- `cargo check -p localsend --features full`、`cargo test -p localsend --features full --lib`（108 项）通过。
- `app`：`dart analyze lib` 无问题，124 项单元测试全部通过。
- `localsend_isolates`：`dart analyze lib` 无问题；20 项测试通过，1 项需要主机 Rust 动态库的测试按原逻辑跳过。
- ArkTS 桥通过 CodeLinter；debug HAP、release HAP 与未签名 APP 均已实际构建成功。release HAP 内包含 `libapp.so`、`libflutter.so`、`librust_lib_localsend_app.so`、Flutter assets 与 ArkTS `modules.abc`；模块元数据中的 bundleName、版本、权限、`minAPIVersion=50100018`、`targetAPIVersion=260000026` 已核对。
- 公开 OpenHarmony 5.0.2 SDK 归档 SHA-256：`6ecc94586b5f760d98b9d908e943cb1705ddb360beebd70c56ddd451857272fb`，用于上述 Rust 编译。
- 公开 OpenHarmony 7.0/API 26 SDK 归档 SHA-256：`130a438cbcddd46a2a5b09ee9925339cddf4cca99223329b860f96a5c72f338f`，用于 ArkUI 类型核对。

**工具链限制与未完成项**：上述 HAP/APP 是在沙箱内用公开 OpenHarmony API 26 组件、华为旧版 SDK 的少量 ShareKit 声明，以及仅位于本机 `.tooling`/hvigor 缓存中的兼容补丁完成的。公开组件缺少完整 HarmonyOS 专有 `externalconfig.json`、图像转码运行时和匹配的系统资源 ID 表，因此本机补丁不能视为可复现的发布工具链。正式构建必须使用 DevEco Studio 26.0.1 或匹配的 Linux Command Line Tools，让 SDK Manager 完整安装 HarmonyOS 26 组件，并在干净环境重新验证；不要把这些本机补丁复制进仓库。`hvigor-config.json5` 已固定 `@ohos/hvigor` 与 `@ohos/hvigor-ohos-plugin` 6.26.22，正常安装时不需要手工创建 `node_modules` 链接。

**2026-12-12 工程结构复核**：针对“DevEco 无法打开仓库”的反馈，已把 `AppScope`、`entry`、`hvigor`、根级 `build-profile.json5`/`oh-package.json5`/`hvigorfile.ts` 提升到仓库根目录，删除无效的 `signingConfig: "default"`，补齐 `hvigorw`、固定版 hvigor 依赖、Rust FFI 的 OHOS HAR 壳和可移植的插件清单。使用 hvigor 6.26.22 在公开 OpenHarmony API 26 SDK 下完成工程同步，`entry`、`photo_manager`、`rust_lib_localsend_app` 三个模块均初始化成功；HAP 流程已执行到 Flutter assemble、资源合并和 Syscap 校验，最终因公开 SDK 缺少 HarmonyOS 设备能力集及 ShareKit 而未产出 HAP。完整编译仍须使用 DevEco 26.0.1 自带的 ohpm 与 HarmonyOS 26 SDK；不能把该结果表述为已完成 HAP 构建。

**尚未完成**：未配置发布签名，产物是未签名包，不能直接安装到普通真机或上传 AGC；未进行真机、跨平台互传、后台、图库、目录持久化、系统分享和云盘 Provider 验证。因此当前交付是“功能适配完成且 native/Dart/HAP/APP 构建通过的工程”，不是“已签名、已过 AGC 检测、可直接上架的应用”。

## 3. 权限与审核用途

| 声明 | 用途 | 是否运行时弹窗 |
| --- | --- | --- |
| `ohos.permission.INTERNET` | 本地 HTTP/HTTPS/WebSocket 传输、设备发现与 Web 分享 | 否，system_grant |
| `ohos.permission.GET_NETWORK_INFO` | 判断网络状态并在网络变化时恢复发现/服务 | 否 |
| `ohos.permission.GET_WIFI_INFO` | 获取 Wi-Fi 信息、辅助显示本机地址 | 否 |
| `ohos.permission.KEEP_BACKGROUND_RUNNING` | 用户发起传输后，通过 dataTransfer 长时任务减少后台挂起 | 否；长时任务由系统展示通知 |
| `ohos.permission.FILE_ACCESS_PERSIST` | 持久化用户明确选择的接收目录授权，重启后激活 | 否，但 AGC 上架仍需按受限权限流程申报用途 |

未声明 `READ_IMAGEVIDEO`、`WRITE_IMAGEVIDEO`、`MANAGE_FILES`、`READ/WRITE_EXTERNAL_STORAGE`、安装 APK、悬浮窗、定位、通讯录、麦克风或相机权限。

- 发送图片/视频：系统 PhotoViewPicker，不需要读取整个图库。
- 发送任意文件/文件夹：DocumentViewPicker。
- 保存图片/视频：`showAssetsCreationDialog` 由用户确认，不申请图库写权限；拒绝或失败时保留缓存并转存到用户选择的目录。
- 接收文件：默认写入应用沙箱 `files/Downloads`；用户可改为通过 Document Picker 选择的目录。不要把应用沙箱目录描述为系统公共“下载”目录。
- 不申请 `FILE_ACCESS_PERSIST` 之外的全盘文件访问；不扫描用户整个存储。

## 4. 隐私政策与 AGC 申报

应用内已有隐私政策入口：`https://localsend.org/privacy`。该线上政策目前没有覆盖鸿蒙原生平台差异，正式发布前应由发布主体更新并确认可公开访问。

建议在 AGC 隐私说明中如实写明：

1. 不收集账号、姓名、手机号、精确位置、通讯录、设备广告标识或崩溃分析数据。
2. 用户主动选择的文件、图片、视频、文字与分享内容仅用于本地设备之间的传输；应用不上传到自有服务器。
3. 别名、端口、网络过滤、收藏、传输历史、TLS 证书/私钥与用户选择的目录 URI 保存在本机应用沙箱；删除应用数据或卸载可清除。
4. 系统 Picker、图库保存确认、系统分享面板和浏览器由 HarmonyOS/其他应用提供，其行为受对应系统隐私政策约束。
5. 若将来启用 WebRTC 信令、STUN/TURN、捐赠或崩溃上报，必须重新评估并更新隐私政策、AGC 数据标签和权限声明；当前 `webRTCEnabled = false`，支付初始化不包含 OHOS。

AGC 后台是否属于“不涉及个人信息收集”，应结合最终隐私检测、分享扩展与系统日志情况确认。若选择“涉及”，按检测结果逐项填写；不要笼统宣称“零收集”后又在后台填入不一致的标签。

## 5. 上架材料与资质

发布前准备：

- 华为开发者账号、实名认证；以组织名义发布时准备主体资质。
- 软件著作权证书或有权使用 `LocalSend` 名称/图标的证明。审核要求应用名称与软著名称/简称一致；若无法提供，需准备改名（例如“LocalSend 局域网传输”）及相应授权说明。
- `org.localsend.localsend_app` 的唯一性确认；若该包名已被他人注册，必须在所有平台配置和签名 Profile 中同步更换，不能只改商店显示名。
- APP 图标、Feature 图、手机/平板/2in1 截图、中英文简介、版本说明、分类与隐私政策 URL。
- 中国大陆 APP 备案/核准材料；按 AGC 的 APP 核准指引完成后再提交。
- 开源许可证与第三方依赖声明：Apache-2.0 主体许可证、vendored `nix` 的 MIT 许可证、Flutter/Dart/Rust/插件许可证。应用内 License Notices 保留。
- 发布证书、发布 Profile、签名后的 APP；AGC 要求的加密/出口合规、内容分级和未成年人信息按实际情况填写。

## 6. 真机验收（发布阻断项）

以下必须在 HarmonyOS NEXT 真机和至少一台平板/2in1 上完成，不能以静态检查替代：

1. 冷启动不崩溃；设置、安全上下文与接收历史在重启后保留；版本号显示 1.19.0 (65)。
2. 两台设备经同一 Wi-Fi 发现，手动 IP、IPv4/IPv6、热点和不同网段/AP 隔离场景按预期提示。
3. Android/iOS/桌面 LocalSend 与鸿蒙端双向发送：单文件、多文件、大文件（建议 ≥4 GB）、文字、图片/视频、文件夹、中文及特殊字符文件名、同名文件、取消、重试与校验失败。
4. 鸿蒙端发送 Document/Photo Picker 内容时，每次重试重新取得 fd；确认 fd 由 Rust 关闭且无泄漏。
5. 默认接收目录可写；改选自定义目录后，子目录创建、同名编号、重传覆盖、重启后目录授权激活均正常。拒绝持久化时给出明确提示并允许重新选择。
6. 图库保存确认、用户拒绝、不支持的格式、空间不足和失败兜底；确认缓存不会在兜底前被删除。
7. 接收完成后打开文件、打开所在目录、历史记录；浏览器 Web 下载与 Web 上传均可用。
8. 应用退到后台、锁屏和传输中被系统回收后的行为；长时任务通知、停止传输后任务结束；恢复前台后 HTTP 服务与组播能自动恢复。
9. 系统分享面板把文件、文字和链接送入 LocalSend，覆盖冷启动、后台已运行和多项分享；验证 URI 读权限。当前 `consumeSharedContent` 同时返回文件与文本，文本走 `AddMessageAction`。
10. 隐私政策、源码与许可链接可打开；无无关权限弹窗；拒绝网络/文件/图库操作后不反复弹窗。
11. 用 DevEco Testing/AGC 云测试检查启动、崩溃、ANR、兼容性、性能与隐私检测；保留符号表、构建 ID 和测试报告。

## 7. 灰度与回滚

- 先内部测试，再按 AGC 可用的分阶段发布能力逐步扩大；每个阶段至少观察 24 小时。
- 临时阈值（项目尚无线上指标，可作为首发默认值）：crash-free sessions ≥99.9%、crash-free users ≥99.5%、启动成功率 ≥99.5%、传输任务成功率不低于其他移动端基线且无显著下降。
- 按系统版本、设备类型、ABI、Wi-Fi/热点、默认目录/自定义目录分组观察；重点看首启、发现失败、fd 打开失败、目录授权失败、后台断连和保存失败。
- 出现启动崩溃、密钥/设置丢失、路径穿越、越权读取、文件损坏或大面积传输失败时立即暂停发布并提交修复版本。商店版本不能像服务端一样回滚，需保留上一可发布包和前向修复方案。
- 不记录文件内容、完整 URI、证书私钥或用户目录到公共崩溃系统；当前应用日志仅保存在本地，新增遥测前必须重新做隐私评估。
