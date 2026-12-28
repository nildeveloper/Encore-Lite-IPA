// Look up symbols in the shared cache mapped into the running process.
#include "rewrite.h"

#include <algorithm>
#include <cstring>
#include <dlfcn.h>
#include <stdexcept>
#include <unordered_map>

namespace {

template <class T> T at(const uint8_t *p) { T v; memcpy(&v, p, sizeof v); return v; }

class CacheExports : public ExportSource {
    struct Image { const uint8_t *header = nullptr, *trie = nullptr, *trieEnd = nullptr; std::vector<std::string> reexports; bool parsed = false; };
    const uint8_t *base; size_t length = 0; int64_t slide;
    std::unordered_map<std::string, Image> images;
    std::vector<std::string> swift;
    void check(const uint8_t *p, size_t size) const {
        const auto delta = (uintptr_t)p - (uintptr_t)base;
        if (delta > length || size > length - delta) throw std::runtime_error("invalid shared cache range");
    }

    Image *image(const std::string &path) {
        auto it = images.find(path);
        if (it == images.end()) return nullptr;
        Image &im = it->second;
        if (im.parsed) return &im;
        im.parsed = true;
        check(im.header, 32);
        if (at<uint32_t>(im.header) != 0xfeedfacf) throw std::runtime_error("unsupported cache image");
        const uint8_t *c = im.header + 32; uint64_t linkeditDelta = 0; uint32_t trieOffset = 0, trieSize = 0;
        auto commands = at<uint32_t>(im.header + 20);
        check(c, commands);
        for (uint32_t i = 0, n = at<uint32_t>(im.header + 16); i < n; i++, c += at<uint32_t>(c + 4)) {
            if (commands < 8) throw std::runtime_error("short cache commands");
            auto size = at<uint32_t>(c + 4);
            if (size < 8 || size > commands) throw std::runtime_error("invalid cache command");
            commands -= size;
            uint32_t cmd = at<uint32_t>(c);
            if ((cmd == 0x19 && size < 72) || (cmd == 0x80000033 && size < 16) ||
                ((cmd & 0x7fffffff) == 0x22 && size < 48)) throw std::runtime_error("short cache command");
            if (cmd == 0x19 && !strncmp((const char *)c + 8, "__LINKEDIT", 16)) linkeditDelta = at<uint64_t>(c + 24) - at<uint64_t>(c + 40);
            else if (cmd == 0x80000033) { trieOffset = at<uint32_t>(c + 8); trieSize = at<uint32_t>(c + 12); }
            else if ((cmd & 0x7fffffff) == 0x22 && at<uint32_t>(c + 44)) { trieOffset = at<uint32_t>(c + 40); trieSize = at<uint32_t>(c + 44); }
            else if (cmd == 0x8000001F) {
                auto off = size < 24 ? size : at<uint32_t>(c + 8);
                if (off >= size || !memchr(c + off, 0, size - off)) throw std::runtime_error("invalid re-export");
                im.reexports.push_back((const char *)c + off);
            }
        }
        if (trieSize) {
            im.trie = (const uint8_t *)(linkeditDelta + trieOffset + (uint64_t)slide);
            check(im.trie, trieSize);
            im.trieEnd = im.trie + trieSize;
        }
        return &im;
    }

    static uint64_t uleb(const uint8_t *&p, const uint8_t *end) {
        uint64_t v = 0; unsigned shift = 0;
        while (p < end) { uint8_t b = *p++; if (shift < 64) v |= (uint64_t)(b & 0x7f) << shift; shift += 7; if (!(b & 0x80)) break; }
        return v;
    }
    static bool inTrie(const Image &im, const char *s) {
        const uint8_t *p = im.trie;
        size_t budget = strlen(s) + 1;
        while (p && p < im.trieEnd && budget--) {
            uint64_t size = uleb(p, im.trieEnd);
            if (size > (uint64_t)(im.trieEnd - p)) return false;
            if (!*s) return size != 0;
            p += size;
            if (p >= im.trieEnd) return false;
            const uint8_t *next = nullptr;
            for (unsigned n = *p++; n && !next; n--) {
                const char *t = s; bool match = true;
                while (p < im.trieEnd && *p) { if (match && (char)*p == *t) t++; else match = false; p++; }
                if (p == im.trieEnd) return false;
                p++;
                uint64_t child = uleb(p, im.trieEnd);
                if (child >= (uint64_t)(im.trieEnd - im.trie)) return false;
                if (match) { next = im.trie + child; s = t; }
            }
            p = next;
        }
        return false;
    }
    bool lookup(const std::string &path, const char *symbol, std::set<std::string> &seen) {
        if (!seen.insert(path).second) return false;
        Image *im = image(path);
        if (!im) return false;
        if (inTrie(*im, symbol)) return true;
        for (auto &r : im->reexports) if (lookup(r, symbol, seen)) return true;
        return false;
    }

public:
    CacheExports() {
        // Optional on device. There must be no hard link to this private SPI at app launch.
        using GetRange = const void *(*)(size_t *);
        auto range = reinterpret_cast<GetRange>(dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_range"));
        base = range ? (const uint8_t *)range(&length) : nullptr;
        if (!base || length < 0x1c8 || strncmp((const char *)base, "dyld_v1", 7)) throw std::runtime_error("无法读取本机 dyld 共享缓存");
        uint32_t mappings = at<uint32_t>(base + 16);
        if (mappings > length - 8) throw std::runtime_error("invalid cache mappings");
        slide = (int64_t)((uint64_t)base - at<uint64_t>(base + mappings));
        uint32_t offset = at<uint32_t>(base + 24), count = at<uint32_t>(base + 28);
        if (mappings >= 0x1c8 && !count) { offset = at<uint32_t>(base + 0x1c0); count = at<uint32_t>(base + 0x1c4); }
        if (offset > length || count > 100000 || count > (length - offset) / 32) throw std::runtime_error("invalid cache index");
        for (uint32_t i = 0; i < count; i++) {
            const uint8_t *e = base + offset + (uint64_t)i * 32;
            auto name = at<uint32_t>(e + 24);
            if (name >= length || !memchr(base + name, 0, std::min<size_t>(4096, length - name)))
                throw std::runtime_error("invalid cache path");
            std::string path = (const char *)base + name;
            images[path].header = (const uint8_t *)(at<uint64_t>(e) + (uint64_t)slide);
            if (!path.compare(0, 23, "/usr/lib/swift/libswift") && path.size() > 6 && !path.compare(path.size() - 6, 6, ".dylib")) swift.push_back(path);
        }
        if (images.empty()) throw std::runtime_error("empty shared cache");
        std::sort(swift.begin(), swift.end());
    }
    bool listed(const std::string &path) override {
        Image *im = image(path);
        return im && (im->trie || !im->reexports.empty());
    }
    bool has(const std::string &path, const std::string &symbol) override { std::set<std::string> seen; return lookup(path, symbol.c_str(), seen); }
    const std::vector<std::string> &overlays() override { return swift; }
    bool ships(const std::string &path) override { return images.count(path) != 0; }
    std::vector<std::string> imagePaths() const override {
        std::vector<std::string> result;
        for (auto &im : images) result.push_back(im.first);
        return result;
    }
};

} // namespace

std::unique_ptr<ExportSource> encore_cache_exports() { return std::make_unique<CacheExports>(); }
