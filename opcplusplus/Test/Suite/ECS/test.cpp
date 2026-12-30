#ifdef NDEBUG
#undef NDEBUG
#endif
#define OPCPP_ECS_REQUIRE_FLOW
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <cassert>
#include <iostream>

namespace ecs = opcpp::ecs;
using namespace demo;

static_assert(!opcpp::metadata::has_default_constructor<Movement>::value);
static_assert(!opcpp::metadata::is_serializable<Movement>::value);
static_assert(opcpp::metadata::is_serializable<FrozenBubble>::value);
constexpr auto movement_access = ecs::analyze<Movement>();
static_assert(movement_access.size() == 3);
static_assert(movement_access[0].is<Position>() && movement_access[0].writable && !movement_access[0].optional);
static_assert(movement_access[1].is<Velocity>() && !movement_access[1].writable && !movement_access[1].optional);
static_assert(movement_access[2].is<Frozen>() && !movement_access[2].writable && movement_access[2].optional);
static_assert(ecs::conflicts<Movement, Thaw>());
static_assert(ecs::conflicts<Movement, Gather>());
static_assert(!ecs::conflicts<Gather, Reset>());
static_assert(!ecs::conflicts<Gather, Thaw>());

// A missing describe() is a compile error in these tests, even without
// OPCPP_ECS_TRACE. Access through an entity or callback stays unrestricted.
constexpr auto movement_flow = ecs::analyze_flow<Movement>();
static_assert(movement_flow.local() && movement_flow.returns && movement_flow.falls_through);
static_assert(movement_flow.fields[0].written && movement_flow.fields[1].read);
static_assert(movement_flow.fields[2].tested && movement_flow.fields[2].read);
static_assert(ecs::analyze_flow<Thaw>().fields[0].written);
static_assert(ecs::analyze_flow<Reset>().fields[1].written);
static_assert(ecs::analyze_flow<Gather>().external);
static_assert(ecs::analyze_flow<InvalidMutation>().external);
static_assert(!ecs::analyze_flow<Drift>().fields[2].read);
static_assert(ecs::analyze_flow<Follow>().external);
static_assert(ecs::DisjointSystem<Movement, float>);
static_assert(!ecs::DisjointSystem<Follow, const Position&>);
static_assert(!ecs::DisjointSystem<Movement, float&>);
struct ExternalStep : Drift {
    static constexpr void describe(auto& flow) { flow.External(); }
};
static_assert(!ecs::DisjointSystem<ExternalStep, float>);
constexpr auto label_flow = ecs::analyze_flow<ReadLabel>();
static_assert(label_flow.breaks && label_flow.continues && label_flow.returns && label_flow.falls_through);

// Exercise the control operators independently of live storage.
consteval auto inspect(auto fn) {
    ecs::Flow<3> flow(movement_access);
    fn(flow);
    return flow.report();
}
static_assert(inspect([](auto& flow) {
    flow.If(flow.Not(flow.Present("ice")), [&]{ flow.Return(); });
    flow.Read("ice");
}).valid());
static_assert(inspect([](auto& flow) {
    flow.If(flow.Or(flow.Not(flow.Present("ice")), [&]{ return flow.Test("ice"); }),
            [&]{ flow.Return(); });
    flow.Read("ice");
}).valid());
static_assert(inspect([](auto& flow) {
    flow.If(flow.Present("ice"), [&]{ flow.Read("ice"); });
    flow.Read("ice"); // the absent path rejoins after the if
}).unguarded);
static_assert(inspect([](auto& flow) { flow.Write("velocity"); }).writes_const);
static_assert(inspect([](auto& flow) { flow.Break(); }).invalid_jump);
static_assert(inspect([](auto& flow) { flow.Continue(); }).invalid_jump);
constexpr auto nested = inspect([](auto& flow) {
    flow.For(3, [&](auto i) {
        flow.If(i == 0, [&]{ flow.Continue(); });
        flow.For(2, [&](auto j) {
            flow.If(j == 0, [&]{ flow.Break(); });
            flow.Read("ice"); // unreachable on every inner iteration
        });
        flow.If(i == 1, [&]{ flow.Write("position"); });
        flow.If(i == 2, [&]{ flow.Return(); });
    });
    flow.External(); // unreachable after return
});
static_assert(nested.valid() && nested.local() && !nested.falls_through);
static_assert(nested.breaks && nested.continues && nested.returns && nested.fields[0].written);
static_assert(!nested.fields[2].read);
constexpr auto loop_exit = inspect([](auto& flow) {
    flow.For(3, [&](auto i) {
        flow.If(i == 0, [&]{ flow.Continue(); });
        flow.If(i == 1, [&]{ flow.Break(); });
        flow.External();
    });
    flow.Write("position");
});
static_assert(loop_exit.local() && loop_exit.fields[0].written);

