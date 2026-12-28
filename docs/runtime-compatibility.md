# Swift 运行时兼容

系统导出表能回答一个符号是否存在。即使函数可以找到，旧系统的 Swift 运行时仍可能无法解析新编译器产生的类型名称。独立导出时，应用的调用路径和运行环境会一起影响结果。

## iOS 16

按 [上游系统定义](../Native/Official/ios16/system.h) 启用 Swift 参数包处理。原生核心的 `encore_redirect_runtime` 会处理符合条件的泛型元数据和协议见证表调用。导入表与内嵌库的处理顺序沿用上游 `makeStandalone`。报告中的 `swift_pack_redirects` 记录应用二进制里发生的转接。

## iOS 17.0 ～ 17.3

按次版本选择兼容库，并使用上游定义的 `__swift59_hooks`。本项目还对普通 arm64 直接从系统 `libswiftCore.dylib` 导入的以下类型查找入口做了适配。

| 导入名称 | 兼容库提供的入口 |
| --- | --- |
| `swift_getTypeByMangledNameInContext2` | `swift_getTypeByMangledNameInContext` |
| `swift_getTypeByMangledNameInContextInMetadataState2` | `swift_getTypeByMangledNameInContextInMetadataState` |

对应的原入口也可由兼容库接收。两代入口对上下文指针的约定存在差异，arm64e 保留原调用。应用自带同名库、重导出以及仅引用旧入口且无需转换的传统绑定按原方式处理。实现见 [rewrite.cpp](../Native/Core/rewrite.cpp)，复核见 [Review.h](../Native/Review.h)。

改写保留原有引用强弱及附加值。若目标库缺少必要入口，或者共享符号名无法安全改写，导出会停止。更换 Swift 工具链或组件后，需重新检查调用约定和导出表。

## 验证

执行 `python3 -B Tests/check_targets.py`，覆盖三种链式导入格式、共享名称、弱引用、架构选择和缺失导出等场景。报告中 `swift_type_lookups` 的 `routed`、`version2_routed`、`version2_skipped_abi` 和 `classic_unchanged` 分别记录总转接数、新版入口转接数、架构跳过数及保留的传统绑定数。具体位置见 `import_changes`。

`runtime_verified` 为 `false`，因为导出工具不会启动目标应用。真机验证需使用同一份原始 IPA，记录目标系统、组件版本和运行宿主，分别确认冷启动和实际功能。
