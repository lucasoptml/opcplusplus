# Class IDs, entity handles and graph updates

Use an entity handle for a durable reference. Use columns to select rows in
bulk. For algorithms that revisit links, resolve the topology into dense indices
once and reuse that representation while it is valid.

These tests use the existing opC++ 0.11 generator, Direct and `features/ecs1.doh`.
The [collision example](graph.oh) keeps real opclasses, methods and inheritance.
The ground truth in [graph.cpp](graph.cpp) checks the exact selected actors,
per-actor callback counts, every match-three flag, and the final value of every
vertex. The board and actors are synthetic. There are no changes to Beakiez,
opEngine or a native compiler.

## Reproduce

From this directory in an x64 Visual Studio developer prompt, substitute your
opC++ executable. Linux also works with `python3`, `--cxx clang++` or
`--cxx g++`. The [runner](benchmark.py) builds into a temporary directory.
Use a CPU index available on your machine for the single-threaded sweep.
The graph mode uses multiple workers and rejects single-CPU pinning.

```sh
python benchmark.py --opcpp path/to/opcplusplus.exe --mode graph --sizes 4099 --frames 96 --csv graph-small.csv
python benchmark.py --opcpp path/to/opcplusplus.exe --mode graph --sizes 65536 --frames 24 --csv graph-medium.csv
python benchmark.py --opcpp path/to/opcplusplus.exe --mode graph --sizes 1048576 --frames 4 --csv graph-large.csv
python benchmark.py --opcpp path/to/opcplusplus.exe --mode tune --cpu 2 --sizes 65536 --frames 32 --csv tune-medium.csv
python benchmark.py --opcpp path/to/opcplusplus.exe --mode tune --cpu 2 --sizes 1048576 --frames 5 --csv tune-large.csv
```

Measurements below use Windows x64, an i7-12700KF and MSVC 19.41 with
`/O2 /fp:precise`. Times are **median milliseconds per full step** on one
workstation. Graph tests rotate three or four paths over 12 trials with one
warm-up step. Tune tests use eight trials and two warm-up steps. Setup values
are single observations. CSV times are nanoseconds. No timing thresholds
determine correctness.

## Actor selection and callbacks

Use a shuffled pointer sequence over stable object pools. Half the actors
are bubbles including derived classes. One in 32 is frozen. All paths see
the same order. ID capture, spawning, shuffling and correctness checks
are outside the clock. The real `class_cast` already uses a virtual ID lookup
and an inheritance range. The dense ID path caches the integer per row.

| Work per step | 4,099 | 65,536 | 1,048,576 |
|---|---:|---:|---:|
| Count bubbles by casting each actor pointer | 0.0211 | 0.4145 | 12.1374 |
| Count bubbles in a flat array of IDs | 0.0033 | 0.2121 | 3.5076 |
| Count bubbles in an ECS ID column | 0.0039 | 0.2309 | 3.6917 |
| Call Banish on frozen actors via pointers | 0.0206 | 0.4066 | 12.9567 |
| Resolve a base handle and cast on every row | 0.0782 | 1.4378 | 48.5149 |
| Resolve a typed frozen handle on every row | 0.0672 | 1.2638 | 46.1920 |
| Filter by ECS ID, recheck live actor and call | 0.0032 | 0.0525 | 1.3163 |

At a million rows, the rare callback was about 9.8 times faster with the
ID filter than scanning pointers. The cost depends on hit rate, object order,
branch predictability and method cost. The counting and callback loops have
different predicates and different machine code. Compare paths within each
task. Full handle resolution includes a slot check, component lookup and a
checked cast. Using the base handle first adds a second cast.

