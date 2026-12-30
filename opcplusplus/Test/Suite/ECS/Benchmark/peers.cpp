// Optional, single-threaded comparison. Third-party headers are never part
// of an opC++ application or SDK unless the application adds them itself.
#include "kernels.hpp"
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include "benchmark_data.hpp"
#include <entt/entt.hpp>
#include <flecs.h>

#include <array>
#include <charconv>
#include <chrono>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

namespace {
namespace ecs = opcpp::ecs;

enum class Case { move, wide, sparks, mixed };
enum class Path { opcpp, view, group, flecs };

bool has_particle(Case test, unsigned i) {
    return test != Case::move && (test != Case::mixed || i % 2 == 0);
}

void move_row(Position& p, const Velocity& v) {
    sim::move(p, v, 1.f / 60.f);
}

void spark_row(Position& p, Velocity& v, Life& life, const Forces& forces,
               Sprite& sprite, const Frame& frame) {
    sim::particle(p, v, life, forces, frame);
    sim::shade(life, sprite, frame.dt);
}

struct Generated {
    ecs::World world;
    std::vector<ecs::Entity> ids;

    void add(const Particle& a, bool full) {
        ids.push_back(full ? world.spawn(a) : world.spawn(static_cast<const Mover&>(a)));
    }

    template<class T>
    T& get(unsigned i) { return ids[i].get<T>(); }

    template<bool simulate>
    auto bind() {
        return [this](const Frame& f) {
            if constexpr (simulate) world.run<SimulateAndShade>(f);
            else world.run<Move>(f);
        };
    }
};

template<bool owning>
struct EnTT {
    entt::registry registry;
    std::vector<entt::entity> ids;

    void add(const Particle& a, bool full) {
        auto id = registry.create();
        ids.push_back(id);
        registry.emplace<Position>(id, a.p);
        registry.emplace<Velocity>(id, a.v);
        if (full) {
            registry.emplace<Life>(id, a.life);
            registry.emplace<Forces>(id, a.forces);
            registry.emplace<Sprite>(id, a.sprite);
        }
    }

    template<class T>
    T& get(unsigned i) { return registry.get<T>(ids[i]); }

    template<class... Components>
    auto query() {
        if constexpr (owning) return registry.group<Components...>();
        else return registry.view<Components...>();
    }

    template<bool simulate>
    auto bind() {
        if constexpr (simulate)
            return query<Position, Velocity, Life, Forces, Sprite>();
        else
            return query<Position, Velocity>();
    }
};

struct Flecs {
    flecs::world world;
    std::vector<flecs::entity> ids;

    void add(const Particle& a, bool full) {
        auto id = world.entity();
        ids.push_back(id);
        id.set<Position>(a.p).set<Velocity>(a.v);
        if (full) id.set<Life>(a.life).set<Forces>(a.forces).set<Sprite>(a.sprite);
    }

    template<class T>
    T& get(unsigned i) { return ids[i].get_mut<T>(); }

