#include "kernels.hpp"
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <iomanip>
#include <iostream>
#include <numeric>
#include <stdexcept>
#include <string>
#include <vector>

namespace ecs = opcpp::ecs;
namespace {
enum class Case { move, wide, sparks, split, bubbles, fused, linked, joined };
template<Case K> constexpr bool linked = K == Case::linked || K == Case::joined;
template<Case K> constexpr bool fused = K == Case::fused || K == Case::joined;
enum class Path { objects, flat, chunks, generated, composed, manual };
constexpr const char* names[] = {"move", "wide", "sparks", "split", "bubbles", "fused", "linked", "joined"};
constexpr const char* paths[] = {"objects", "flat", "chunks", "generated", "composed", "manual"};

template<class T>
T seed(unsigned i, unsigned count) {
    T a{};
    auto u = [i](unsigned salt) { return sim::unit(37u * i + salt); };
    a.p.x = 20.f * u(0) - 10.f;
    a.p.y = 2.f * u(1);
    a.p.z = 20.f * u(2) - 10.f;
    a.v.x = 4.f * u(3) - 2.f;
    a.v.y = 8.f * u(4) - 4.f;
    a.v.z = 4.f * u(5) - 2.f;
    if constexpr (requires { a.life; }) {
        a.life.seed = sim::mix(i);
        a.life.duration = 0.15f + 1.2f * u(6);
        a.life.age = a.life.duration * u(7);
        a.forces.ax = u(8) - 0.5f;
        a.forces.ay = 2.f * u(9);
        a.forces.az = u(10) - 0.5f;
        a.forces.drag = 0.25f + u(11);
        a.sprite.angle = u(12);
        a.sprite.spin = 2.f * u(13) - 1.f;
        sim::shade(a.life, a.sprite, 0.f);
    }
    if constexpr (requires { a.tag; }) {
        a.tag.id = i;
        a.tag.color = sim::mix(i) % 6;
        a.history.shot = u(6) - 0.8f;
        a.history.falling = u(7) - 0.8f;
        a.history.connected = u(8) - 0.7f;
        a.history.assisted = u(9) - 0.9f;
    }
    if constexpr (requires { a.links; }) {
        a.links.a = sim::mix(i + 19) % count;
        a.links.b = sim::mix(i + 23) % count;
        a.links.tension = 0.2f + u(14);
    }
    if constexpr (requires { a.ice; }) {
        a.ice.hits = i % 5;
        a.ice.countdown = 1 + i % 7;
    }
    if constexpr (requires { a.goo; }) {
        a.goo.resistance = 2.f * u(16);
        a.goo.lift = u(17);
    }
    if constexpr (requires { a.wild; }) {
        a.wild.delay = u(18) * 0.3f;
        a.wild.nextColor = (a.tag.color + 2) % 6;
    }
    return a;
}

// An optimized ordinary C++ baseline. Each concrete type has its own vector,
// so there is no artificial virtual dispatch, per-object heap or type switch.
template<Case K, class R>
void object_step(std::vector<R>& objects, const Frame& f) {
    for (auto& a : objects) {
        if constexpr (K == Case::move || K == Case::wide) {
            sim::move(a.p, a.v, f.dt);
        } else if constexpr (K == Case::sparks || K == Case::split) {
            sim::particle(a.p, a.v, a.life, a.forces, f);
            sim::shade(a.life, a.sprite, f.dt);
        } else {
            sim::history(a.tag, a.history, a.v, f);
            const Ice* ice = nullptr;
            if constexpr (requires { a.ice; }) { sim::thaw(a.ice); ice = &a.ice; }
            if constexpr (requires { a.goo; }) sim::lift(a.goo, a.v, f.dt);
            if constexpr (requires { a.wild; }) sim::morph(a.wild, a.tag, f.dt);
            sim::bubble(a.p, a.v, a.history, ice, f.dt);
            if constexpr (linked<K>) sim::publish(a.tag, a.p, f);
        }
    }
}

template<class R>
void object_links(std::vector<R>& objects, const Frame& f) {
    if constexpr (requires(R a) { a.links; })
        for (auto& a : objects) sim::pull(a.p, a.tag, a.links, a.v, a.history, f);
}

// Each block is either one complete flat table, or a non-owning view of
// the actual ECS chunk. Never add, remove or destroy while these views exist.
struct Block {
    std::size_t n;
    Position* p = nullptr;
    Velocity* v = nullptr;
    Life* life = nullptr;
    Forces* forces = nullptr;
    Sprite* sprite = nullptr;
    Identity* tag = nullptr;
    History* history = nullptr;
    Links* links = nullptr;
    Ice* ice = nullptr;
    Goo* goo = nullptr;
    Wild* wild = nullptr;

