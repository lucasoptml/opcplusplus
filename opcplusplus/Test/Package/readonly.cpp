// Use the same declarations as the editable package example.
#include <fstream>
#include <iostream>
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <opcpp/readonly_file.hpp>

template<class T>
concept can_append = requires(T& t) { t.append(std::vector<float>{}); };
static_assert(can_append<Payload> && !can_append<opcpp::readonly<Payload>>);
static_assert(std::is_same_v<decltype(std::declval<opcpp::readonly<Asset>>().ids()), std::span<const int>>);
static_assert(std::is_same_v<decltype(Asset::ids), std::vector<int>>);

void check(bool ok) {
    if (!ok) throw std::runtime_error("read-only image check failed");
}
template<class F> void rejects(F fn) {
    try { fn(); } catch (const std::runtime_error&) { return; }
    throw std::runtime_error("invalid image accepted");
}

int main(int argc, char** argv) {
    Asset asset;
    asset.ids = {1, 2, 3};
    asset.payload.tags = {"first", "", "last"};
    asset.payload.flags = {true, false};
    asset.children.resize(3);
    asset.children[2].positions = {1.25f, 2.5f};
    std::vector<unsigned char> bytes;
    opcpp::save_readonly(bytes, asset);
    auto verify = opcpp::require_crc32c(opcpp::package_crc32c(bytes));
    if (argc > 1) {
        check(!std::filesystem::exists(argv[1]));
        std::ofstream out(argv[1], std::ios::binary);
        out.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
        out.close();
        check(bool(out));
        auto mapped = opcpp::map_readonly<Asset>(argv[1], verify);
        check(mapped->ids()[1] == 2 && mapped->payload().tags()[2] == "last");
        check(mapped->children()[2].positions()[0] == 1.25f);
    }

    auto altered = bytes;
    altered.back() ^= 1;
    rejects([&] { (void)opcpp::open_readonly<Asset>(std::move(altered), verify); });
    altered = bytes;
    altered.pop_back();
    rejects([&] { (void)opcpp::open_readonly<Asset>(std::move(altered)); });
    altered = bytes;
    rejects([&] { (void)opcpp::open_readonly<Payload>(std::move(altered)); });

    // The poisoned first-field offset must fail when visited, not when
    // accessing an unrelated field on the same mapped root.
    altered = bytes;
    std::memset(altered.data() + opcpp::ro_detail::prefix, 0xff, 8);
    auto bad = opcpp::open_readonly<Asset>(std::move(altered));
    check(bad->children().size() == 3);
    rejects([&] { (void)bad->ids(); });

    auto* begin = bytes.data();
    auto* end = begin + bytes.size();
    auto image = opcpp::open_readonly<Asset>(std::move(bytes), verify);
    const auto& root = *image;
    auto tags = root.payload().tags();
    auto pos = root.children()[2].positions();
    const auto* start = reinterpret_cast<const unsigned char*>(pos.data());
    const auto* text = reinterpret_cast<const unsigned char*>(tags[0].data());
    check(start >= begin && start + pos.size_bytes() <= end && pos[1] == 2.5f);
    check(text >= begin && text + tags[0].size() <= end && tags[1].empty());
    check(root.payload().flags()[0] && !root.payload().flags()[1]);
    check(root.children()[0].weights().empty());
    std::cout << "Lazy read-only image passed\n";
}
