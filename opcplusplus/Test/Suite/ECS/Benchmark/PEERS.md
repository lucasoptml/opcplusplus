# Comparing opC++, EnTT and Flecs

The optional [comparison runner](benchmark.py) measures **single-threaded
updates of an existing population**. The [implementations](peers.cpp) run
in one process and share [component declarations](workloads.oh),
[initial values](benchmark_data.hpp), [simulation math](kernels.hpp) and
a scalar-by-scalar correctness check. Neither third-party library is a
dependency of opC++ or its normal test suite.

## What the author writes

The same motion rule fits several APIs. In opC++ a named system puts the
query and the names used by the calculation in one place.

```cpp
system opstruct Move
{
    Position& p;
    const Velocity& v;
    inline void update(const Frame& f) { sim::move(p, v, f.dt); }
};

// Each frame
world.run<Move>(frame);
```

In EnTT a view is a short way to perform a local update. A fully owning
group maintains a common order for the components it owns. The runner
measures the two in separate registries so constructing the group cannot
reorder the view's input.

```cpp
auto view = registry.view<Position, const Velocity>();
// Each frame
view.each([&](Position& p, const Velocity& v) { sim::move(p, v, frame.dt); });
```

In Flecs a reusable query separates setup from execution. The test requests
a cache explicitly.

```cpp
auto query = world.query_builder<Position, const Velocity>().cached().build();
// Each frame
query.each([&](Position& p, const Velocity& v) { sim::move(p, v, frame.dt); });
```

A local lambda can be the shortest choice. A named opC++ system pays off
when the same behavior applies to several recipes or changes over time.
For example, adding optional ice takes one pointer declaration and one
guard, with no change to the call site. See [three ways to move a
bubble](../../../../Documentation/ECS.md#three-ways-to-move-a-bubble).

## Workloads

| Case | Population | Timed work per frame |
| --- | --- | --- |
| `move` | All movers | Update three position coordinates from velocity. |
| `wide` | All particles | Same update, with life, forces and sprite data left untouched. |
| `sparks` | All particles | Integrate acceleration and drag, bounce, age, respawn and shade in one pass. |
| `mixed` | Alternating particles and movers | Run the spark query on particles only. Confirm the movers stayed unchanged. |

The comparison uses ordinary `world.run`, a stored EnTT view, an EnTT
group owning every queried component, and Flecs cached `query.each`.
Components use the same opC++-generated C++ value types in all four paths.
Only opC++ dispatches through the generated systems.

- Each trial restores the same seeded values by entity identity. Two
  untimed frames warm the queries before the timed frames.
- The timer covers dispatch and all matching entities. The four paths
  rotate through each timing position in blocks of four trials.
- After every sample the runner looks up each original entity and checks
  every component scalar, including untouched values, against the C++
  reference. A mismatch stops the run. Reordering rows is allowed.
- Creation, registration, group construction, allocation, component
  migration, validation, rendering and worker scheduling are outside the
  timer. These results cannot establish the cost of structural edits or
  the best storage policy for a different game.

## Run the comparison

Use separate checkouts of [EnTT v4.0.0](https://github.com/skypjack/entt/releases/tag/v4.0.0)
and [Flecs v4.2.0](https://github.com/SanderMertens/flecs/releases/tag/v4.2.0).
The runner reads EnTT's `single_include/entt/entt.hpp` and Flecs'
`distr/flecs.h` and `distr/flecs.c`. It does not download dependencies.
Use a C++20 compiler, a C compiler for Flecs and the matching opC++ SDK.

From this directory, use an x64 Visual Studio 2026 developer prompt.
Start with the small uneven population to check partial chunks.

```bat
python benchmark.py --mode peers --opcpp C:\sdk\bin\opcplusplus.exe --entt C:\src\entt --flecs C:\src\flecs --cxx cl --sizes 4099 --trials 4 --frames 3
python benchmark.py --mode peers --opcpp C:\sdk\bin\opcplusplus.exe --entt C:\src\entt --flecs C:\src\flecs --cxx cl --cpu 2 --csv peers-msvc.csv
```

On Linux use the corresponding paths and toolchain. For Clang, replace
`--cxx g++ --cc gcc` with `--cxx clang++ --cc clang`.

```sh
python3 benchmark.py --mode peers --opcpp /path/to/opcplusplus --entt /path/to/entt --flecs /path/to/flecs --cxx g++ --cc gcc --cpu 2 --csv peers-gcc.csv
```

Choose an available logical CPU or omit `--cpu`. The default sweep runs
65,536 and 1,048,576 entities, eight trials per case. The larger test holds
four populations plus initial and reference data at once. Reduce `--sizes`
on memory-constrained machines. The console reports median **ms per whole
frame**. CSV columns ending in `_ns` contain the per-trial mean **ns per
whole frame**. In `mixed`, only half the population matches, rounded up.

## Engine comparisons

For Unity, a useful follow-up is a standalone player using
[Entities and IJobEntity](https://docs.unity3d.com/Packages/com.unity.entities@1.3/manual/iterating-data-ijobentity.html)
with Burst enabled. Use the same seeded inputs, fixed step and validation.
First measure one synchronous job after warm-up. Report a parallel job
separately, including scheduling and completion. Keep the editor, GameObject
callbacks and rendering out of the single-thread comparison.

For Godot, define the question first. One node per actor with a script
callback measures scene and scripting overhead. A single native extension
loop over packed arrays measures a data layout. Godot also offers
[lower-level servers](https://docs.godotengine.org/en/stable/tutorials/performance/using_servers.html)
for large populations. A useful engine study would report these paths
separately and specify which subsystems are enabled. None is a direct
substitute for an EnTT or Flecs query.