    template<class R, class F>
    void fields(R& a, F fn) {
        fn(p, a.p);
        fn(v, a.v);
        if constexpr (requires { a.life; }) {
            fn(life, a.life);
            fn(forces, a.forces);
            fn(sprite, a.sprite);
        }
        if constexpr (requires { a.tag; }) { fn(tag, a.tag); fn(history, a.history); }
        if constexpr (requires { a.links; }) fn(links, a.links);
        if constexpr (requires { a.ice; }) fn(ice, a.ice);
        if constexpr (requires { a.goo; }) fn(goo, a.goo);
        if constexpr (requires { a.wild; }) fn(wild, a.wild);
    }
};

// Same hand-written passes for both column versions. Dispatch on optional
// columns outside the inner loop where possible.
template<Case K>
void column_step(const std::vector<Block>& blocks, const Frame& f) {
    if constexpr (K == Case::move || K == Case::wide) {
        for (const auto& b : blocks)
            for (std::size_t i = 0; i < b.n; ++i)
                sim::move(b.p[i], b.v[i], f.dt);
    } else if constexpr (K == Case::sparks || K == Case::split) {
        for (const auto& b : blocks)
            for (std::size_t i = 0; i < b.n; ++i) {
                sim::particle(b.p[i], b.v[i], b.life[i], b.forces[i], f);
                if constexpr (K == Case::sparks) sim::shade(b.life[i], b.sprite[i], f.dt);
            }
        if constexpr (K == Case::split)
            for (const auto& b : blocks)
                for (std::size_t i = 0; i < b.n; ++i)
                    sim::shade(b.life[i], b.sprite[i], f.dt);
    } else if constexpr (fused<K>) {
        for (const auto& b : blocks)
            for (std::size_t i = 0; i < b.n; ++i)
                sim::local(b.tag[i], b.history[i], b.p[i], b.v[i],
                           b.ice ? b.ice + i : nullptr, b.goo ? b.goo + i : nullptr,
                           b.wild ? b.wild + i : nullptr, f);
    } else {
        for (const auto& b : blocks)
            for (std::size_t i = 0; i < b.n; ++i)
                sim::history(b.tag[i], b.history[i], b.v[i], f);
        for (const auto& b : blocks) if (b.ice)
            for (std::size_t i = 0; i < b.n; ++i) sim::thaw(b.ice[i]);
        for (const auto& b : blocks) if (b.goo)
            for (std::size_t i = 0; i < b.n; ++i) sim::lift(b.goo[i], b.v[i], f.dt);
        for (const auto& b : blocks) if (b.wild)
            for (std::size_t i = 0; i < b.n; ++i) sim::morph(b.wild[i], b.tag[i], f.dt);
        for (const auto& b : blocks)
            for (std::size_t i = 0; i < b.n; ++i)
                sim::bubble(b.p[i], b.v[i], b.history[i], b.ice ? b.ice + i : nullptr, f.dt);
        if constexpr (linked<K>) {
            for (const auto& b : blocks)
                for (std::size_t i = 0; i < b.n; ++i)
                    sim::publish(b.tag[i], b.p[i], f);
        }
    }
    if constexpr (linked<K>)
        for (const auto& b : blocks) if (b.links)
            for (std::size_t i = 0; i < b.n; ++i)
                sim::pull(b.p[i], b.tag[i], b.links[i], b.v[i], b.history[i], f);
}

template<Case K>
void generated_step(ecs::World& world, const Frame& f) {
    if constexpr (K == Case::move || K == Case::wide) world.run<Move>(f);
    else if constexpr (K == Case::sparks) world.run<SimulateAndShade>(f);
    else if constexpr (K == Case::split) {
        world.run<Simulate>(f);
        world.run<Shade>(f);
    } else if constexpr (fused<K>) {
        world.run<BubbleStep>(f);
        if constexpr (linked<K>) world.run<Pull>(f);
    } else {
        world.run<Remember>(f);
        world.run<Thaw>(f);
        world.run<Lift>(f);
        world.run<Morph>(f);
        world.run<FloatBubble>(f);
        if constexpr (linked<K>) {
            world.run<Publish>(f);
            world.run<Pull>(f);
        }
    }
}

// Compare each reflected scalar, including fields that should remain untouched.
// No padding bytes, tolerances or checksums are involved.
template<class T>
bool same(const T& a, const T& b) {
    if constexpr (std::is_arithmetic_v<T>) return a == b;
    else return std::apply([&](auto... c) { return (same(a.*c.ptr, b.*c.ptr) && ...); },
                           T::opcpp_ecs_columns());
}

template<class R>
struct Population {
    std::vector<R> initial, expected, objects;
    std::tuple<std::vector<Position>, std::vector<Velocity>, std::vector<Life>,
               std::vector<Forces>, std::vector<Sprite>, std::vector<Identity>,
               std::vector<History>, std::vector<Links>, std::vector<Ice>,
               std::vector<Goo>, std::vector<Wild>> storage;
    std::size_t flat_index, begin, end;

