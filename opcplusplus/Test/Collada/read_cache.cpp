// Standalone consumer. No generator, JSON or XML headers are required.
#include "mapped_view.hpp"
#include <charconv>
#include <iostream>

int main(int argc, char** argv) {
    try {
        if (argc != 3) throw std::runtime_error("usage: read_cache ASSET.opdae NODE_NUMBER");
        dae_cache::u64 id{};
        std::string_view arg(argv[2]);
        auto result = std::from_chars(arg.data(), arg.data() + arg.size(), id);
        if (result.ec != std::errc{} || result.ptr != arg.data() + arg.size())
            throw std::runtime_error("invalid node number");
        dae_cache::Archive cache(argv[1]);
        const auto& view = cache.get();
        const auto node = view.node(id);
        std::cout << "node=" << id << " tag=" << view.text(node.tag) << " children=" << node.children.count;
        if (node.children.count) std::cout << " first_child=" << node.children.first;
        if (node.indices.count) std::cout << " indices=" << node.indices.count
            << " last_index=" << view.indices(node.indices)[node.indices.count - 1];
        if (node.floats.count) std::cout << " floats=" << node.floats.count
            << " last_float=" << view.floats(node.floats)[node.floats.count - 1];
        std::cout << '\n';
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
