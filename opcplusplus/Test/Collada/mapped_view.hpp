#pragma once
#include "mapped_file.hpp"
#include <bit>
#include <cstring>
#include <limits>
#include <string_view>
#include <type_traits>
#include <vector>

namespace dae_cache {
using Bytes = std::span<const std::byte>;
using u64 = std::uint64_t;
using u32 = std::uint32_t;
static_assert(std::endian::native == std::endian::little && sizeof(size_t) == 8);
static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559 && sizeof(int) == 4);

// Wire types contain only fixed-width scalars. Never overlay live C++ objects on a mapping.
struct Header {
    char magic[8] = {'O','P','D','A','E','M','A','P'};
    u32 version = 1, node_bytes = 208;
    u64 bytes = 0, nodes = 0, extras = 0, strings = 0, floats = 0, indices = 0;
};
struct Range { u64 first, count; };
struct Extra { Range key, value; };
struct Node {
    Range tag, text, id, name, source, semantic, material, url;
    Range children, extras, floats, indices;
    u32 present, count, offset, stride;
};
static_assert(sizeof(Header) == 64 && sizeof(Node) == 208 && sizeof(Extra) == 32);

inline void require(bool ok) {
    if (!ok) throw std::runtime_error("invalid COLLADA mapping or out-of-range access");
}

// Both the planner and reader use the same section order and overflow checks.
struct Layout {
    u64 nodes, extras, strings, floats, indices, bytes;
    explicit Layout(const Header& h, u64 limit) {
        u64 pos = sizeof(Header);
        auto section = [&](u64 n, u64 width, u64 alignment = 1) {
            require(pos <= limit && limit <= PTRDIFF_MAX);
            pos = (pos + alignment - 1) & ~(alignment - 1);
            require(pos <= limit && n <= (limit - pos) / width);
            const u64 begin = pos;
            pos += n * width;
            return begin;
        };
        nodes = section(h.nodes, sizeof(Node));
        extras = section(h.extras, sizeof(Extra));
        strings = section(h.strings, 1);
        floats = section(h.floats, 4, 64);
        indices = section(h.indices, 4, 64);
        bytes = pos;
    }
};

template<class T>
T scalar(Bytes data, u64 offset) {
    static_assert(std::is_trivially_copyable_v<T>);
    require(offset <= data.size() && sizeof(T) <= data.size() - offset);
    T value;
    std::memcpy(&value, data.data() + offset, sizeof(T));
    return value;
}

template<class T>
class Numbers {
    static_assert(std::is_same_v<T, float> || std::is_same_v<T, int>);
    Bytes data;
public:
    explicit Numbers(Bytes bytes) : data(bytes) { require(bytes.size() % sizeof(T) == 0); }
    size_t size() const { return data.size() / sizeof(T); }
    T operator[](size_t i) const {
        require(i < size());
        T value;
        std::memcpy(&value, data.data() + i * sizeof(T), sizeof(T));
        return value;
    }
    // The entire section was checked at construction. Expose a sequential
    // fast path without aliasing mapped storage as an array of live objects.
    template<class F>
    void for_each(F fn) const {
        for (size_t pos = 0; pos < data.size(); pos += sizeof(T)) {
            T value;
            std::memcpy(&value, data.data() + pos, sizeof(T));
            fn(value);
        }
    }
    // Explicit detachment. The owner can resize this vector or outlive the
    // archive. Nothing writes to the mapping or updates the source document.
    [[nodiscard]] std::vector<T> to_vector() const {
        std::vector<T> result(size());
        if (!data.empty()) std::memcpy(result.data(), data.data(), data.size());
        return result;
    }
    Bytes bytes() const { return data; }
};

class View {
    Bytes data;
    Header h;
    Layout layout;

    Bytes section(u64 base, u64 capacity, Range range, u64 width) const {
        require(range.first <= capacity && range.count <= capacity - range.first);
        return data.subspan(base + range.first * width, range.count * width);
    }
    void validate() const {
        require(!std::memcmp(h.magic, Header{}.magic, 8) && h.version == 1 &&
                h.node_bytes == sizeof(Node) && h.bytes == data.size() &&
                layout.bytes == h.bytes && h.nodes != 0);
        // In breadth-first order each child is assigned once, strictly after its parent.
        u64 next = 1, extra = 0, f = 0, i = 0, s = 0;
        auto consume = [](Range r, u64& cursor, u64 capacity) {
            require(r.first == cursor && r.count <= capacity - cursor);
            cursor += r.count;
        };
        for (u64 k = 0; k < h.nodes; ++k) {
            require(k < next);
            const auto n = node(k);
            require(n.tag.count != 0 && n.present < (1u << 9));
            consume(n.children, next, h.nodes);
            consume(n.extras, extra, h.extras);
            consume(n.floats, f, h.floats);
            consume(n.indices, i, h.indices);
            for (auto r : {n.tag, n.text, n.id, n.name, n.source, n.semantic, n.material, n.url})
                consume(r, s, h.strings);
            for (u64 j = n.extras.first; j < extra; ++j) {
                const auto a = attribute(j);
                consume(a.key, s, h.strings);
                consume(a.value, s, h.strings);
            }
        }
        require(next == h.nodes && extra == h.extras && s == h.strings &&
                f == h.floats && i == h.indices && text(node(0).tag) == "COLLADA");
    }

public:
    explicit View(Bytes bytes) : data(bytes), h(scalar<Header>(data, 0)), layout(h, data.size()) {
        validate();
    }
    u64 size() const { return h.nodes; }
    Node node(u64 id) const {
        require(id < h.nodes);
        return scalar<Node>(data, layout.nodes + id * sizeof(Node));
    }
    Node child(u64 parent, u64 index) const {
        auto r = node(parent).children;
        require(index < r.count);
        return node(r.first + index);
    }
    Extra attribute(u64 index) const {
        require(index < h.extras);
        return scalar<Extra>(data, layout.extras + index * sizeof(Extra));
    }
    std::string_view text(Range r) const {
        auto bytes = section(layout.strings, h.strings, r, 1);
        return {reinterpret_cast<const char*>(bytes.data()), bytes.size()};
    }
    Numbers<float> floats(Range r) const {
        return Numbers<float>(section(layout.floats, h.floats, r, 4));
    }
    Numbers<int> indices(Range r) const {
        return Numbers<int>(section(layout.indices, h.indices, r, 4));
    }
};

// Keep this object alive as long as any view, string or numeric range is borrowed.
class Archive {
    Mapping mapping;
    View view;
public:
    explicit Archive(const std::filesystem::path& path) : mapping(path), view(mapping.bytes()) {}
    const View& get() const & { return view; }
    const View& get() const && = delete;
};
} // namespace dae_cache
