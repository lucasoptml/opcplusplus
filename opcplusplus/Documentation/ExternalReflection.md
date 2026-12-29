# External reflection for existing C++ projects

## Decision

Start with a standalone extractor and generated sidecar headers. An ordinary application can keep its existing C++ compiler, object files, libraries and source layout. The first target is **public data reflection for classes defined in headers**, driven by a per-target manifest. Add source annotations as an optional way to convey the same choices. Keep the existing `.oh` and `.doh` path for code that already uses opC++.

A compiler fork is unnecessary for this scope. Consider front-end integration when the requested feature changes the class definition, participates in overload resolution inside the class, or needs access at a particular point in semantic analysis.

## What works today

[Mesh.hpp](../Test/Suite/Archives/Mesh.hpp) defines an ordinary C++ class with a private owner ID, public vector, string and cache slot, and no default constructor. It includes no opC++ headers. [Mesh.reflect.hpp](../Test/Suite/Archives/Mesh.reflect.hpp) is a **handwritten example of the desired generated output**. [The test](../Test/Suite/Archives/main.cpp) obtains its JSON descriptor, saves and reloads a mesh, accepts reordered keys, maps `name` to `label` and leaves the private ID and transient slot untouched.

The proof uses typed pointer-to-member operations and the JSON visitor's existing owner-pointer codec. There are no baked-in field offsets or cloned types. The application compiler checks the actual member types and access rules. It works on a class with mixed public and private storage. This is a JSON-specific experiment using internal hooks. Automatic extraction, a stable external descriptor API and integration with all other visitors remain design work.

## Three paths

| Path | What changes in the application | Where it fits |
| --- | --- | --- |
| External generator | A manifest, a generation rule and one sidecar include at a reflection use site | First choice for public fields, enums, serialization, inspectors and third-party headers |
| Optional Clang or FTL integration | A controlled extractor or compiler build that recognizes attributes and understands the current declaration | Native diagnostics, lower duplication of parsing, and later declaration generation |
| Compiler fork | A maintained parser or semantic-analysis change, with matching compiler distribution and tooling | Only for behavior the existing extension points cannot express, such as changing an already parsed class's internal semantics |

A fourth option is to parse every raw `.cpp` with the existing opC++ parser. That implies reproducing include search, defines, templates, conditional compilation and name lookup. A compiler-aware extractor can supply the active declarations and leave the dialect engine responsible for policy.

## Proposed first implementation

