# 开发与验证

## 首次构建

在项目根目录执行命令。需要 macOS Command Line Tools、Python 3.9 或更新版本，以及 Encore-Lite 0.6.12 的 `iphoneos-arm64` 官方 deb。工具只读取该文件，不会安装 deb。校验值和上游版本固定在 [Upstream.json](../Native/Upstream.json) 中。

```bash
python3 -B Tools/prepare_assets.py --deb /path/to/encore-lite-0.6.12-official.deb
python3 -B Tests/check_project.py
python3 -B Tests/check_targets.py
make package
```

默认构建常规版。切换到 iOS 15 专用版时，给 `prepare_assets.py` 和 `build_release.py` 都加上 `--variant ios15`，切回用 `--variant standard`。两种配置共用本地资源目录，切换后先清理旧构建再测试。GitHub Actions 在两个独立环境中构建。

- **Theos** 默认从 `$THEOS` 或 `~/theos` 获取 `bin/ldid` 和 `sdks/iPhoneOS17.3.1.sdk`。产物使用临时签名。`make package` 会检查成品，也可单独执行 `python3 -B Tests/check_ipa.py packages/local.encorelite.ipa_0.1.3.ipa`。切换 SDK 或编译器后先运行 `make clean`。
- **Swift 5.8** 的 Theos 构建在 `.build/theos/` 生成临时接口副本和 UIKitCore 链接声明，不改写 SDK。仓内保留 ZIPFoundation 0.9.19 的源码包及许可。更新时同步修改校验值和 Xcode 包版本。
- **Xcode** 需要先生成组件，再打开 `EncoreIPA.xcodeproj`，使用共享 Scheme `EncoreIPA`，选择自己的开发团队和可用 Bundle ID。准备 iOS 15 资源后，将部署目标设为 15.0（命令行传入 `IPHONEOS_DEPLOYMENT_TARGET=15.0`）。首次解析 Swift 包需要网络或已有缓存。
- **本地文件** 包括 `Resources/Components.xz`、`Resources/Components.json`、`packages/` 和诊断报告，均不纳入 Git。

## 组件压缩与加载

