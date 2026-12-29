#define OPCPP_ECS_REQUIRE_FLOW
inline int external_points() { return 7; }
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <iostream>

namespace ecs = opcpp::ecs;

constexpr auto movement = ecs::analyze_flow<Advance>();
static_assert(movement.local() && movement.returns && movement.falls_through);
static_assert(movement.fields[0].written && movement.fields[0].read);
static_assert(movement.fields[1].tested && movement.fields[1].read);
static_assert(ecs::analyze_flow<Lookup>().local());
constexpr auto tally = ecs::analyze_flow<Tally>();
static_assert(tally.local() && tally.returns && tally.breaks && tally.continues);
static_assert(ecs::inspect_flow<Risky>().unguarded);
constexpr auto callback = ecs::analyze_flow<Callback>();
static_assert(callback.external && callback.fallback_reason.find("external_points") != std::string_view::npos);
static_assert(!ecs::DisjointSystem<Callback>);
constexpr auto counted = ecs::analyze_flow<Counted>();
static_assert(counted.local() && counted.breaks && counted.continues && counted.fields[0].written);
constexpr auto manual = ecs::analyze_flow<Intentional>();
static_assert(manual.external && manual.fallback_reason.empty() && manual.fields[0].written);

int main()
{
	ecs::World world;
	auto a = world.spawn(Plain{});
	auto b = world.spawn(Player{});
	b.get<Freeze>().turns = 1;
	b.get<Label>().text = "a;b.c";
	if(world.run_disjoint<Advance>(3) != 2) return 1;
	if(a.get<Stats>().score != 3 || b.get<Stats>().score != 0) return 2;
	world.run_disjoint<Lookup>();
	world.run_disjoint<Tally>();
	if(a.get<Stats>().score != 3 || b.get<Stats>().score != 13) return 3;
	world.run<Callback>();
	if(b.get<Stats>().score != 20) return 4;
	world.run_disjoint<Counted>();
	if(b.get<Stats>().score != 25) return 5;
	std::cout << "opC++ generated flow passed\n";
}
