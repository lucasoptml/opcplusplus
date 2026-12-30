# Discover and compose dialect features

A capability is a case-sensitive name supplied by a dialect. The compiler
checks declarations in the order it reads the `-doh` list and each nested
`opinclude`. You can use your own providers and choose their filenames.

```cpp
// In the provider
requires(direct);
compatibility(c++20);
description("Store components in archetype columns and run matching systems.")
implements(ecs);
```

```cpp
// In a consumer
requires(ecs);
compatibility(c++20);
description("Access fields and inline methods through an entity handle.")
implements(ecs_proxy);
```

Put the declarations at file scope. Use identifiers, separated by commas for
several capabilities, and end each declaration with a semicolon. A requirement
needs **all** the names in its list. Each name can have one provider in a
composition. An earlier `opinclude` can supply a capability in the same file.
An optional `description("...")` applies to all names on the following
declaration. Put descriptions on `implements` to document your feature.

The compiler reports an unsatisfied requirement or a second provider on its
declaration line. It leaves the include order alone. Capabilities describe
the author's promises. Ordinary note, modifier and C++ validation still
apply. C++20 `requires` inside code blocks keeps its C++ meaning.

## Target a C++ standard

`compatibility(c++17);` declares the minimum standard needed to compile
the generated C++. Accepted values are `c++98`, `c++03`, `c++11`, `c++14`,
`c++17`, `c++20`, `c++23`, `c++26` and `c++latest`. Omit the declaration to leave the
minimum blank. The highest declared minimum across the selected roots
and their includes applies. A layer with no declaration adds no restriction.

Pass `--cpp-standard` to check the selection during discovery or generation.
The compiler uses `c++latest` by default, including when no
[project config](Projects.md) exists. The check covers declared requirements. Your own code, optional
libraries and enabled features may require a newer compiler.

For Standard with C++98 or C++03, the target automatically enables the
existing `-noattributes` output mode. Pass the same standard to your C++
compiler. This supports ordinary legacy compiler modes, which allow
extensions such as `long long`. Strict `-pedantic-errors` builds can still
reject those extensions.

```sh
opcplusplus -doh opc++dialect.doh -oh Player.oh -gd Gen -globmode --cpp-standard c++98
opcplusplus --available-features -doh opc++directdialect.doh --cpp-standard c++17
```

## Query the compiler

With the installed SDK, list all advertised layers or ask which ones can be
appended to your current dialect. A checkout build needs `-d` pointing to
`opcplusplus/Distribution/opcpp/dialects`.

```sh
opcplusplus --available-features
opcplusplus --available-features -doh opc++directdialect.doh
opcplusplus --available-features-json -doh opc++directdialect.doh,features/ecs.doh
opcplusplus --available-features-json -d ./dialects -doh Project.doh
```

The catalog reads saved files, scans the `-d` directories recursively, and
includes the SDK by default. Use `-nostandardincludes` to isolate the search.
Selected roots outside those directories add their containing directories.
The compiler follows literal dialect includes and reads top-level declarations
before macro expansion. A wrapper can advertise the capabilities of its
included dialects. Ordinary helper files without declarations are omitted.
Discovery does not generate files, compile C++ or validate method bodies.

The JSON document has `schemaVersion` 1. It includes the ordered `roots`,
selected `capabilities`, unresolved `missing` names, duplicate `conflicts`
and a `features` array. `minimumCpp` gives the highest declared minimum,
`targetCpp` the requested standard, and `targetExceeded` flags a selection
that needs a newer standard. An unspecified minimum is JSON `null`.
The target defaults to `c++latest`. The `experimental` flag marks
prototypes under `features/experimental/`. The old `features/readonly.doh`
and engine-only `features/package.doh` paths still forward to their new locations.
Each entry contains a relative `name`, absolute
`path`, `minimumCpp` including its `opinclude` files, summary `description`, per-capability `descriptions`, `implements`,
`requires`, `missing`, `conflicts`, `selected`, `compatible` and `error`.
Filter for `compatible` to show layers that can be appended now. A selected
entry is already present. With no selection the list includes all advertised
features and shows which ones can start a composition. A missing or conflicting
requirement in the selected composition gives a nonzero exit status. Normal
`-printxml` exports also include `Requires`, `Implements` and `Compatibility` elements.

## Bundled capabilities

| Layer | Requires | Implements | Minimum |
| --- | --- | --- | --- |
| `opc++dialect.doh` | | `reflection`, `standard` | C++98 |
| `opc++compactdialect.doh` | | `reflection`, `compact` | C++11 |
| `opc++directdialect.doh` | | `reflection`, `compact`, `direct` | C++11 |
| `features/fast_json.doh` | `reflection` | `fast_json` | C++17 |
| `features/fast_xml.doh` | `reflection` | `fast_xml` | C++17 |
| `features/checked_access.doh` | `reflection` | `checked_access` | C++20 |
| `features/safety.doh` | `reflection` | `safety` | C++20 |
| `features/ecs.doh` (latest, currently ECS 2) | `direct` | `ecs`, `ecs_proxy` | C++20 |
| `features/ecs1.doh` | `direct` | `ecs` | C++20 |
| `features/ecs2.doh` | `direct` | `ecs`, `ecs_proxy` | C++20 |
| `features/ecs_flow.doh` | `ecs` | `ecs_flow` | C++20 |
| `features/experimental/package.doh` (engine SDK) | `direct` | `package` | C++20 |
| `features/experimental/readonly.doh` | `direct` | `readonly` | C++20 |

## Choose which binary code to link

Compact stores a visitor callback in each field descriptor. Ordinary fields of
the same C++ type share that function. A bitfield needs its own accessor.
This supports runtime field lookup and visitors even when a caller only knows
the field name.

