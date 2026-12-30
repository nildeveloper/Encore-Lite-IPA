# 更新日志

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
