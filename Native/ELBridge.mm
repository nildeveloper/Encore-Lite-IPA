// Standalone exporter derived from Encore-Lite/tweak/patcher/main.mm.
// All paths are private staging paths supplied by IPAJob. No subprocesses.
#import "ELBridge.h"
#include <CommonCrypto/CommonDigest.h>
#include "Review.h"
#include "Bundle.h"
#include "Core/ipa.h"
#include "Core/metallib.h"
#include <stdexcept>

namespace {
using namespace target;

using reporting::Review;
using reporting::text;

struct Scratch {
    explicit Scratch(NSString *directory) { encore_scratch = directory.fileSystemRepresentation; }
    ~Scratch() { encore_scratch.clear(); }
};

// A diagnostic fingerprint only. Different devices need not share an image list.
NSString *inventoryHash(const Reference &reference) {
    std::string list;
    for (const auto &path : reference.images) list += path + "\n";
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(list.data(), (CC_LONG)list.size(), hash);
    NSMutableString *hex = [NSMutableString stringWithCapacity:sizeof(hash) * 2];
    for (auto byte : hash) [hex appendFormat:@"%02x", byte];
    return hex;
}

static void metal(NSString *path, int major, NSMutableArray *items) {
    NSData *file = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!file.length) return;
    const auto *p = (const uint8_t *)file.bytes;
    auto result = encore_retarget_metallib({p, p + file.length}, major);
    if (!result.data.empty()) {
        auto bytes = [NSData dataWithBytesNoCopy:result.data.data() length:result.data.size() freeWhenDone:NO];
        if (![bytes writeToFile:path atomically:YES]) throw std::runtime_error("无法写入 Metal 库");
    }
    [items addObject:@{@"file":path.lastPathComponent, @"converted":@(result.converted), @"failed":@(result.failed)}];
}

void embed(NSString *app, const std::string &assets, std::set<std::string> &used,
           Review &review, ExportSource &source, const RewriteSettings &settings) {
    auto destination = [app stringByAppendingPathComponent:@"Frameworks/e"];
    if (![NSFileManager.defaultManager createDirectoryAtPath:destination withIntermediateDirectories:YES
                                                attributes:nil error:nil]) throw std::runtime_error("无法创建兼容库目录");
    std::map<std::string, std::string> beside;
    for (const auto &path : review.system.libraries) beside[path] = "@loader_path/" + filename(path);
    used.insert(compat);
    std::set<std::string> done;
    while (done.size() < used.size()) {
        for (const auto &path : std::set<std::string>(used)) {
            if (!done.insert(path).second) continue;
            ipa::Image image(assets + "/libraries/" + filename(path));
            image.data = encore_move_libraries(std::move(image.data), beside, used);
            if (path == compat && encore_has_classic_fixups(image.data))
                image.data = encore_chain_fixups(std::move(image.data));
            if (review.system.packs) image.data = encore_redirect_runtime(std::move(image.data), path == compat);
            image.inspect();
            NSString *rel = [@"Frameworks/e" stringByAppendingPathComponent:text(filename(path))];
            image.save([app stringByAppendingPathComponent:rel].fileSystemRepresentation);
            review.audit(rel, image, image.imports(), source, settings);
        }
    }
    if (review.system.uikit) {
        NSString *rel = @"Frameworks/e/EncoreUIKit16.dylib";
        ipa::Image ui(assets + "/libraries/EncoreUIKit16.dylib");
        ui.save([app stringByAppendingPathComponent:rel].fileSystemRepresentation);
        review.audit(rel, ui, ui.imports(), source, settings);
    }
}
}

@implementation ELBridge
+ (BOOL)isRootHideMetadata:(NSString *)name { return bundle::isRootHides(name); }

+ (NSDictionary<NSString *, id> *)prepareBundles:(NSString *)app version:(uint32_t)version {
    try {
        target::System system(version);
        return bundle::prepare(app, system.version);
    } catch (const std::exception &error) {
        return @{@"error":text(error.what())};
    }
}


+ (uint32_t)versionNumber:(NSString *)version { return ELVersionNumber(version); }

+ (NSString * _Nullable)componentKey:(uint32_t)version {
    try { return text(target::System(version).key); }
    catch (const std::exception &) { return nil; }
}

+ (NSDictionary<NSString *, id> *)inspectDevice {
    const auto os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *version = [NSString stringWithFormat:@"%ld.%ld.%ld", (long)os.majorVersion,
                         (long)os.minorVersion, (long)os.patchVersion];
    NSMutableDictionary<NSString *, id> *details =
        [@{@"machine":text(machine()), @"build":text(build()), @"target":version} mutableCopy];
    try {
        target::System system((uint32_t)(os.majorVersion << 16 | os.minorVersion << 8 | os.patchVersion));
        details[@"component_key"] = text(system.key);
        Reference target;
        details[@"inventory_hash"] = inventoryHash(target);
        details[@"available"] = @YES;
        details[@"images"] = @(target.images.size());
        details[@"checks"] = @(target.checks);
    } catch (const std::exception &e) {
        details[@"available"] = @NO;
        details[@"reason"] = text(e.what());
    }
    return details;
}

