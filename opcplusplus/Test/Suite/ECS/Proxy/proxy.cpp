#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <iostream>
#include <stdexcept>
#include <type_traits>

namespace ecs = opcpp::ecs;
using namespace demo;

static_assert(sizeof(ecs::proxy<Bubble>) == sizeof(ecs::Entity));
static_assert(std::is_trivially_copyable_v<ecs::proxy<Bubble>>);
template<class T> concept ExposesHidden = requires(T p) { p->Hidden(); };
static_assert(!ExposesHidden<ecs::proxy<Bubble>>);

template<class Fn>
bool rejected(Fn fn)
{
    try { fn(); }
    catch (const std::logic_error&) { return true; }
    return false;
}

int main()
{
    ecs::World world(24);
    auto bubbles = world.archetype<Bubble>();
    auto a = bubbles.create();
    auto b = bubbles.create();
    ecs::proxy<Bubble> empty, first(a), second(b);
    ecs::proxy<FrozenBubble> frozen(a);
    if (empty || !first || !second || frozen || !rejected([&]{ empty->Height(); })) return 1;

    first->velocity.y = 4;
    first->Move(0.5f);
    second->position.y = 10;
    if (first->Height() != 2 || &first->position != &a.get<Position>()) return 2;
    world.run<Fall>(0.5f);
    if (first->Height() != 4) return 3;

    // Migration moves a into another table and fills its old slot with b.
    auto collision = world.spawn(Collider{});
    collision.get<Contact>().target = frozen;
    a.add<Frozen>().hits = 2;
    if (!first || !frozen || second->Height() != 10) return 4;
    if (&frozen->position != &a.get<Position>()) return 5;
    world.run<HitNeighbor>();
    collision.get<Contact>().OnHit();
    if (frozen->ice.hits != 0 || first->velocity.y != 5) return 6;
    frozen->Move(2);
    if (first->Height() != 14 || frozen->Height() != 14) return 7;
    if (!rejected([&]{ first->TryDestroy(b); }) || !b.alive()) return 8;

    {
        auto row = first.borrow();
        row->position.y = second->Height();
        row->Move(2);
        if (!rejected([&]{ a.remove<Frozen>(); })) return 9;
        if (!rejected([&]{ world.run<Fall>(1.f); })) return 10;
    }
    a.remove<Frozen>();
    if (frozen || !rejected([&]{ frozen->Hit(); }) || first->Height() != 20) return 11;
    collision.get<Contact>().OnHit(); // The frozen-only target no longer matches.
    a.destroy();
    auto replacement = bubbles.create();
    if (first || !rejected([&]{ first->Move(1); }) || !replacement.alive()) return 12;
    if (second->Height() != 10 || second.entity() != b) return 13;
    b.remove<Velocity>();
    if (second || !b.alive()) return 14;
    b.add<Velocity>().y = 1;
    if (!second || second->Height() != 10) return 15;

    auto reverse = world.spawn(Reverse{});
    ecs::proxy<Bubble> reversed(reverse);
    reversed->velocity.y = 6;
    reversed->Move(2);
    if (reverse.get<Position>().y != 12) return 16;
    auto p = world.spawn(Particle{});
    ecs::proxy<Particle> particle(p);
    particle->position = 7;
    particle->velocity = 3;
    if (particle->position != 7 || particle->velocity != 3) return 17;
    if (ecs::proxy<Particle>(world.spawn(Scalar{}))) return 18;
    std::cout << "opC++ ECS proxy passed\n";
}
