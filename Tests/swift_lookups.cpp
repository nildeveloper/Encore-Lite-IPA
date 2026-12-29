// In-memory Mach-O fixtures. No app, signing identity or device required.
#include "../Native/Core/rewrite.h"
#include <cassert>
#include <cstring>
#include <iostream>
#include <stdexcept>

namespace {
const std::string core = "/usr/lib/swift/libswiftCore.dylib";
const std::string bundled = "@rpath/libswiftCore.dylib";
const std::string lookup = "_swift_getTypeByMangledNameInContext";
const std::string state = lookup + "InMetadataState";

struct System : ExportSource {
    bool listed(const std::string &) override { return true; }
    bool ships(const std::string &) override { return true; }
    bool has(const std::string &path, const std::string &) override { return path == core; }
    const std::vector<std::string> &overlays() override {
        static const std::vector<std::string> none;
        return none;
    }
    std::vector<std::string> imagePaths() const override { return {core}; }
} systemExports;

template <class T> void put(Bytes &b, size_t off, T v) { memcpy(b.data() + off, &v, sizeof v); }

// The third import belongs to the app. It can share the first one's symbol string.
Bytes fixture(unsigned format, bool existing, bool shared = false, unsigned subtype = 0) {
    Bytes b(4096);
    put(b, 0, 0xfeedfacfu); put(b, 4, 0x0100000cu); put(b, 8, subtype);
    put(b, 12, 6u); put(b, 16, 3u); put(b, 20, 208u);
    size_t cmd = 32;
    for (const auto &path : {core, bundled}) {
        put(b, cmd, 12u); put(b, cmd + 4, 96u); put(b, cmd + 8, 24u);
        memcpy(b.data() + cmd + 24, path.c_str(), path.size() + 1);
        cmd += 96;
    }
    put(b, cmd, 0x80000034u); put(b, cmd + 4, 16u);
    put(b, cmd + 8, 1024u); put(b, cmd + 12, 1024u);
    put(b, 1032, 32u); put(b, 1036, 256u); put(b, 1040, existing ? 5u : 3u); put(b, 1044, format);
    const unsigned stride = format == 1 ? 4 : format == 2 ? 8 : 16;
    auto entry = [&](unsigned slot, unsigned index, const std::string &name, unsigned lib, bool weak) {
        memcpy(b.data() + 1280 + index, name.c_str(), name.size() + 1);
        const size_t at = 1056 + stride * slot;
        if (format == 3) {
            put(b, at, (uint64_t(index) << 32) | (uint64_t(weak) << 16) | lib);
            put(b, at + 8, uint64_t(1000 + slot));
        } else {
            put(b, at, (index << 9) | (unsigned(weak) << 8) | lib);
            if (format == 2) put(b, at + 4, 1000u + slot);
        }
    };
    entry(0, 0, lookup + "2", 1, false);
    entry(1, 80, state + "2", 1, true);
    entry(2, shared ? 0 : 160, lookup + "2", 2, false);
    entry(3, 240, lookup, 1, true);
    entry(4, 320, state, 1, false);
    return b;
}

Bytes run(Bytes data, const RewriteSettings &settings) {
    RewriteReport result;
    return encore_rewrite_macho(std::move(data), settings, {}, systemExports, false, result);
}
}

int main() {
    RewriteSettings s;
    s.compatPath = "/usr/lib/EncoreApps16.dylib";
    s.compatExports = {lookup, state};
    s.standaloneSwiftLookups = true;
    for (unsigned format : {1u, 2u, 3u}) for (bool existing : {false, true}) {
        auto source = fixture(format, existing, existing);
        assert(encore_needs_rewrite(source, s, {}, systemExports));
        auto result = run(source, s);
        const auto entries = encore_parse_imports(result).entries;
        assert(entries.size() == (existing ? 5 : 3));
        for (size_t i = 0; i < entries.size(); ++i) {
            const auto &e = entries[i];
            assert(e.weak == (i == 1 || i == 3));
            assert(e.library == (i == 2 ? bundled : s.compatPath));
            assert(e.name == (i == 2 ? lookup + "2" : i == 1 || i == 4 ? state : lookup));
            if (format > 1) {
                const auto at = e.entryOffset + (format == 2 ? 4 : 8);
                assert(!memcmp(source.data() + at, result.data() + at, format == 2 ? 4 : 8));
            }
        }
        assert(run(result, s) == result);
    }
    auto legacy = fixture(1, false);
    legacy[1280 + lookup.size()] = 0;
    legacy[1360 + state.size()] = 0;
    assert(!encore_needs_rewrite(legacy, s, {}, systemExports));
    auto arm64e = fixture(1, false, false, 0x80000002u);
    assert(!encore_needs_rewrite(arm64e, s, {}, systemExports));
    assert(encore_parse_imports(run(arm64e, s)).entries[0].name == lookup + "2");
    assert(!encore_swift_lookup_wrapper(Import{lookup + "2", core, 1, 1, 1, 4, false}));
    for (bool shared : {true, false}) {
        auto settings = s;
        if (!shared) settings.compatExports.erase(state);
        bool failed = false;
        try { run(fixture(1, false, shared), settings); }
        catch (const std::runtime_error &) { failed = true; }
        assert(failed);
    }
    s.standaloneSwiftLookups = false;
    assert(!encore_needs_rewrite(fixture(1, false), s, {}, systemExports));
    // An availability check alone must not opt every app into the SwiftUI fallback.
    auto check = fixture(1, false);
    const char availability[] = "__availability_version_check";
    memcpy(check.data() + 1280, availability, sizeof availability);
    s.compatExports.insert("_encore_perception_check");
    assert(encore_loads(check) == std::vector<std::string>({core, bundled}));
    auto routed = [&](const Bytes &input) {
        return encore_parse_imports(run(input, s)).entries.front().name;
    };
    assert(routed(check) == availability);
    auto section = check;
    const char create[] = "_$s7SwiftUI7SectionV6create10isExpanded7content6header6footerACyxq_q0_GAA7BindingVySbGSg_q_xq0_tFZ";
    put(section, 1060, (400u << 9) | 1u);
    memcpy(section.data() + 1680, create, sizeof create);
    assert(routed(section) == "_encore_perception_check");
    const char module[] = "\0SwiftUIIntrospect", type[] = "\0PlatformViewVersion";
    memcpy(check.data() + 1800, module, sizeof module);
    assert(routed(check) == availability);
    memcpy(check.data() + 1900, type, sizeof type);
    assert(routed(check) == "_encore_perception_check");
    std::cout << "SwiftUI Section and Introspect checks OK\n";
    std::cout << "Swift lookups OK (formats 1/2/3, addends, weak imports, shared names, arm64e, missing exports)\n";
}
