# opcplusplus
<p style="text-align: center;">
  
<img width="512" alt="opcplusplus-github-logo2" src="https://github.com/user-attachments/assets/00d4bfe3-9c19-4309-a891-0ee968dcc7c0" />

</p>

opC++ adds reflection, introspection and custom dialects to C++.
It reads `.oh` headers and `.doh` dialects and generates C++ and XML metadata.
The original opC++ 1.0 dates to 2007.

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

### Maintainers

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

## dialect files

[dialect definition files](opcplusplus/Distribution/opcpp/dialects/)

[reflection dialect definition](opcplusplus/Distribution/opcpp/dialects/opc++dialect.doh)


## Structure of arrays

[Iterate over SoA rows](opcplusplus/Documentation/SoA.md) with `each` or
`each_disjoint` on generated containers and views. The guide covers checked
ranges, aliasing, parallel jobs and paired benchmark results.

[Optional compiler annotations](opcplusplus/Documentation/CompilerAnnotations.md) let Clang or a custom backend
identify reflected types, SoA columns and explicitly marked stages and pipelines.

## Archetype ECS prototype

[Create entities and run systems](opcplusplus/Documentation/ECS.md) with Direct
and `features/ecs.doh` for the latest version. Pin `features/ecs1.doh` for
archetypes and systems or `features/ecs2.doh` to include entity proxies.
A `system` binds references and optional pointers to matching component columns.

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
generates data-only accessors with `features/readonly.doh`. It can map a scene
and read selected fields without constructing a scene tree or linking EASTL.

## Reflection for existing C++ projects

[External reflection design and working sidecar example](opcplusplus/Documentation/ExternalReflection.md)
covers public fields in ordinary classes, build integration and optional Clang and FTL hooks.

## manual pdf

[manual](opcplusplus/Documentation/Manual/Manual.pdf)

## site

[getting started site](http://opcpp.com)

[reflection class reference](http://opcpp.com/documentation/docs/html)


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
