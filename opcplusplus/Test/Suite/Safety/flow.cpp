#define OPCPP_ECS_REQUIRE_FLOW
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <iostream>

namespace ecs = opcpp::ecs;

constexpr auto report = ecs::analyze_flow<Increment>();
static_assert(report.valid() && !report.external && !report.local());
static_assert(report.fields[0].indexed && report.fields[0].written && report.fields[0].read);
static_assert(report.fields[1].tested && report.fields[1].dereferenced && report.fields[1].read);
static_assert(!ecs::DisjointSystem<Increment>);

constexpr auto risky = ecs::inspect_flow<Unsafe>();
static_assert(risky.unguarded && risky.fields[0].indexed && risky.fields[0].dereferenced);
#ifdef OPCPP_TEST_UNGUARDED
constexpr auto rejected = ecs::analyze_flow<Unsafe>();
#endif

int main()
{
    ecs::World world;
    auto row = world.spawn(Row{});
    row.get<Bag>().values = {4, 9};
    row.get<Cursor>().index = 1;
    world.run<Increment>();
    if (row.get<Bag>().read(1) != 10) return 1;
    row.get<Cursor>().index = 2;
    try { world.run<Increment>(); return 2; }
    catch (const opcpp::BoundsError&) {}
    row.remove<Cursor>();
    if (world.run<Increment>() != 1) return 3;
    if (row.get<Bag>().read(1) != 10) return 4;
    auto owner = world.spawn(Bag{});
    ecs::proxy<Bag> view(owner);
    try { (void)view->read(0); return 5; }
    catch (const opcpp::BoundsError&) {}
    std::cout << "opC++ safety flow passed\n";
}
