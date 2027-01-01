# 更新日志

## 未发布（构建 7）

- 应用内只保留「从文件选择 IPA」。移除文件夹选取和系统副本导入，保留从系统「文件」分享导入的方式。

## 0.1.3 Beta 3（构建 6）

- 针对 [#1](https://github.com/nildeveloper/Encore-Lite-IPA/issues/1) 的后续反馈，调整系统选择器，尝试解决 TrollStore 安装后本地 IPA 灰色不可选的问题。其他格式也可能可选，导入时仍会核对扩展名和文件属性。
- 默认就地打开并只读复制到临时目录，保留「使用系统副本导入」和「文件」分享导入。取消或导入失败时保留原选择。
- 新增「从文件夹选取 IPA」。选取存放 IPA 的文件夹后，回到工具内选文件。只列出当前层的普通 IPA 文件，导入结束或关闭列表后释放文件夹访问权限。
- 两个版本沿用 Encore-Lite 0.6.12。iOS 16.5.1 上的 TrollStore 选择器仍待真机复测。

## 0.1.3 Beta 2（构建 5）

- 同步 [Encore-Lite 0.6.12](https://github.com/px86-dev/Encore-Lite/tree/dae3a70bec61d8e1fdb283993b9e9fe43fd3356e)，更新兼容库、跨框架符号匹配、超长可执行文件头处理及 Metal 数学函数兼容。
- 新增 **iOS 15.0～15.8.x 专用 IPA**，文件名带 `-iOS15`。支持旧系统导航和分享，补充 Swift 元数据缓存，从多语言表生成缺失的翻译文件。常规包仍支持 iOS 16.x 和 17.0～17.3.x，调整压缩字典以减少多个 iOS 17 组件占用的空间。
- 针对 [#1](https://github.com/nildeveloper/Encore-Lite-IPA/issues/1)，为发布包和 Theos 包写入与工具包名一致的 App ID，保留选择器和分享导入。iOS 16.5.1 上的 TrollStore 复测结果尚未确认。

## 0.1.3 Beta 1（构建 4）

针对 [#1](https://github.com/nildeveloper/Encore-Lite-IPA/issues/1) 反馈的 IPA 选择无响应问题，调整了导入流程。兼容组件沿用 Encore-Lite 0.6.8，支持范围仍为 iOS 16.x 和 17.0.x ～ 17.3.x。

- 「从文件选择 IPA」改用 UIKit 单文件选择器，以副本方式导入。也可以在「文件」中长按 IPA，选择「分享」→「Encore IPA」。
- 导入后显示文件名和大小，点「处理并导出」才会开始处理。导出读取本地副本，原文件保持不变。
- 取消选择或导入失败时保留上一次成功导入的文件。读取失败会显示原因，清理缓存可移除临时副本。

## 0.1.2

独立导出核心和五套兼容组件从 Encore-Lite 0.6.5 更新到 [0.6.8](https://github.com/px86-dev/Encore-Lite/tree/dc1c54f9f6679ec875e6fdf70c6243b41ad0c339)。仍支持 **iOS 16.x 和 17.0.x ～ 17.3.x**。上游的 iOS 15 版本[尚不支持独立导出](https://github.com/px86-dev/Encore-Lite/blob/dc1c54f9f6679ec875e6fdf70c6243b41ad0c339/docs/IOS15.md#L15)。

### 启动和界面

- 部分应用编译时省略了 Swift 字段名。导出时会给这些字段补上空名称，减少旧版 Swift 读取 `ObservableObject` 时的闪退。报告中的 `swift_fields_named` 按文件记录修复数量。
- iOS 16 兼容库现在可以保留 Swift 泛型元数据和协议见证表函数的原名。检查报告会统计这两种调用的转接。
- 改进 SwiftUI `tag(_:)`、`task(name:)` 的版本判断，并更新 iOS 16 的列表分组间距兼容实现。
- 部分接口在新旧系统上分属不同框架。现在会为 UIKit 引用查找 SwiftUI 中的对应实现，也会在应用已加载的 CoreFoundation 中查找 `NSPort` 等符号。

### 导出和旧设备

- 调整 A12 设备上的指令替换方式，优先利用程序已有的空闲空间。空间不足时保留原指令，并在报告的 `instructions` 中计入 `left`。
- 将部分新版 Metal 着色器的纹理和深度读取转换为 Metal 3.0 支持的形式。
- 修正部分旧格式动态库的延迟绑定和弱引用处理，避免空符号表导致重签时覆盖导出数据。导出时一并清理工作副本中的 RootHide 残留文件。

请用有权修改的**未加密原始 IPA** 重新导出，再自行签名或导入兼容宿主。旧版导出文件不会自动更新，导出成功也不保证应用能启动或所有功能都可用。

## 0.1.1

独立导出核心和五套兼容组件从 Encore-Lite 0.5.7 更新到 [0.6.5](https://github.com/px86-dev/Encore-Lite/tree/a2d14927b7fc2533a0df6acf0b16a5bcf4e7e9c0)。支持范围仍为 **iOS 16.x 和 17.0.x ～ 17.3.x**。

### 启动与显示兼容性

- 部分 IPA 引用了 `libswiftCompatibilitySpan.dylib` 却没有附带它。导出时会将可用的 Swift Span 符号转到内嵌兼容库，并将缺失的库改为可选加载。应用自带该库时继续使用原件。
- 修正了弱引用 SwiftUI `Tab`、通过应用内框架转发系统符号，以及部分定位接口迁移后可能找错实现的问题。
- iOS 17 的普通 arm64 程序可直接使用兼容库中的新版 Swift 类型查找入口，保留原符号名和引用强弱。
- 更新 Swift `Observations`、SwiftUI 字体缩放和富文本编辑等兼容实现。UIKit 的四种玻璃按钮配置会使用旧系统上相近的样式。

### 旧设备与检查报告

导出时根据本机处理器能力，尝试替换部分较新的 ARM64 指令。报告的 `instructions` 按文件列出已替换的数量（`replaced`）和未能替换的数量（`left`）。若 `left` 大于零，应用执行到这些指令时仍可能闪退。

### 更新后如何使用

请从有权修改的**未加密原始 IPA** 重新导出，再自行签名或导入兼容宿主。旧版导出文件不会自动更新。导出成功不保证应用能启动或所有功能都可用。

上游新增的 iOS 15 支持[尚不包含独立 IPA 导出](https://github.com/px86-dev/Encore-Lite/blob/a2d14927b7fc2533a0df6acf0b16a5bcf4e7e9c0/docs/IOS15.md#L15)。本工具不包含越狱安装、商店下载和解密功能。