    void init(ecs::World& world, unsigned first, unsigned n, unsigned total,
              std::vector<Block>& flat, std::vector<Block>& chunks) {
        auto table = world.archetype<R>();
        table.reserve(n);
        initial.reserve(n);
        for (unsigned i = 0; i < n; ++i) {
            initial.push_back(seed<R>(first + i, total));
            table.create(initial.back());
        }
        expected = objects = initial;
        flat_index = flat.size();
        auto& all = flat.emplace_back(Block{n});
        all.fields(initial.front(), [this, n](auto& ptr, auto& value) {
            using T = std::remove_cvref_t<decltype(value)>;
            auto& array = std::get<std::vector<T>>(storage);
            array.resize(n);
            ptr = array.data();
        });

        // The current runtime stores each component in a dense T[] per chunk.
        // Check that assumption for every address before permitting pointer walks.
        begin = chunks.size();
        std::size_t i = 0;
        const auto cap = table.chunk_capacity();
        table.each([&](ecs::Entity, auto row) {
            const auto offset = i % cap;
            if (!offset) chunks.push_back(Block{(std::min)(cap, n - i)});
            chunks.back().fields(row, [&](auto& ptr, auto& value) {
                if (!offset) ptr = &value;
                const auto addr = reinterpret_cast<std::uintptr_t>(ptr) + offset * sizeof(value);
                if (addr != reinterpret_cast<std::uintptr_t>(&value))
                    throw std::runtime_error("Chunk storage is no longer contiguous");
            });
            ++i;
        });
        if (i != n) throw std::runtime_error("Incorrect generated population size");
        end = chunks.size();
    }

