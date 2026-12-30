#include <array>
#include <cstdint>

struct Adjacency {
    unsigned degree = 0;
    std::array<unsigned, 6> neighbor{};
};

struct Cell {
    unsigned index, color;
    Adjacency edges;
};

inline void relax_vertex(unsigned i, const Adjacency& edges, unsigned* values) {
    unsigned sum = 2 * values[i];
    for (unsigned j = 0; j < edges.degree; ++j) sum += values[edges.neighbor[j]];
    values[i] = sum / (edges.degree + 2);
}

#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <algorithm>
#include <barrier>
#include <charconv>
#include <chrono>
#include <iostream>
#include <initializer_list>
#include <memory>
#include <numeric>
#include <random>
#include <stdexcept>
#include <thread>
#include <vector>

namespace ecs = opcpp::ecs;
using opcpp::casting::class_cast;
using Clock = std::chrono::steady_clock;

namespace {
#ifdef OPCPP_ECS_CLASS_ID_BITS
static_assert(sizeof(ecs::ClassId) * 8 == OPCPP_ECS_CLASS_ID_BITS);
#else
static_assert(sizeof(ecs::ClassId) == sizeof(int));
#endif
static_assert(sizeof(ecs::ref<LegacyActor>) == sizeof(ecs::Entity));

void check(bool ok) {
    if (!ok) throw std::runtime_error("Graph or actor result mismatch");
}

void check_bridge() {
    LegacyFrozen frozen{};
    LegacyFood food{};
    ecs::World world;
    ActorRow row{};
    row.kind = ecs::ClassId(&frozen);
    row.link.actor = &frozen;
    check(row.kind.is<LegacyActor>() && row.kind.is<LegacySticky>() && !row.kind.is<LegacyFood>());
    check(!ecs::ClassId(nullptr).is<LegacyActor>());
    check(!row.kind.try_cast<LegacyBubble>(&food)); // stale ID cannot authorize a downcast
    auto a = world.spawn(row);
    auto b = world.spawn(row);
    ecs::ref<LegacyActor> actor(b);
    ecs::ref<LegacyBubble> bubble(b);
    a.destroy();
    b.add<Vertex>();
    Collision collision{};
    collision.other = actor;
    collision.OnHit();
    check(frozen.calls == 1 && bubble.get() == &frozen);
    check(!class_cast<LegacyFood>(actor));
    b.remove<ecs::ActorLink>();
    check(!actor && !bubble);
    b.add<ecs::ActorLink>().actor = &food;
    check(actor.get() == &food && !bubble);
    b.destroy();
    world.spawn(row);
    check(!actor && !class_cast<LegacyBubble>(actor));
    collision.OnHit();
    check(frozen.calls == 1);
}

struct Run {
    unsigned n, trials, frames;
    void report(const char* name, const char* path, unsigned trial, double ns, unsigned colors = 0) const {
        std::cout << name << ',' << path << ',' << n << ',' << colors << ',' << trial
                  << ',' << std::fixed << ns << '\n';
    }

