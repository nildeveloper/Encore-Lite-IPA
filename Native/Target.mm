// Device system selection and cross-framework symbol resolution.
#include "Target.h"
#import "Official/System.h"
#include <sys/types.h>
#include <sys/sysctl.h>
#include <algorithm>
#include <stdexcept>

namespace target {
static std::string systemValue(const char *key) {
    char value[256] = {};
    size_t length = sizeof value;
    return sysctlbyname(key, value, &length, nullptr, 0) == 0 ? value : "unknown";
}
std::string machine() { return systemValue("hw.machine"); }
std::string build() { return systemValue("kern.osversion"); }

// The export runs on the target device. macOS fixtures have no target CPU.
Processor processor() {
    Processor p;
#if !TARGET_OS_OSX
    auto knows = [](const char *name) {
        int value = 0;
        size_t size = sizeof value;
        return !sysctlbyname(name, &value, &size, nullptr, 0) && value != 0;
    };
    p.crc = knows("hw.optional.armv8_crc32") || knows("hw.optional.arm.FEAT_CRC32");
    p.atomics = knows("hw.optional.armv8_1_atomics") || knows("hw.optional.arm.FEAT_LSE");
    p.rcpc = knows("hw.optional.arm.FEAT_LRCPC");
    p.rcpc2 = knows("hw.optional.arm.FEAT_LRCPC2");
    int kind = 0;
    size_t size = sizeof kind;
    // On arm64e devices (A12 and newer), use spare space in __TEXT.
    p.ownSegment = sysctlbyname("hw.cpusubtype", &kind, &size, nullptr, 0) || kind != 2;
#endif
    return p;
}

System::System(uint32_t v) : version(v) {
    NSOperatingSystemVersion os = {(NSInteger)(v >> 16), (NSInteger)((v >> 8) & 255), (NSInteger)(v & 255)};
    const ELSystem *system = ELSystemFor(os);
    // The 17.7 upstream library is experimental and is not bundled in standalone exports.
    if (!system || !(system->capabilities & ELCapExport) || (system->major == 15 && os.minorVersion > 8) ||
        (system->major == 17 && os.minorVersion > 3))
        throw std::runtime_error("独立 IPA 导出仅支持 iOS 15.0～15.8.x、16.x 和 17.0～17.3.x");
    key = system->folder ? system->folder : std::to_string(system->major);
    if (system->byMinor && !system->folder) key += "." + std::to_string(os.minorVersion);
    libraries.assign(system->provided, system->provided + system->providedCount);
    runtimeHooks = system->runtimeHooks;
    packs = system->packs;
    uikit = system->uikit;
}

Reference::Reference() : source(encore_cache_exports()) {
    images = source->imagePaths();
    std::sort(images.begin(), images.end());
    if (images.empty()) throw std::runtime_error("无法读取系统镜像清单");
    // Use stable exports shared by all supported systems. Image counts and paths differ across devices.
    const std::pair<const char *, const char *> required[] = {
        {"/usr/lib/libSystem.B.dylib", "_malloc"},
        {"/usr/lib/libobjc.A.dylib", "_objc_msgSend"},
        {"/usr/lib/swift/libswiftCore.dylib", "_swift_getTypeByMangledNameInContext"},
        {"/System/Library/Frameworks/Foundation.framework/Foundation", "_NSLog"},
        {"/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", "_CGPathCreateMutable"},
        {"/System/Library/Frameworks/UIKit.framework/UIKit", "_UIApplicationMain"}
    };
    for (auto [path, name] : required) {
        if (!source->has(path, name)) throw std::runtime_error(std::string("导出表自检未通过 ") + filename(path));
        checks++;
    }
}

// A cache miss for an arbitrary dylib is inconclusive. The upstream rewriter
// treats absent public frameworks separately from private/on-disk providers.
bool Reference::absent(const std::string &path) const {
    return (starts(path, frameworkPrefix) || path == syncLibrary) && !source->ships(path);
}

void Reference::collect(const ImportTable &table, const std::set<std::string> &required) {
    // Static counterpart of probe(). Include LC_LOAD_DYLIBs without imports
    // and classic images, for which encore_needs_rewrite consults Findings.
    for (auto &path : required) {
        const auto from = encore_present_path(path, *source);
        if (absent(from)) findings.unavailable.insert(encore_library_leaf(from));
    }
    for (const auto &e : table.entries) {
        if (!systemPath(e.library) || e.library == compat || e.name == "dyld_stub_binder") continue;
        const auto from = encore_present_path(e.library, *source);
        const bool listed = source->listed(from);
        if (listed && source->has(from, e.name)) continue;
        const auto leaf = encore_library_leaf(from);
        const bool missingLibrary = absent(from);
        const bool overlay = !e.weak && starts(from, frameworkPrefix) &&
            source->has("/usr/lib/swift/libswift" + leaf + ".dylib", e.name);
        if (overlay) findings.overlay[leaf].insert(e.name);
        if (!listed && !missingLibrary && !overlay) continue;
        if (!e.weak && missingLibrary) findings.unavailable.insert(leaf);
        if (!e.weak || missingLibrary) findings.missing[leaf].insert(e.name);
        if (starts(e.name, "_$s") && !overlay) needed[e.name].insert(from);
    }
}

void Reference::resolve() {
    if (needed.empty()) return;
    // Only query names that were missing at the original provider.
    std::unordered_map<std::string, std::set<std::string>> matches;
    for (const auto &path : images) {
        const auto leaf = filename(path);
        const bool framework = path == frameworkPrefix + leaf + ".framework/" + leaf;
        const bool overlay = starts(path, "/usr/lib/swift/libswift") && leaf.size() >= 6 &&
                             leaf.compare(leaf.size() - 6, 6, ".dylib") == 0;
        if (!framework && !overlay) continue;
        if (source->listed(path)) {
            for (const auto &pair : needed) if (source->has(path, pair.first)) matches[pair.first].insert(path);
        }
    }
    for (const auto &[name, origins] : needed) {
        const auto &providers = matches[name];
        for (const auto &origin : origins) {
            if (providers.size() == 1 && !providers.count(origin))
                findings.providers[origin][name] = *providers.begin();
        }
    }
    needed.clear();
}
}