    template<class F>
    void visit(Path path, std::vector<Block>& flat, std::vector<Block>& chunks, F fn) {
        auto& blocks = path == Path::flat ? flat : chunks;
        std::size_t first = path == Path::flat ? flat_index : begin;
        std::size_t last = path == Path::flat ? flat_index + 1 : end;
        std::size_t row = 0;
        for (auto k = first; k < last; ++k)
            for (std::size_t i = 0; i < blocks[k].n; ++i)
                fn(blocks[k], i, row++);
        if (row != initial.size()) throw std::runtime_error("Incomplete column walk");
    }
    void reset(Path path, std::vector<Block>& flat, std::vector<Block>& chunks) {
        if (path == Path::objects) { objects = initial; return; }
        visit(path, flat, chunks, [&](Block& b, std::size_t i, std::size_t j) {
            b.fields(initial[j], [i](auto* ptr, const auto& value) { ptr[i] = value; });
        });
    }
    void verify(Path path, std::vector<Block>& flat, std::vector<Block>& chunks) {
        auto fail = [path](std::size_t i) {
            throw std::runtime_error(std::string(paths[int(path)]) + " diverged at row " + std::to_string(i));
        };
        if (path == Path::objects) {
            for (std::size_t i = 0; i < expected.size(); ++i)
                if (!same(objects[i], expected[i])) fail(i);
            return;
        }
        visit(path, flat, chunks, [&](Block& b, std::size_t i, std::size_t j) {
            b.fields(expected[j], [&](auto* ptr, const auto& value) {
                if (!same(ptr[i], value)) fail(j);
            });
        });
    }
};

constexpr int warmup = 2;
using Clock = std::chrono::steady_clock;
template<Case K, class... Recipes>
struct Scene {
    ecs::World world;
    std::tuple<Population<Recipes>...> groups;
    std::vector<Block> flat, chunks;
    std::vector<Sample> samples;
    explicit Scene(unsigned n, unsigned kib = 16) : world(kib * 1024), samples(linked<K> ? n : 0) {
        unsigned first = 0, group = 0;
        auto setup = [&](auto& g) {
            const unsigned count = n / sizeof...(Recipes) + (group++ < n % sizeof...(Recipes));
            g.init(world, first, count, n, flat, chunks);
            first += count;
        };
        each(setup);
        if (world.archetype_count() != sizeof...(Recipes)) throw std::runtime_error("Incorrect archetype count");
    }
    void each(auto fn) { std::apply([&](auto&... g) { (fn(g), ...); }, groups); }

    void objects(const Frame& frame, bool reference) {
        each([&](auto& g) { object_step<K>(reference ? g.expected : g.objects, frame); });
        if constexpr (linked<K>)
            each([&](auto& g) { object_links(reference ? g.expected : g.objects, frame); });
    }

    // One call per simulated frame, including query/dispatch work. Prevent
    // cross-frame loop folding on the tiny integration workload.
#if defined(_MSC_VER)
    __declspec(noinline)
#else
    __attribute__((noinline))
#endif
    void step(Path path, unsigned tick) {
        const Frame f{1.f / 60.f, tick, linked<K> ? samples.data() : nullptr};
        switch (path) {
            case Path::objects: objects(f, false); break;
            case Path::flat: column_step<K>(flat, f); break;
            case Path::chunks: column_step<K>(chunks, f); break;
            case Path::generated: generated_step<K>(world, f); break;
            case Path::composed:
                if constexpr (K == Case::split) world.run_fused<Simulate, Shade>(f);
                else if constexpr (K == Case::bubbles)
                    world.run_fused<Remember, Thaw, Lift, Morph, FloatBubble>(f);
                else if constexpr (K == Case::linked) {
                    world.run_fused<Remember, Thaw, Lift, Morph, FloatBubble, Publish>(f);
                    world.run<Pull>(f);
                } else throw std::logic_error("No fusion experiment for this case");
                break;
            case Path::manual:
                if constexpr (K == Case::split) generated_step<Case::sparks>(world, f);
                else if constexpr (K == Case::bubbles) generated_step<Case::fused>(world, f);
                else if constexpr (K == Case::linked) generated_step<Case::joined>(world, f);
                else throw std::logic_error("No combined system for this case");
                break;
        }
    }