#ifdef OPCPP_ECS_TRACE
constexpr auto observed = ecs::trace<Drift>(0.5f);
static_assert(observed[0].name == "position" && observed[0].reads == 1 && observed[0].writes == 1);
static_assert(observed[1].reads == 1 && observed[1].writes == 0);
static_assert(observed[2].reads == 0 && observed[2].writes == 0);
static_assert(ecs::analyze<Drift>()[2].writable); // never shrink the declaration
#endif

template<class F>
void rejects(F fn) {
    try { fn(); } catch (const std::logic_error&) { return; }
    throw std::runtime_error("Expected ECS operation to be rejected");
}

void populations() {
    ecs::World world;
    assert(world.run<Movement>(1.f) == 0); // empty cached query
    auto regular = world.archetype<Bubble>();
    auto other = world.archetype<Reordered>();
    auto walls = world.archetype<Stationary>();
    assert(world.archetype_count() == 2);
    auto a = regular.create();
    Reordered recipe{};
    recipe.speed.x = 4;
    recipe.origin.x = 10;
    auto b = other.create(recipe);
    auto c = walls.create();
    regular[a].velocity.y = 6;
    assert(world.run<Movement>(0.5f) == 2);
    assert(a.get<Position>().y == 3 && b.get<Position>().x == 12);
    assert(other[b].origin.x == 12 && regular.size() == 2);
    assert(c.get<Position>().x == 0 && !c.has<Velocity>());
    rejects([&]{ walls.run<Movement>(1.f); });

    // Exercise the exact same generated type against ordinary C++ objects.
    Position p{};
    Movement step{{}, p, recipe.speed, nullptr};
    step.update(2.f);
    assert(p.x == 8);

    FrozenBubble blue{};
    blue.ice.hits = 1;
    blue.links.label = std::string(128, 'x');
    blue.velocity.x = 3;
    auto d = world.spawn(blue);
    auto frozen = world.archetype<FrozenBubble>();
    assert(frozen.size() == 1 && frozen[d].links.label == blue.links.label);
    assert(world.run<Movement>(1.f) == 3 && frozen[d].position.x == 0);
    assert(frozen.run<Thaw>() == 1);
    assert(frozen.run<Movement>(1.f) == 1 && frozen[d].position.x == 3);
    assert(regular[b].position.x == 16);
    assert(world.run<Reset>() == 4 && regular[b].velocity.x == 0);
    assert(world.run<Thaw>() == 1 && frozen[d].ice.hits == 0);

    // Ordinary reflected data remains usable through Direct.
    std::vector<unsigned char> bytes;
    opcpp::direct::save_binary(bytes, blue);
    FrozenBubble restored{};
    bool ok = opcpp::direct::load_binary(bytes, restored);
    assert(ok && restored.ice.hits == 1 && restored.links.label == blue.links.label);
    assert(restored.velocity.x == 3);

    std::vector<ecs::Entity> dead;
    a.get<Position>().x = -1;
    assert(world.run<Gather>(dead) == 4 && dead.size() == 1 && dead[0] == a);
    rejects([&]{ world.run<InvalidMutation>(); });
    assert(a.alive());
    for (auto e : dead) e.destroy();
    auto replacement = regular.create();
    assert(!a.alive() && replacement != a && replacement.alive());
    rejects([&]{ a.get<Position>(); });
    rejects([&]{ a.destroy(); });
    ecs::World other_world;
    rejects([&]{ other_world.archetype<Bubble>()[replacement]; });
    rejects([&]{ ecs::Entity{}.get<Position>(); });
}

