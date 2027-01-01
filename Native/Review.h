// Final load paths and import changes for the exported IPA. This only
// describes file contents; no target code is loaded or run.
#pragma once
#import <Foundation/Foundation.h>
#include "Image.h"
#include <stdexcept>
#include <sys/stat.h>

namespace reporting {
using namespace target;

inline NSString *text(const std::string &value) {
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding] ?: @"<非 UTF-8 名称>";
}

struct Review {
    const target::System &system;
    const std::string assets;
    struct Exports {
        std::unordered_set<std::string> names;
        std::vector<std::string> reexports;
    };
    std::map<std::string, Exports> companions;
    std::set<std::string> expected;
    NSMutableDictionary *longHeaders = [NSMutableDictionary dictionary];
    NSMutableArray *embedded = [NSMutableArray array];
    NSMutableDictionary *standIns = [NSMutableDictionary dictionary];
    NSMutableDictionary *missingSymbols = [NSMutableDictionary dictionary];
    NSMutableDictionary *swiftFieldsNamed = [NSMutableDictionary dictionary];
    NSMutableDictionary *instructions = [NSMutableDictionary dictionary];
    size_t instructionsLeft = 0;
    int checkedPaths = 0;

    Review(const target::System &s, std::string folder) : system(s), assets(std::move(folder)) {}

    void recordInstructions(NSString *file, Fitted result) {
        if (!result.replaced && !result.left) return;
        instructions[file] = @{@"replaced":@(result.replaced), @"left":@(result.left)};
        instructionsLeft += result.left;
    }

    void recordSymbols(NSString *file, const RewriteReport &report) {
        auto names = [](const std::set<std::string> &symbols) {
            auto result = [NSMutableArray arrayWithCapacity:symbols.size()];
            for (const auto &name : symbols) [result addObject:text(name)];
            return result;
        };
        if (!report.missingNames.empty()) missingSymbols[file] = names(report.missingNames);
        if (report.standIns) {
            auto symbols = names(report.standInNames);
            // Retain the extension-only field for existing report readers.
            standIns[file] = @{@"count":@(report.standIns), @"symbols":symbols,
                               @"extension_symbols":[file containsString:@".appex/"] ? symbols : @[]};
        }
    }

    // Check the final paths, including weak loads and references from one
    // embedded library to another. Only accept the paths produced by embedPaths.
    std::map<std::string, std::string> checkPaths(NSString *file, const ipa::Image &image) {
        std::map<std::string, std::string> local;
        std::string up;
        for (NSUInteger i = 1; i < file.pathComponents.count; i++) up += "../";
        const bool program = encore_is_executable(image.data);
        if (program) {
            const auto size = encore_header_size(image.data, {});
            if (size > 16384) longHeaders[file] = @(size);
        }
        const bool inside = [file hasPrefix:@"Frameworks/e/"];
        for (const auto &path : image.loads) {
            const auto name = filename(path);
            if (name.empty()) continue;
            if (starts(path, "/var/jb/") || starts(path, "/usr/lib/encore-"))
                throw std::runtime_error("仍引用插件目录 " + path);
            if (path.find("/e/") == std::string::npos && !(inside && starts(path, "@loader_path/")) &&
                path != compat) continue;
            bool provided = system.uikit && name == "EncoreUIKit16.dylib";
            for (const auto &lib : system.libraries) provided |= name == filename(lib);
            if (!provided) continue;
            const bool shortPath = path == "@rpath/e/" + name &&
                (encore_has_rpath(image.data, "@loader_path/" + up + "Frameworks") ||
                 (program && encore_has_rpath(image.data, "@executable_path/" + up + "Frameworks")));
            if (path != "@loader_path/" + up + "Frameworks/e/" + name && !shortPath &&
                !(inside && path == "@loader_path/" + name))
                throw std::runtime_error("兼容库加载路径未正确嵌入 " + path);
            local[path] = name;
            expected.insert(name);
            checkedPaths++;
        }
        return local;
    }

