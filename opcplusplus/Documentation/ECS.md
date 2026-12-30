# Archetype ECS prototype

Choose one ECS file after Direct.

| Feature | Behavior |
| --- | --- |
| [features/ecs.doh](../Distribution/opcpp/dialects/features/ecs.doh) | Follows the latest version, currently ECS 2. |
| [features/ecs1.doh](../Distribution/opcpp/dialects/features/ecs1.doh) | Pins the original archetype columns and system bindings. |
| [features/ecs2.doh](../Distribution/opcpp/dialects/features/ecs2.doh) | Includes ECS 1 and adds entity proxies for fields and inline methods. |

If your project listed both `ecs.doh` and `ecs2.doh`, keep just one.
Select `ecs1.doh` to preserve the original behavior without proxies.
You can append `features/ecs_flow.doh` to any version for flow analysis.

The only new modifier is `system`. The prototype uses C++20 and the header
[opcpp/ecs.hpp](../Distribution/opcpp/headers/opcpp/ecs.hpp). It works with the
1.5.0 generator and has no external ECS dependency. The existing SoA containers
are independent.

## Three ways to move a bubble

The shortest way to write a recurring rule is to describe **one entity**.
In a `system opstruct`, the fields say what the rule needs and
`update` says what it does. There is no separate query to keep in sync
with the parameters, no registration call per system and no loop over
tables or chunks in the gameplay code.

For example, start with a position and a velocity. To make frozen bubbles
stop moving, add one optional binding and one early return. Existing
bubbles can keep their current layout.

```cpp
opstruct Position { float x; float y; };
opstruct Velocity { float x; float y; };
opstruct Frozen   { int hits; };

opstruct Bubble
{
    Position position;
    Velocity velocity;

    inline void Move(float dt)
    {
        position.x += velocity.x * dt;
        position.y += velocity.y * dt;
    }
};

opstruct FrozenBubble : public Bubble { Frozen ice; };

system opstruct Movement
{
    Position& position;
    const Velocity& velocity;
    const Frozen* ice;

    inline void update(float dt)
    {
        if (ice && ice->hits > 0) return;
        position.x += velocity.x * dt;
        position.y += velocity.y * dt;
    }
};
```

Each reflected instance field of a recipe becomes one component column. A
component can contain its own nested data. Only the recipe's inheritance chain
is flattened. A normal record stays usable as an ordinary C++ value and as a
Direct archive object.

The method and system above show two places to put the same calculation.
Choose one in real code or share a small C++ helper. The following
examples are alternatives for a single tick. Set up the world once.

```cpp
namespace ecs = opcpp::ecs;
ecs::World world;
auto bubbles = world.archetype<Bubble>();
auto e = bubbles.create();
e.get<Velocity>().x = 8;
float dt = 0.25f;
```

### A system for every matching entity

```cpp
world.run<Movement>(dt);
```

The entity moves two units. The same call picks up a newly spawned
`FrozenBubble` and any future recipe containing both required components.
A stationary entity with only a position is skipped. Add `Frozen` to the
first entity and the next tick sees the change through the same handle.

```cpp
e.add<Frozen>().hits = 1;
world.run<Movement>(dt);  // No movement while frozen.
e.remove<Frozen>();
```

A mutable reference declares a required writable component. A const
reference requests read access. A pointer makes a component optional and
receives null when absent. Keep frame inputs such as `dt` on `update`.
The caller still decides which systems run and in what order.

### A loop for one exact population

```cpp
bubbles.each([dt](ecs::Entity, auto row) {
    row.position.x += row.velocity.x * dt;
    row.position.y += row.velocity.y * dt;
});
```

This is convenient for a one-off edit, initialization or a tool command.
It visits the exact `Bubble` component set. A bubble with an extra
component lives in a different table, even if its recipe derives from
`Bubble`. Use `bubbles.run<Movement>(dt)` to reuse the system on just
this population.

### A method for one entity

```cpp
ecs::proxy<Bubble> selected(e);
if (selected) selected->Move(dt);
```

