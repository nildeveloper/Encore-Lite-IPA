// Linked only by check_targets.py in place of the iOS dyld cache reader.
#include "../Native/Core/rewrite.h"
#include <cstdlib>

namespace {
struct Fixture : ExportSource {
    std::map<std::string, std::set<std::string>> symbols = {
        {"/usr/lib/libSystem.B.dylib", {"_malloc"}},
        {"/usr/lib/libobjc.A.dylib", {"_objc_msgSend"}},
        {"/usr/lib/swift/libswiftCore.dylib", {"_swift_getTypeByMangledNameInContext",
            "_swift_getTypeByMangledNameInContext2", "_swift_getGenericMetadata", "_swift_getWitnessTable"}},
        {"/System/Library/Frameworks/Foundation.framework/Foundation", {"_NSLog"}},
        {"/System/Library/Frameworks/SwiftUI.framework/SwiftUI", {"_$s7SwiftUI3TabVMn"}},
        {"/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", {"_CGPathCreateMutable"}},
        {"/System/Library/Frameworks/UIKit.framework/UIKit", {"_UIApplicationMain"}}
    };
    std::vector<std::string> swift;
    Fixture() {
        if (std::getenv("TEST_IOS17"))
            symbols["/usr/lib/swift/libswiftObservation.dylib"] = {"_$s11Observation10ObservableMp"};
        if (std::getenv("TEST_MISSING_EXPORT")) symbols["/usr/lib/libSystem.B.dylib"].clear();
        for (const auto &entry : symbols)
            if (entry.first.find("/usr/lib/swift/") == 0) swift.push_back(entry.first);
    }
    bool listed(const std::string &path) override { return ships(path) && !symbols.at(path).empty(); }
    bool ships(const std::string &path) override { return symbols.count(path); }
    bool has(const std::string &path, const std::string &name) override {
        return ships(path) && symbols.at(path).count(name);
    }
    const std::vector<std::string> &overlays() override { return swift; }
    std::vector<std::string> imagePaths() const override {
        std::vector<std::string> result;
        for (const auto &entry : symbols) result.push_back(entry.first);
        return result;
    }
};
}

std::unique_ptr<ExportSource> encore_cache_exports() { return std::make_unique<Fixture>(); }
