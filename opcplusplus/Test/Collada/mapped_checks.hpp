#pragma once
#include "mapped_writer.hpp"

namespace dae_cache {
template<typename T>
bool same_payload(Numbers<T> values, const std::vector<T>& expected) {
    return values.size() == expected.size() &&
           (expected.empty() || !std::memcmp(values.bytes().data(), expected.data(), values.bytes().size()));
}

inline void compare(const View& v, u64 index, const dae::Element& e) {
    const auto n = v.node(index);
    const auto& a = e.attributes;
    require(v.text(n.tag) == e.tag && v.text(n.text) == e.text && v.text(n.id) == a.Id &&
            v.text(n.name) == a.Name && v.text(n.source) == a.Source && v.text(n.semantic) == a.Semantic &&
            v.text(n.material) == a.Material && v.text(n.url) == a.Url && n.count == a.Count &&
            n.offset == a.Offset && n.stride == a.Stride && n.present == e.present &&
            n.extras.count == e.extra.size() && n.children.count == e.children.size() &&
            same_payload(v.floats(n.floats), e.floats) && same_payload(v.indices(n.indices), e.indices));
    for (size_t j = 0; j < e.extra.size(); ++j) {
        auto x = v.attribute(n.extras.first + j);
        require(v.text(x.key) == e.extra[j].key && v.text(x.value) == e.extra[j].value);
    }
    for (size_t j = e.children.size(); j > 0; --j) {
        require(v.text(v.child(index, j - 1).tag) == e.children[j - 1].tag);
        compare(v, n.children.first + j - 1, e.children[j - 1]);
    }
}

// Exercise invalid offsets on a tiny synthetic tree, never on the user's file.
inline void check_failures() {
    dae::Element root;
    root.tag = "COLLADA";
    auto& child = root.children.emplace_back();
    child.tag = "p";
    child.indices = {9, 8, 7};
    child.floats = {-0.0f, 1.5f};
    child.extra.emplace_back().key = "attribute";
    auto blob = encode(root);
    auto bytes = blob.bytes();
    auto rejects = [](auto test) {
        try { test(); }
        catch (const std::runtime_error&) { return; }
        throw std::runtime_error("invalid mapping accepted");
    };
    View v(bytes);
    auto detached = v.indices(v.node(1).indices).to_vector();
    require(detached == child.indices && v.indices(v.node(0).indices).to_vector().empty());
    detached[2] = 0;
    detached.push_back(4);
    require(v.indices(v.node(1).indices)[2] == 7 && v.indices(v.node(1).indices).size() == 3);
    auto floats = v.floats(v.node(1).floats).to_vector();
    require(same_payload(v.floats(v.node(1).floats), floats));
    floats[0] = 99.0f;
    require(v.floats(v.node(1).floats)[0] == 0.0f);
    rejects([&]{ View x(bytes.first(8)); });
    rejects([&]{ View x(bytes.first(bytes.size() - 1)); });
    rejects([&]{ (void)v.node(UINT64_MAX); });
    rejects([&]{ (void)v.child(0, 1); });
    rejects([&]{ (void)v.indices(v.node(1).indices)[3]; });
    rejects([&]{ (void)v.text({UINT64_MAX, 2}); });
    auto corrupt = [&](size_t offset, auto value) {
        auto original = scalar<decltype(value)>(bytes, offset);
        std::memcpy(blob.storage.get() + offset, &value, sizeof(value));
        rejects([&]{ View invalid(bytes); });
        std::memcpy(blob.storage.get() + offset, &original, sizeof(original));
    };
    corrupt(0, u64(0));
    corrupt(offsetof(Header, version), u32(99));
    corrupt(offsetof(Header, floats), UINT64_MAX);
    corrupt(sizeof(Header) + offsetof(Node, children), u64(0));
    corrupt(sizeof(Header) + offsetof(Node, tag), UINT64_MAX);
    corrupt(sizeof(Header) + sizeof(Node) + offsetof(Node, indices) + 8, UINT64_MAX);
    corrupt(sizeof(Header) + sizeof(Node) * 2, UINT64_MAX);
    compare(View(bytes), 0, root);
}
} // namespace dae_cache
