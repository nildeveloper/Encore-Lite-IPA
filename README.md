# Encore Lite IPA

在**未越狱的 iPhone 或 iPad** 上，直接从「文件」选取 IPA，完成兼容处理后导出新的 IPA 和检查报告。目标应用无需预先安装，原文件会保留。

本项目参考并复用了 [Encore-Lite](https://github.com/px86-dev/Encore-Lite) 的核心代码，主要沿用 `makeStandalone` 的独立导出流程。原项目提供从已安装应用导出 IPA 的能力。这里将输入改为本地文件，让未越狱设备也能直接完成处理。项目由社区独立维护。

[更新日志](CHANGELOG.md) · 应用内统一使用「从文件选择 IPA」，也支持从系统「文件」分享导入。当前源码兼容组件同步至 Encore-Lite 0.7.1（已发布的 0.1.3 仍使用 0.6.12）。

| 设备系统 | [0.1.3 正式版下载](https://github.com/nildeveloper/Encore-Lite-IPA/releases/tag/v0.1.3) |
| --- | --- |
| iOS 16.x、17.0～17.3.x | [Encore-Lite-IPA-0.1.3.ipa](https://github.com/nildeveloper/Encore-Lite-IPA/releases/download/v0.1.3/Encore-Lite-IPA-0.1.3.ipa) |
| iOS 15.0～15.8.x | [Encore-Lite-IPA-0.1.3-iOS15.ipa](https://github.com/nildeveloper/Encore-Lite-IPA/releases/download/v0.1.3/Encore-Lite-IPA-0.1.3-iOS15.ipa) |

两个包使用同一应用标识，只装对应系统的一份。正式版沿用 Beta 3 中经 TrollStore 用户验证的文件选取方式。iOS 15 仍待真机验证。

## 使用方法

1. 从 [GitHub Releases](https://github.com/nildeveloper/Encore-Lite-IPA/releases) 的 Assets 下载已发布的工具 IPA，或按下方说明自行构建。将工具自签安装到设备，或导入 LiveContainer。
2. 打开 **Encore IPA**，工具自动读取本机系统符号并选择对应组件。首页显示「本机可用」后即可继续。
3. 点 **从文件选择 IPA**，选取你有权修改的未加密原始 IPA。选择器也会显示其他格式，工具只接收扩展名为 `.ipa` 的文件。看到文件名和「已导入」后，确认目标版本，点 **处理并导出**，保持应用在前台。
4. 点 **将 IPA 和报告存入文件**。例如在 iOS 17.3.1 上处理 `Demo.ipa`，会得到 `Demo-Encore-17.3.1.ipa` 和同名的 `.report.json`。

也可在「文件」中长按 IPA，选择 **分享 → Encore IPA**。导入时工具会保留一份临时副本。取消或导入失败时，上一次成功导入的文件仍可继续使用。工具不会安装或运行目标应用。**导出后的 IPA 需要另行签名才能安装**，签名和运行环境也会影响实际启动结果。

## 支持范围

| 目标系统 | 组件选择 |
| --- | --- |
| iOS 15.0 ～ 15.8.x | 专用版共用一套组件，按需补充旧版多语言文件 |
| iOS 16.x | 共用 iOS 16 组件，按需加入 Swift 和 UIKit 兼容库 |
| iOS 17.0.x ～ 17.3.x | 按次版本分别使用 17.0、17.1、17.2、17.3 组件 |
| 其他版本 | 不支持独立导出 |

工具以运行它的设备为目标，自动查询本机系统共享缓存，不限制机型。自检失败时会显示原因并暂停导出，可以点 **重新检测本机系统** 重试。

处理会调整主程序和扩展的最低系统版本，移除 Watch 内容、明确不支持的扩展和旧签名资源，并在输出包内嵌入兼容库。请从原始 IPA 重新处理，避免重复修改同一份产物。

## 兼容性与排查

系统缺失的 API、依赖插件运行时的功能、应用权限及宿主环境都可能影响运行。**成功导出只说明文件处理和打包校验完成。**

- 找不到库或符号时，先看报告里的 `required_loads_outside_cache` 和 `strong_unresolved`。
- 若崩溃日志提示非法指令（`EXC_BAD_INSTRUCTION`），查看报告中 `instructions` 对应文件的 `left` 计数。
- 启动闪退时，请保留同一次导出的报告和相应的崩溃日志。对外分享前检查文件名、应用标识及设备信息，按需脱敏。
- 首页列表末尾的 **清理缓存**会在确认后删除工具内未另存的结果和临时文件。成功后显示「处理缓存已清理」。原始 IPA 和另存到「文件」的副本不受影响。

## 构建和发布

无需配置签名证书即可在 GitHub Actions 中构建。打开 **Actions → Build Encore IPA → Run workflow**，构建通过后下载 `encore-ipa-standard` 或 `encore-ipa-ios15` 产物。在 GitHub 发布对应版本的 Release 后，工作流会将 IPA 和 SHA-256 校验文件附到该 Release。详见 [发布说明](docs/development.md#github-release)。

### 本地构建

工具版本为 `0.1.3`，常规版最低部署版本为 iOS 16.0，iOS 15 专用版为 15.0。准备 macOS Command Line Tools、Python 3.9+、Theos 及 `iPhoneOS17.3.1.sdk`。首次构建还需从 [原项目软件源](https://repo.px86.dev/debs/dev.px86.encore-lite_0.7.1_iphoneos-arm64.deb) 获取 Encore-Lite 0.7.1 的 `iphoneos-arm64` 软件包。

```bash
python3 -B Tools/prepare_assets.py --deb /path/to/encore-lite-0.7.1-official.deb
make package
```

构建 iOS 15 专用版时，给第一条命令加上 `--variant ios15`，然后运行 `make clean package`。两次 Theos 构建都输出到 `packages/local.encorelite.ipa_0.1.3.ipa`，切换前请另存。日常改动直接运行 `make package` 即可。更多信息见 [开发与验证](docs/development.md) 和 [Swift 运行时兼容说明](docs/runtime-compatibility.md)。

## 许可与致谢

项目沿用 [GNU GPL v3](LICENSE)。依赖和兼容组件的来源见 [第三方说明](THIRD_PARTY_NOTICES.md)。

特别感谢 [@px86-dev](https://github.com/px86-dev) 开源 [Encore-Lite](https://github.com/px86-dev/Encore-Lite)。本项目的 Mach-O 处理、系统符号解析和独立 IPA 导出能力都建立在原项目的工作之上。
