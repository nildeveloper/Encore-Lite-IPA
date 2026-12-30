// In-memory Mach-O fixtures. No app, signing identity or device required.
#include "../Native/Core/rewrite.h"
#include "../Native/Core/processor.h"
#include <cassert>
#include <cstring>
#include <iostream>
#include <stdexcept>

namespace {
const std::string core = "/usr/lib/swift/libswiftCore.dylib";
const std::string bundled = "@rpath/libswiftCore.dylib";
const std::string lookup = "_swift_getTypeByMangledNameInContext";
const std::string state = lookup + "InMetadataState";
const std::string location = "/System/Library/Frameworks/CoreLocation.framework/CoreLocation";

struct System : ExportSource {
    bool listed(const std::string &) override { return true; }
    bool ships(const std::string &) override { return true; }
    bool has(const std::string &path, const std::string &name) override {
        return path == core || (path == location && name == "_OBJC_CLASS_$_CLLocation");
    }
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
    put(b, 12, 6u); put(b, 16, 3u); put(b, 20, 224u);
    size_t cmd = 32;
    for (const auto &path : {core, bundled}) {
        const unsigned size = path == core ? 96u : 112u;
        put(b, cmd, 12u); put(b, cmd + 4, size); put(b, cmd + 8, 24u);
        memcpy(b.data() + cmd + 24, path.c_str(), path.size() + 1);
        cmd += size;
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

void checkProviders() {
    RewriteSettings s;
    s.compatPath = "/usr/lib/EncoreApps16.dylib";
    s.compatExports = {"_$ss4SpanVMn", "_type"};
    s.forced = {"_type"};
    Bytes data = fixture(1, false);
    auto name = [&](size_t at, const std::string &value) {
        memcpy(data.data() + at, value.c_str(), value.size() + 1);
    };
    const std::string span = std::string("@rpath/") + kSpanLibrary;
    name(152, span);
    name(1440, "_$ss4SpanVMn");
    name(1360, "_type");
    assert(encore_loads_span(data));
    auto result = run(data, s);
    auto entries = encore_parse_imports(result).entries;
    assert(entries[1].weak && entries[1].library == s.compatPath);
    assert(encore_loads_span(result) && entries[2].library == span && !entries[2].weak);
    s.lacksSpan = true;
    assert(encore_needs_rewrite(data, s, {}, systemExports));
    result = run(data, s);
    entries = encore_parse_imports(result).entries;
    assert(!encore_loads_span(result) && entries[2].library == s.compatPath && !entries[2].weak);
    name(1440, "_missingSpan");
    assert(encore_parse_imports(run(data, s)).entries[2].weak);

    // A re-export may have the same name as an unrelated direct system import.
    name(152, "@rpath/Some.framework/Some");
    name(1280, "_missing");
    name(1440, "_missing");
    s.passedOn["Some"]["_missing"] = location;
    RewriteReport report;
    report.collectStandIns = true;
    result = encore_rewrite_macho(data, s, {}, systemExports, false, report);
    entries = encore_parse_imports(result).entries;
    assert(entries[0].library == core && !entries[0].weak);
    assert(entries[2].library == s.compatPath && entries[2].weak);
    assert(report.standInNames.count("_missing") && report.missingNames.count("_missing"));
    name(152, "/System/Library/Frameworks/_LocationEssentials.framework/_LocationEssentials");
    name(1440, "_OBJC_CLASS_$_CLLocation");
    entries = encore_parse_imports(run(data, s)).entries;
    assert(entries[2].library == location && !entries[2].weak);
    std::cout << "Span, forced weak imports, re-exports and CoreLocation OK\n";
}

void checkProcessor() {
    // An executable section with LDAPR, STLUR and RET. No space for another segment.
    Bytes data(256);
    put(data, 0, 0xfeedfacfu); put(data, 4, 0x0100000cu); put(data, 12, 2u);
    put(data, 16, 1u); put(data, 20, 152u);
    put(data, 32, 0x19u); put(data, 36, 152u); memcpy(data.data() + 40, "__TEXT", 6);
    put(data, 96, 1u);
    put(data, 136, uint64_t(192)); put(data, 144, uint64_t(12)); put(data, 152, 192u);
    put(data, 168, 0x80000400u);
    put(data, 192, 0xf8bfc020u); put(data, 196, 0xd9000020u); put(data, 200, 0xd65f03c0u);
    auto original = data;
    auto unchanged = encore_fit_processor(data, Processor{});
    assert(!unchanged.replaced && !unchanged.left && data == original);
    Processor older;
    older.rcpc = older.rcpc2 = false;
    auto fitted = encore_fit_processor(data, older);
    assert(fitted.replaced == 1 && fitted.left == 1);
    put(original, 192, 0xc8dffc20u);  // LDAR, same registers
    assert(original == data);
    std::cout << "Processor feature checks, replacement and remaining instruction count OK\n";
}
}

int main() {
    RewriteSettings s;
    s.compatPath = "/usr/lib/EncoreApps16.dylib";
    s.compatExports = {lookup, state, lookup + "2", state + "2"};
    s.forced = s.compatExports;
    s.standaloneSwiftLookups = true;
    for (unsigned format : {1u, 2u, 3u}) for (bool existing : {false, true}) {
        auto source = fixture(format, existing, true);
        assert(encore_needs_rewrite(source, s, {}, systemExports));
        auto result = run(source, s);
        const auto originals = encore_parse_imports(source).entries;
        const auto entries = encore_parse_imports(result).entries;
        assert(entries.size() == (existing ? 5 : 3));
        for (size_t i = 0; i < entries.size(); ++i) {
            const auto &e = entries[i];
            assert(e.weak == (i == 1 || i == 3));
            assert(e.library == (i == 2 ? bundled : s.compatPath));
            assert(e.name == originals[i].name);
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
    assert(encore_parse_imports(run(arm64e, s)).entries[0].library == core);
    assert(!encore_is_swift_lookup(Import{lookup + "2", core, 1, 1, 1, 4, false}));
    for (const auto &missing : {lookup + "2", state + "2"}) {
        auto settings = s;
        settings.compatExports.erase(missing);
        bool failed = false;
        try { run(fixture(1, false), settings); }
        catch (const std::runtime_error &) { failed = true; }
        assert(failed);
    }
    s.standaloneSwiftLookups = false;
    s.forced.clear();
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
    checkProviders();
    checkProcessor();
}
