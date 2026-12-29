# Iterating over SoA rows

Standard, Compact and Direct generate the same iteration API for `SoA opstruct`. Regenerate the indexes using the updated dialect files. The ordinary record layout and existing SoA storage stay the same. No new compiler pass, include or container is needed.

```cpp
// Particles.oh
SoA opstruct Particle
{
    float x;
    float y;
    float vx;
    float vy;
};
```

```cpp
// After the generated header index
opcpp::SoA<Particle> particles;  // also Particle::SoA
particles.resize(1024);
particles.each([](auto p) {
    p.x = p.y = 0.0f;
    p.vx = 1.0f;
    p.vy = -2.0f;
});

float dt = 0.016f;
particles.each_disjoint([dt](auto p) {
    p.x += p.vx * dt;
    p.y += p.vy * dt;
});

float total = 0;
particles.const_view().each(0, 32, [&](auto p) { total += p.x; });
```

The callback receives the existing `Ref` or `ConstRef` proxy by value. Its members refer directly to column elements. Use `auto p` or the proxy type. A function that requires a real `Particle&` cannot bind to this proxy. The API uses C++11 variadic templates. The examples use C++14 generic lambdas.

## Choosing a loop

| Call | Use it when |
| --- | --- |
| `rows.each(fn)` | The callback may also access elements through captured references or overlapping columns. Normal C++ aliasing and synchronization rules apply. |
| `rows.each_disjoint(fn)` | All accesses to a modified element during the call go through the supplied row references or references derived from them. |
| `rows.each(first, count, fn)` or `rows.each_disjoint(first, count, fn)` | Visit a checked range in ascending order. The second argument is a length. |

Both methods work on owners, views and subviews. A const owner or a `ConstView` yields `ConstRef`. A const handle to a mutable `View` still refers to writable elements, consistent with indexing. The generated loop uses the same column order and selection as the existing SoA proxy, including transient fields and the byte-backed bool representation. Static and native fields are excluded. As with `size` and `view`, reserve the generated method names `each` and `each_disjoint` for the container.

- A range outside the row count throws `std::out_of_range`, even if the count would overflow an addition. An empty range at the end is valid.
- Nonempty owner iterations check that the public column vectors have equal lengths. A mismatch throws `std::length_error`. A nonempty view with a null column throws `std::invalid_argument`. The creator of an external view must supply a valid extent for every column.
- Keep the storage alive and structurally stable for the whole traversal. Avoid resizing, swapping or replacing columns, even inside an ordinary callback. Use a fresh view after any operation that invalidates its pointers.
- For `each_disjoint`, avoid alternate access to modified elements through a captured proxy, another lookup, a global or an overlapping view. Violating this promise can produce incorrect optimized code. Use `each` when unsure.

The loop runs synchronously on its caller's thread. To split work between existing jobs, assign each a separate range, for example `[0, split)` and `[split, size)`. Synchronize shared callback state and any objects reached through pointer fields. Join the jobs before changing the table's shape. The alias promise provides no locks, alignment guarantee or permission to reorder dependent rows.

## Implementation and measurements

[soa.doh](../Distribution/opcpp/dialects/soa.doh) emits a single list of columns per opted-in record. The typed loop receives separate pointer parameters and constructs the proxy directly, with no per-row reflection lookup. Only the disjoint loop qualifies those parameters with MSVC `__restrict` or GCC/Clang `__restrict__`. Unknown compilers use plain pointers. Define `OPCPP_SOA_DISABLE_RESTRICT` consistently across all translation units for a control build.

Run the [test and benchmark](../Test/Suite/SoA/test.py) from the repository root. For MSVC use a developer shell. Omit `--benchmark` to run only correctness checks. The architecture flags below assume a compatible CPU.

```powershell
python opcplusplus/Test/Suite/SoA/test.py --opcpp opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe --cxx cl --cxxflag=/arch:AVX2 --benchmark
```

```sh
python3 opcplusplus/Test/Suite/SoA/test.py --opcpp ./build/opcplusplus --cxx g++ --cxxflag=-march=x86-64-v3 --benchmark
python3 opcplusplus/Test/Suite/SoA/test.py --opcpp ./build/opcplusplus --cxx clang++-16 --cxxflag=-march=x86-64-v3 --benchmark
```

The harness builds both variants separately and verifies updates, intentional aliasing on the ordinary path, 258 lengths, empty and invalid ranges, two concurrent chunks, bool and mixed types. The [update kernel](../Test/Suite/SoA/update.cpp) is in a separate translation unit. The [timed workload](../Test/Suite/SoA/benchmark.cpp) repeatedly updates warm columns and checks the result. The harness alternates run order, discards two warm-up pairs and reports the median of 20 paired control/restricted time ratios. Values above 1 favor the restricted loop.

| Rows | Clang 15.0.7 | Clang 16.0.6 | GCC 14.1 | MSVC 19.41 |
| ---: | ---: | ---: | ---: | ---: |
| 8 | 2.351 | 2.382 | 1.363 | 0.994 |
| 16 | 2.945 | 3.185 | 1.307 | 1.001 |
| 64 | 1.227 | 1.255 | 1.168 | 1.007 |
| 256 | 1.031 | 1.027 | 0.981 | 0.986 |
| 4,096 | 0.997 | 1.022 | 0.984 | 1.001 |

Local Core i7-12700KF results with Direct, C++20 and the same Windows-generated indexes. Clang and GCC ran under WSL x64 with `-O3 -ffp-contract=off -march=x86-64-v3`. MSVC ran on Windows x64 with `/O2 /fp:precise /arch:AVX2`. Each ratio compares the two builds of that compiler.

Both Clang versions generated eight-float SIMD loops. In this kernel the control builds used scalar updates below 24 rows. The restricted builds removed the column overlap checks and entered the SIMD loop at 8 rows. At 16 rows, Clang 16 measured 8.79 ns per call for the control and 2.75 ns with the qualifier. A second set of 20 pairs gave a 3.174× median ratio. The `update_disjoint` symbol shrank from 612 to 377 bytes on Clang 16 and from 741 to 480 bytes on Clang 15.

GCC reported 32-byte vectorization in both builds. Only the control build needed alias checks for the disjoint kernel. Its hot symbol shrank from 635 to 473 bytes. At 256 and 4,096 rows the middle half of the measured ratios included 1.0 on every compiler. Check representative workloads before relying on a speedup.
