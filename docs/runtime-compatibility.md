# Swift 运行时兼容

系统导出表能回答一个符号是否存在。即使函数可以找到，旧系统的 Swift 运行时仍可能无法解析新编译器产生的类型名称。独立导出时，应用的调用路径和运行环境会一起影响结果。

## iOS 15

专用包按[上游系统定义](../Native/Official/ios15/system.h)使用固定目录 `15`。优先从系统现有的 Swift 覆盖库查找迁移的符号，按组件配置将部分泛型和协议调用转到内嵌兼容库，并补充缺失的元数据缓存。报告沿用 `swift_pack_redirects` 统计这两类转接。此版本不启用 iOS 16 的额外参数包改写或 iOS 17 的类型解析钩子。

## iOS 16

按 [上游系统定义](../Native/Official/ios16/system.h) 启用 Swift 参数包处理。0.6.12 的 iOS 16 组件直接导出 `swift_getGenericMetadata` 和 `swift_getWitnessTable`，应用可以保留原名并切换到内嵌兼容库。原生核心的 `encore_redirect_runtime` 仍处理其余符合条件的调用。报告中的 `swift_pack_redirects` 会统计从系统 Swift 核心库转接到内嵌兼容库的同名调用和改名调用。

## iOS 17.0 ～ 17.3

按次版本选择兼容库，并使用上游定义的 `__swift59_hooks`。Encore-Lite 0.6.12 的四套 iOS 17 组件均导出了两代 Swift 类型查找入口。对普通 arm64 直接从系统 `libswiftCore.dylib` 导入的以下符号，工具只将提供方改为内嵌的 `EncoreApps16.dylib`。

- `swift_getTypeByMangledNameInContext` 和 `swift_getTypeByMangledNameInContext2`
- `swift_getTypeByMangledNameInContextInMetadataState` 和 `swift_getTypeByMangledNameInContextInMetadataState2`

两代入口对上下文指针的约定存在差异，arm64e 保留原调用。应用自带同名库、重导出以及仅引用旧入口且无需转换的传统绑定不参与上述直接转接。实现见 [rewrite.cpp](../Native/Core/rewrite.cpp)，复核见 [Review.h](../Native/Review.h)。

改写保留原有符号名、引用强弱及附加值，不会截短其他导入共用的字符串。若目标库缺少对应入口，导出会停止。更换 Swift 工具链或组件后，需重新检查调用约定和导出表。

## Swift 字段和跨框架引用

对于编译时省略反射名称的 Swift 字段，导出器会在 `__swift5_fieldmd` 中将空指针改为指向空字符串的相对偏移，避免旧系统读取字段标签时遇到空指针。已有名称保持不变，报告中的 `swift_fields_named` 记录各文件的修改数量。

在原框架缺少符号时，优先使用已确认的提供方。UIKit 引用的部分 SwiftUI 协议可以回到 SwiftUI 中查找。对于非 Swift 符号，还会检查应用已加载的其他系统库，例如从 CoreFoundation 解析 `NSPort`。

## Swift Span 与框架重导出

首轮扫描记录应用是否自带 `libswiftCompatibilitySpan.dylib`，并收集 `Frameworks` 下各库逐个转发的系统符号。缺少 Span 库时，改写器将对该库的强加载改为弱加载，再按兼容库导出表转接符号。对经过框架转发且没有提供方的符号，报告会记录缺失项和所用的占位实现。

## 验证

执行 `python3 -B Tests/check_targets.py`，覆盖三种链式导入格式、共享名称、弱引用、架构选择和缺失导出等场景。报告中 `swift_type_lookups` 的 `routed`、`version2_routed`、`version2_skipped_abi` 和 `classic_unchanged` 分别记录总转接数、新版入口转接数、架构跳过数及保留的传统绑定数。具体位置见 `import_changes`。

`runtime_verified` 为 `false`，因为导出工具不会启动目标应用。真机验证需使用同一份原始 IPA，记录目标系统、组件版本和运行宿主，分别确认冷启动和实际功能。
