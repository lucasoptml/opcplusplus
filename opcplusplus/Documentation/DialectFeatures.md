# Discover and compose dialect features

A capability is a case-sensitive name supplied by a dialect. The compiler
checks declarations in the order it reads the `-doh` list and each nested
`opinclude`. You can use your own providers and choose their filenames.

```cpp
// In the provider
requires(direct);
description("Store components in archetype columns and run matching systems.")
implements(ecs);
```

```cpp
// In a consumer
requires(ecs);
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
and a `features` array. Each entry contains a relative `name`, absolute
`path`, summary `description`, per-capability `descriptions`, `implements`,
`requires`, `missing`, `conflicts`, `selected`, `compatible` and `error`.
Filter for `compatible` to show layers that can be appended now. A selected
entry is already present. With no selection the list includes all advertised
features and shows which ones can start a composition. A missing or conflicting
requirement in the selected composition gives a nonzero exit status. Normal
`-printxml` exports also include `Requires` and `Implements` elements.

## Bundled capabilities

| Layer | Requires | Implements |
| --- | --- | --- |
| `opc++dialect.doh` | | `reflection`, `standard` |
| `opc++compactdialect.doh` | | `reflection`, `compact` |
| `opc++directdialect.doh` | | `reflection`, `compact`, `direct` |
| `features/fast_json.doh` | `reflection` | `fast_json` |
| `features/fast_xml.doh` | `reflection` | `fast_xml` |
| `features/checked_access.doh` | `reflection` | `checked_access` |
| `features/ecs.doh` | `direct` | `ecs` |
| `features/ecs2.doh` | `ecs` | `ecs_proxy` |
| `features/ecs_flow.doh` | `ecs` | `ecs_flow` |
| `features/package.doh` (engine SDK) | `direct` | `package` |
| `features/readonly.doh` (engine SDK) | `direct` | `readonly` |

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