1. **Opt in per target and configuration.** A small manifest lists owning headers, fully qualified types, field choices and a dialect. For the example it selects `engine::Mesh`, renames `name` to `label`, includes `indices`, marks `cache_slot` transient and omits the owner ID. No edits to third-party headers are required.
2. **Replay the real compilation context.** Use [Clang LibTooling](https://clang.llvm.org/docs/LibTooling.html) with the [compilation database](https://clang.llvm.org/docs/JSONCompilationDatabase.html). Resolve relative paths against each command's directory. Preserve target, language mode, ABI flags, SDK, include order, defines, forced includes and generated headers. Select a real owning translation unit or a target-specific probe that includes the selected headers. Remove link/output flags. Never pick the first entry silently when multiple targets compile a file differently. Diagnose incompatible Clang flags and incomplete parse results.
3. **Extract a small declaration model.** Include the schema version, target/configuration ID, canonical declaration identity, name, kind, source ranges, bases, accessibility, field names and types, cv/ref qualifiers, array extents, bit widths, enumerators and recognized attributes. Retain source spellings for diagnostics. Serialize only the facts the dialect needs. Compiler pointers, layout-specific offsets and full compiler AST dumps stay out of the contract.
4. **Apply the dialect once per target.** Merge repeated header definitions by identity and configuration. Compare structural fingerprints and surface conflicts with both source locations. Resolve renames, exclusions and adapter policy. Feed this into an external declaration mode in opC++ alongside the existing script input. A generated equivalent of the original class definition would introduce duplicate declarations and incorrect identity.
5. **Emit sidecars.** Produce an inline per-header descriptor and optional per-target registration `.cpp` compiled once. The header includes its owning header. Include it before first use of reflection templates. Inline specializations must be identical across translation units. Keep the ordinary business-code translation units independent of the generated header where possible.
6. **Make incremental builds predictable.** Emit a depfile for transitive includes, manifest, dialect graph and generator inputs. Include tool versions and normalized compile arguments in the cache key. Share summaries for identical inputs within a target. Regenerate into a temporary directory and replace only changed outputs. A source that includes the output must never be the sole input required to bootstrap it.

For CMake, start with Ninja or Makefiles and [export compile commands](https://cmake.org/cmake/help/latest/variable/CMAKE_EXPORT_COMPILE_COMMANDS.html). Use [a custom command with declared outputs and a depfile](https://cmake.org/cmake/help/latest/command/add_custom_command.html), one generating target, and an explicit dependency for consumers. The Visual Studio generator needs another source for the compile context, such as a target-specific response file exported by MSBuild or a matching Ninja configuration. A Make project can supply the same response file and include the generated dependencies.

**Scope boundaries.** Support public non-static fields, ordinary enums and known container codecs first. Use accessors or an explicit friend adapter for private state. Handle const members as read-only, bitfields with generated value accessors, and non-default-constructible types via an existing object or explicit factory. Require ownership policy for pointers. Diagnose unsupported unions, unresolved templates, ambiguous bases and configuration-dependent schemas. Restrict translation-unit-local types to an explicit include point in the defining translation unit. Never deduce stable archive IDs from a byte offset.

## Attributes and the embedded path

A possible user-facing spelling is shown below. It is a proposal.

```cpp
struct [[opcpp::reflect]] Vertex {
    [[opcpp::rename("position")]] Vec3 pos;
    [[opcpp::transient]] unsigned upload_slot;
};
```

In a local Clang 16 probe, raw `opcpp::reflect` and `opcpp::rename` were warned about and ignored. The record and fields survived but those attributes were absent from the semantic AST. The equivalent `clang::annotate` markers survived as `AnnotateAttr`. For the first release prefer a manifest, or a project macro expanding to `[[clang::annotate("opcpp.reflect")]]` during extraction and to an empty token sequence during normal compilation. For the literal namespace syntax, a [Clang attribute plugin](https://clang.llvm.org/docs/ClangPlugins.html) can register the spellings in the extractor. Another route is to capture active attribute tokens before they are discarded and attach them by source location. That route needs tests for macro expansion, templates and inactive branches.

For code generated from `.oh` files, Standard, Compact and Direct now provide [optional compiler annotations](CompilerAnnotations.md). The same dialect hook can emit a private tag for a downstream compiler. The proposal above covers extraction from existing C++ headers.

The local opcplusplusFTL checkout already has useful extension points.

- `src/plugin/derive.cpp` recognizes registered attribute namespaces and associates markers with declarations. `src/plugin/view.cpp` builds the plugin-facing model.
- `src/plugin/plugin.h` exposes `Decl`, `Field`, `Type`, `Attr`, `Program` and hooks including `derive`, `collect`, `check` and `emit`. The inspected field record lacks explicit C++ access information. Add that information or require field opt-in before automatically selecting public fields.
- `plugins/build.sh` builds registered plugins into a compiler. Verify the plugin build flags alongside the current `FTLC_OPCPP` driver path. The existing `import "Collada.oh"` mechanism supplies generated script declarations. It does not yet export ordinary C++ records through this adapter.

Try an FTL plugin that emits the same small declaration model as the standalone extractor. Start with an output-file hook for external descriptors. For embedded generation, return **declaration requests** with a target declaration ID, allowed insertion phase, generated C++ or typed operation, and source provenance. The host checks phase and context, parses or constructs the result, and runs ordinary semantic checks. Keep AST ownership in the compiler process. Never replay raw Clang AST nodes into FTL or exchange process addresses. Restrict the first embedded experiment to free functions after a class definition. Class-body injection needs a separate design before layout is frozen.

## Suggested order and acceptance tests

1. Stabilize a format-independent external descriptor API. Generate the existing Mesh proof from the manifest. Require the host header to compile unchanged and the sidecar to work in two translation units under MSVC, GCC and Clang.
2. Run against an unmodified real header with a generated include, a renamed alias, an enum, an inherited public value and a private field. Test conflicting debug/release defines, multiple targets and incremental no-op generation. Measure extraction separately from compilation.
3. Generate adapters for the same schema through JSON, sequential binary and XML. For mapped data, derive an explicit versioned storage schema from the descriptors. Keep engine ownership, persistent IDs, transient state and borrowed views distinct. See [the COLLADA experiment](../Test/Collada/MAPPED.md).
4. Compare the FTL plugin model with the standalone extractor on the same fixtures. Require matching field choices, diagnostics and archive contents before exploring embedded source transformations.
