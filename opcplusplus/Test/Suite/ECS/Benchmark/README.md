# ECS update benchmarks

Compare a compact object loop, two handwritten column loops, and generated Direct ECS systems. The eight cases model per-frame CPU work. The bubble math is inspired by Beakiez's history timers, frozen bubbles, goo, wildcard colors and connections. These are deterministic synthetic scenes. They exclude Box2D, recursive game rules, rendering, spawning, migration, allocation and serialization.

[Measured results](RESULTS.md) cover two population sizes on MSVC, Clang and GCC.
The optional [EnTT and Flecs comparison](PEERS.md) uses `--mode peers`
to time the same component updates in four ECS paths. Only that mode
requires the two external source trees.

The [graph and fusion experiments](EXPERIMENTS.md) cover two optional modes.
`--mode graph` tests actor handles, inheritance, connected groups and parallel
vertex updates. `--mode tune` varies chunk capacity and composes existing systems
into one pass. [Alias measurements](ALIAS.md) cover `--mode alias`, which
compares the ordinary loop with the disjoint loop with and without compiler
alias qualifiers. The rest of this page describes the default `updates` mode.

## Run

Start in this directory with Python 3.9+ and an opC++ 1.5.0 compiler. Use an x64 Visual Studio developer prompt for MSVC.

```sh
python benchmark.py --opcpp path/to/opcplusplus.exe --cxx cl --csv timings.csv
python3 benchmark.py --opcpp path/to/opcplusplus --cxx clang++ --csv clang.csv
python3 benchmark.py --opcpp path/to/opcplusplus --cxx g++ --csv gcc.csv
```

By default each command tests 65,536 and 1,048,576 entities with eight trials per case. For a quick correctness check that includes partial chunks, add `--sizes 4099 --trials 4 --frames 3`. Use `--sizes 100000 500000 1000000` to change the sweep. Optional `--cpu 2` pins only the runner and its child to logical CPU 2 on Windows or Linux. Choose an allowed CPU on the machine. `--sdk` accepts a different directory containing `dialects` and `headers`. Use `--cxxflag=-march=native` for a separate native-target experiment.

The runner generates [workloads.oh](workloads.oh) with Direct and `features/ecs1.doh`, builds [benchmark.cpp](benchmark.cpp) in a temporary directory and prints timings. Large runs keep several copies of each population for validation. Allow roughly 500 MiB at a million entities. If you change compiler floating-point options, keep contraction and reassociation consistent across paths. A numerical mismatch fails the run.

## What is measured

All paths call the [same inline math](kernels.hpp) with the same seeded values and fixed 1/60 s step. Each frame includes system dispatch. Each row in the CSV contains four elapsed times in **nanoseconds per whole frame**, averaged over the timed frames of that trial.

| Path | Implementation | What it compares |
|---|---|---|
| Objects | One contiguous vector of records per concrete type. Ordinary C++ loops combine all local work, then perform any neighbor reads separately. | A strong non-ECS baseline without per-object heap allocation or virtual dispatch. |
| Flat | One contiguous array per component per archetype. Handwritten passes with direct array indexing. | Column processing without chunk boundaries. |
| Chunks | The same handwritten passes operating directly on the ECS world's own component arrays. | Cost of layout and chunk boundaries with column pointers cached ahead of timing. |
| Generated | Standard `world.run<System>(frame)` over those exact allocations. | Incremental effect of query dispatch, column binding, optional fields and compiler code generation. |

The chunk comparison captures pointers through public typed row views and checks every address against the current dense layout. It assumes rows remain stationary for the duration of the benchmark. Do not retain these pointers across structural edits in application code.

## Workload ladder

| Case | Archetypes | Generated passes | Per-frame work |
|---|---:|---:|---|
| `move` | 1 | 1 | Integrate 3D position and velocity in 24 bytes of mover components. |
| `wide` | 1 | 1 | Identical integration with 80 bytes of particle components. Life, forces and sprite fields stay cold. |
| `sparks` | 1 | 1 | Age and seeded respawn, drag and acceleration, floor bounce, spin, size, color and alpha in one loop. |
| `split` | 1 | 2 | Same particles, with shading in a separate pass. |
| `bubbles` | 5 | 5 | Update four history timers, thaw ice, apply goo forces, morph colors and move with an optional freeze check. |
| `fused` | 5 | 1 | Same behavior in a single system with optional ice, goo and wildcard columns. |
| `linked` | 5 | 7 | Add a snapshot of positions and colors, then two pseudo-random neighbor reads per sticky bubble for spring forces and color assists. |
| `joined` | 5 | 2 | Fuse local work and snapshot publication, then read neighbors only after all archetypes have published. |

Bubble populations split evenly (within one row) between base, sticky, frozen, goo and wildcard types. The latter three derive from sticky, so roughly 80% of bubbles follow links. Links can cross archetypes. Every path observes the same snapshot. The fused cases are authored explicitly. No automatic fusion or control-flow analysis is involved.

## Timing and checks

1. Populate the tables, allocate output arrays and capture handwritten views outside timing. Run the object reference over the entire simulated interval.
2. Restore identical initial state before each sample. Run two warm-up frames to populate query caches and touch the data. Time only the following frames using a monotonic clock, with a non-inlined boundary per frame.
3. After **every** timed sample, compare the value of every reflected scalar in every row with the reference. The checks stay active in optimized builds. Abort on any mismatch.
4. Rotate the four paths in a balanced Latin square so each runs in every slot and follows every other path equally often. Each case is measured separately. The order of the cases themselves is fixed.
5. Report the median time for each path. The ECS/chunks column is the median of per-trial generated-to-handwritten ratios with its interquartile range, so it can differ from dividing the two displayed medians. Values below one favor generated systems. Small differences inside the observed variability deserve a repeat run.

The normal runner uses C++20, MSVC `/O2 /fp:precise` or GCC/Clang `-O3 -ffp-contract=off`, and no explicit SIMD, no LTO and no timed worker threads. These benchmarks do not set performance pass/fail thresholds.