    void verifyFiles(NSString *app) {
        NSString *folder = [app stringByAppendingPathComponent:@"Frameworks/e"];
        expected.insert(filename(compat));
        if (system.uikit) expected.insert("EncoreUIKit16.dylib");
        for (const auto &name : expected) {
            NSString *path = [folder stringByAppendingPathComponent:text(name)];
            struct stat st{};
            if (lstat(path.fileSystemRepresentation, &st) || !S_ISREG(st.st_mode) || !(st.st_mode & 0111))
                throw std::runtime_error("兼容库缺失或缺少执行权限 " + name);
            [embedded addObject:text(name)];
        }
    }
    NSMutableArray *images = [NSMutableArray array];
    NSMutableArray *changes = [NSMutableArray array];
    NSMutableArray *risks = [NSMutableArray array];
    NSMutableArray *loads = [NSMutableArray array];
    NSMutableArray *shaders = [NSMutableArray array];
    NSMutableArray *incomparable = [NSMutableArray array];
    NSMutableDictionary *newer = [NSMutableDictionary dictionary];
    int weak = 0, stubs = 0, strong = 0, uncertain = 0, weakMissing = 0;
    int lookups = 0, versioned = 0, skippedABI = 0, classicUnchanged = 0;
    int packCalls = 0;

    void compare(NSString *file, const ImportTable &before, const ImportTable &after, bool plainArm64) {
        if (before.entries.size() != after.entries.size()) {
            for (const auto &entry : before.entries)
                if (!system.runtimeHooks.empty() && plainArm64 && encore_is_swift_lookup(entry))
                    throw std::runtime_error("无法核对 Swift 类型解析入口，导入表长度发生变化");
            [incomparable addObject:file];
            return;
        }
        for (size_t i = 0; i < before.entries.size(); ++i) {
            const auto &original = before.entries[i], &now = after.entries[i];
            if (system.packs || system.key == "15") {
                // The new runtime exports the original names too. Count both routes to the embedded library.
                if (original.library == "/usr/lib/swift/libswiftCore.dylib" &&
                    filename(now.library) == filename(compat) && now.library.find("/e/") != std::string::npos) {
                    const bool generic = original.name == "_swift_getGenericMetadata" &&
                        (now.name == original.name || now.name == "_$encoreGenericMetadata");
                    const bool witness = original.name == "_swift_getWitnessTable" &&
                        (now.name == original.name || now.name == "_$encoreWitnessTable");
                    if (generic || witness) packCalls++;
                }
            } else if (!system.runtimeHooks.empty() && encore_is_swift_lookup(original)) {
                if (!plainArm64) {
                    if (original.name.back() == '2') skippedABI++;
                } else if (original.format == 0 && original.name.back() != '2' && now.library == original.library) {
                    classicUnchanged++;
                } else {
                    if (now.name != original.name || now.weak != original.weak ||
                        filename(now.library) != filename(compat) || now.library.find("/e/") == std::string::npos)
                        throw std::runtime_error("Swift 类型解析入口未正确连接到内置兼容库 " + original.name);
                    lookups++;
                    if (original.name.back() == '2') versioned++;
                }
            }
            bool weakened = !original.weak && now.weak;
            bool stub = original.name != now.name &&
                        (now.name == "_encore_async_stub" || now.name == "_encore_async_fp_stub");
            if (!weakened && original.name == now.name && original.library == now.library && original.weak == now.weak)
                continue;
            weak += weakened;
            stubs += stub;
            [changes addObject:@{@"binary":file, @"slot":@(i), @"source_provider":text(original.library),
                                 @"source_symbol":text(original.name), @"provider":text(now.library),
                                 @"symbol":text(now.name), @"weakened":@(weakened), @"async_stub":@(stub),
                                 @"was_weak":@(original.weak), @"weak":@(now.weak)}];
        }
    }