With ECS 2, a proxy lets an input handler, collision callback or editor
use an inline method on the selected entity. The generated method refers
to live columns. Keeping the proxy across an archetype change is fine
while the world lives. Check it again before use. The method above moves
the bubble unconditionally, so use the system when the freeze rule should
apply. The [proxy example](../Test/Suite/ECS/Proxy/proxy.oh) also shows
one entity calling a method on another.

| When writing... | Start with | What you control |
| --- | --- | --- |
| A rule for every matching entity | `system opstruct` and `world.run` | Required and optional data, read/write intent and update order |
| An operation on exactly one layout | `population.each` or `population.run` | Which table to walk |
| An event on one entity | `entity.get<T>()` or an ECS 2 proxy | Which live entity to change |
| Several independent stages on each row | [`world.run_fused`](#combine-row-local-systems) | Stage order and the boundary before neighbor reads |
| A hot loop with a proven aliasing contract | [`world.run_disjoint`](#opt-in-to-disjoint-columns) | The promise that no conflicting aliases reach the loop |

The world keeps the components in columns from spawn onward. No frame
copies a list of gameplay objects into the ECS. Collect handles during a
pass and make structural edits afterward. [Flow](#dereferences-and-indexing)
can check optional access in supported updates. Neither proxies nor Flow
make arbitrary cross-entity writes safe to parallelize.

## Run the example

From [Test/Suite/ECS](../Test/Suite/ECS), point `opcplusplus` at the compiler
and run the following commands. The C++ build needs both the generated directory
and the distributed headers on its include path.

```sh
opcplusplus -d ../../../Distribution/opcpp/dialects -doh opc++directdialect.doh,features/ecs.doh -oh types.oh -gd Gen -globmode -force
c++ -std=c++20 -I../../../Distribution/opcpp/headers -IGen test.cpp -o ecs-test
./ecs-test
```

For a Visual Studio developer prompt, use the same generation command followed by

```bat
cl /nologo /std:c++20 /EHsc /I../../../Distribution/opcpp/headers /IGen test.cpp /Fe:ecs-test.exe
ecs-test.exe
```

The [fixture](../Test/Suite/ECS/types.oh) and [test program](../Test/Suite/ECS/test.cpp)
exercise a bubble that freezes, thaws and moves between archetypes. The full
`run_tests.ps1 -RequireCppCompile` suite also builds the tracing variant and
checks generation errors.

For update timings, run the [ECS benchmark suite](../Test/Suite/ECS/Benchmark/README.md).
Its [measurements](../Test/Suite/ECS/Benchmark/RESULTS.md) compare object arrays,
flat component columns, handwritten loops over the actual ECS chunks and
generated systems for particle and bubble populations. See the
[1.5.0 preview tables](../../benchmarks.md#game-updates) for MSVC 2026,
GCC and Clang. The [cross-library guide](../Test/Suite/ECS/Benchmark/PEERS.md)
shows the movement rule in opC++, EnTT and Flecs and explains how to
compare the same work.

## Instantiate a population

```cpp
namespace ecs = opcpp::ecs;
ecs::World world;
auto bubbles = world.archetype<Bubble>();
auto frozen = world.archetype<FrozenBubble>();
bubbles.reserve(10000);

Bubble defaults{};
defaults.velocity.x = 8;
auto e = bubbles.create(defaults);
world.run<Movement>(0.25f);         // e.position.x == 2

e.add<Frozen>().hits = 1;          // same entity, now in frozen
world.run<Movement>(0.25f);         // still 2
frozen[e].ice.hits = 0;
frozen.run<Movement>(0.25f);        // now 4
e.remove<Frozen>();                 // back in bubbles
auto& p = e.get<Position>();

bubbles.create_many(100, defaults);
bubbles.each([](ecs::Entity id, auto row) {
    row.velocity.y = 1;
});
```

- The world owns the storage. Keep an archetype handle to avoid resolving its
  layout on each spawn. `world.spawn(prototype)` is the single-entity shortcut.
- `create()` value-initializes a recipe. `create(value)` takes a copy or a moved
  value and moves its components into separate columns. The world retains no
  enclosing recipe object. Keep persistent behavior and invariants in components.
- `world.run<S>(args...)` visits all matching tables. `population.run<S>(args...)`
  visits exactly that table and rejects missing requirements. Both return the
  number of rows visited, including rows that returned early.
- Each update gets a temporary bound system. Arguments are reused as lvalues.
  If `update(args...)` is unavailable, the runtime tries `update(ecs::Entity, args...)`.
  This lets a system collect handles for changes after the pass.
- `world.archetype<T>()` creates or finds a table by component set. Equivalent
  recipes share storage regardless of declaration order. A base recipe's handle
  only covers its own set. Systems can match both base and derived sets.

## Where a bubble lives in memory

`Bubble` describes what to put in a row. After spawning A, B and C, the
world owns three arrays in this example. Each column has its own allocation
per chunk. Values with the same index belong to the same entity.

```text
                   row 0        row 1        row 2
Entity IDs           A            B            C
Position[]         (1, 2)       (3, 4)       (5, 6)
Velocity[]         (7, 8)       (9, 0)       (1, 1)
```

Movement binds the column pointers once per chunk and updates positions
in place. A frame does not copy the population into the ECS and back.
An original C++ value supplied by the caller remains independent.

Adding `Frozen` to B moves its position and velocity into the table with
a third component column. The old table fills the gap with C. The world
updates the row locations for B and C. Both entity handles keep their
identities. Removing a component also moves the row. Destroying B changes
its slot generation so that old handles fail even after the slot is reused.

On the x64 Windows [proxy example](../Test/Suite/ECS/Proxy/proxy.oh),
`Position` and `Velocity` are 8 bytes each. An 8-byte row ID brings that
to 24 bytes of column storage per bubble, or 682 rows per default 16 KiB
chunk budget. A separate slot holds a table pointer, row and generation
(24 bytes on this build). That is **48 bytes per live bubble** before
spare capacity, allocator overhead, shared table data and any handles the
application keeps. Each stored `Entity` or `proxy<Bubble>` is another 24
bytes. No proxy is allocated automatically. For a tiny example like this,
a plain contiguous array of 16-byte bubbles uses less memory. Column storage
lets a system stream just the components it needs across many shapes.

## Use object-style access with ecs2.doh

Use `features/ecs2.doh` to pin this example. It works with or without the flow layer. From
[Test/Suite/ECS/Proxy](../Test/Suite/ECS/Proxy), run

```sh
opcplusplus -d ../../../../Distribution/opcpp/dialects -doh opc++directdialect.doh,features/ecs2.doh -oh proxy.oh -gd Gen -globmode -force
c++ -std=c++20 -I../../../../Distribution/opcpp/headers -IGen proxy.cpp -o proxy-test
./proxy-test
```

The example's `Bubble` defines an inline `Move(float dt)` method that
updates both coordinates. The generated proxy runs that same body with
references to the live columns.

```cpp
namespace ecs = opcpp::ecs;
ecs::World world;
auto e = world.spawn(demo::Bubble{});
ecs::proxy<demo::Bubble> bubble(e);
ecs::proxy<demo::FrozenBubble> frozen(e);

bubble->velocity.y = 4;
bubble->Move(0.5f);              // Position.y is now 2 in the world.
e.add<demo::Frozen>().hits = 1;
if (frozen) frozen->Hit();       // Both proxies now match the same entity.
e.remove<demo::Frozen>();       // Only the base proxy still matches.
{
    auto row = bubble.borrow();  // Resolve once for several operations.
    row->Move(1);
    row->position.x = 0;
}
e.destroy();                    // Both proxies now test false.
```

- `proxy<T>` holds one non-owning entity handle. Keep the world alive. Each
  `->` checks the generation and finds the current recipe columns by type
  and role. Any matching layout works, including reordered fields or extra
  components. This is a structural match. It does not check a class ID.
  An invalid proxy tests false and dereferencing it throws `std::logic_error`.
- A borrow lasts to the end of the full expression or until the named
  `borrow()` result leaves scope. Other proxies can be followed during a
  borrow. Structural edits and starting another run on that world throw.
  Never retain the temporary view, its `this` pointer or a reference obtained
  from it across a structural edit. A const handle can still modify the row.
- Generation covers public, explicitly `inline`, ordinary instance methods on
  Direct `opstruct` recipes, including inherited methods and const overloads.
  Use simple bodies that work with the reflected fields. Pass all arguments.
  Default arguments, private helpers, native state, static locals shared with
  the original method, virtual dispatch and a stable `T*` are outside this
  prototype. Use the actor bridge below for existing polymorphic objects.
- Use proxies for occasional callbacks and links between entities. For a
  whole population use a system to avoid repeating the slot and column
  lookups. Following a proxy to another row is an external effect. Keep
  those calls out of `run_disjoint`. A proxy is a live world reference,
  unsuitable as a persistent save-game ID.

## Repeated component types

A unique component matches by C++ type. If a recipe contains multiple instances
of the same type, their field names distinguish them. Repeated bindings in a
system require corresponding named columns. A single anonymous column cannot
satisfy two roles. For example, `position` and `velocity` below refer to distinct
arrays even though both are floats.

```cpp
opstruct Particle { float velocity; float age; float position; };

system opstruct Drift
{
    float& position;
    const float& velocity;
    inline void update(float dt) { position += velocity * dt; }
};
```

Access these fields through `particles[e].position` and `particles[e].velocity`.
`e.get<float>()` and `e.remove<float>()` reject ambiguous types.
Use distinct component types when a role must be independent of field spelling.

## Compile-time inspection

```cpp
constexpr auto inputs = ecs::analyze<Movement>();
static_assert(inputs[0].is<Position>() && inputs[0].writable);
static_assert(inputs[2].optional && !inputs[2].writable);
static_assert(ecs::conflicts<Movement, Movement>());
```

`analyze` and `conflicts` inspect declared bindings. Two systems conflict if
they share a component type and at least one binding allows writes. This
conservatively includes optional bindings, repeated roles and branches that
might never execute. Shared arguments, globals, aliases, handles and callbacks
can introduce additional dependencies. These checks alone cannot prove
thread safety.

Define `OPCPP_ECS_TRACE` consistently across the translation units of a target
to generate a second copy of each `.oh` `update` body using mock operands.
Add `-DOPCPP_ECS_TRACE` or `/DOPCPP_ECS_TRACE` to the compile command.

```cpp
constexpr auto usage = ecs::trace<Drift>(0.25f);
static_assert(usage[0].reads == 1 && usage[0].writes == 1);
static_assert(usage[1].reads == 1 && usage[1].writes == 0);
```

This experimental probe counts scalar or whole-component copies, assignments
and basic arithmetic. Use it for simple straight-line bodies. The mock lacks
member access, pointer operations, comparisons and conversion to bool. An
unsupported probe instantiation can fail to compile. A branch on a supplied
constant argument describes only that input. Observations never weaken the
declared access set. The original C++ update supports normal branches and loops
with tracing off or on.

## Generate a flow description from ordinary C++

Add [features/ecs_flow.doh](../Distribution/opcpp/dialects/features/ecs_flow.doh)
after `features/ecs.doh`. Use the generator and headers from the same revision
with `function_body_flow` support. No extra system or field modifiers are needed.
From [Test/Suite/ECS/Flow](../Test/Suite/ECS/Flow), run

```sh
opcplusplus -d ../../../../Distribution/opcpp/dialects -doh opc++directdialect.doh,features/ecs.doh,features/ecs_flow.doh -oh generated.oh -gd Gen -globmode -force
c++ -std=c++20 -I../../../../Distribution/opcpp/headers -IGen generated.cpp -o flow-test
./flow-test
```

The [example](../Test/Suite/ECS/Flow/generated.oh) includes this system.

```cpp
system opstruct Advance
{
    Stats& stats;
    const Freeze* ice;

    inline void update(int points)
    {
        if (ice && ice->turns > 0) return;
        stats.score += points;
    }
};
```

By default opC++ keeps the update intact and generates a separate `opcpp_ecs_describe`
method. The C++ compiler evaluates that method at compile time. Here the
short-circuit check guards the dereference of `ice`, and the non-returning
path reads and writes `stats`.

The [flow parser](../Src/FunctionBodyFlow.cpp) lives in `opcpp::flow`. It
recognizes simple component reads and assignments, arithmetic, comparisons,
presence tests, short-circuit conditions, `if`/`else`, conditional values,
returns, component ranges, and simple counted loops such as
`for (int i = 0; i < 5; ++i)` with `break` and `continue`. It tracks effects
per binding. It cannot resolve overloaded operators or prove that arbitrary
C++ and referenced objects obey the aliasing contract.

### Dereferences and indexing

For a guarded update such as `if (cursor) bag.values[cursor->index] += 1;`,
the generated description uses `flow.Present("cursor")` to establish the
guard. On the guarded path, `flow.Access("cursor")` records a dereference,
`flow.Read("cursor")` records the index input, and `flow.Index("bag")` and
`flow.Update("bag")` record the indexed read and write. Use the same calls
in a manual description. The report exposes `dereferenced` and `indexed`
on each field alongside `read`, `written` and `tested`.

Strict analysis rejects an unguarded optional binding. Flow does not
prove index bounds or pointer lifetimes. An indexed binding could refer to
shared storage, so `report.local()` returns false even when all effects
were recognized. Use `world.run` for such a system.

To check actual accesses at runtime, add
[`features/safety.doh`](DialectFeatures.md#add-automatic-access-checks-to-oh-methods).
Flow still analyzes the original body. Dialects that copy methods into
proxies can test `is function_body_emitted();` and request
`mapping(function_body_emitted)` to include enabled runtime checks.
`function_body` continues to return the original source.

### When analysis encounters unknown effects

The example deliberately calls `external_points()` in `Callback::update`.
Expect one warning at the call in the original `.oh` file.

```text
generated.oh(66) : warning OPCPP1001: Callback::update - unknown effects of call to 'external_points'. Treating the body as external. Use a manual flow description if its effects are known.
```

An unknown call, unsupported loop or unresolved access makes the **whole**
description external. Partial effects are discarded. Ordinary `run` still
executes the original body. `run_disjoint` rejects the system. A manual
`describe` takes precedence and suppresses the automatic warning.
`-silent` suppresses the message while preserving the report.

Use a compile-time check on any system that must stay analyzable.

```cpp
constexpr auto report = opcpp::ecs::analyze_flow<Advance>();
static_assert(report.fallback_reason.empty(), "Advance needs an explicit flow description");
```

An intentional `flow.External()` sets `external` and leaves `fallback_reason`
empty. To require a fully local system, check `report.local()` instead.

For dialect authors, `is function_body_flow();` only checks availability.
Request `mapping(function_body_flow)` to emit the flow operations into a
context with a `flow` parameter. A value-matching regular expression also
requests the transform. The compiler caches it per definition. Plain XML
and notation output do not trigger it, and `function_body` still provides
the original C++.

## Describe branches and loops by hand

The [flow header](../Distribution/opcpp/headers/opcpp/ecs/flow.hpp) is included
by `<opcpp/ecs.hpp>`. Put a hand-authored `describe` method next to the actual
update. The [regression systems](../Test/Suite/ECS/types.oh) show examples.
This option works with the base ECS layer alone.

```cpp
system opstruct Movement
{
    Position& position;
    const Velocity& velocity;
    const Frozen* ice;

    static constexpr void describe(auto& flow)
    {
        flow.If(flow.And(flow.Present("ice"), [&]{ return flow.Test("ice"); }),
                [&]{ flow.Return(); });
        flow.Read("velocity");
        flow.Update("position");
    }

    inline void update(float dt)
    {
        if (ice && ice->hits > 0) return;
        position.x += velocity.x * dt;
        position.y += velocity.y * dt;
    }
};
```

```cpp
constexpr auto effects = opcpp::ecs::analyze_flow<Movement>();
static_assert(effects.local() && effects.returns && effects.falls_through);
static_assert(effects.fields[0].written && effects.fields[2].tested);
```

The analyzer runs at compile time and reports **possible** effects on named
bindings. It never narrows the declared access set. The ordinary C++ update
is the only body executed per entity. The optional scalar trace above is
independent.

- `Read`, `Write` and `Update` record a read, write or both. `Present` checks
  an optional binding without dereferencing it. `Test` reads the binding and
  treats either outcome as possible. Use `External()` for access through
  handles, callbacks, globals, shared arguments or unknown code.
- `If(test, thenFn, elseFn)` takes an optional else branch. A condition can
  be a compile-time boolean, symbolic test or lambda returning a test.
  Use `Not`, `And` and `Or` with a lazy right-hand lambda for short circuiting.
  At a join, a binding is known present only if every surviving path agrees.
  `Return()` terminates the current path, including inside nested loops.
- `For(count, fn)` walks a known compile-time trip count, passing the index.
  `ForEach("links", fn)` models a possibly empty range in one symbolic
  iteration. Describe value-dependent choices with `Test`. This model tracks
  immutable binding presence and possible effects, not iteration counts,
  values carried between iterations or individual members.
- `Continue()` transfers the current path to the next iteration of the
  innermost loop. `Break()` transfers it to that loop's exit. Later flow
  operations on a terminated path have no effect. These methods affect
  analysis state only. Keep analysis lambdas free of ordinary side effects.

```cpp
flow.ForEach("links", [&] {
    flow.If(flow.Test("links"), [&]{ flow.Continue(); });
    flow.If(flow.Test("links"), [&]{ flow.Break(); });
    flow.If(flow.Test("links"), [&]{ flow.Return(); });
    flow.Update("position");
});
```

The tests define `OPCPP_ECS_REQUIRE_FLOW` so even ordinary runs must describe
every bound system. An unknown name, an unguarded optional access, a write
to a const binding or a jump outside a loop fails constant evaluation.
`inspect_flow<S>()` exposes error flags for negative tests. Define header
configuration macros consistently across translation units.

## Opt in to disjoint columns

```cpp
world.run_disjoint<Movement>(1.f / 60.f);
bubbles.run_disjoint<Movement>(1.f / 60.f);
```

A disjoint call requires a valid local description and a `void update` taking
zero or more arithmetic values by value with the exact supplied types.
Every bound column must be distinct. Missing optional columns remain null.
The query cache checks distinctness once per table. The inner loop passes one
restricted pointer per column to the compiler on MSVC, Clang and GCC.

**Caller contract** — access modified elements only through the supplied
bindings or references derived from them during that chunk's execution.
A captured pointer, entity lookup, global, callback or another view can
violate this even when the columns have separate allocations. Neither description style
can verify what arbitrary C++ actually does. Violating the
contract can produce incorrect optimized code. Use `run` for uncertain or
external effects. Ordinary and fused runs keep their original alias rules.
Disjoint execution provides no guarantee of parallel safety or SIMD.

See [alias measurements](../Test/Suite/ECS/Benchmark/ALIAS.md) for the
control build and observed speedups.

## Use handles for persistent links

An `opcpp::ecs::ref<T>` holds an entity and resolves it each time. The world
must outlive all its handles. For a unique component, `get()` returns its
current address or null if the entity is dead, the component is absent, or
the type has multiple named roles. Dereferencing an unresolved handle throws.
After re-adding a component to the same live entity, the handle sees the new
component. After destruction, reusing its slot never revives the old handle.

```cpp
namespace ecs = opcpp::ecs;
ecs::World world;
auto entity = world.spawn(Bubble{});
ecs::ref<Position> position(entity);
position->x = 4;
entity.add<Frozen>();      // the old row can move
position->y = 6;           // resolves the new row
entity.destroy();
assert(!position);
```

For an existing `opclass`, keep the real object alive and attach a non-owning
`ecs::ActorLink` to its entity. A separate `ecs::ClassId` column supports
dense inheritance tests. [graph.oh](../Test/Suite/ECS/Benchmark/graph.oh)
shows the complete collision callback and two query systems.

```cpp
ActorRow row{};
row.link.actor = actor;
row.kind = ecs::ClassId(actor);
auto entity = world.spawn(row);
ecs::ref<LegacyActor> other(entity);
using opcpp::casting::class_cast;
if (LegacyBubble* bubble = class_cast<LegacyBubble>(other))
    bubble->Banish();
```

- `ref<LegacyActor>` resolves the current link and uses Direct's checked cast.
  The unqualified call finds the handle overload by argument-dependent lookup.
  Returned pointers are temporary borrows. An ECS row cannot serve as a
  polymorphic object. An opstruct recipe's fields remain separate columns.
- For bulk queries, `kind.is<LegacyBubble>()` includes derived classes.
  `kind.try_cast<LegacyFrozen>(link.actor)` filters first and checks the
  live actor before returning a pointer. Update the ID and link together on
  replacement. A stale ID can hide a match. Unlink or destroy the entity
  **before** freeing its actor. Generation checks cannot detect an external
  owner deleting an object behind a live link.
- These are process-local values. Keep handles, registry IDs and raw links
  out of archives. Persist stable game IDs and rebuild bindings on load.
  The bridge supplies neither ownership nor a replacement for game-specific
  reference tracking. Keep one authoritative copy of each mutable field.

### Class ID columns

Set `OPCPP_ECS_CLASS_ID_BITS` when many entities cache a class ID.
A million populated entries use 4 MB by default, 2 MB at 16 bits or
1 MB at 8 bits, excluding unused chunk capacity and other columns.
An ordinary struct containing a pointer and an ID can still occupy
16 bytes on x64 because its array stride must preserve pointer alignment.

| C++ definition | Bytes per ID on x64 | IDs accepted |
| --- | ---: | --- |
| Unset or `32` | 4 | Nonnegative registry IDs |
| `16` | 2 | 0 through 65,534 |
| `8` | 1 | 0 through 254 |

```cmake
target_compile_definitions(game PUBLIC OPCPP_ECS_CLASS_ID_BITS=16)
```

The limit applies to the actual registry ID, even if a query uses only two
classes. The all-ones value represents an empty entry. Building a narrow
`ClassId` from an actor whose ID exceeds the limit throws
`std::overflow_error`. Empty entries match no class. The choice affects
the cached column only. The registry, live casts and entity generations
keep their usual widths.

Regenerate after upgrading the dialects, use one width across all targets
that exchange these types and rebuild them together. This setting works
independently of [small registration tables](DialectFeatures.md#shrink-the-registration-tables).

## Combine row-local systems

```cpp
world.run_fused<Simulate, Shade>(frame);
world.run_fused<Remember, Thaw, Lift, Morph, FloatBubble, Publish>(frame);
world.run<Pull>(frame);  // all neighbor samples are now available
```

Each call performs one row walk in template argument order, with each system's
own required and optional bindings. A missing requirement skips that system
only. Every system receives the same arguments. The return value counts update
calls. A fused walk can change the order of visible effects between rows.
Only opt in when the work is row-local or independent, such as writing a
unique snapshot slot per entity. The access declarations cannot prove this
for arbitrary C++ calls or aliases. Keep cross-row reads behind a separate pass.

The [graph and fusion experiments](../Test/Suite/ECS/Benchmark/EXPERIMENTS.md)
show the performance tradeoffs and the explicit four-worker example.

## Storage and lifetime rules

- Each chunk defaults to 16 KiB of combined component and entity-index data.
  Use `ecs::World world(64 * 1024)` to change the byte budget for a world.
  Zero is rejected. A row larger than the budget gets a chunk to itself.
  Columns have separate aligned allocations. Cached queries resolve the column
  order once per table and discover newly created tables on the next run.
- Components require nonthrowing move construction and destruction. Migration
  constructs the added component first, moves existing ones and fills the gap
  from the last live row. Constructors and destructors run for nontrivial types.
  Row order can change. Reserved chunks remain available until world destruction.
- Entity handles carry a generation. Destroying an entity invalidates its old
  handles even if the slot is reused. Keep the world alive longer than all its
  handles. Reacquire references and views after structural changes.
- Structural edits and nested runs during iteration throw `std::logic_error`.
  Collect handles during `update`, then add, remove or destroy after the run.
  The [Gather example](../Test/Suite/ECS/types.oh) demonstrates this pattern.
- The prototype targets ordinary public aggregate systems and Direct opstruct
  recipes. Recipes skip native and static members, include transient fields,
  and reject reflected references and bitfields. Use mutable value columns.
  System instances are excluded from Direct factory construction and serialization.
- Each world is single-threaded. The prototype has no automatic parallel scheduler,
  graph remapping, world serialization or general control-flow analysis.