void migrations() {
    ecs::World world;
    auto sticky = world.archetype<StickyBubble>();
    auto n = sticky.chunk_capacity() * 3 + 7;
    sticky.reserve(n);
    std::vector<ecs::Entity> ids;
    for (std::size_t i = 0; i < n; ++i) {
        auto e = sticky.create();
        ids.push_back(e);
        auto row = sticky[e];
        row.position.x = float(i);
        row.velocity.x = 2;
        row.links.label = std::string(100, 'a') + std::to_string(i);
    }
    assert(world.run<Movement>(1.f) == n);
    assert(world.run<Thaw>() == 0);
    for (std::size_t i = 0; i < n; i += 2) ids[i].add<Frozen>().hits = 2;
    assert(world.run<Thaw>() == (n + 1) / 2);
    auto frozen = world.archetype<FrozenBubble>();
    assert(world.archetype_count() == 2);
    assert(sticky.size() + frozen.size() == n);
    rejects([&]{ sticky[ids[0]]; });
    rejects([&]{ ids[0].add<Frozen>(); });
    rejects([&]{ ids[1].remove<Frozen>(); });
    assert(world.run<Movement>(1.f) == n);
    for (std::size_t i = 0; i < n; ++i) {
        auto e = ids[i];
        assert(e.has<Frozen>() == (i % 2 == 0));
        assert(e.get<Position>().x == float(i) + (i % 2 ? 4 : 2));
        assert(e.get<Connections>().label == std::string(100, 'a') + std::to_string(i));
        if (e.has<Frozen>()) e.remove<Frozen>();
    }
    assert(sticky.size() == n && frozen.size() == 0);
    for (std::size_t i = 0; i < n; ++i) {
        assert(sticky[ids[i]].links.label == std::string(100, 'a') + std::to_string(i));
        ids[i].destroy();
    }
    assert(sticky.size() == 0 && world.run<Movement>(1.f) == 0);
}

void named_columns() {
    ecs::World world;
    auto particles = world.archetype<Particle>();
    auto entity = particles.create();
    auto p = particles[entity];
    p.velocity = 6;
    p.position = 2;
    p.age = 5;
    assert(particles.run<Drift>(0.5f) == 1);
    assert(p.position == 5 && p.age == 5 && p.velocity == 6);
    rejects([&]{ entity.get<float>(); }); // ambiguous
    rejects([&]{ entity.remove<float>(); });
    particles.create_many(23);
    std::size_t visited = 0;
    particles.each([&](ecs::Entity e, auto row) {
        assert(e.alive());
        row.position = float(++visited);
    });
    assert(visited == 24 && particles[entity].position == 1);
}

struct alignas(128) Token {
    static inline int live = 0;
    std::unique_ptr<int> value;
    explicit Token(int n) {
        if (n < 0) throw std::runtime_error("failed component constructor");
        value = std::make_unique<int>(n);
        ++live;
    }
    Token(Token&& t) noexcept : value(std::move(t.value)) { ++live; }
    ~Token() { --live; }
};

void lifetimes() {
    {
        ecs::World world;
        auto bodies = world.archetype<Bubble>();
        auto a = bodies.create();
        auto b = bodies.create();
        try { a.add<Token>(-1); assert(false); } catch (const std::runtime_error&) {}
        assert(!a.has<Token>() && bodies.size() == 2);
        auto& token = a.add<Token>(3);
        assert(reinterpret_cast<std::uintptr_t>(&token) % alignof(Token) == 0);
        b.add<Token>(5);
        assert(Token::live == 2);
        a.remove<Token>();
        assert(*b.get<Token>().value == 5 && Token::live == 1);
        b.add<Frozen>();
        assert(*b.get<Token>().value == 5 && Token::live == 1);
    }
    assert(Token::live == 0);
}

void fused_updates() {
    try { ecs::World invalid(0); assert(false); } catch (const std::invalid_argument&) {}
    ecs::World world(41);
    auto regular = world.archetype<Bubble>();
    assert(regular.chunk_capacity() == 1);
    auto a = regular.create();
    a.get<Velocity>().x = 7;
    assert((world.run_fused<Thaw, Reset>() == 1));
    assert(a.get<Velocity>().x == 0);
    // Extend two cached queries with partial matches, including an empty table.
    auto frozen = world.archetype<FrozenBubble>();
    auto b = frozen.create();
    b.get<Frozen>().hits = 2;
    b.get<Velocity>().x = 3;
    auto c = world.spawn(Stationary{});
    a.destroy();
    assert((world.run_fused<Thaw, Thaw, Reset>() == 4));
    assert(b.get<Frozen>().hits == 0 && b.get<Velocity>().x == 0);
    rejects([&]{ world.run_fused<Reset, InvalidMutation>(); });
    assert(b.alive() && c.alive());
    assert((world.run_fused<Reset, Thaw>() == 3));
}

