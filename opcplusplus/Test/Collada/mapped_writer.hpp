#pragma once
// Include after the generated COLLADA header.
#include "mapped_view.hpp"
#include <cstdio>
#include <memory>
#include <vector>

namespace dae_cache {
struct Image {
    std::unique_ptr<std::byte[]> storage;
    size_t size;
    Bytes bytes() const & { return {storage.get(), size}; }
    Bytes bytes() const && = delete;
};

inline Image encode(const dae::Element& root) {
    Header h;
    std::vector<const dae::Element*> order{&root};
    auto add = [](u64& total, u64 count) {
        require(count <= PTRDIFF_MAX - total);
        total += count;
    };
    // Plan the complete layout without visiting any numeric payload.
    for (size_t k = 0; k < order.size(); ++k) {
        const auto& e = *order[k];
        const auto& a = e.attributes;
        for (const auto& child : e.children) order.push_back(&child);
        for (const auto* str : {&e.tag, &e.text, &a.Id, &a.Name, &a.Source, &a.Semantic, &a.Material, &a.Url})
            add(h.strings, str->size());
        for (const auto& x : e.extra) {
            add(h.strings, x.key.size());
            add(h.strings, x.value.size());
        }
        add(h.extras, e.extra.size());
        add(h.floats, e.floats.size());
        add(h.indices, e.indices.size());
    }
    h.nodes = order.size();
    const Layout layout(h, PTRDIFF_MAX);
    h.bytes = layout.bytes;
    Image image{std::make_unique_for_overwrite<std::byte[]>(h.bytes), h.bytes};
    auto* dest = image.storage.get();
    std::memcpy(dest, &h, sizeof(h));
    auto pad = [&](u64 from, u64 to) {
        if (from < to) std::memset(dest + from, 0, to - from);
    };
    pad(layout.strings + h.strings, layout.floats);
    pad(layout.floats + h.floats * 4, layout.indices);
    u64 next = 1, extra = 0, f = 0, i = 0, s = 0;
    auto string = [&](std::string_view value) {
        Range r{s, value.size()};
        if (r.count) std::memcpy(dest + layout.strings + s, value.data(), value.size());
        s += value.size();
        return r;
    };
    for (size_t k = 0; k < order.size(); ++k) {
        const auto& e = *order[k];
        const auto& a = e.attributes;
        Node n{string(e.tag), string(e.text), string(a.Id), string(a.Name), string(a.Source),
               string(a.Semantic), string(a.Material), string(a.Url),
               {next, e.children.size()}, {extra, e.extra.size()},
               {f, e.floats.size()}, {i, e.indices.size()}, e.present, a.Count, a.Offset, a.Stride};
        std::memcpy(dest + layout.nodes + k * sizeof(Node), &n, sizeof(n));
        next += n.children.count;
        for (const auto& attr : e.extra) {
            Extra x{string(attr.key), string(attr.value)};
            std::memcpy(dest + layout.extras + extra * sizeof(x), &x, sizeof(x));
            ++extra;
        }
        if (!e.floats.empty()) std::memcpy(dest + layout.floats + f * 4, e.floats.data(), n.floats.count * 4);
        if (!e.indices.empty()) std::memcpy(dest + layout.indices + i * 4, e.indices.data(), n.indices.count * 4);
        f += n.floats.count;
        i += n.indices.count;
    }
    require(next == h.nodes && extra == h.extras && s == h.strings && f == h.floats && i == h.indices);
    return image;
}

// Exclusive creation protects a cache that a reader might still have mapped.
inline void write_new(const std::filesystem::path& path, Bytes bytes) {
#ifdef _WIN32
    auto* file = _wfopen(path.c_str(), L"wbx");
#else
    auto* file = std::fopen(path.c_str(), "wbx");
#endif
    if (!file) throw std::runtime_error("cannot create new cache file");
    const size_t written = std::fwrite(bytes.data(), 1, bytes.size(), file);
    if (std::fclose(file) || written != bytes.size()) throw std::runtime_error("incomplete cache write");
}
} // namespace dae_cache