    void audit(NSString *file, const ipa::Image &image, const ImportTable &table, ExportSource &source,
               const RewriteSettings &s) {
        [images addObject:file];
        const auto local = checkPaths(file, image);
        if (image.minimum > system.version)
            newer[file] = [NSString stringWithFormat:@"%u.%u.%u", image.minimum >> 16,
                           (image.minimum >> 8) & 255, image.minimum & 255];
        for (const auto &path : image.required) {
            if (systemPath(path) && !source.ships(path))
                [loads addObject:@{@"binary":file, @"provider":text(path)}];
        }
        for (const auto &e : table.entries) {
            bool known = true, present = false;
            if (auto at = local.find(e.library); at != local.end()) {
                const auto &name = at->second;
                const auto *names = &s.compatExports;
                const auto *forwarded = &s.reexportedLibraries;
                if (name != filename(compat)) {
                    auto [it, fresh] = companions.try_emplace(name);
                    auto &lib = it->second;
                    if (fresh) encore_read_library(ipa::Image(assets + "/libraries/" + name).data, lib.names, lib.reexports);
                    names = &lib.names;
                    forwarded = &lib.reexports;
                    known = !names->empty();
                }
                present = names->count(e.name);
                for (const auto &provider : *forwarded) {
                    known &= source.listed(provider);
                    if (source.has(provider, e.name)) present = true;
                }
            } else if (systemPath(e.library)) {
                known = source.listed(e.library) || (!source.ships(e.library) &&
                        (starts(e.library, frameworkPrefix) || e.library == syncLibrary));
                present = source.has(e.library, e.name);
            } else continue;
            if (present) continue;
            if (!known) uncertain++;
            else if (e.weak) weakMissing++;
            else strong++;
            [risks addObject:@{@"binary":file, @"provider":text(e.library), @"symbol":text(e.name),
                               @"weak":@(e.weak), @"reason":known ? @"unresolved" : @"unverified"}];
        }
    }

    NSDictionary *json() const {
        NSString *swift = (system.packs || system.key == "15") ?
            [NSString stringWithFormat:@"Swift 泛型与协议调用转接 %d 项", packCalls] :
            [NSString stringWithFormat:@"Swift 类型解析转接 %d 项，其中新版入口 %d 项", lookups, versioned];
        NSString *summary = [NSString stringWithFormat:
            @"已检查 %lu 个二进制。%@。强引用未解析 %d 项，弱引用未解析 %d 项，无法确认 %d 项。强转弱 %d 项，异步占位替换 %d 项。必需库未在缓存中找到 %lu 项。",
            (unsigned long)images.count, swift, strong, weakMissing, uncertain, weak, stubs, (unsigned long)loads.count];
        if (skippedABI) summary = [summary stringByAppendingFormat:@" 另有 %d 项新版入口因架构差异保留原调用。", skippedABI];
        if (instructionsLeft) summary = [summary stringByAppendingFormat:@" 仍有 %zu 条本机可能不支持的指令。", instructionsLeft];
        if (longHeaders.count) summary = [summary stringByAppendingFormat:@" %lu 个可执行文件的头部超过 16 KiB。", (unsigned long)longHeaders.count];
        NSUInteger failedShaders = 0;
        for (NSDictionary *item in shaders) failedShaders += [item[@"failed"] unsignedIntegerValue];
        if (failedShaders) summary = [summary stringByAppendingFormat:@" %lu 个 Metal 函数转换失败。", (unsigned long)failedShaders];
        if (incomparable.count) summary = [summary stringByAppendingFormat:@" %lu 个文件的导入表无法比对。", (unsigned long)incomparable.count];
        const bool needsReview = strong || uncertain || loads.count || instructionsLeft || longHeaders.count ||
                                 skippedABI || failedShaders || incomparable.count;
        return @{@"requires_review":@(needsReview),
                 @"embedded_libraries":embedded, @"embedded_loads_checked":@(checkedPaths),
                 @"oversized_headers":longHeaders, @"stand_ins":standIns, @"missing_symbols":missingSymbols,
                 @"summary":summary, @"output_images":images, @"newer_binary_minimums":newer,
                 @"component_key":text(system.key), @"swift_pack_redirects":@(packCalls), @"swift_fields_named":swiftFieldsNamed,
                 @"swift_type_lookups":@{@"routed":@(lookups), @"version2_routed":@(versioned),
                                         @"version2_skipped_abi":@(skippedABI), @"classic_unchanged":@(classicUnchanged),
                                         @"runtime_verified":@NO},
                 @"import_changes":changes, @"incomparable":incomparable, @"remaining_import_risks":risks,
                 @"required_loads_outside_cache":loads, @"metal":shaders, @"instructions":instructions, @"weakened":@(weak),
                 @"async_stubs":@(stubs), @"strong_unresolved":@(strong), @"weak_unresolved":@(weakMissing),
                 @"unverified":@(uncertain)};
    }
};

} // namespace reporting