void references() {
    ecs::World world(1);
    auto a = world.spawn(Bubble{});
    auto b = world.spawn(Bubble{});
    ecs::ref<Position> position(b);
    position->x = 7;
    a.destroy(); // swap erase moves b
    assert(position->x == 7);
    b.add<Frozen>();
    assert(position.get() == &b.get<Position>() && position->x == 7);
    b.remove<Position>();
    assert(!position);
    rejects([&]{ (void)position->x; });
    b.add<Position>().x = 9;
    assert(position->x == 9);
    b.destroy();
    auto replacement = world.spawn(Bubble{});
    assert(replacement.alive() && !position && !position.get());
    assert(!ecs::ref<Velocity>{});
    assert(!world.spawn(Particle{}).try_get<float>());
}

void disjoint_updates() {
    ecs::World world(129);
    assert(world.run_disjoint<Movement>(1.f) == 0);
    auto regular = world.archetype<Bubble>();
    auto frozen = world.archetype<FrozenBubble>();
    auto labels = world.archetype<StickyBubble>();
    auto a = regular.create();
    a.get<Velocity>().x = 2;
    auto b = frozen.create();
    b.get<Velocity>().x = 3;
    b.get<Frozen>().hits = 1;
    assert(world.run_disjoint<Movement>(1.f) == 2);
    assert(a.get<Position>().x == 2 && b.get<Position>().x == 0);
    assert(frozen.run_disjoint<Thaw>() == 1);
    assert(frozen.run_disjoint<Movement>(0.5f) == 1 && b.get<Position>().x == 1.5f);
    rejects([&]{ regular.run_disjoint<Thaw>(); });
    for (auto str : {"", "-a-b.c", "d!e"}) {
        auto e = labels.create();
        e.get<Connections>().label = str;
    }
    assert(labels.run_disjoint<ReadLabel>() == 3);
    labels.each([](auto, auto r) {
        assert(r.position.x == (r.links.label.empty() ? 0 : r.links.label[0] == '-' ? 2 : 1));
        assert(r.position.y == (r.links.label == "d!e" ? 0 : 1));
    });
    // Intentionally aliased. The first update doubles a.x and the second
    // reads its new value. Never send this through the restricted kernel.
    assert(world.run<Follow>(a.get<Position>()) == 5);
    assert(a.get<Position>().x == 4 && b.get<Position>().x == 5.5f);

    auto particles = world.archetype<Particle>();
    for (int i = 0; i < 513; ++i) {
        Particle p{};
        p.velocity = float(i);
        p.position = 1;
        p.age = 3;
        particles.create(p);
    }
    assert(world.run_disjoint<Drift>(0.5f) == 513);
    particles.each([](auto, auto row) {
        assert(row.position == 1 + row.velocity * 0.5f && row.age == 3);
    });
}

static void class_ids() {
    Actor actor;
    Player player;
    const ecs::ClassId id(&player);
    assert(id.is<Actor>() && id.is<Player>());
    assert(id.try_cast<Player>(&player) == &player);
    assert(!id.try_cast<Player>(&actor));
    assert(!ecs::ClassId().is<Actor>() && !ecs::ClassId(nullptr).is<Actor>());

#ifdef OPCPP_ECS_CLASS_ID_BITS
    static_assert(sizeof(ecs::ClassId) * 8 == OPCPP_ECS_CLASS_ID_BITS);
#else
    static_assert(sizeof(ecs::ClassId) == sizeof(int));
#endif
    if constexpr (sizeof(ecs::ClassId) < sizeof(int)) {
        // Simulate a large registry without generating thousands of classes.
        struct Probe : Actor {
            int id;
            int get_id() override { return id; }
        } probe;
        const int reserved = sizeof(ecs::ClassId) == 1 ? 255 : 65535;
        probe.id = -1;
        assert(!ecs::ClassId(&probe).is<Actor>());
        probe.id = reserved - 1;
        (void)ecs::ClassId(&probe);
        for (int i : {reserved, reserved + 1}) {
            probe.id = i;
            try {
                (void)ecs::ClassId(&probe);
                assert(false && "ClassId overflow accepted");
            } catch (const std::overflow_error&) {}
        }
    }
}

int main() {
    class_ids();
    disjoint_updates();
    references();
    fused_updates();
    lifetimes();
    populations();
    migrations();
    named_columns();
    std::cout << "opC++ ECS test passed\n";
}