The [handle contract](../../../../Documentation/ECS.md#use-handles-for-persistent-links)
matters during conversion. An actor link is non-owning. The entity generation
guards slot reuse and migration. It cannot detect that an unrelated owner has
freed a linked actor. Rebind the link and its cached ID together.

## Two different uses of color

A finite triangular lattice gives each vertex up to six reciprocal neighbors.
Six seeded gameplay colors drive an iterative flood fill. Each step marks
all members of same-color connected groups of size at least three. A separate
union-find pass provides the expected mask. This measures a full-board scan.
Actual collision-driven popping, changes to edges, ice, wildcard rules and
effects remain outside this workload.

| Connected groups | 4,099 | 65,536 | 1,048,576 |
|---|---:|---:|---:|
| Direct indexed cells | 0.0443 | 1.1580 | 21.2504 |
| Resolve a cell handle at each lookup | 0.1697 | 3.2144 | 57.8226 |
| Publish a dense copy every step, then scan | 0.0477 | 1.2643 | 27.4618 |

Even paying for a full snapshot every step was cheaper than repeatedly
resolving a handle at each edge. Stable topology could reuse a dense graph
and update just the changed colors. That incremental approach is unmeasured.

For scheduling, greedy **vertex coloring** creates four independent waves
on each test board. The test checks each vertex appears once and every edge
crosses waves. Each update reads neighbors and writes only its own integer
value. All paths run the same wave order, which matters for in-place updates.
Vertices in the same wave can share a read-only neighbor. This schedule would
be insufficient for a kernel that also writes its neighbors.

| In-place neighbor relaxation | 4,099 | 65,536 | 1,048,576 |
|---|---:|---:|---:|
| Handwritten indexed wave order | 0.0104 | 0.1766 | 6.4557 |
| Handwritten records packed by wave | 0.0080 | 0.1183 | 3.0117 |
| ECS, one thread | 0.0119 | 0.1784 | 3.9443 |
| ECS, four threads including barriers | 0.0092 | 0.0778 | 1.8230 |
| One-time coloring | 0.0511 | 0.6905 | 8.5680 |
| One-time ECS packing | 0.1783 | 2.5875 | 50.7916 |

The main thread and three persistent workers use separate worlds for each
wave and shard. A barrier separates waves. The one-thread ECS path uses the
same shards. Worker creation, coloring and packing are outside step times.
At a million vertices the four-thread path took about 46% of the one-thread
ECS time. The strongest serial comparison used packed records. A parallel
handwritten solver could also benefit from this schedule. For a small board,
the serial packed loop won. Building this schedule for a single update would
cost much more than the update itself.

## Chunk size and fusion

`--mode tune` runs [the same systems](workloads.oh) on the same chunks in
each comparison. **Chunks** is handwritten column code, **split** runs the
declared systems separately, **composed** uses `world.run_fused<...>()` and
**manual** uses a hand-combined system. Wide movement only has one pass.
Bubbles span five archetypes. Linked bubbles publish positions and colors
before a separate neighbor pass. All variants reset inputs and compare every
reflected scalar with the object reference after timing.

### 1,048,576 rows

| KiB | Workload | Chunks | Split | Composed | Manual |
|---:|---|---:|---:|---:|---:|
| 4 | wide | 3.1093 | 4.6568 | — | — |
| 4 | particles | 12.5255 | 15.0304 | 10.7121 | 10.4560 |
| 4 | bubbles | 16.4808 | 19.5952 | 16.6337 | 15.7341 |
| 4 | linked | 40.9525 | 42.7744 | 35.8640 | 34.8934 |
| 16 | wide | 2.3989 | 2.8886 | — | — |
| 16 | particles | 9.7422 | 11.0590 | 8.7164 | 8.8532 |
| 16 | bubbles | 13.4078 | 14.3609 | 14.0985 | 13.6921 |
| 16 | linked | 31.3243 | 32.7954 | 29.6863 | 29.0476 |
| 64 | wide | 1.5645 | 1.5202 | — | — |
| 64 | particles | 7.6989 | 7.9212 | 7.2196 | 6.9046 |
| 64 | bubbles | 12.4014 | 12.7313 | 13.1429 | 12.9918 |
| 64 | linked | 30.1157 | 30.4208 | 29.8592 | 28.2785 |
| 256 | wide | 1.4842 | 1.6137 | — | — |
| 256 | particles | 7.6223 | 7.9183 | 7.1420 | 6.9289 |
| 256 | bubbles | 12.6189 | 12.8165 | 13.7580 | 13.6088 |
| 256 | linked | 29.7973 | 29.3979 | 28.0975 | 28.2981 |

### 65,536 rows

| KiB | Workload | Chunks | Split | Composed | Manual |
|---:|---|---:|---:|---:|---:|
| 4 | wide | 0.0861 | 0.1066 | — | — |
| 4 | particles | 0.3527 | 0.4449 | 0.3842 | 0.3824 |
| 4 | bubbles | 0.6259 | 0.6851 | 0.8017 | 0.7860 |
| 4 | linked | 1.1605 | 1.1851 | 1.3148 | 1.2334 |
| 16 | wide | 0.0654 | 0.0648 | — | — |
| 16 | particles | 0.3386 | 0.3677 | 0.3506 | 0.3460 |
| 16 | bubbles | 0.5605 | 0.6001 | 0.7469 | 0.7397 |
| 16 | linked | 1.0921 | 1.0886 | 1.2442 | 1.2289 |
| 64 | wide | 0.0570 | 0.0499 | — | — |
| 64 | particles | 0.3273 | 0.3414 | 0.3294 | 0.3141 |
| 64 | bubbles | 0.5559 | 0.5772 | 0.7108 | 0.7076 |
| 64 | linked | 1.0621 | 1.0516 | 1.2355 | 1.1863 |
| 256 | wide | 0.0634 | 0.0504 | — | — |
| 256 | particles | 0.3226 | 0.3423 | 0.3368 | 0.3285 |
| 256 | bubbles | 0.5680 | 0.6041 | 0.7463 | 0.7442 |
| 256 | linked | 1.0608 | 1.0406 | 1.2119 | 1.1700 |

For a million rows, increasing the chunk budget from 16 to 64 KiB cut the
wide movement median from 2.89 to 1.52 ms. Composing the particle passes
at 16 KiB reduced 11.06 to 8.72 ms. The same transformation made the smaller
bubble scene slower at every chunk size. The existing 16 KiB default stays
in place. Try 64 KiB for large populations and measure each fusion choice.
The sweep is in fixed size order, so small differences between sizes may
reflect changes in machine load.

## A migration experiment to try next

Start with a real collision callback and a timer system. Give each live actor
one entity, maintain its link on spawn and destruction, and retain a typed
handle at the call site. Move the timers to a component with a single writer.
Use ordinary methods for exceptional effects. Compare replayed event order,
timer values, popped groups and entity lifetime against the existing game.
Only after that test should the dialect automate more of the conversion.
Arbitrary C++ object addresses, virtual dispatch, pointer escapes and
side effects are still visible to existing game code.
