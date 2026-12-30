# opC++
<p style="text-align: center;">

<img width="512" alt="opcplusplus-github-logo2" src="https://github.com/user-attachments/assets/00d4bfe3-9c19-4309-a891-0ee968dcc7c0" />

</p>

opC++ is a reflection, introspection and dialect extension layer for C++.
Its main use today is a **C#-like scripting layer written in C++**. Define
gameplay state and behavior together in an `.oh` header. A `.doh` dialect
generates the C++ that lets tools inspect that state, visitors walk it and
archives save it. Your usual C++ compiler builds the result.

The aim is to make high-quality, safer code easier to write. For example,
with [safety checks](opcplusplus/Documentation/DialectFeatures.md#add-automatic-access-checks-to-oh-methods)
enabled, this method checks both the index and the selected pointer.

```cpp
opstruct Loadout
{
    std::vector<Weapon*> weapons;

    inline int fire(int i) { return weapons[i]->fire(); }
};
```

An out-of-range index throws `opcpp::BoundsError`. A null weapon throws
`opcpp::AccessError`. Both report the source location. Enable the feature by adding
`features/safety.doh` after the base dialect in your project. The checks cover
supported expressions on fields and parameters. C++ ownership, lifetime
and synchronization rules still apply. In ECS systems, [Flow](opcplusplus/Documentation/ECS.md#dereferences-and-indexing)
can also catch unguarded optional bindings at compile time.

opC++ also emits XML metadata. The original 1.0 release dates to 2007.

## 1.5.0 preview

[Install the Windows or Linux x64 compiler](RELEASE.md) or use the VS Code
extension with its bundled compiler. Copy the [starter](examples/starter/)
to a writable directory and follow its README. Editing and generation need
no separate native C++ compiler. Building an application needs a C++ toolchain.

Use `opcplusplus --init` to create a Direct project targeting `c++latest`.
Put your `.oh` files in `Oh/` and run `opcplusplus`. The [project
guide](opcplusplus/Documentation/Projects.md) covers named projects,
`opcplusplus.json`, agent actions and native build integration.

Use `opcplusplus --available-features` to browse layers. Add
`--cpp-standard c++17` to check a downstream C++ target. See the
[dialect feature guide](opcplusplus/Documentation/DialectFeatures.md) for
requirements, descriptions, JSON output and checked access. Direct users who
only need reflection or text archives can [omit binary codecs](opcplusplus/Documentation/DialectFeatures.md#choose-which-binary-code-to-link)
with `OPCPP_DIRECT_NO_BINARY`.

## Choose a dialect

Start with **Direct** for a new project. Choose a base according to the
interfaces your application needs and the C++ version it targets.

| Base dialect | Minimum C++ | What it generates | When to choose it |
| --- | --- | --- | --- |
| [Standard](opcplusplus/Distribution/opcpp/dialects/opc++dialect.doh) | C++98 / C++03 | Per-field accessors and visitors for classes, structs and enums | Legacy toolchains or a visitor-heavy application. Fastest visit in the test below. |
| [Compact](opcplusplus/Distribution/opcpp/dialects/opc++compactdialect.doh) | C++11 | Contiguous field tables with shared visitor callbacks | You need runtime inspection and serialization with a small executable. Smallest linked code in this test. |
| [Direct](opcplusplus/Distribution/opcpp/dialects/opc++directdialect.doh) | C++11 | Compact visitors plus typed field descriptors, offsets and binary codecs | You want typed lookups, fast binary archives, ECS or packages. Define `OPCPP_DIRECT_NO_BINARY` for inspection or ECS without Direct binary I/O. |

These minimums apply to generated C++. For Standard, pass
`--cpp-standard c++98` or `--cpp-standard c++03` to omit modern attributes
and compile in the matching native mode. Legacy targets rely on common
extensions such as `long long`. Your types and feature layers can raise the
minimum. The `Hero` benchmark uses C++20 for all three dialects.

| Add to a base | Requires | What you get |
| --- | --- | --- |
| [SoA](opcplusplus/Documentation/SoA.md) | Any base, C++11 | Column storage and row iteration for selected structs. Generic lambdas need C++14. |
| [Fast JSON and XML](opcplusplus/Documentation/Archives.md) | Any base, C++17 | Batched text output and optional generated field access on Direct. |
| [Safety](opcplusplus/Documentation/DialectFeatures.md#add-automatic-access-checks-to-oh-methods) | Any base, C++20 | `features/safety.doh` adds checks automatically. Use `features/checked_access.doh` alone for explicit pointer checks. |
| [ECS and Flow](opcplusplus/Documentation/ECS.md) | Direct, C++20 | Archetypes, system queries, entity proxies and optional compile-time access analysis. |
| [Experimental packages](opcplusplus/Documentation/Packages.md) | Direct, C++20 | Editable package instances or lazy read-only views for large datasets. |

## Benchmark highlights

[Full results, test inputs, build flags and reproduction commands](benchmarks.md)
cover the 1.5.0 preview on a Core i7-12700KF. MSVC ran on Windows with
**Visual Studio 2026**. GCC and Clang ran under WSL. Compare variants within
each compiler. These local medians vary with hardware and workload.

### Reflection speed and code size

One visit walks all 24 fields of the same `Hero` and sums its top-level
`int` values. Each cell gives **ns per visit / linked code bytes** (`.text`) for the whole
test program. The [size breakdown](benchmarks.md#reflection-and-linked-size)
also gives executable file sizes.

| Dialect | MSVC 19.52 | GCC 14.1 | Clang 16 |
| --- | ---: | ---: | ---: |
| Standard | 44.53 / 50,632 | 22.58 / 49,224 | 40.90 / 44,081 |
| Compact | 69.30 / 41,020 | 53.02 / 38,984 | 72.45 / 31,138 |
| Direct | 76.28 / 60,908 | 57.79 / 59,632 | 74.15 / 50,174 |
| Direct without binary | 74.89 / 41,116 | 54.17 / 39,448 | 73.42 / 31,490 |

### Game updates and serialization

Values in each cell follow the variant order in the second column. Times
cover the entire call or frame. The particle and bubble tests each use
**1,048,576 entities**. The SoA size is the `update_disjoint` symbol.

| Workload | Variants | MSVC 19.52 | GCC 14.1 | Clang 16 |
| --- | --- | ---: | ---: | ---: |
| SoA, 16 rows (ns) | Control / restricted | 10.001 / 10.198 | 3.808 / 2.938 | 8.789 / 2.771 |
| SoA kernel (bytes) | Control / restricted | 200 / 200 | 635 / 473 | 612 / 377 |
| ECS drift, 4,099 rows (ns) | Ordinary / control / restricted | 1,118.0 / 873.5 / 915.1 | 328.7 / 435.0 / 326.7 | 281.2 / 288.5 / 287.7 |
| Wide particles (ms) | Objects / handwritten chunks / ECS | 9.40 / 2.84 / 3.03 | 8.43 / 2.59 / 2.89 | 9.16 / 3.98 / 4.70 |
| Linked bubbles (ms) | Seven ECS passes / two passes | 38.06 / 31.38 | 33.78 / 27.47 | 28.46 / 22.15 |
| Direct binary (ns) | Save + load one Hero | 590.21 | 367.89 | 433.88 |

**Control** runs the disjoint loop with its pointer qualifier disabled.
**Restricted** lets the compiler assume the promised columns do not alias.
**Ordinary** uses the general ECS runner. Use the disjoint
path only when [its aliasing contract](opcplusplus/Documentation/ECS.md#opt-in-to-disjoint-columns)
holds. [See the paired trials](benchmarks.md#aliasing-in-ecs) and
[archive and package timings](benchmarks.md#archives-and-packages).

## Structure of arrays

[Iterate over SoA rows](opcplusplus/Documentation/SoA.md) with `each` or
`each_disjoint` on generated containers and views. The guide covers checked
ranges, aliasing, parallel jobs and paired benchmark results.

[Optional compiler annotations](opcplusplus/Documentation/CompilerAnnotations.md) let Clang or a custom backend
identify reflected types, SoA columns and explicitly marked stages and pipelines.

## Writing ECS gameplay

With Direct and `features/ecs.doh`, write a rule for one entity and run it
across all matching archetypes. The fields **are the query**. A reference
requires a component, `const` marks read access, and a pointer makes it
optional. For example, a moving bubble can acquire ice without needing a
second movement system.

```cpp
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

Call `world.run<Movement>(dt)` once per tick. The generated bindings handle
matching and column access. You control when systems run. For a one-off
edit, use `bubbles.each(...)` on a single population. For a click or
collision, use a proxy such as `selected->Move(dt)` on one live entity.

[Compare the three styles](opcplusplus/Documentation/ECS.md#three-ways-to-move-a-bubble)
with the same data. The prototype uses C++20. Pin `features/ecs1.doh` for
archetypes and systems, or `features/ecs2.doh` for proxy methods as well.
`features/ecs.doh` follows the latest version.
[Compare the API and run the same workloads with EnTT and Flecs](opcplusplus/Test/Suite/ECS/Benchmark/PEERS.md).

## JSON and XML archives

[Save and load reflected data](opcplusplus/Documentation/Archives.md) with
simdjson and TinyXML-2. The guide covers the Standard, Compact and Direct
dialects, SoA rows and columns, migration from TinyXML 1 and a runnable benchmark.

The [COLLADA benchmark](opcplusplus/Test/Collada/README.md) uses the nested
[reflected model](opcplusplus/Oh/Collada.oh) to compare XML numeric conversion,
JSON and Direct binary round trips. The separate [mapped cache prototype](opcplusplus/Test/Collada/MAPPED.md)
includes a standalone C++20 read-only consumer for Windows and POSIX.
[Combining dialect files](opcplusplus/Test/Collada/FAST_FIELDS.md) shows how to
add batched JSON output to any reflection tier or generated field access to Direct,
with whole-file timing and code size measurements.

## Editable and read-only packages

[Package SDK and member type policies](opcplusplus/Documentation/Packages.md)
covers writable instances, typed read-only file mappings and per-level integrity
checks. Enable package-backed numeric arrays with one include in the Direct dialect. The [example](opcplusplus/Test/Package/) uses ordinary
C++ vector declarations. Only the package SDK needs the two optional EA submodules.

The [lazy read-only proof of concept](opcplusplus/Documentation/Packages.md#lazy-read-only-image-proof-of-concept)
generates data-only accessors with `features/experimental/readonly.doh`. It can map a scene
and read selected fields without constructing a scene tree or linking EASTL.

## Reflection for existing C++ projects

[External reflection design and working sidecar example](opcplusplus/Documentation/ExternalReflection.md)
covers public fields in ordinary classes, build integration and optional Clang and FTL hooks.

## Reusing a dialect on Windows and Linux

An editor or build driver can keep one compiler process per fixed set of
arguments and working directory. For example, start the process with

```text
opcplusplus -session -silent -force -gd Generated -doh Project.doh -ohd Oh
```

The first run starts immediately. After editing scripts, send `check\n` on
stdin to compile the current script set against the parsed dialect. The
compiler enumerates `-ohd` directories again and clears script trees and
diagnostics between checks. Close stdin to release the session. Start a new
process if you change arguments, the working directory or the output tree.
Use the ordinary CLI for independent builds, cleanup and glob indexing.

Each stdout reply is an ASCII line `OPCPP/1 STATE CODE BYTES\n` followed by
exactly BYTES bytes of compiler messages. Startup messages go to stderr.
`cold` and `warm` report success (0) or script errors (1). `stale 2` means a
dialect input changed or an earlier include candidate appeared. Restart and
retry the check. `error 1` ends a failed session. No commands or paths are
accepted over the pipe.

Run `python opcplusplus/Test/Suite/session.py PATH_TO_COMPILER` to test reuse.
The Linux FTL driver also uses a short-lived forked snapshot to isolate builds
that target different output directories. Both paths validate the same input
bytes and previously absent include candidates.

## Reference

- [Bundled dialect files](opcplusplus/Distribution/opcpp/dialects/)
- [Original manual (PDF)](opcplusplus/Documentation/Manual/Manual.pdf)
- [Getting started](http://opcpp.com) and [reflection class reference](http://opcpp.com/documentation/docs/html)

## Maintainers

The manual **Release opC++ compiler** workflow builds and tests both archives,
including an extracted starter and the Linux installer. Run it from the default
branch after pushing. The default creates a draft GitHub prerelease tagged from
the compiler version. Review and publish it before running the extension's
release workflow. The optional publish checkbox makes the prerelease public
immediately. Use a new version for every published build.

To reproduce the packaging step on a clean checkout, configure a Release x64
CMake build. Use `-DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded` in a Visual Studio
x64 developer shell or `-DCMAKE_EXE_LINKER_FLAGS="-static-libstdc++ -static-libgcc"`
on glibc Linux. Run `python scripts/release.py --binary <executable> --out dist`
with Python 3.12 and CMake on PATH. Use the compiler commit recorded in
`release.json` when pinning the VSIX. The matching source archive includes
the CMake build inputs.