+ (NSDictionary<NSString *, id> *)processApp:(NSString *)app executable:(NSString *)executable
                                     assets:(NSString *)assets
                                    version:(uint32_t)version
                                     output:(NSString *)output progress:(void (^)(NSString *, double))progress {
    NSString *current = @"系统参考";
    try {
        Scratch scratch(assets.stringByDeletingLastPathComponent);
        target::System system(version);
        if (![assets.lastPathComponent isEqualToString:text(system.key)])
            throw std::runtime_error("目标系统与兼容组件不匹配");
        Reference ref;
        auto settings = ipa::settings(assets.fileSystemRepresentation, system);
        const auto cpu = target::processor();
        auto &source = *ref.source;
        Review review(system, assets.fileSystemRepresentation);
        auto paths = bundle::filesBelow(app);
        auto widgetFolders = bundle::widgetExtensions(app);
        auto binaries = [NSMutableArray<NSString *> array];
        settings.lacksSpan = true;
        progress(@"检查架构、加密状态和导入表", 0.02);
        for (NSString *rel in paths) @autoreleasepool {
            current = rel;
            NSString *path = [app stringByAppendingPathComponent:rel];
            if ([rel.pathExtension isEqualToString:@"metallib"]) {
                metal(path, system.version >> 16, review.shaders);
                continue;
            }
            ipa::Image image(path.fileSystemRepresentation);
            if (image.data.empty()) continue;
            if ([rel isEqualToString:executable] && !encore_is_executable(image.data))
                throw std::runtime_error("主程序类型无效");
            // Resolve the app's own libraries before rewriting any client, regardless of file order.
            if ([rel.lastPathComponent isEqualToString:@(kSpanLibrary)]) settings.lacksSpan = false;
            auto table = image.imports();
            if ([rel containsString:@"Frameworks/"] && !encore_is_executable(image.data)) {
                for (const auto &entry : table.entries) {
                    if (entry.format != 4 || !systemPath(entry.library)) continue;
                    settings.passedOn[encore_library_leaf(rel.UTF8String)][entry.name] =
                        encore_present_path(entry.library, source);
                }
            }
            ref.collect(table, image.required);
            [binaries addObject:rel];
        }
        if (![binaries containsObject:executable]) throw std::runtime_error("未找到有效的 arm64 主程序");
        current = @"跨框架符号";
        progress(@"匹配系统框架与 Swift 导出", 0.18);
        ref.resolve();
        std::set<std::string> used;
        unsigned index = 0;
        for (NSString *rel in binaries) @autoreleasepool {
            current = rel;
            progress([@"处理 " stringByAppendingString:rel.lastPathComponent], 0.32 + 0.43 * index++ / binaries.count);
            NSString *path = [app stringByAppendingPathComponent:rel];
            ipa::Image image(path.fileSystemRepresentation);
            bool present = false;
            image.data = encore_present_libraries(std::move(image.data), source, present);
            bool missingLoad = false;
            for (const auto &path : image.required)
                if (ref.absent(encore_present_path(path, source))) missingLoad = true;
            const bool rewrite = image.hasFixups &&
                (!encore_has_classic_fixups(image.data) || encore_is_executable(image.data) || missingLoad ||
                 encore_needs_rewrite(image.data, settings, ref.findings, source));
            // Normalize before comparing slots. Classic imports have a different order.
            if (rewrite && encore_has_classic_fixups(image.data))
                image.data = encore_chain_fixups(std::move(image.data));
            auto before = image.imports();
            if (rewrite) {
                bool widget = false;
                for (NSString *folder in widgetFolders) if ([rel hasPrefix:folder]) widget = true;
                RewriteReport stats;
                stats.collectStandIns = true;
                image.data = encore_rewrite_macho(std::move(image.data), settings, ref.findings, source, widget, stats);
                review.recordSymbols(rel, stats);
            } else if (settings.preferHostProviders) {
                encore_give_caches(image.data);
            }
            if (size_t count = encore_name_fields(image.data)) review.swiftFieldsNamed[rel] = @(count);
            image.data = ipa::embedPaths(std::move(image.data), rel.UTF8String, used, system);
            if (system.packs && rewrite) image.data = encore_redirect_runtime(std::move(image.data), false);
            // Finalize load commands before using spare __TEXT space on arm64e devices.
            review.recordInstructions(rel, encore_fit_processor(image.data, cpu));
            image.inspect();
            auto after = image.imports();
            review.compare(rel, before, after, encore_plain_arm64(image.data));
            review.audit(rel, image, after, source, settings);
            image.save(path.fileSystemRepresentation);
        }
        current = @"兼容库";
        progress(@"嵌入兼容库并检查其依赖", 0.77);
        embed(app, assets.fileSystemRepresentation, used, review, source, settings);
        review.verifyFiles(app);
        current = @"IPA";
        progress(@"打包 IPA", 0.86);
        encore_write_ipa(app.fileSystemRepresentation, output.fileSystemRepresentation);
        return review.json();
    } catch (const std::exception &error) {
        return @{@"error":[NSString stringWithFormat:@"%@ · %@", current, text(error.what())]};
    } catch (...) {
        return @{@"error":@"处理失败，未生成可用结果"};
    }
}
@end
