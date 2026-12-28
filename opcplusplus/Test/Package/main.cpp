#include <array>
#include <iostream>
#include <memory_resource>
#include <stdexcept>
#include <type_traits>
#include "Generated.oohindex"
#include "Generated.ocppindex"

void check(bool ok) {
    if (!ok) throw std::runtime_error("package verification failed");
}

using Positions = decltype(Payload::positions);
static_assert(std::is_same_v<Positions, opcpp::package_vector<float>>);
static_assert(std::is_same_v<decltype(Asset::ids), opcpp::package_vector<int>>);
static_assert(std::is_same_v<decltype(Asset::children), std::vector<Payload>>);
static_assert(std::is_same_v<decltype(Payload::tags), std::vector<std::string>>);
static_assert(std::is_same_v<decltype(Payload::flags), std::vector<bool>>);
static_assert(std::is_same_v<decltype(Payload::cache), std::vector<int>>);
static_assert(std::is_same_v<decltype(Payload::scratch), std::vector<int>>);
static_assert(std::is_same_v<opcpp::package_t<std::pmr::vector<float>>, std::pmr::vector<float>>);

int main() {
    Asset original;
    original.ids = {5, 9};
    original.payload.positions = {1, 2, 3};
    original.payload.indices = {2, 1, 0};
    original.payload.bytes = {7};
    original.payload.weights = {4.25};
    original.payload.tags = {"mesh"};
    original.payload.flags = {true, false};
    original.payload.scratch = {22};
    original.children.emplace_back().positions = {6, 7};
    std::vector<unsigned char> image, sequential;
    opcpp::save_package(image, original);
    opcpp::direct::save_binary(sequential, original);

    Asset a, b, plain;
    check(opcpp::load_package(image, a) && opcpp::load_package(image, b));
    check(opcpp::direct::load_binary(sequential, plain));
    check(!plain.ids.attached() && plain.payload.positions[2] == 3);
    auto& v = a.payload.positions;
    check(v.attached() && a.ids.attached() && a.payload.indices.attached());
    check(a.children[0].positions.attached() && a.children[0].positions[1] == 7);
    check(a.payload.tags[0] == "mesh" && a.payload.flags[0] && a.payload.scratch.empty());
    check(a.payload.weights.attached() && a.payload.weights[0] == 4.25);
    check(reinterpret_cast<std::uintptr_t>(a.payload.weights.data()) % alignof(double) == 0);
    auto* before = v.data();
    v[1] = 91;
    check(v.data() == before && v.attached() && b.payload.positions[1] == 2);
    a.payload.append({42});
    check(!v.attached() && v.size() == 4 && v[1] == 91 && v[3] == 42);
    check(a.payload.indices.attached() && a.payload.indices[0] == 2);

    // A re-save sees edits in both storage modes.
    a.payload.indices[0] = 33;
    std::vector<unsigned char> edited;
    opcpp::save_package(edited, a);
    Asset again;
    check(opcpp::load_package(edited, again));
    check(again.payload.indices[0] == 33 && again.payload.positions[3] == 42);

    Asset bad;
    auto corrupt = image;
    corrupt[0] ^= 1;
    check(!opcpp::load_package(corrupt, bad));
    check(!opcpp::load_package(std::span(image).first(image.size() - 1), bad));
    corrupt = image;
    corrupt.push_back(0);
    check(!opcpp::load_package(corrupt, bad));
    // One root vector gives a deterministic count/offset record.
    std::vector<unsigned char> one;
    opcpp::save_package(one, v);
    Positions target;
    check(opcpp::load_package(one, target) && target.attached());
    one[one.size() - sizeof(std::size_t)] ^= 1;
    check(!opcpp::load_package(one, target));
    opcpp::save_package(one, Positions{});
    check(opcpp::load_package(one, target) && !target.attached() && target.empty());

    Positions survivor;
    {
        Asset temp;
        check(opcpp::load_package(image, temp));
        survivor = std::move(temp.payload.positions);
        Positions copy(survivor);
        check(!copy.attached() && copy[2] == 3);
        copy[2] = 8;
        check(survivor[2] == 3);
    }
    image.clear();
    image.shrink_to_fit();
    check(survivor.attached() && survivor[1] == 2);
    Positions moved(std::move(survivor));
    moved.swap(v);
    check(v.attached() && !moved.attached() && moved[3] == 42);
    v.reserve(128);
    check(!v.attached() && v[1] == 2);
    std::cout << "Package vectors passed\n";
}
