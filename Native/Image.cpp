// File-only portion of Encore-Lite's standalone export, adapted for the iOS app sandbox.
#include "Image.h"
#include <algorithm>
#include <cstring>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <sys/stat.h>

namespace ipa {
using namespace target;

static uint32_t word(const Bytes &data, size_t offset) {
    if (offset > data.size() || data.size() - offset < 4) throw std::runtime_error("Mach-O 文件截断");
    uint32_t value;
    memcpy(&value, data.data() + offset, sizeof value);
    return value;
}
static uint32_t big(const Bytes &data, size_t offset) {
    return __builtin_bswap32(word(data, offset));
}

static Bytes thin(const Bytes &bytes, bool wide) {
    const auto count = big(bytes, 4);
    if (!count || count > 32) throw std::runtime_error("不支持的通用二进制架构表");
    auto number = [&](size_t offset) -> uint64_t {
        return wide ? ((uint64_t)big(bytes, offset) << 32) | big(bytes, offset + 4) : big(bytes, offset);
    };
    for (bool arm64e : {false, true}) for (uint32_t i = 0; i < count; i++) {
        auto entry = 8 + i * (wide ? 32 : 20);
        if (big(bytes, entry) != 0x0100000c || ((big(bytes, entry + 4) & 0xffffff) == 2) != arm64e) continue;
        auto start = number(entry + 8), size = number(entry + (wide ? 16 : 12));
        if (size < 32 || start > bytes.size() || size > bytes.size() - start)
            throw std::runtime_error("通用二进制切片无效");
        return Bytes(bytes.begin() + start, bytes.begin() + start + size);
    }
    throw std::runtime_error("未找到 arm64 切片");
}

Image::Image(const std::string &path) {
    std::ifstream input(path, std::ios::binary);
    if (!input) throw std::runtime_error("无法读取文件");
    uint32_t magic = 0;
    if (!input.read((char *)&magic, 4)) return;
    if (magic != 0xfeedfacf && magic != 0xbebafeca && magic != 0xbfbafeca) return;
    input.seekg(0, std::ios::end);
    auto size = (std::streamoff)input.tellg();
    if (size < 32) throw std::runtime_error("无法读取 Mach-O");
    input.seekg(0);
    data.resize((size_t)size);
    if (!input.read((char *)data.data(), size)) throw std::runtime_error("二进制文件读取不完整");
    // Java class resources share FAT_MAGIC. Their major version occupies
    // the low word of the putative architecture count (45 and later).
    if (magic == 0xbebafeca && (big(data, 4) & 0xffff) >= 45 &&
        (big(data, 4) & 0xffff) <= 255 && path.size() >= 6 && path.substr(path.size() - 6) == ".class") {
        data.clear();
        return;
    }
    if (magic != 0xfeedfacf) data = thin(data, magic == 0xbfbafeca);
    inspect();
}

void Image::inspect() {
    if (!encore_is_macho(data) || word(data, 4) != 0x0100000c) throw std::runtime_error("需要 arm64 Mach-O");
    size_t offset = 32, end = 32ULL + word(data, 20);
    auto count = word(data, 16);
    if (end > data.size() || count > 65535) throw std::runtime_error("Mach-O 头部无效");
    minimum = 0;
    required.clear();
    loads.clear();
    hasFixups = false;
    for (uint32_t i = 0; i < count; i++) {
        auto cmd = word(data, offset), size = word(data, offset + 4);
        if (size < 8 || size > end - offset) throw std::runtime_error("Mach-O 加载命令无效");
        if ((cmd == 0x21 || cmd == 0x2c) && (size < 20 || word(data, offset + 16)))
            throw std::runtime_error("不支持加密或受保护的 IPA");
        if (cmd == 0x32 && size >= 24 && word(data, offset + 8) == 2) minimum = word(data, offset + 12);
        if (cmd == 0x25 && size >= 16) minimum = word(data, offset + 8);
        if (cmd == 0x80000034 || cmd == 0x22 || cmd == 0x80000022) hasFixups = true;
        if (cmd == 0xc || cmd == 0x8000001f || cmd == 0x80000023 || cmd == 0x80000018 || cmd == 0x20) {
            auto start = word(data, offset + 8);
            if (start < 24 || start >= size || !memchr(data.data() + offset + start, 0, size - start))
                throw std::runtime_error("动态库路径无效");
            const char *path = (const char *)data.data() + offset + start;
            loads.insert(path);
            if (cmd != 0x80000018 && cmd != 0x20) required.insert(path);
        }
        offset += size;
    }
    if (offset != end) throw std::runtime_error("Mach-O 命令长度不符");
}

ImportTable Image::imports() const {
    ImportTable table;
    if (hasFixups) table = encore_parse_imports(data);
    auto extra = encore_parse_reexports(data);
    table.entries.insert(table.entries.end(), extra.begin(), extra.end());
    return table;
}

void Image::save(const std::string &path) {
    encore_keep_link_data(data);
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    out.write((const char *)data.data(), (std::streamsize)data.size());
    out.close();
    if (!out || chmod(path.c_str(), 0755)) throw std::runtime_error("写入二进制失败，请检查可用空间");
}

RewriteSettings settings(const std::string &assets, const target::System &system) {
    RewriteSettings s;
    s.compatPath = compat;
    s.runtimeHooks = system.runtimeHooks;
    s.preferHostProviders = system.key == "15";
    s.standaloneSwiftLookups = !system.runtimeHooks.empty();
    auto read = [&](const char *name, auto &names, bool catalog) {
        std::ifstream in(assets + "/config/" + name);
        if (!in) throw std::runtime_error(std::string("兼容配置缺失 ") + name);
        for (std::string line; std::getline(in, line); ) {
            if (catalog) {
                auto tab = line.find('\t');
                if (tab != std::string::npos) names.insert(encore_library_leaf(line.substr(0, tab)) + line.substr(tab));
            } else {
                std::istringstream stream(line);
                std::string token;
                if (stream >> token) names.insert(token);
            }
        }
    };
    read("forced.txt", s.forced, false);
    read("split-overlays.txt", s.splitOverlaySymbols, false);
    read("catalog.tsv", s.catalog, true);
    auto lib = Image(assets + "/libraries/" + filename(compat));
    encore_read_library(lib.data, s.compatExports, s.reexportedLibraries);
    if (s.compatExports.empty()) throw std::runtime_error("无法读取兼容库导出表");
    return s;
}

Bytes embedPaths(Bytes image, const std::string &relative, std::set<std::string> &used, const target::System &system) {
    std::string up;
    for (char c : relative) if (c == '/') up += "../";
    std::map<std::string, std::string> paths;
    for (const auto &path : system.libraries) paths[path] = "@loader_path/" + up + "Frameworks/e/" + filename(path);
    const bool program = encore_is_executable(image);
    const auto room = std::min<uint64_t>(encore_header_room(image), program ? 16384 : UINT64_MAX);
    if (encore_header_size(image, paths) > room &&
        (encore_has_rpath(image, "@loader_path/" + up + "Frameworks") ||
         (program && encore_has_rpath(image, "@executable_path/" + up + "Frameworks"))))
        for (const auto &path : system.libraries) paths[path] = "@rpath/e/" + filename(path);
    if (program) {
        const auto size = encore_header_size(image, paths);
        if (size > 16384) image = encore_shorten_header(std::move(image), size - 16384);
    }
    return encore_move_libraries(std::move(image), paths, used);
}
}