    template<bool simulate>
    auto bind() {
        if constexpr (simulate)
            return world.query_builder<Position, Velocity, Life, const Forces, Sprite>().cached().build();
        else
            return world.query_builder<Position, const Velocity>().cached().build();
    }
};

// Seed, restore and verify by stable identity. An owning group can reorder
// its packed arrays and Flecs can move a row between tables during setup.
template<class Store>
void transfer(Store& store, const std::vector<Particle>& rows, Case test, bool verify) {
    for (unsigned i = 0; i < rows.size(); ++i) {
        auto field = [&]<class T>(const T& value) {
            T& current = store.template get<T>(i);
            if (!verify) current = value;
            else if (!workload::same(current, value))
                throw std::runtime_error("Component mismatch at entity " + std::to_string(i));
        };
        const auto& a = rows[i];
        field(a.p);
        field(a.v);
        if (has_particle(test, i)) {
            field(a.life);
            field(a.forces);
            field(a.sprite);
        }
    }
}

template<bool simulate, class Query>
void each(Query& query, const Frame& f) {
    if constexpr (simulate) {
        query.each([&f](Position& p, Velocity& v, Life& l, const Forces& a, Sprite& s) {
            spark_row(p, v, l, a, s, f);
        });
    } else {
        query.each([&f](Position& p, const Velocity& v) { sim::move(p, v, f.dt); });
    }
}

constexpr unsigned warmup = 2;
Frame frame(unsigned t) { return {1.f / 60.f, t, nullptr}; }

template<class Store, class Step>
double time_path(Store& store, Step step, Case test, unsigned frames,
                 const std::vector<Particle>& initial, const std::vector<Particle>& expected) {
    transfer(store, initial, test, false);
    for (unsigned t = 0; t < warmup; ++t) step(frame(t));
    using clock = std::chrono::steady_clock;
    const auto start = clock::now();
    for (unsigned t = warmup; t < warmup + frames; ++t) step(frame(t));
    const auto stop = clock::now();
    transfer(store, expected, test, true);
    return std::chrono::duration<double, std::nano>(stop - start).count() / frames;
}

template<Case test>
void compare(const char* name, unsigned n, unsigned trials, unsigned frames) {
    constexpr bool simulate = test == Case::sparks || test == Case::mixed;
    Generated generated;
    EnTT<false> views;
    EnTT<true> groups;
    Flecs flecs;
    std::vector<Particle> initial;
    initial.reserve(n);
    for (unsigned i = 0; i < n; ++i) {
        const auto& a = initial.emplace_back(workload::seed<Particle>(i, n));
        const bool full = has_particle(test, i);
        generated.add(a, full);
        views.add(a, full);
        groups.add(a, full);
        flecs.add(a, full);
    }

    auto run = generated.bind<simulate>();
    auto view = views.bind<simulate>();
    auto group = groups.bind<simulate>();
    auto query = flecs.bind<simulate>();
    auto expected = initial;
    for (unsigned t = 0; t < warmup + frames; ++t) {
        for (unsigned i = 0; i < n; ++i) {
            auto& a = expected[i];
            if constexpr (simulate) {
                if (has_particle(test, i))
                    spark_row(a.p, a.v, a.life, a.forces, a.sprite, frame(t));
            } else move_row(a.p, a.v);
        }
    }

    for (unsigned trial = 0; trial < trials; ++trial) {
        std::array<double, 4> ns{};
        for (unsigned offset : {0u, 1u, 3u, 2u}) {
            const unsigned p = (trial + offset) % ns.size();
            auto measure = [&](auto& store, auto step) {
                ns[p] = time_path(store, step, test, frames, initial, expected);
            };
            switch (Path(p)) {
            case Path::opcpp: measure(generated, run); break;
            case Path::view: measure(views, [&](const Frame& f){ each<simulate>(view, f); }); break;
            case Path::group: measure(groups, [&](const Frame& f){ each<simulate>(group, f); }); break;
            case Path::flecs: measure(flecs, [&](const Frame& f){ each<simulate>(query, f); }); break;
            }
        }
        std::cout << name << ',' << n << ',' << trial << ',' << frames;
        for (auto value : ns) std::cout << ',' << std::fixed << std::setprecision(3) << value;
        std::cout << std::endl;
    }
}

unsigned number(std::string_view text, unsigned limit) {
    unsigned value{};
    auto end = text.data() + text.size();
    auto result = std::from_chars(text.data(), end, value);
    if (result.ec != std::errc{} || result.ptr != end || !value || value > limit)
        throw std::invalid_argument("Invalid benchmark argument");
    return value;
}
}

int main(int argc, char** argv) try {
    if (argc != 4) throw std::invalid_argument("Expected entities, trials and frames");
    auto n = number(argv[1], 16000000);
    auto trials = number(argv[2], 1000);
    auto frames = number(argv[3], 10000);
    if (trials % 4 || n < 2) throw std::invalid_argument("Use at least two entities and a multiple of four trials");
    std::cout << "case,entities,trial,frames,opcpp_ns,view_ns,group_ns,flecs_ns\n";
    compare<Case::move>("move", n, trials, frames);
    compare<Case::wide>("wide", n, trials, frames);
    compare<Case::sparks>("sparks", n, trials, frames);
    compare<Case::mixed>("mixed", n, trials, frames);
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
