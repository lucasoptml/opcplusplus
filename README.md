# opcplusplus
<p style="text-align: center;">
  
<img width="512" alt="opcplusplus-github-logo2" src="https://github.com/user-attachments/assets/00d4bfe3-9c19-4309-a891-0ee968dcc7c0" />

</p>

compiler for c++ headers with custom attributes/modifiers via language extension dialects: outputs generated src/h, xml definitions.

default extension dialect generates mirrored reflection structure, fast dynamic casts, stack memory only, no heap allocations.

supports reflection of stl data structures.


## dialect files

[dialect definition files](opcplusplus/Distribution/opcpp/dialects/)

[reflection dialect definition](opcplusplus/Distribution/opcpp/dialects/opc++dialect.doh)


## Inspect pointer ownership

Standard, Compact and Direct share the same pointer visitor interface. Override
`visit(pointer_info&)` to handle every pointer field. Use `.to<...>()` to
distinguish specific handle types inside that callback.

```cpp
using namespace opcpp::accessors;

struct Inspect : opcpp::base::visitor_base {
    void visit(pointer_info& field) override {
        auto target = field.read();
        if (!target) return;
        if (auto* shared = field.to<shared_ptr_info>()) {
            // target.get() identifies the address, target.owner() the owner.
            // shared->use_count() includes the snapshot's temporary reference.
        }
    }
};
```

| Accessor | Meaning |
| --- | --- |
| `raw_pointer_info` | Plain pointer with application-defined ownership. Only this accessor exposes the raw rebinding operations. |
| `smart_pointer_info` | Common smart handle interface, including reset. |
| `owning_pointer_info` | Ordinary `unique_ptr_info` or `shared_ptr_info` with a stable inner accessor and default allocation. |
| `snapshot_pointer_info` | `weak_ptr_info` or `atomic_shared_ptr_info`. An atomic weak pointer reports `weak_ptr_info` with `is_atomic()` true. |

Keep the snapshot alive while inspecting its address. Shared and live weak
targets stay alive for that scope. Raw and unique targets borrow their
owner's lifetime. For atomic handles, `target.get()` and `target.owner()`
come from the same load. Use `field.owner()` to inspect a weak control
block even after expiration. Two handles can refer to different member
addresses in one ownership group. Compare nonempty owner tokens with
`!a.owner_before(b) && !b.owner_before(a)`. Never group raw or unique
objects by their empty owner tokens.

The most specific override wins. A visitor that also wants the generic
callback can explicitly forward to the base implementation. Existing
raw-only visitors should override `visit(raw_pointer_info&)`, especially
when calling a setter. Custom raw pointer accessors should derive from
`raw_pointer_info`. Regenerate and rebuild all translation units together.

A reflected class can add `std::enable_shared_from_this<Derived>` after
one reflected parent. That parent remains `Super`. See the
[declarations](opcplusplus/Test/Suite/Pointers/Links.oh) and
[visitor test](opcplusplus/Test/Suite/Pointers/main.cpp).
Ordinary binary serialization keeps its existing format. Use
[Direct packages](opcplusplus/Documentation/Packages.md) to restore graph ownership.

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
