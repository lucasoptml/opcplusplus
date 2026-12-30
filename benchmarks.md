# opC++ benchmarks

[Choosing a dialect](README.md#choose-a-dialect) · [Reflection](#reflection-and-linked-size) · [SoA](#aliasing-in-soa) · [ECS aliasing](#aliasing-in-ecs) · [Game updates](#game-updates) · [Archives](#archives-and-packages) · [Reproduce](#reproduce-the-measurements)

The choice depends on what the program spends time doing. Standard walked
the sample object fastest. Compact had the smallest code section. Direct
adds typed lookups and binary serialization. For game updates, how much
data a loop touches mattered more than the choice of pointer qualifier.

## Test conditions

The reflection, SoA and ECS runs below use the opC++ **1.5.0 preview**
with the Standard bitfield fix in `ea13286`. They ran on one Intel Core
i7-12700KF workstation, x64, targeting C++20. The timed processes requested
logical CPU 2 in their respective operating systems. WSL schedules virtual
CPUs. Compare implementations within each compiler before drawing conclusions
about toolchains.

| Toolchain | Host | Visitor build | ECS and SoA builds |
| --- | --- | --- | --- |
| **Visual Studio 2026, MSVC 19.52.37032** | Windows x64 | `/O2 /Gy /Gw /MD /DNDEBUG`, linker `/OPT:REF /OPT:ICF /INCREMENTAL:NO` | `/O2 /fp:precise`, plus `/arch:AVX2` for SoA |
| GCC 14.1.0 | Linux x64 under WSL | `-O2 -DNDEBUG -ffunction-sections -fdata-sections -Wl,--gc-sections` | `-O3 -ffp-contract=off`, plus `-march=x86-64-v3` for SoA |
| Clang 16.0.6 | Linux x64 under WSL | Same flags as GCC | Same flags as GCC |

Timings are medians. Lower is faster. **ns** measures a small operation or
batch and **ms** measures a full frame or archive operation. Each table
names the amount of work. A paired ratio compares two paths within each
trial before taking the median, so it can differ from dividing two displayed
medians. The interquartile range (IQR) covers the middle half of samples.
Treat small differences and wide ranges cautiously. These are CPU tests.
They exclude rendering, GPU uploads and opC++ generation.

## Reflection and linked size

The [visitor benchmark](opcplusplus/Test/Suite/Compact/visitor_benchmark.cpp)
uses the same [Hero definition](opcplusplus/Test/Suite/Compact/CompactTypes.oh)
for every build. It includes inherited fields, bitfields, containers, raw
pointers and a private integer. Each visit dispatches across 24 fields and
adds up the top-level `int` values. It does no recursive container traversal.
The fixture uses modern C++ types, so the Standard timing also uses C++20.
The [regression suite](opcplusplus/Test/Suite/run_tests.ps1) checks Standard
separately with a smaller C++98/03 program.

**Median ns per operation (IQR)**. One operation is one full visit in the
first four rows. The last row performs a complete save and load.

| Program | MSVC 19.52 | GCC 14.1 | Clang 16 |
| --- | ---: | ---: | ---: |
| Standard | 44.53 (43.61–46.34) | 22.58 (22.16–23.14) | 40.90 (40.48–41.94) |
| Compact | 69.30 (68.76–71.50) | 53.02 (51.89–54.00) | 72.45 (71.81–73.62) |
| Direct | 76.28 (74.76–80.00) | 57.79 (57.08–59.38) | 74.15 (73.45–74.81) |
| Direct without binary | 74.89 (72.98–79.20) | 54.17 (53.49–54.68) | 73.42 (72.69–74.29) |
| Direct binary round trip | 590.21 (580.23–603.95) | 367.89 (359.53–388.30) | 433.88 (430.96–439.21) |

Each compiler ran the five programs in shuffled order for one warm-up
round and 31 measured rounds. Each process timed 240,000 visits or 32,000
in-memory binary round trips and verified the checksum. The archive case
uses a 256-element inventory, a 16-element trail and one path point. It
reuses the output buffer and destination, checks health on each load and
compares container values or sizes after timing.

**Linked .text bytes / executable file bytes**. These sizes include all
linked code in the test application. Windows uses PE `.text` virtual size.
Linux uses ELF `.text` section size and unstripped file length. File sizes
include metadata and alignment and exclude external shared libraries.

| Program | MSVC 19.52 | GCC 14.1 | Clang 16 |
| --- | ---: | ---: | ---: |
| Standard | 50,632 / 99,328 | 49,224 / 205,560 | 44,081 / 212,472 |
| Compact | 41,020 / 88,576 | 38,984 / 163,976 | 31,138 / 179,376 |
| Direct | 60,908 / 113,664 | 59,632 / 205,208 | 50,174 / 226,312 |
| Direct without binary | 41,116 / 90,624 | 39,448 / 172,048 | 31,490 / 183,424 |
| Direct binary round trip | 74,412 / 135,168 | 77,712 / 242,688 | 65,154 / 263,440 |

The three Direct rows illustrate why the contents of a live table matter.
Even the visitor-only program can retain functions whose addresses appear
in the binary codec table. `OPCPP_DIRECT_NO_BINARY` removes those references.
On MSVC the code section fell from 60,908 to 41,116 bytes and the executable
from 113,664 to 90,624 bytes. The final row calls the codecs and includes
the additional round-trip workload. Keep the codecs enabled for Direct
binary archives and editable packages.

### Memory per registered type

[Small metadata](opcplusplus/Documentation/DialectFeatures.md#shrink-the-registration-tables)
addresses a separate cost. In the MSVC 19.52 x64 layout check with
`OPCPP_SMALL_METADATA`, a Direct class registration went from 120 to 96
bytes and a struct registration from 128 to 104. The sample Hero stayed
408 bytes per instance. The [ECS class ID column](opcplusplus/Documentation/ECS.md#class-id-columns)
can independently use 4, 2 or 1 byte per cached ID, subject to registry
range checks. The timings above use default metadata widths.

## Aliasing in SoA

The [particle kernel](opcplusplus/Test/Suite/SoA/update.cpp) integrates
`x` and `y` from two velocity columns. Both builds call `each_disjoint`.
The control defines `OPCPP_SOA_DISABLE_RESTRICT`, while the restricted build
lets the compiler assume the promised columns do not overlap. Use ordinary
`each` when a captured reference or another column might alias an update.

**Median ns per call over all rows, control / restricted**. The [runner](opcplusplus/Test/Suite/SoA/test.py)
alternates the order, discards two warm-up pairs and measures 20 pairs on
reused data. It compiles the kernel separately and checks the final positions.

| Rows | MSVC 19.52 | GCC 14.1 | Clang 16 |
| --- | ---: | ---: | ---: |
| 8 | 7.509 / 7.537 | 3.410 / 2.566 | 5.637 / 2.314 |
| 16 | 10.001 / 10.198 | 3.808 / 2.938 | 8.789 / 2.771 |
| 64 | 33.737 / 33.387 | 6.390 / 5.509 | 6.785 / 5.377 |
| 256 | 125.965 / 126.436 | 17.140 / 19.143 | 18.345 / 17.346 |
| 4,096 | 2037.242 / 2065.156 | 502.641 / 503.467 | 506.078 / 507.232 |

**Size of the compiled `update_disjoint` symbol** and the paired control
time divided by restricted time. A ratio above 1 favors the restricted loop.

| Compiler | Control (B) | Restricted (B) | 16-row paired ratio (IQR) |
| --- | ---: | ---: | ---: |
| MSVC 19.52 | 200 | 200 | 0.994 (0.975–1.009) |
| GCC 14.1 | 635 | 473 | 1.294 (1.282–1.315) |
| Clang 16 | 612 | 377 | 3.172 (3.127–3.202) |

These are individual object-file symbols. Compilers can inline or outline
different amounts of work. For example, MSVC also emits a separate
`disjoint_loop` function, 324 bytes in both builds. GCC's separate cold
path is 198 bytes in both builds. Compare the two builds in each row.
The short Clang loop benefited substantially. At 4,096 rows the two Clang
medians were within 1% of each other. See the [SoA guide](opcplusplus/Documentation/SoA.md)
for the caller contract and earlier vectorization analysis.

## Aliasing in ECS

The [alias test](opcplusplus/Test/Suite/ECS/Benchmark/alias.cpp) uses
Direct, ECS 1 and explicit compile-time [Flow descriptions](opcplusplus/Test/Suite/ECS/types.oh).
All three paths use the same effects. This measures loop shape and alias
qualifiers. There is no runtime interpreter for the descriptions, and these
runs do not measure the optional `safety.doh` checks.

| Path | What changes |
| --- | --- |
| Ordinary | `world.run` uses the general system runner. |
| Control | `world.run_disjoint` uses a specialized column loop with `OPCPP_ECS_DISABLE_RESTRICT`. |
| Restricted | The same disjoint loop uses the compiler's restricted pointers. The [caller contract](opcplusplus/Documentation/ECS.md#opt-in-to-disjoint-columns) must hold. |

The **control versus restricted** comparison isolates the qualifier.
Comparing ordinary with restricted also includes the loop change. In
particular, compile-time Flow can reject invalid optional access but cannot
prove arbitrary pointers disjoint. A system with indexed storage currently
stays on the ordinary runner.

`drift` updates a scalar, `move` integrates two axes and `frozen` skips a
quarter of the rows. Each step includes query dispatch. The runner resets
the inputs, warms up twice, rotates execution order over 12 trials and
checks every updated scalar against exact expected values outside timing.

**4,099 entities, ns per step**. This case includes a partial chunk.

| Compiler | Case | Ordinary | Control | Restricted | Control / restricted (IQR) |
| --- | --- | ---: | ---: | ---: | ---: |
| MSVC 19.52 | drift | 1,117.99 | 873.51 | 915.10 | 0.980 (0.869–1.029) |
| MSVC 19.52 | move | 2,047.51 | 1,897.02 | 1,826.98 | 1.022 (0.990–1.122) |
| MSVC 19.52 | frozen | 2,163.44 | 2,087.49 | 2,109.82 | 0.991 (0.973–1.025) |
| GCC 14.1 | drift | 328.69 | 435.02 | 326.71 | 1.237 (1.114–1.361) |
| GCC 14.1 | move | 703.00 | 871.37 | 715.57 | 1.185 (1.095–1.250) |
| GCC 14.1 | frozen | 1,772.85 | 1,777.78 | 1,775.60 | 0.998 (0.989–1.025) |
| Clang 16 | drift | 281.22 | 288.48 | 287.71 | 0.993 (0.969–1.018) |
| Clang 16 | move | 1,086.14 | 996.97 | 991.50 | 1.001 (0.972–1.024) |
| Clang 16 | frozen | 1,792.31 | 1,570.44 | 1,553.81 | 1.007 (0.995–1.018) |

**1,048,576 entities, ms per step**. Ratios in both tables are dimensionless.

| Compiler | Case | Ordinary | Control | Restricted | Control / restricted (IQR) |
| --- | --- | ---: | ---: | ---: | ---: |
| MSVC 19.52 | drift | 0.3892 | 0.3929 | 0.3517 | 1.066 (0.975–1.216) |
| MSVC 19.52 | move | 1.2211 | 1.0802 | 1.2544 | 0.843 (0.725–1.316) |
| MSVC 19.52 | frozen | 1.7424 | 1.6768 | 1.8595 | 1.007 (0.738–1.041) |
| GCC 14.1 | drift | 0.2837 | 0.2472 | 0.2406 | 0.991 (0.956–1.066) |
| GCC 14.1 | move | 0.5983 | 0.8259 | 0.5977 | 1.202 (0.966–1.612) |
| GCC 14.1 | frozen | 2.2069 | 2.2367 | 2.2915 | 1.008 (0.926–1.235) |
| Clang 16 | drift | 0.2506 | 0.2522 | 0.3051 | 0.896 (0.793–0.972) |
| Clang 16 | move | 0.7870 | 0.8895 | 0.9013 | 1.125 (0.952–1.152) |
| Clang 16 | frozen | 2.5542 | 2.3550 | 2.2864 | 1.082 (0.958–1.209) |

In the smaller MSVC drift test, most of the saving came from switching
loops. Adding the qualifier to that loop did not improve its median.
With GCC the qualifier recovered the slower control loop's cost, bringing
drift close to ordinary execution. Test the actual access pattern and batch
size before accepting the extra aliasing constraints.

## Game updates

The [ECS runner](opcplusplus/Test/Suite/ECS/Benchmark/README.md) uses
[shared math](opcplusplus/Test/Suite/ECS/Benchmark/kernels.hpp) and seeded
inputs for four implementations. It checks each reflected scalar in each
row against the reference after every sample. These are synthetic,
single-threaded simulations. Setup, spawning, migration, allocation,
validation, physics engines and rendering are outside the timers.

| Path | Storage and work |
| --- | --- |
| Objects | A contiguous vector of records per concrete type, with local work combined. |
| Flat | Handwritten loops over one continuous array per component and archetype. |
| Chunks | Handwritten loops over the actual ECS columns, using cached pointers. |
| Generated | Ordinary `world.run` on those same chunks, including query dispatch and binding. |

`move` integrates a compact mover. `wide` does the same work on particles
with 80 bytes of components, leaving unrelated fields cold. `sparks` simulates
and shades the whole particle in one pass. `split` takes two. The bubble
cases mix five archetypes with timers, ice, goo and color changes.
`bubbles` takes five passes and `fused` takes one. `linked` and `joined`
also publish a snapshot and read neighbors. They take seven and two passes
respectively. The fused systems are written explicitly.

**Median ms per complete frame** over eight trials. Each sample starts with
two warm-up frames and then times 6 frames at 1,048,576 entities or 64 at
65,536. Run order rotates across the four paths. Generated / chunks below
1 means the generated path took less time in the median paired trial.

### MSVC 19.52 · 1,048,576 entities

| Case | Objects | Flat | Chunks | Generated | Generated / chunks (IQR) |
| --- | ---: | ---: | ---: | ---: | ---: |
| move | 2.2840 | 1.8988 | 2.2266 | 1.8838 | 0.849 (0.804–0.947) |
| wide | 9.4012 | 1.7762 | 2.8390 | 3.0335 | 1.077 (1.033–1.163) |
| sparks | 10.4195 | 9.2577 | 8.8656 | 8.9397 | 1.025 (1.015–1.030) |
| split | 11.8401 | 10.8496 | 10.9044 | 12.3245 | 1.092 (1.034–1.196) |
| bubbles | 12.0288 | 12.5071 | 13.9540 | 15.4893 | 1.106 (1.076–1.126) |
| fused | 13.1727 | 13.5000 | 14.2666 | 14.8856 | 1.061 (1.038–1.098) |
| linked | 28.6378 | 32.0029 | 37.7003 | 38.0590 | 1.002 (0.919–1.059) |
| joined | 29.8175 | 29.4212 | 30.2439 | 31.3838 | 1.026 (0.995–1.050) |

### GCC 14.1 · 1,048,576 entities

| Case | Objects | Flat | Chunks | Generated | Generated / chunks (IQR) |
| --- | ---: | ---: | ---: | ---: | ---: |
| move | 2.3447 | 1.6090 | 1.5365 | 1.7393 | 1.072 (0.983–1.121) |
| wide | 8.4313 | 1.6046 | 2.5928 | 2.8869 | 1.121 (1.081–1.190) |
| sparks | 11.0170 | 8.9292 | 10.5065 | 10.1897 | 1.017 (0.985–1.034) |
| split | 14.1301 | 11.5972 | 16.2344 | 18.0647 | 1.108 (1.038–1.263) |
| bubbles | 11.2160 | 9.9456 | 14.4983 | 13.6716 | 1.018 (0.953–1.038) |
| fused | 11.0953 | 10.6076 | 11.4235 | 11.0971 | 0.974 (0.953–1.001) |
| linked | 28.6467 | 29.4425 | 32.1396 | 33.7768 | 1.035 (0.938–1.061) |
| joined | 29.4919 | 24.9487 | 26.5543 | 27.4657 | 1.053 (1.027–1.121) |

### Clang 16 · 1,048,576 entities

| Case | Objects | Flat | Chunks | Generated | Generated / chunks (IQR) |
| --- | ---: | ---: | ---: | ---: | ---: |
| move | 3.6537 | 1.9693 | 2.5803 | 2.6085 | 0.959 (0.891–1.038) |
| wide | 9.1555 | 2.2579 | 3.9846 | 4.7021 | 1.110 (1.023–1.235) |
| sparks | 9.7003 | 7.6408 | 9.3727 | 9.7172 | 1.003 (0.943–1.044) |
| split | 12.0450 | 9.3304 | 13.9806 | 14.8082 | 0.995 (0.949–1.106) |
| bubbles | 8.9807 | 8.8313 | 11.3257 | 12.6454 | 1.128 (1.051–1.176) |
| fused | 7.8708 | 5.9113 | 8.1363 | 7.4216 | 0.983 (0.948–0.990) |
| linked | 23.0926 | 22.6684 | 27.3060 | 28.4581 | 1.036 (1.018–1.053) |
| joined | 24.1291 | 19.3293 | 22.3585 | 22.1508 | 0.990 (0.969–1.049) |

### Smaller population · 65,536 entities

Each cell gives **objects / flat / chunks / generated**, in ms per frame.

| Case | MSVC 19.52 | GCC 14.1 | Clang 16 |
| --- | ---: | ---: | ---: |
| move | 0.0675 / 0.0626 / 0.0680 / 0.0554 | 0.0559 / 0.0320 / 0.0310 / 0.0344 | 0.0563 / 0.0744 / 0.0733 / 0.0767 |
| wide | 0.1766 / 0.0641 / 0.0690 / 0.0677 | 0.1471 / 0.0304 / 0.0407 / 0.0469 | 0.1472 / 0.0760 / 0.0767 / 0.0798 |
| sparks | 0.3685 / 0.3060 / 0.3186 / 0.3632 | 0.3837 / 0.3093 / 0.3328 / 0.3373 | 0.3033 / 0.2379 / 0.2761 / 0.2696 |
| split | 0.3507 / 0.3296 / 0.3434 / 0.3732 | 0.3708 / 0.3217 / 0.3369 / 0.3402 | 0.2911 / 0.2572 / 0.2894 / 0.2975 |
| bubbles | 0.4979 / 0.5248 / 0.5519 / 0.6169 | 0.4592 / 0.3784 / 0.4034 / 0.4244 | 0.2054 / 0.2080 / 0.2258 / 0.2409 |
| fused | 0.4925 / 0.6669 / 0.6927 / 0.7393 | 0.4310 / 0.4773 / 0.5034 / 0.4727 | 0.2085 / 0.2531 / 0.2627 / 0.2350 |
| linked | 0.9020 / 0.9498 / 1.0056 / 1.0824 | 0.7798 / 0.7243 / 0.7558 / 0.7711 | 0.5602 / 0.5304 / 0.5901 / 0.5834 |
| joined | 0.9037 / 1.0578 / 1.0921 / 1.1233 | 0.8247 / 0.7594 / 0.8090 / 0.8035 | 0.5496 / 0.5801 / 0.6020 / 0.5652 |

For a million wide particles, all three generated systems beat the object
loop, and the flat handwritten loop was fastest. The comparison changes
when the simulation uses most fields. On MSVC, two linked-bubble passes
took 31.38 ms versus 38.06 ms for seven, but the object loop in the
two-pass case took 29.82 ms. At 65,536 entities on MSVC, the two-pass
version even took slightly longer than seven. The order of scenarios is
fixed, so compare small differences against trial variation.

See the [graph and fusion experiments](opcplusplus/Test/Suite/ECS/Benchmark/EXPERIMENTS.md)
for earlier actor filtering, graph coloring and worker barrier tests.
The [original update results](opcplusplus/Test/Suite/ECS/Benchmark/RESULTS.md)
and [alias study](opcplusplus/Test/Suite/ECS/Benchmark/ALIAS.md) used
MSVC 19.41. All Windows results above use Visual Studio 2026.

## Comparing ECS libraries

The [optional cross-library runner](opcplusplus/Test/Suite/ECS/Benchmark/PEERS.md)
compares the ordinary opC++ runner, an EnTT view, a fully owning EnTT group
and a cached Flecs query. It uses identical component types and math, including
a mixed population where only half the entities match. The game-update
tables above compare opC++ with handwritten C++ only. No third-party or
engine timings are included in them.

## Archives and packages

These are **earlier Windows x64 measurements**, separate from the 2026
compiler comparison. The [COLLADA runner](opcplusplus/Test/Collada/README.md)
binds XML to the [reflected model](opcplusplus/Oh/Collada.oh) and validates
round trips. The complete painting scan is 138,621,876 bytes with 1,753,529
triangles. Only the animated, skinned banner ships with the test.

**Median ms per operation** for the [restored schema](opcplusplus/Test/Collada/README.md#restored-schema-measurements),
MSVC 2022, C++20, `/O2`, five runs. This table keeps all six operations
from the same experiment.

| Reflected scene | XML load | XML save | JSON load | JSON save | Direct binary load | Direct binary save |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Full painting | 301.96 | 213.26 | 241.89 | 203.91 | 22.85 | 17.34 |
| Beakiez animation | 10.02 | 2.10 | 4.55 | 2.30 | 1.42 | 0.921 |
| Hinged banner | 0.118 | 0.019 | 0.087 | 0.036 | 0.025 | 0.017 |

A separate [float writer comparison](opcplusplus/Test/Collada/README.md#float-array-writer)
reduced painting XML export from 217.83 to 149.69 ms and JSON export from
214.01 to 151.00 ms with byte-identical output. See the [field access
experiment](opcplusplus/Test/Collada/FAST_FIELDS.md) for generated source,
linked code and compile-time costs on the earlier tree representation.

### Loading the painting

These [package](opcplusplus/Test/Collada/README.md#editable-and-read-only-numeric-packages)
and [lazy view](opcplusplus/Test/Collada/README.md#lazy-typed-views-with-readonlydoh)
tests used five runs after warm-up with MSVC x64 `/O2`. They measure
different amounts of work.

| Format | Image bytes | Operation | Median ms |
| --- | ---: | --- | ---: |
| Package v2 | 70,545,954 | Save to memory | 14.18 |
| Package v2 | 70,545,954 | Load an editable instance | 13.76 |
| Package v2 | 70,545,954 | Open a warm read-only mapping | 0.50 |
| Package v2 | 70,545,954 | Instantiate from an open mapping | 13.49 |
| Lazy typed view (OPR1) | 70,803,200 | Save to memory | 12.631 |
| Lazy typed view (OPR1) | 70,803,200 | Map a warm file and access the root | 0.127 |
| Lazy typed view (OPR1) | 70,803,200 | Compare all fields and numeric buffers with the reference | 20.845 |

Opening a mapping leaves data to be read on demand. The open times exclude
cold storage latency, full traversal and optional integrity scans. The full
comparison also reads the reference scene.

## Reproduce the measurements

Use the matching compiler and SDK from this checkout. The examples below
assume `opcplusplus` is on PATH. For the Python runners, replace
`/path/to/opcplusplus` with the actual executable path. On Windows use an
x64 Visual Studio 2026 developer prompt and check the version printed by
`cl`. Use a logical CPU available on your machine.

### Visitor and binary programs

Start in [Test/Suite/Compact](opcplusplus/Test/Suite/Compact/). Copy
`CompactTypes.oh` and `visitor_benchmark.cpp` into a scratch directory if
you prefer. In that case set the SDK variable to the absolute path of
[Distribution/opcpp](opcplusplus/Distribution/opcpp/). Generate each
base once, then compile the same source with the matching include path.

| Program | Dialect | Include directory | C++ definition |
| --- | --- | --- | --- |
| Standard | `opc++dialect.doh` | `standard` | `BENCH_STANDARD` |
| Compact | `opc++compactdialect.doh` | `compact` | None |
| Direct | `opc++directdialect.doh` | `direct` | None |
| Direct without binary | `opc++directdialect.doh` | `direct` | `OPCPP_DIRECT_NO_BINARY` |
| Direct binary round trip | `opc++directdialect.doh` | `direct` | `BENCH_BINARY` |

`BENCH_STANDARD` makes the fixture's Compact-only POD serialization hint
empty. It leaves the reflected fields and visitor unchanged. For example,
build Standard on Windows as follows.

```bat
set "SDK=..\..\..\Distribution\opcpp"
opcplusplus --nostandardincludes --d "%SDK%\dialects" --doh opc++dialect.doh --oh CompactTypes.oh --gd standard --globmode --force
cl /nologo /std:c++20 /EHsc /O2 /Gy /Gw /MD /DNDEBUG /DBENCH_STANDARD /Istandard /I"%SDK%\headers" visitor_benchmark.cpp /Fe:standard.exe /link /OPT:REF /OPT:ICF /INCREMENTAL:NO
standard.exe
dumpbin /headers standard.exe
```

For example, build Direct without binary on Linux as follows. Substitute
`clang++-16` for `g++` for the Clang build.

```sh
sdk=../../../Distribution/opcpp
opcplusplus --nostandardincludes --d "$sdk/dialects" --doh opc++directdialect.doh --oh CompactTypes.oh --gd direct --globmode --force
g++ -std=c++20 -O2 -DNDEBUG -ffunction-sections -fdata-sections -Wl,--gc-sections -Wno-invalid-offsetof -DOPCPP_DIRECT_NO_BINARY -Idirect -I"$sdk/headers" visitor_benchmark.cpp -o lean
./lean
size -A lean
```

The program prints ns per operation and an unsigned checksum. The expected
values are `3216556224` for visits and `511984000` for binary round trips.
Use distinct output names for each program. For each compiler, shuffle
the five programs once per round with a Python `random.Random(150)`
instance and a fresh list in table order. Discard round one. Sort the
remaining 31 times per program and take entries 8, 16 and 24 for the lower
quartile, median and upper quartile (one-based).

### SoA and ECS

From the repository root, run the same commands with `--cxx g++` or
`--cxx clang++-16`. For MSVC use `--cxx cl`, replacing the SoA flag with
`--cxxflag=/arch:AVX2`. The architecture flags require compatible hardware.

```sh
python opcplusplus/Test/Suite/SoA/test.py --opcpp /path/to/opcplusplus --cxx g++ --cxxflag=-march=x86-64-v3 --benchmark
python opcplusplus/Test/Suite/ECS/Benchmark/benchmark.py --opcpp /path/to/opcplusplus --cxx g++ --cpu 2 --mode alias --sizes 16 128 4099 65536 1048576 --trials 12 --csv alias.csv
python opcplusplus/Test/Suite/ECS/Benchmark/benchmark.py --opcpp /path/to/opcplusplus --cxx g++ --cpu 2 --trials 8 --csv updates.csv
```

Use process affinity for the SoA timing if desired. The harness uses a
temporary build directory. To inspect symbol sizes, retain a separate
compile of `update.cpp` with the [same flags](opcplusplus/Test/Suite/SoA/test.py)
and use `nm -S` on ELF or the function's COMDAT section length from
`dumpbin /symbols` on COFF. The ECS CSVs store **ns per complete frame**.
Divide by 1,000,000 to get ms. See the [COLLADA reproduction commands](opcplusplus/Test/Collada/README.md)
for the separate archive and mapping tests.