    // Rotate the paths. Prepare, check all outputs and allocate outside
    // the clock. Include every callback, barrier and required per-step copy.
    template<class Reset, class Step, class Verify>
    void compare(const char* name, std::initializer_list<const char*> names, Reset reset,
                 Step step, Verify verify, unsigned colors = 0) const {
        for (unsigned trial = 0; trial < trials; ++trial) {
            const unsigned count = unsigned(names.size());
            for (unsigned j = 0; j < count; ++j) {
                constexpr unsigned order[] = {0, 1, 3, 2};
                unsigned shift = count == 4 ? order[j] : (trial % 2 ? 2 - j : j);
                unsigned path = (trial + shift) % count;
                reset();
                step(path);
                auto start = Clock::now();
                for (unsigned f = 0; f < frames; ++f) step(path);
                auto elapsed = Clock::now() - start;
                verify(frames + 1);
                report(name, names.begin()[path], trial,
                       std::chrono::duration<double, std::nano>(elapsed).count() / frames, colors);
            }
        }
    }
};

void actors(Run run) {
    // Fixed pools give stable object addresses. Mix actor types and permute
    // pointers independently of the dense row order.
    unsigned n = run.n;
    std::vector<LegacyFrozen> frozen((n + 31) / 32);
    std::vector<LegacySticky> sticky((n + 3) / 4);
    std::vector<LegacyBubble> bubble((n + 3) / 4);
    std::vector<LegacyFood> food(n / 2);
    std::vector<LegacyActor*> pointers;
    for (unsigned i = 0; i < n; ++i) {
        if (i % 32 == 0) pointers.push_back(&frozen[i / 32]);
        else if (i % 4 == 0) pointers.push_back(&sticky[i / 4]);
        else if (i % 4 == 1) pointers.push_back(&bubble[i / 4]);
        else pointers.push_back(&food[2 * (i / 4) + i % 4 - 2]);
        pointers.back()->calls = 0;
        pointers.back()->index = i;
    }
    std::mt19937 random(473);
    std::shuffle(pointers.begin(), pointers.end(), random);
    ecs::World world;
    auto rows = world.archetype<ActorRow>();
    rows.reserve(n);
    std::vector<ecs::ref<LegacyActor>> handles;
    std::vector<ecs::ClassId> ids;
    handles.reserve(n);
    ids.reserve(n);
    unsigned hits = 0;
    for (auto ptr : pointers) {
        ActorRow row{};
        row.kind = ecs::ClassId(ptr);
        row.link.actor = ptr;
        handles.emplace_back(rows.create(row));
        ids.push_back(row.kind);
        bool expected = (ptr->index % 4) < 2;
        hits += expected;
        check(row.kind.is<LegacyBubble>() == expected);
        check((class_cast<LegacyBubble>(ptr) != nullptr) == expected);
        check((class_cast<LegacyBubble>(handles.back()) != nullptr) == expected);
        check(row.kind.try_cast<LegacyFrozen>(ptr) == class_cast<LegacyFrozen>(ptr));
    }
    std::uint64_t total = 0;
    run.compare("filter", {"pointer", "flat_id", "ecs_id"}, [&]{ total = 0; }, [&](unsigned path) {
        unsigned count = 0;
        if (path == 0) {
            for (auto ptr : pointers) count += class_cast<LegacyBubble>(ptr) != nullptr;
        } else if (path == 1) {
            for (auto id : ids) count += id.is<LegacyBubble>();
        } else world.run<SelectBubble>(count);
        total += count;
    }, [&](unsigned steps){ check(total == std::uint64_t(hits) * steps); });
    run.compare("callback", {"pointer", "handle", "typed", "ecs_id"}, [&]{
        total = 0;
        for (auto ptr : pointers) ptr->calls = 0;
    }, [&](unsigned path) {
        unsigned count = 0;
        auto touch = [&](auto actor) {
            if (auto target = class_cast<LegacyFrozen>(actor)) {
                target->Banish();
                ++count;
            }
        };
        if (path == 0) for (auto ptr : pointers) touch(ptr);
        else if (path == 1) for (auto handle : handles) touch(handle);
        else if (path == 2) {
            for (auto handle : handles)
                if (auto target = ecs::ref<LegacyFrozen>(handle.entity()).get()) {
                    target->Banish();
                    ++count;
                }
        } else world.run<TouchFrozen>(count);
        total += count;
    }, [&](unsigned steps){
        check(total == frozen.size() * steps);
        for (auto ptr : pointers) check(ptr->calls == (ptr->index % 32 == 0 ? steps : 0));
    });
}

// Six-neighbor triangular lattice with finite boundaries. Gameplay colors
// and the later scheduling colors are deliberately independent.
std::vector<Cell> board(unsigned n) {
    unsigned width = 2;
    while (width * width < n) ++width;
    std::vector<Cell> cells(n);
    std::mt19937 random(47);
    auto connect = [&](unsigned a, unsigned b) {
        auto& left = cells[a].edges;
        auto& right = cells[b].edges;
        check(left.degree < 6 && right.degree < 6);
        left.neighbor[left.degree++] = b;
        right.neighbor[right.degree++] = a;
    };
    for (unsigned i = 0; i < n; ++i) {
        cells[i].index = i;
        cells[i].color = random() % 6;
        if (i % width) connect(i, i - 1);
        if (i >= width) connect(i, i - width);
        if (i >= width && i % width) connect(i, i - width - 1);
    }
    return cells;
}

template<class F>
void neighbors(const Cell& cell, F fn) {
    for (unsigned j = 0; j < cell.edges.degree; ++j) fn(cell.edges.neighbor[j]);
}

// An independent union-find oracle. Mark every bubble in a same-color
// component of size >= 3. No recursion limit on large connected runs.
std::vector<unsigned char> oracle(const std::vector<Cell>& cells) {
    std::vector<unsigned> parent(cells.size()), size(cells.size(), 1);
    std::iota(parent.begin(), parent.end(), 0u);
    auto root = [&](unsigned i) {
        while (parent[i] != i) i = parent[i] = parent[parent[i]];
        return i;
    };
    for (auto& cell : cells) neighbors(cell, [&](unsigned j) {
        if (cells[j].color != cell.color) return;
        unsigned a = root(cell.index), b = root(j);
        if (a == b) return;
        if (size[a] < size[b]) std::swap(a, b);
        parent[b] = a;
        size[a] += size[b];
    });
    std::vector<unsigned char> result(cells.size());
    for (auto& cell : cells) result[cell.index] = size[root(cell.index)] >= 3;
    return result;
}

void flood(Run run, const std::vector<Cell>& cells) {
    auto expected = oracle(cells);
    ecs::World world;
    auto rows = world.archetype<CellRow>();
    std::vector<ecs::ref<Cell>> refs;
    std::vector<Cell> snapshot(run.n);
    for (auto& cell : cells) {
        CellRow row{};
        row.cell = cell;
        refs.emplace_back(rows.create(row));
    }
    std::vector<unsigned char> marks(run.n);
    std::vector<unsigned> queue;
    queue.reserve(run.n);
    auto fill = [&](auto at) {
        std::fill(marks.begin(), marks.end(), 0);
        for (unsigned i = 0; i < run.n; ++i) {
            if (marks[i]) continue;
            unsigned color = at(i).color;
            queue.clear();
            queue.push_back(i);
            marks[i] = 1;
            for (std::size_t head = 0; head < queue.size(); ++head)
                neighbors(at(queue[head]), [&](unsigned j) {
                    if (!marks[j] && at(j).color == color) {
                        marks[j] = 1;
                        queue.push_back(j);
                    }
                });
            if (queue.size() >= 3) for (unsigned j : queue) marks[j] = 2;
        }
    };
    run.compare("match3", {"flat", "handle", "publish_flat"}, []{}, [&](unsigned path) {
        if (path == 0) fill([&](unsigned i) -> const Cell& { return cells[i]; });
        else if (path == 1) fill([&](unsigned i) -> const Cell& { return *refs[i]; });
        else {
            world.run<PublishCells>(snapshot.data());
            fill([&](unsigned i) -> const Cell& { return snapshot[i]; });
        }
    }, [&](unsigned){
        for (unsigned i = 0; i < run.n; ++i) check(marks[i] == expected[i] + 1);
    });
}

// Greedy vertex coloring. In each wave a vertex writes only its own
// value, reading neighbors that belong to other waves.
using Schedule = std::vector<std::vector<unsigned>>;
Schedule color(const std::vector<Cell>& cells) {
    Schedule waves;
    std::vector<unsigned> assigned(cells.size());
    for (auto& cell : cells) {
        unsigned used = 0;
        neighbors(cell, [&](unsigned j) { used |= 1u << assigned[j]; });
        unsigned c = 1;
        while (used & (1u << c)) ++c;
        assigned[cell.index] = c;
        if (c > waves.size()) waves.emplace_back();
        waves[c - 1].push_back(cell.index);
    }
    return waves;
}

constexpr unsigned workers = 4;
using Wave = std::array<ecs::World, workers>;

void solve(Run run, const std::vector<Cell>& cells) {
    auto start = Clock::now();
    auto waves = color(cells);
    auto elapsed = Clock::now() - start;
    unsigned colors = unsigned(waves.size());
    run.report("setup", "color", 0, std::chrono::duration<double, std::nano>(elapsed).count(), colors);
    std::vector<unsigned> assigned(run.n, colors);
    for (unsigned k = 0; k < colors; ++k) for (auto i : waves[k]) {
        check(assigned[i] == colors);
        assigned[i] = k;
    }
    for (auto& cell : cells) {
        check(assigned[cell.index] < colors);
        neighbors(cell, [&](unsigned j){ check(assigned[cell.index] != assigned[j]); });
    }

    // Each shard has its own query cache and iteration guard. No concurrent
    // calls into a World. Splitting by contiguous ranges limits false sharing.
    start = Clock::now();
    auto shards = std::make_unique<Wave[]>(colors);
    for (unsigned k = 0; k < colors; ++k) {
        auto& ids = waves[k];
        for (unsigned w = 0; w < workers; ++w) {
            auto table = shards[k][w].archetype<GraphRow>();
            auto begin = ids.size() * w / workers, end = ids.size() * (w + 1) / workers;
            table.reserve(end - begin);
            for (auto j = begin; j < end; ++j) {
                GraphRow row{};
                row.vertex.index = ids[j];
                row.edges = cells[ids[j]].edges;
                table.create(row);
            }
        }
    }
    elapsed = Clock::now() - start;
    run.report("setup", "pack", 0, std::chrono::duration<double, std::nano>(elapsed).count(), colors);

    // Also give handwritten code the same wave-major ordering as the ECS.
    std::vector<GraphRow> packed;
    packed.reserve(run.n);
    for (auto& wave : waves) for (unsigned i : wave) {
        GraphRow row{};
        row.vertex.index = i;
        row.edges = cells[i].edges;
        packed.push_back(row);
    }
    std::vector<unsigned> initial(run.n);
    for (unsigned i = 0; i < run.n; ++i) initial[i] = (i * 2654435761u) >> 16;
    auto direct = [&](auto& values) {
        for (auto& wave : waves) for (unsigned i : wave)
            relax_vertex(i, cells[i].edges, values.data());
    };
    auto expected = initial, values = initial;
    for (unsigned f = 0; f <= run.frames; ++f) direct(expected);

    std::barrier gate(workers);
    bool stop = false;
    auto shard_step = [&](unsigned w) {
        for (unsigned k = 0; k < colors; ++k) {
            shards[k][w].run<Relax>(values.data());
            gate.arrive_and_wait();
        }
    };
    std::vector<std::thread> threads;
    auto shutdown = [&] {
        stop = true;
        for (auto w = threads.size() + 1; w < workers; ++w) gate.arrive_and_drop();
        gate.arrive_and_wait();
        for (auto& thread : threads) thread.join();
    };
    try {
        threads.reserve(workers - 1);
        for (unsigned w = 1; w < workers; ++w) threads.emplace_back([&, w] {
            while (true) {
                gate.arrive_and_wait();
                if (stop) return;
                shard_step(w);
            }
        });
        run.compare("relax", {"flat", "packed", "ecs_1", "ecs_4"}, [&]{ values = initial; }, [&](unsigned path) {
            if (path == 0) direct(values);
            else if (path == 1) {
                for (auto& row : packed) relax_vertex(row.vertex.index, row.edges, values.data());
            } else if (path == 2) {
                for (unsigned k = 0; k < colors; ++k)
                    for (auto& world : shards[k]) world.run<Relax>(values.data());
            } else {
                gate.arrive_and_wait();
                shard_step(0);
            }
        }, [&](unsigned){ check(values == expected); }, colors);
    } catch (...) {
        shutdown();
        throw;
    }
    shutdown();
}

unsigned number(const char* arg, unsigned lo, unsigned hi) {
    std::string_view s(arg);
    unsigned result{};
    auto parsed = std::from_chars(s.data(), s.data() + s.size(), result);
    if (parsed.ec != std::errc{} || parsed.ptr != s.data() + s.size() || result < lo || result > hi)
        throw std::invalid_argument("Invalid graph parameter");
    return result;
}
} // namespace

int main(int argc, char** argv) try {
    if (argc != 4) throw std::invalid_argument("Usage: graph entities trials frames");
    Run run{number(argv[1], 5, 16000000), number(argv[2], 1, 1000), number(argv[3], 1, 10000)};
    std::cout << "case,path,entities,colors,trial,step_ns\n";
    check_bridge();
    actors(run);
    auto cells = board(run.n);
    flood(run, cells);
    solve(run, cells);
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
