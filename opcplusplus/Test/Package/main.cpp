#include <array>
#include <iostream>
#include <memory_resource>
#include <stdexcept>
#include <type_traits>
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <fstream>
#include <opcpp/package_file.hpp>
#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
#include <opcpp/package_sha256.hpp>
#endif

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

static_assert(std::is_same_v<decltype(std::declval<const opcpp::readonly_package<Asset>&>()->ids.data()), const int*>);

void check_readonly(const std::vector<unsigned char>& image, const char* path) {
    const unsigned char digits[] = {'1','2','3','4','5','6','7','8','9'};
    check(opcpp::package_crc32c(digits) == 0xe3069283u);
    check(opcpp::package_detail::crc32c_portable(digits) == 0xe3069283u);
    for (std::size_t n = 0; n <= 32; ++n) {
        auto slice = opcpp::package_bytes(image).subspan(1, n);
        check(opcpp::package_crc32c(slice) == opcpp::package_detail::crc32c_portable(slice));
    }
    const auto crc = opcpp::require_crc32c(opcpp::package_crc32c(image));
    auto owner = std::make_shared<const std::vector<unsigned char>>(image);
    std::weak_ptr<const std::vector<unsigned char>> weak = owner;
    auto view = opcpp::load_package_readonly<Asset>(owner, crc);
    check(view && view->ids.attached() && view->payload.weights[0] == 4.25);
    const auto* bytes = reinterpret_cast<const unsigned char*>(view->ids.data());
    check(bytes == owner->data() + opcpp::package_detail::header_size);
    check(view->children[0].positions.attached() && view->payload.tags[0] == "mesh");
    owner.reset();
    check(!weak.expired());
    Asset copy, other;
    check(view.instantiate(copy) && view.instantiate(other));
    copy.ids[0] = -7;
    check(view->ids[0] == 5 && other.ids[0] == 5 && copy.ids.attached());
    Positions independent = view->payload.positions;
    independent[1] = -2;
    check(!independent.attached() && view->payload.positions[1] == 2);
    view = {};
    check(weak.expired() && copy.ids[0] == -7);

    std::vector<unsigned char> legacy = image;
    legacy[3] = 1;
    legacy.erase(legacy.begin() + 16, legacy.begin() + 24);
    check(opcpp::load_package(legacy, other));
    check(bool(opcpp::load_package_readonly<Asset>(std::move(legacy))));

    auto changed = image;
    changed[opcpp::package_detail::header_size] ^= 1; // Structurally valid edit.
    check(opcpp::load_package(changed, other));
    check(!opcpp::load_package(changed, copy, crc) && copy.ids[0] == -7);
    check(!opcpp::load_package_readonly<Asset>(std::vector<unsigned char>(changed), crc));
    auto broken = image;
    broken[16] ^= 1;
    bool checked = false;
    check(!opcpp::load_package(broken, other, [&](auto) { checked = true; return true; }) && !checked);
    check(!opcpp::load_package_readonly<Asset>(std::move(broken)));
    broken = image;
    std::memset(broken.data() + 8, 0xff, 8);
    check(!opcpp::load_package_readonly<Asset>(std::move(broken)));

#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
    constexpr opcpp::package_digest abc = {
        0xba,0x78,0x16,0xbf,0x8f,0x01,0xcf,0xea,0x41,0x41,0x40,0xde,0x5d,0xae,0x22,0x23,
        0xb0,0x03,0x61,0xa3,0x96,0x17,0x7a,0x9c,0xb4,0x10,0xff,0x61,0xf2,0x00,0x15,0xad
    };
    const unsigned char text[] = {'a','b','c'};
    check(opcpp::package_sha256(text) == abc);
    const auto sha = opcpp::require_sha256(opcpp::package_sha256(image));
    check(opcpp::load_package(image, other, sha));
    check(!opcpp::load_package(changed, other, sha));
    changed = image;
    changed.back() ^= 1;
    check(!opcpp::load_package_readonly<Asset>(std::move(changed), sha));
#endif
    if (path) {
        // The test runner supplies a new path in its own temporary directory.
        check(!std::filesystem::exists(path));
        std::ofstream output(path, std::ios::binary);
        output.write(reinterpret_cast<const char*>(image.data()), image.size());
        output.close();
        check(bool(output));
        auto mapped = opcpp::map_package_readonly<Asset>(path, crc);
        check(mapped && mapped->ids[1] == 9 && mapped->payload.positions[2] == 3);
        check(mapped.instantiate(copy) && copy.ids.attached());
#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
        auto verified = opcpp::map_package_readonly<Asset>(path, sha);
        check(verified && verified->payload.weights[0] == 4.25);
        auto wrong = opcpp::package_sha256(image);
        wrong[0] ^= 1;
        check(!opcpp::map_package_readonly<Asset>(path, opcpp::require_sha256(wrong)));
#endif
        copy.ids[1] = 65;
        check(mapped->ids[1] == 9);
        check(!opcpp::map_package_readonly<Asset>(path, opcpp::require_crc32c(1 ^ opcpp::package_crc32c(image))));
    }
}

int main(int argc, char** argv) {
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
    check_readonly(image, argc > 1 ? argv[1] : nullptr);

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
