#pragma once
#include <cstdint>
#include <string>
#include <vector>

struct MetallibResult {
    std::vector<uint8_t> data;          // empty when nothing was converted
    int converted = 0, failed = 0;
    std::vector<std::string> reasons;   // why functions were left as they were
};

// The library with every shader newer than the compiler of `system` rewritten (metallib.cpp): 16, which 17 understands too, or 15.
MetallibResult encore_retarget_metallib(const std::vector<uint8_t> &data, int system = 16);
