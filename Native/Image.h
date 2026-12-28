#pragma once
#include "Target.h"

namespace ipa {
struct Image {
    Bytes data;
    uint32_t minimum = 0;
    bool hasFixups = false;
    std::set<std::string> required, loads;
    explicit Image(const std::string &path);
    void inspect();
    ImportTable imports() const;
    void save(const std::string &path) const;
};
RewriteSettings settings(const std::string &assets, const target::System &system);
Bytes embedPaths(Bytes data, const std::string &relative, std::set<std::string> &used, const target::System &system);
}