[上游打包脚本](https://github.com/px86-dev/Encore-Lite/blob/dae3a70bec61d8e1fdb283993b9e9fe43fd3356e/tweak/build.py#L222-L261) 将 deb 的数据打成 `data.tar.xz`。本项目按归档顺序读取所选组件，常规版五套 40 个文件，iOS 15 专用版一套 11 个文件，按文件名将不同版本的同名文件排在一起，写入无压缩 ZIP，再整体压缩为 `Components.xz`。XZ 使用预设 6。常规版采用 12 MiB 字典以复用相邻 iOS 17 主库的相同数据，iOS 15 专用版保持 8 MiB 字典。IPA 本身仍是标准 ZIP。

每次导出时，App 先校验组件包 SHA-256，再用系统 Compression 流式解压到任务目录，核对解压长度。临时 ZIP 常规版约占 50.22 MiB，iOS 15 专用版约占 25.89 MiB，均受 64 MiB 上限约束，ZIPFoundation 仅提取本机对应的目录并校验 CRC。提取结束或失败都会清理临时 ZIP。更新组件后请重新生成 `Components.xz` 和 `Components.json`，切换旧版构建目录时先执行 `make clean`。

## IPA 导入验证

文件选择器接受 `UTType.item`、`UTType.data` 和系统为 `.ipa` 注册的所有类型，导入时核对扩展名、普通文件属性、非空及符号链接。选择器就地打开文件，与分享入口共用读取逻辑。在回调时申请访问，通过 `NSFileCoordinator` 读取并复制到临时目录，完成后释放访问权限。导出从已导入副本读取，替换成功或清理缓存时移除旧副本。

`App/Info.plist` 供 Xcode 合并文稿类型配置，Theos 和发布工作流使用 `Tools/Theos/Resources/Info.plist`。`Tests/check_project.py` 核对两者的 IPA 类型和打开方式。`Tests/check_targets.py` 验证选择器类型、原文件保留、同名替换、错误输入和清理。

[签名脚本](../Tools/sign_app.py) 仅对工具自身的临时签名写入明确的应用标识和团队标识。TrollStore 在缺少签名权限信息时可能采用[通配标识](https://github.com/opa334/TrollStore/blob/88424f683b2a08f34a3f88985f790f97d84ce1df/RootHelper/main.m#L630-L646)。[类似案例](https://github.com/serika12345/librepaint/issues/139#issuecomment-8128024221)提示这可能影响文件交接。Xcode 使用开发者自己的签名，重新签名时应使用与新团队及包名一致的应用标识。

在真机上用相同安装方式分别试选工具自身的 IPA 和一个较大的未加密 IPA。核对文件是否置灰、选择器能否退出、文件名和大小是否正确、取消重选是否保留原选择。再从「文件」分享打开，分别验证应用未启动和已打开两种状态，最后确认导出结果和原文件。

### 首页与异常恢复

- 首次进入首页，确认「本机系统」卡片直接显示 iOS 版本、机型、系统构建号、组件和自检结果。自检失败时应保留可读取的设备信息，并显示失败原因及重试入口。
- 未选择文件时，底部「从文件选择 IPA」应当可点击，浅色和深色模式都显示实色按钮。取消后保持空状态，已有输入时点「更换」再取消应保留原选择。
- 导入后主按钮变成「处理并导出」。处理中显示当前步骤和进度，检查长文件名、大字体及小屏幕下的可读性。完成后主按钮变成「将 IPA 和报告存入文件」。
- 若重新处理失败，确认上次有效结果仍可保存。切到后台清除测试用的导入副本或结果后再返回，确认界面不会继续使用失效文件。清理缓存应先确认，失败时根据剩余文件恢复界面。
- 使用 iOS 15 的系统分享面板和 iOS 16 及以上的 ShareLink 分别验证分享 IPA 与报告，确认不同设备都能取消并再次打开。

## GitHub Release

[工作流](../.github/workflows/release.yml) 提供两个入口。

1. **手动验证**。从 Actions 手动运行 `Build Encore IPA`，选择分支或标签及运行器。默认使用 `macos-26`，也可切到 `macos-15-intel` 或 `macos-15`，无需修改工作流。常规验证只需运行一次，两个独立任务会在同一种运行器上分别完成常规版七组、iOS 15 专用版四组模拟导出及 IPA 校验。`encore-ipa-standard` 和 `encore-ipa-ios15` 构建产物保留 14 天，手动运行不会发布 Release。
2. **正式发布**。推荐先手动验证，将同一提交产出的两份 IPA 和对应的两份 SHA-256 校验文件全部附在发布草稿中，核对后再发布。若发布事件已带 IPA 或其校验附件，工作流会跳过重复构建。若需要自动构建，创建不含附件的 Release，选择目标提交及匹配的标签，例如 `v0.1.3`。发布后，`release.published` 使用 `macos-26` 构建。测试版可用 `v0.1.3-beta.3`，无需更改 App 版本。构建成功后，单独的上传任务核对摘要，添加 `Encore-Lite-IPA-0.1.3.ipa`、`Encore-Lite-IPA-0.1.3-iOS15.ipa` 及各自的 `.ipa.sha256`。公开的预发布版本也会触发，草稿不会触发。

构建任务仅有仓库读取权限，使用所选运行器自带的 iPhoneOS SDK、仓内 ZIPFoundation 源码与官方 deb。模拟测试使用运行器的原生架构，发布脚本统一生成 iPhone 的 `arm64` 可执行文件并校验成品架构。资源脚本核对软件包摘要后再解包。只有发布附件任务需要 `contents: write`，使用 GitHub 自动提供的令牌，无需个人令牌或 Apple 证书。工作流不会覆盖同名附件。启用不可变发布时，应在发布草稿中附上全部成品。

在安装完整 Xcode 的 Mac 上，也可在生成组件后直接执行以下命令复现发布打包。只有本机需要覆盖 SDK 路径时才加 `--sdk /path/to/iPhoneOS.sdk`。

```bash
python3 -B Tools/build_release.py --tag v0.1.3
cd dist
shasum -a 256 -c Encore-Lite-IPA-0.1.3.ipa.sha256
```

[发布脚本](../Tools/build_release.py) 与 Theos 共用 Swift 构建、图标、Info.plist 和成品校验。发布的工具 IPA 带临时签名，需自行签名安装或在兼容宿主中使用。若版本变化，同步修改 `control`、`Tools/Theos/Resources/Info.plist` 和 Xcode 工程。工程检查会对照三处的版本及两处的构建号。

## 源码边界

上游基线为 [Encore-Lite 0.6.12](https://github.com/px86-dev/Encore-Lite/tree/dae3a70bec61d8e1fdb283993b9e9fe43fd3356e)。原始实现见 [exportApp 与 makeStandalone](https://github.com/px86-dev/Encore-Lite/blob/dae3a70bec61d8e1fdb283993b9e9fe43fd3356e/tweak/patcher/main.mm#L1727-L1870)。

| 位置 | 职责 |
| --- | --- |
| [App](../App/) | 选择原始 IPA，识别本机系统，复制、解压、清理任务，写出报告和校验结果。 |
| [Native/Official](../Native/Official/) | 上游原样保留的系统定义、版本解析和文件处理片段，包含扩展枚举、Widget 识别和最低系统版本处理。 |
| [Native/Core](../Native/Core/) | 基于上游改造的 C++ 核心。负责 Mach-O、ARM64 指令和 Metal 库处理，适配沙盒临时目录、系统缓存读取与 Swift 类型查找。 |
| [Target.mm](../Native/Target.mm) 与 [Image.cpp](../Native/Image.cpp) | 依据系统定义选择组件，按实际导出表匹配符号，处理架构切片和加载路径。 |
| [Bundle.h](../Native/Bundle.h) 与 [ELBridge.mm](../Native/ELBridge.mm) | 在应用私有副本内处理扩展，协调原生改写、组件嵌入及打包。 |
| [Review.h](../Native/Review.h) | 复核内嵌库路径、导入变化、未解析符号和头部大小，生成报告字段。 |

工具只处理单个 `Payload/*.app`。拒绝加密输入、符号链接、重复或越界路径，以及占用兼容库目录的已处理应用。解压上限为 100,000 项、16 GiB，单个文件须小于 4 GiB。空间检查按解压后体积的两倍再加 300 MiB 估算。

## 与插件导出的差异

- 按上游的 `ELCapExport` 选择系统。iOS 15.0～15.8.x 只用专用包内的 `15` 目录，会将 `.loctable` 中的翻译写入缺失的 `.strings` 和 `.stringsdict`，数量记入 `application.localized_files_added`。
- 以用户选择的未加密文件为输入。无安装监听、解密、目标应用签名、系统级服务或跨进程运行时探测。不会在工具进程中执行目标程序或加载它提供的库。
- 通过 `_dyld_get_shared_cache_range` 读取当前进程映射的系统缓存。自检要求镜像清单非空且 6 个基础导出符号可用，失败时停止导出并显示原因。缓存外的独立系统库可能无法静态确认。
- 尝试通过系统扩展注册信息识别扩展点。明确不受支持、缺少标识或属于 FinanceKit 后台投递的扩展会从工作副本移除。注册信息不可用时，其他扩展保留并标记 `unverified`。
- 沿用上游 `exportApp` 的主次版本规则。目标为 17.3.1 时，组件分组为 `17.3`，主程序和扩展高于 17.3 的 `MinimumOSVersion` 会降至 `17.3`，原值存入 `EncoreMinimumOSVersion`。报告、文件名及 Mach-O 比较仍采用完整目标版本。不会强改 Mach-O 的构建版本。
- 保留 [Swift 类型查找适配](runtime-compatibility.md)。未覆盖原插件依赖越狱环境的全部运行时能力。

## 报告与验收

排查不同测试版时，可用首页「本机系统」右侧的版本和构建号核对报告的 `tool_version` 和 `tool_build`。输出核验比对工作目录中的文件清单、大小和压缩包内每个文件的 CRC。若存在未解析的强引用、无法确认的导入、必需库缺失、指令残留、文件头过大、Swift 架构差异、Metal 转换失败或无法比对的导入表，`requires_review` 会提示查看摘要。

再核对 `target`、`reference`、`component_key` 和 `application.minimum_target`。应用及扩展的变动见 `application.removed`、`extension_points`、`device_restrictions_removed` 和 `stale_metadata_removed`，这些字段都在 `application` 内。

`embedded_libraries` 和 `embedded_loads_checked` 记录兼容库及路径核对情况。`oversized_headers` 提醒部分设备可能拒绝头部超过 16 KiB 的程序。`required_loads_outside_cache`、`remaining_import_risks`、`unverified` 记录未在缓存中找到的库、存在风险的导入和无法确认的项目。`stand_ins`、`async_stubs` 和 `weakened` 反映占位和强弱变化。工具不保证所有自带框架的运行时搜索路径可用。

`instructions` 按文件记录当前设备不支持的部分 ARM64 指令。`replaced` 是已替换数，`left` 是受跳转范围、头部空间等限制未能替换的数量。未发现需要替换的指令时不列出该文件。macOS 用例单独模拟处理器能力，不使用构建机器的 CPU 特性推断目标设备。

在 A12 及更新的 arm64e 设备上，指令替换会使用 `__TEXT` 中加载命令后的空白区，预留 1 KiB。空间不足时不会追加独立代码段。`swift_fields_named` 按文件记录补上空名称的 Swift 字段数，已有名称保持不变。

`missing_symbols` 按文件列出改写时找不到提供方的符号，后续可能由占位实现接管。`stand_ins` 中的 `symbols` 列出占位符号，原 `extension_symbols` 保留扩展专用语义。两类名称按上游规则过滤、去重，每个文件每类最多记录 250 个。原本只有弱引用的符号会带有 ` (optional)` 后缀。判断最终风险请结合 `remaining_import_risks`。

`check_project.py` 核对工程引用、组件清单及上游片段。`check_targets.py` 在 Mac 上链接仅用于测试的内存模拟缓存，覆盖进度回调、缓存失效、输出大小不符和自检失败等情况。最小 Mach-O 用例按组件分组，常规版覆盖 16.0、16.5.1、16.7.12、17.0.3、17.1.2、17.2、17.3.1，iOS 15 专用版覆盖 15.0、15.3.1、15.6、15.8.8。最终验收还需在对应真机上测试本机读取、导出、重签或宿主导入、冷启动及关键功能。

## 更新和回退

- [上游记录](../Native/Upstream.json) 固定源提交及文件摘要。`python3 -B Tools/sync_standalone.py --repo /path/to/Encore-Lite` 从 Git 提交核对上游核心文件摘要及已复用的片段，忽略上游工作区的本地改动。升级时先比对源代码，更新记录与提取范围，再用 `--write` 同步 `Native/Official`。`Native/Core` 的本地适配需单独合并验证。
- 更新组件时重新核对 deb 的来源、版本和 SHA-256，再运行资源生成及验证命令。
- 日常构建会覆盖同名工具 IPA。需要回退时使用之前保留的工具及其配套组件，重新处理原始 IPA。