Direct adds a second table. It handles contiguous POD fields in one copy and
uses template specializations for complex types. A field such as
`std::vector<int>` refers to a shared pair of save and load functions. A live
table can keep both functions linked even when the application only inspects
the schema.

For Direct reflection, ECS, JSON or XML without Direct binary archives,
define `OPCPP_DIRECT_NO_BINARY` in your **C++ build**. Apply the same definition
to all translation units that use the generated headers. For example, in CMake

```cmake
target_compile_definitions(game PUBLIC OPCPP_DIRECT_NO_BINARY)
```

Use `/DOPCPP_DIRECT_NO_BINARY` with MSVC or `-DOPCPP_DIRECT_NO_BINARY` with
GCC and Clang. Rebuild the consumers. The same generated headers support both
configurations. Field kinds, offsets, visitors and names stay available.
`field_desc::get_codec()` returns null and the Direct binary entry points
are unavailable. Leave the option off for `visitors/binary_archiver.doh`
with Direct and for the editable package feature.

The maximum starting offset of a reflected member is 4 MiB minus one byte
in Direct and 128 MiB minus one byte in Compact. A generated compile-time
check rejects offsets that would wrap. These limits apply to the member
inside its owner. A vector's separately allocated elements do not count.

## Shrink the registration tables

Define `OPCPP_SMALL_METADATA` in a Compact or Direct C++ build to store
three 16-bit field counts beside the two flags and a 32-bit object size.
The generated registration checks that the type has at most 65,535 fields
including inherited fields and occupies less than 4 GiB. Base offsets keep
their native width. The member offset limits above still apply.

On MSVC x64 with Direct, the class registration shrank from 120 to 96 bytes
and the struct registration from 128 to 104 bytes. This saves space once
per registered type. The separate Direct descriptor, field tables, reflected
instances and binary archive format stay the same. Registry IDs and the
inheritance ranges used by `class_cast` keep their full width.

```cmake
target_compile_definitions(game PUBLIC OPCPP_SMALL_METADATA)
```

Regenerate once after upgrading the dialects. Apply the same definitions
to every C++ target that shares these types, including DLLs, and rebuild
all consumers. Leave the definition unset to keep the original layout.
For a per-entity saving, see [ECS class IDs](ECS.md#class-id-columns).

## Add automatic access checks to .oh methods

Load `features/safety.doh` after Standard, Compact or Direct. It requires
C++20 and exceptions. You can use it without ECS or any field modifiers.
With the feature omitted, methods keep their original C++ expressions.

```sh
opcplusplus --doh opc++directdialect.doh,features/safety.doh --oh game.oh --gd Gen --globmode --force
```

```cpp
opstruct Loadout
{
    std::vector<Weapon*> weapons;
    inline int fire(int i) { return weapons[i]->fire(); }
};
```

For `weapons[i]->fire()`, a negative or out-of-range index throws
`opcpp::BoundsError` (derived from `std::out_of_range`). A valid index
containing a null pointer throws `opcpp::AccessError`. Both expose
`expression` and `where` for diagnostics. The bounds error also records
the sequence size. The index is evaluated once, and an untaken branch
does not run a check.

- Automatic checks cover common `->`, unary `*` and `[]` expressions rooted
  in named parameters or instance fields declared on the same type.
  Pointer checks use `alive()` or a boolean conversion when available.
  A dangling non-null pointer can still pass.
- Integer indexing checks sized random-access ranges such as C arrays,
  vectors, arrays and spans. For raw pointer indexing, pass a `std::span`
  with the correct extent. A checked raw pointer subscript fails to compile.
  Associative containers and unsupported subscript types keep their own
  semantics and receive no bounds check.
- The transform recognizes a subset of C++ syntax. Do not rely on automatic
  checks for locals, arbitrary call results, macros, constructor initializer
  lists, destructors, explicitly `noexcept` methods or external C++ bodies.
  Use `OPCPP_ACCESS(ptr)->fire()` or `OPCPP_INDEX(items, i)` for explicit
  checks where exceptions can propagate. Both helpers come with this layer.
- Define `OPCPP_DISABLE_ACCESS_CHECKS` consistently across translation units
  to turn off runtime checks. [ECS Flow analysis](ECS.md) remains independent.

See the [safety tests](../Test/Suite/Safety) for runnable examples.

## Check an access at runtime

Load `features/checked_access.doh` after a reflection dialect. With C++20
or later you can explicitly mark an access in an `.oh` method or C++ code.

```cpp
OPCPP_ACCESS(target)->Hit();
OPCPP_ACCESS(entity).get<Position>().x = 1;
```

The macro evaluates its argument once. It tests `alive()` when available,
otherwise the value's boolean conversion. A failed check throws
`opcpp::AccessError`, a `std::logic_error` with `expression` and `where`
(a `std::source_location`). Define `OPCPP_ON_ACCESS_ERROR(error)` before
including generated code to log or break on failure. If that hook returns,
the exception still prevents the dereference.

Define `OPCPP_DISABLE_ACCESS_CHECKS` to reduce the macro to its operand.
Use consistent configuration across translation units. A checked handle may
resolve a second time in its own access operator. Existing generation checks
in ECS handles stay in effect in both modes. The runtime check cannot detect
a dangling non-null raw pointer, keep a world alive or synchronize other
threads. It adds no checks to ordinary unmarked expressions.

[Compile-time flow analysis](ECS.md) runs separately. It can flag an
unguarded optional binding. A call to a runtime access macro in an analyzed
update currently falls back to external effects. Use the ordinary system
runner for cross-entity lookups.
