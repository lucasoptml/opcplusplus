// Use the regular package feature. No ownership annotations or manual fixups.
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <opcpp/package_file.hpp>
#include <array>
#include <cstring>
#include <fstream>
#include <iostream>
#include <stdexcept>

namespace {
using namespace party;
using Bytes = std::vector<unsigned char>;

void check(bool ok, const char* reason) {
    if (!ok) throw std::runtime_error(reason);
}

template<class A, class B>
bool sameOwner(const A& a, const B& b) {
    return !a.owner_before(b) && !b.owner_before(a);
}

Bytes saveTeam() {
    Team t;
    auto outside = std::make_shared<Actor>();
    t.outside = outside; // live but has no strong owner in the package
    t.expired = std::make_shared<Actor>();
    t.captain = std::make_shared<Actor>();
    t.captain->id = 7;
    t.leader = t.captain; // first edge to the captain is weak
    t.archer = std::make_shared<Ranger>();
    t.archer->arrows = 25;
    t.archer->points = {1, 2, 3};
    t.scout = t.archer.get(); // first edge to a derived shared object can be raw
    t.captain->children = {t.archer, nullptr, t.archer};
    t.archer->parent = t.captain;
    t.archer->observer = t.archer.get();
    t.selected = t.archer;
    t.visible = t.archer;
    t.active.store(t.archer);
    t.watch.store(t.captain);
    t.spectator = t.visible;
    t.targets = {t.captain, t.archer, t.expired, outside};
    t.loot = std::make_unique<Loot>();
    t.reward = t.loot.get(); // raw observer precedes the unique owner
    t.loot->gold = 50;
    t.loot->finder = t.archer;
    t.guard = std::make_unique<Ranger>();
    t.sentry = t.guard.get();
    t.coins = std::make_shared<Loot>();
    t.stash = t.coins;
    t.score = std::make_shared<int>(123);
    t.lives = std::make_unique<int>(3);
    Bytes bytes;
    opcpp::save_package(bytes, t);
    return bytes;
}

void verify(const Team& t) {
    check(t.captain && t.captain->id == 7 && t.leader.lock() == t.captain, "forward weak");
    check(t.archer && t.archer->arrows == 25 && t.scout == t.archer.get(), "dynamic type");
    check(t.archer->points.attached() && t.archer->points.size() == 3 && t.archer->points[0] == 1, "payload");
    const auto& c = t.captain->children;
    check(c.size() == 3 && c[0] == t.archer && !c[1] && c[2] == c[0] &&
          sameOwner(c[0], t.archer) && sameOwner(c[2], c[0]), "duplicate shared owner");
    check(t.archer->parent.lock() == t.captain && t.archer->observer == t.scout, "back-links");
    check(sameOwner(t.archer->shared_from_this(), t.archer), "derived shared_from_this");
    check(t.selected && *t.selected == t.archer && t.visible == t.archer &&
          sameOwner(t.visible, t.archer) && t.spectator.lock() == t.visible, "const or optional");
    check(t.active.load() == t.archer && t.watch.load().lock() == t.captain, "atomic handles");
    check(t.targets.size() == 4 && t.targets[0].lock() == t.captain &&
          t.targets[1].lock() == t.archer && t.targets[2].expired() && t.targets[3].expired(), "weak list");
    check(t.reward == t.loot.get() && t.loot && t.loot->gold == 50 &&
          t.loot->finder.lock() == t.archer, "unique struct");
    check(t.guard && t.sentry == t.guard.get() && opcpp::casting::class_cast<Ranger>(t.sentry), "unique actor");
    check(t.coins && t.stash.lock() == t.coins && t.score && *t.score == 123 &&
          t.lives && *t.lives == 3, "struct and scalar owners");
    check(!t.empty && !t.absent && t.expired.expired() && t.outside.expired(), "null and external");
}

template<class T> void rejectsSave(const T& value) {
    Bytes bytes;
    try { opcpp::save_package(bytes, value); }
    catch (const std::invalid_argument&) { return; }
    throw std::runtime_error("unsupported ownership accepted");
}

void invalidGraphs() {
    auto cycle = std::make_shared<Actor>();
    cycle->children.push_back(cycle);
    rejectsSave(cycle);
    cycle->children.clear();
    auto pair = std::make_shared<std::array<int, 2>>();
    std::vector<std::shared_ptr<int>> aliases{{pair, &(*pair)[0]}, {pair, &(*pair)[1]}};
    rejectsSave(aliases);
    rejectsSave(std::shared_ptr<int>(pair, nullptr));
    auto owner = std::make_unique<Actor>();
    auto borrowed = std::shared_ptr<Actor>(owner.get(), [](Actor*) {});
    Team conflict;
    conflict.guard = std::move(owner);
    conflict.captain = borrowed;
    rejectsSave(conflict);
    rejectsSave(std::make_unique<int[]>(2));
    rejectsSave(std::shared_ptr<int[]>(new int[2]{}));
    auto destroy = [](int* p) { delete p; };
    rejectsSave(std::unique_ptr<int, decltype(destroy)>(new int(4), destroy));

    // Replace the final null edge by an invalid reference, keeping the size valid.
    auto checkBad = [](const auto& source, std::uint32_t index) {
        Bytes bytes;
        opcpp::save_package(bytes, source);
        std::memcpy(bytes.data() + bytes.size() - sizeof(index), &index, sizeof(index));
        std::decay_t<decltype(source)> bad;
        check(!opcpp::load_package(bytes, bad), "accepted invalid object ID or type");
    };
    UniquePair u;
    u.first = std::make_unique<int>(1);
    checkBad(u, 0); // second unique owner
    checkBad(u, 0x7fffffffu); // sparse object ID
    MixedPair m;
    m.first = std::make_shared<int>(1);
    checkBad(m, 0); // wrong pointee type
    Bytes bytes;
    opcpp::save_package(bytes, m);
    bytes[3] = 99;
    MixedPair rejected;
    check(!opcpp::load_package(bytes, rejected), "unknown version");
    std::vector<std::shared_ptr<int>> handles{m.first};
    opcpp::save_package(bytes, handles);
    std::memset(bytes.data() + opcpp::package_detail::header_size, 0xff, sizeof(std::size_t));
    check(!opcpp::load_package(bytes, handles), "unchecked pointer vector length");
    auto valid = saveTeam();
    // Force truncation after the header check, while objects are being built.
    for (std::size_t n = valid.size() - 1; n > opcpp::package_detail::header_size; --n) {
        valid.resize(n);
        const std::uint64_t total = n;
        std::memcpy(valid.data() + 16, &total, sizeof(total));
        Team partial;
        check(!opcpp::load_package(valid, partial), "truncated graph");
    }
}

void compatibility() {
    // Pre-v3 packages used the ordinary Direct pointee encoding. Build the
    // independent fixture with a scalar so there are no package-vector slices.
    const auto source = std::make_shared<int>(37);
    Bytes body;
    opcpp::direct::save_binary(body, source);
    check(body.size() == sizeof(bool) + sizeof(int), "ordinary Direct encoding changed");
    std::shared_ptr<int> direct;
    check(opcpp::direct::load_binary(body, direct) && direct && *direct == 37, "ordinary Direct");
    Bytes legacy;
    opcpp::save_package(legacy, source);
    check(legacy[3] == 3, "graph archive version");
    legacy.resize(opcpp::package_detail::header_size);
    legacy[3] = 2;
    legacy.insert(legacy.end(), body.begin(), body.end());
    const std::uint64_t total = legacy.size();
    std::memcpy(legacy.data() + 16, &total, sizeof(total));
    std::shared_ptr<int> restored;
    check(opcpp::load_package(legacy, restored) && restored && *restored == 37, "v2 smart pointer");

    Bytes bytes;
    opcpp::save_package(bytes, std::string_view("scene"));
    auto view = opcpp::load_package_readonly<std::string_view>(std::move(bytes));
    std::string_view dangling;
    check(view && *view == "scene" && !view.instantiate(dangling), "borrowed string");
    const std::array<unsigned char, 3> data{4, 2, 9};
    using Span = std::span<const unsigned char>;
    opcpp::save_package(bytes, Span(data));
    auto span = opcpp::load_package_readonly<Span>(std::move(bytes));
    Span copy;
    check(span && span->size() == 3 && (*span)[2] == 9 && !span.instantiate(copy), "borrowed span");
}

void run(const std::filesystem::path& path) {
    auto bytes = saveTeam();
    Team resident, survivor;
    check(opcpp::load_package(bytes, resident), "resident load");
    check(!std::filesystem::exists(path), "choose a new file");
    std::ofstream file(path, std::ios::binary);
    file.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    file.close();
    check(bool(file), "write failed");
    Bytes{}.swap(bytes);
    verify(resident);
    {
        auto mapped = opcpp::map_package_readonly<Team>(path);
        check(bool(mapped), "map");
        verify(*mapped);
        Team first;
        check(mapped.instantiate(first) && mapped.instantiate(survivor), "instantiate");
        verify(first);
        verify(survivor);
        check(!sameOwner(first.archer, survivor.archer) && !sameOwner(first.archer, mapped->archer) &&
              first.loot.get() != survivor.loot.get(), "instances share objects");
        first.scout->points[0] = 11;
        first.reward->gold = 10;
        opcpp::save_package(bytes, first);
        Team restored;
        check(opcpp::load_package(bytes, restored) && restored.archer->points[0] == 11 &&
              restored.loot->gold == 10 && restored.captain->children[0] == restored.archer, "checkpoint");
        verify(*mapped);
    }
    verify(survivor);
    survivor.captain.reset();
    check(survivor.leader.expired() && survivor.archer->parent.expired(), "captain still owned");
    survivor.visible.reset();
    survivor.selected.reset();
    survivor.active.store(nullptr);
    survivor.archer.reset();
    check(survivor.targets[1].expired() && survivor.loot->finder.expired(), "weak edge retained object");
    invalidGraphs();
    compatibility();
}
}

int main(int argc, char** argv) try {
    check(argc == 2, "expected output path");
    run(argv[1]);
    std::cout << "Package pointer ownership passed\n";
    return 0;
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
