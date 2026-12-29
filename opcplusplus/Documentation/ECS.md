# Archetype ECS prototype

Add [features/ecs.doh](../Distribution/opcpp/dialects/features/ecs.doh) after Direct.
The only new modifier is `system`. The prototype uses C++20 and the header
[opcpp/ecs.hpp](../Distribution/opcpp/headers/opcpp/ecs.hpp). It works with the
0.11 generator and has no external ECS dependency. The existing SoA containers
are independent.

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
generated systems for particle and bubble populations.

## Describe the data once

Each reflected instance field of a recipe becomes one component column. A
component can contain its own nested data. Only the recipe's inheritance chain
is flattened. A normal record stays usable as an ordinary C++ value and as a
Direct archive object.

```cpp
opstruct Position { float x; float y; };
opstruct Velocity { float x; float y; };
opstruct Frozen   { int hits; };

opstruct Bubble
{
    Position position;
    Velocity velocity;
};

opstruct FrozenBubble : public Bubble
{
    Frozen ice;
};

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

`T&` requires a mutable component and `const T&` requires a read-only binding.
`T*` and `const T*` are optional and receive null for a missing column.
An optional pointer refers to the current row's component. Binding a reference
to a pointer-valued column is a different operation.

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

## Storage and lifetime rules

- Each chunk targets 16 KiB of combined component and entity-index data.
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
- Execution is single-threaded. The prototype has no automatic parallel scheduler,
  graph remapping, world serialization or general control-flow analysis.