    double time(Path path, unsigned frames) {
        each([&](auto& g){ g.reset(path, flat, chunks); });
        std::fill(samples.begin(), samples.end(), Sample{});
        for (unsigned i = 0; i < warmup; ++i) step(path, i);
        auto start = Clock::now();
        for (unsigned i = warmup; i < frames + warmup; ++i) step(path, i);
        auto finish = Clock::now();
        each([&](auto& g){ g.verify(path, flat, chunks); });
        return std::chrono::duration<double, std::nano>(finish - start).count() / frames;
    }
};

template<Case K, class... R>
void bench(unsigned n, unsigned trials, unsigned frames, unsigned kib = 0) {
    Scene<K, R...> scene(n, kib ? kib : 16);
    for (unsigned t = 0; t < frames + warmup; ++t)
        scene.objects(Frame{1.f / 60.f, t, scene.samples.data()}, true);
    // Balanced Latin square: every path appears once in each timing slot
    // and follows every other path once per block of four trials.
    constexpr int order[] = {0, 1, 3, 2};
    for (unsigned trial = 0; trial < trials; ++trial) {
        double ns[4]{};
        if constexpr (K == Case::wide) {
            if (kib) {
                for (unsigned j = 0; j < 2; ++j) {
                    unsigned p = (trial + j) % 2;
                    ns[p] = scene.time(Path(p + 2), frames);
                }
                std::cout << kib << ",wide," << n << ",1," << scene.chunks.size() << ','
                          << frames << ',' << trial << ',' << std::fixed << std::setprecision(3)
                          << ns[0] << ',' << ns[1] << ",," << std::endl;
                continue;
            }
        }
        for (int shift : order) {
            unsigned p = (shift + trial) % 4;
            ns[p] = scene.time(Path(p + (kib ? 2 : 0)), frames);
        }
        if (kib) std::cout << kib << ',';
        std::cout << names[int(K)] << ',' << n << ',' << sizeof...(R) << ',' << scene.chunks.size()
                  << ',' << frames << ',' << trial;
        for (double t : ns) std::cout << ',' << std::fixed << std::setprecision(3) << t;
        std::cout << std::endl;
    }
}

unsigned number(const char* str, unsigned lo, unsigned hi) {
    std::string_view s(str);
    unsigned n{};
    auto result = std::from_chars(s.data(), s.data() + s.size(), n);
    if (result.ec != std::errc{} || result.ptr != s.data() + s.size() || n < lo || n > hi)
        throw std::invalid_argument("Invalid benchmark parameter: " + std::string(str));
    return n;
}

} // namespace

int main(int argc, char** argv) try {
    const bool tune = argc == 5 && std::string_view(argv[4]) == "tune";
    if (!tune && argc != 4) throw std::invalid_argument("Usage: benchmark entities trials frames [tune]");
    const unsigned n = number(argv[1], 5, 16000000);
    const unsigned trials = number(argv[2], 1, 1000);
    const unsigned frames = number(argv[3], 1, 10000);
    if (tune) {
        std::cout << "KiB,case,entities,archetypes,chunks,frames,trial,chunks_ns,split_ns,composed_ns,manual_ns\n";
        for (unsigned kib : {4u, 16u, 64u, 256u}) {
            bench<Case::wide, Particle>(n, trials, frames, kib);
            bench<Case::split, Particle>(n, trials, frames, kib);
            bench<Case::bubbles, Bubble, StickyBubble, FrozenBubble, GooBubble, WildBubble>(n, trials, frames, kib);
            bench<Case::linked, Bubble, StickyBubble, FrozenBubble, GooBubble, WildBubble>(n, trials, frames, kib);
        }
        return 0;
    }
    std::cout << "case,entities,archetypes,chunks,frames,trial,objects_ns,flat_ns,chunks_ns,generated_ns\n";
    bench<Case::move, Mover>(n, trials, frames);
    bench<Case::wide, Particle>(n, trials, frames);
    bench<Case::sparks, Particle>(n, trials, frames);
    bench<Case::split, Particle>(n, trials, frames);
    bench<Case::bubbles, Bubble, StickyBubble, FrozenBubble, GooBubble, WildBubble>(n, trials, frames);
    bench<Case::fused, Bubble, StickyBubble, FrozenBubble, GooBubble, WildBubble>(n, trials, frames);
    bench<Case::linked, Bubble, StickyBubble, FrozenBubble, GooBubble, WildBubble>(n, trials, frames);
    bench<Case::joined, Bubble, StickyBubble, FrozenBubble, GooBubble, WildBubble>(n, trials, frames);
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
