#pragma once
#include "Core/processor.h"
#include "Core/rewrite.h"

namespace target {
constexpr auto compat = "/usr/lib/EncoreApps16.dylib";
constexpr auto syncLibrary = "/usr/lib/swift/libswiftSynchronization.dylib";
constexpr auto frameworkPrefix = "/System/Library/Frameworks/";
// A single target drives both component selection and all native rewrite decisions.
struct System {
    explicit System(uint32_t version);
    uint32_t version;
    std::string key;
    std::vector<std::string> libraries;
    std::string runtimeHooks;
    bool packs, uikit;
};
inline bool starts(const std::string &s, const char *prefix) { return s.rfind(prefix, 0) == 0; }
inline bool systemPath(const std::string &s) { return starts(s, "/System/Library/") || starts(s, "/usr/lib/"); }
inline std::string filename(const std::string &s) { return s.substr(s.rfind('/') + 1); }
std::string machine();
std::string build();
Processor processor();

struct Reference {
    Reference();
    std::unique_ptr<ExportSource> source;
    std::vector<std::string> images;
    unsigned checks = 0;
    Findings findings;

    void collect(const ImportTable &table, const std::set<std::string> &required);
    bool absent(const std::string &path) const;
    void resolve();
private:
    std::unordered_map<std::string, std::set<std::string>> needed;
};
}
