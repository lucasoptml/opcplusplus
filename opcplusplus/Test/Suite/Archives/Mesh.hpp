#pragma once
#include <string>
#include <vector>

// An ordinary application header. No generator tags, base class or friend.
namespace engine {
class Mesh {
public:
    std::string name;
    std::vector<int> indices;
    unsigned cache_slot = 0;

    explicit Mesh(int owner) : owner_id(owner) {}
    int owner() const { return owner_id; }

private:
    int owner_id;
};
} // namespace engine
