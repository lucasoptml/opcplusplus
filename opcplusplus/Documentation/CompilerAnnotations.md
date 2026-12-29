# Compiler annotations

Standard, Compact and Direct can mark reflected declarations for a downstream C++ compiler or AST tool. Regenerate the indexes with the updated dialects, then pass `-DOPCPP_ENABLE_ANNOTATIONS` to **Clang** when parsing them. Use a generator that already supports the dialect version you are using. The annotation feature itself requires no changes to the generator.

opC++ already emits `[[opcpp::...]]` attributes for readers that understand that namespace. Stock Clang discards unknown attributes during semantic analysis. The optional path adds `[[clang::annotate("...")]]` to selected declarations, so tools can find `AnnotateAttr` in the AST. It leaves the original attributes in place.

## Mark a computation

In a `.oh` file, select [SoA storage](SoA.md) as usual. A stage is an ordinary function that a tool may want to inspect.

```cpp
SoA opstruct Particle {
    float x;
    float vx;
    float ax;
};

OPCPP_STAGE inline void accelerate(Particle& p, float dt) {
    p.vx += p.ax * dt;
}
```

In C++, include the generated header index before using the macros. A pipeline gives the tool an explicit order to analyze. Calling it runs the original C++.

```cpp
#include "Generated.oohindex"

OPCPP_STAGE inline void move_particle(Particle& p, float dt) {
    p.x += p.vx * dt;
}

OPCPP_PIPELINE inline void advance(Particle& p, float dt) {
    accelerate(p, dt);
    move_particle(p, dt);
}
```

The [six-field example](../Test/Suite/Annotations/fixture.cpp) combines a [stage in a .oh file](../Test/Suite/Annotations/types.oh) with two more stages in C++. No tag is inferred from the function name or signature.

## Choosing a backend

| Build setting | Expansion of `OPCPP_ANNOTATE(tag)` |
| --- | --- |
| Default, including ordinary Clang builds | Empty |
| `OPCPP_ENABLE_ANNOTATIONS` defined on Clang | `[[clang::annotate(tag)]]` |
| Same define on GCC or MSVC | Empty |
| `OPCPP_BACKEND_ANNOTATE(tag)` supplied by a backend | Uses that macro in preference to the Clang spelling |
| opC++ generation with `-noattributes` | Empty even with a backend macro or Clang enabled |

Set the backend macro before including any generated index. It receives one string literal and must be legal after a class key and before a field or function declaration. For example, a compiler that implements `vendor::role` could use `#define OPCPP_BACKEND_ANNOTATE(tag) [[vendor::role(tag)]]`. Keep the settings consistent across a build. For analysis alone, enable them only in a separate parsing pass. Clang can also emit metadata for annotated functions in object code.

A standalone dialect can include [features/annotations.doh](../Distribution/opcpp/dialects/features/annotations.doh) without importing a reflection tier. Use a separate prefix for private roles.

```cpp
opinclude "features/annotations.doh"

structprefix(sim) category simstruct {};
note simstruct::identifier()
{
    struct OPCPP_ANNOTATE("sim.record.v1")
}
```

## Version 1 roles

| Annotation string | Declaration |
| --- | --- |
| `opcpp.record.v1` | `opstruct` or `opclass` definition, including ordinary records without SoA |
| `opcpp.enum.v1` | The generated `openum` wrapper struct |
| `opcpp.soa_owner.v1` | SoA container |
| `opcpp.soa.v1`, `opcpp.soa_const.v1` | Mutable and const pointer views |
| `opcpp.soa_ref.v1`, `opcpp.soa_const_ref.v1` | Mutable and const row proxies |
| `opcpp.column_storage.v1` | Vector member on the owner |
| `opcpp.column.v1` | Column pointer on either view |
| `opcpp.column_ref.v1` | Reference member on either proxy |
| `opcpp.stage.v1`, `opcpp.pipeline.v1` | Functions explicitly marked with `OPCPP_STAGE` or `OPCPP_PIPELINE` |

### Reading the AST

1. Find definitions by role. Follow the generated `value_type` typedef to the canonical record declaration. This handles both `Particle::SoA::View` and storage generated outside the record for inner types.
2. Select only tagged columns. Match each generated field by its name **within that record** to the original field declaration. Keep the resulting declaration identities for the current AST. The view's `count_`, static members and native scratch fields have no column tags. Field names provide no persistent identity across renames.
3. Inspect the actual types. For example, a logical `bool` column uses `soa_bool` storage. Check the representation before substituting a pointer load or store.
4. Resolve the pipeline's calls and inspect visible stage bodies. Derive reads, writes and dependencies from the C++ expressions. Decline a transformation if the code or its effects are unknown.

The annotations make no promise about purity, disjoint pointers, exception behavior or safe reordering. A view can alias. Keep [the existing iteration rules](SoA.md) and preserve the original path whenever a transformation cannot be proved safe. This interface supplies metadata only. It performs no loop fusion, vectorization or compiler-specific lowering.

## Verify with Clang

Run the following from the repository root with a built opC++ executable and Clang on the path.

```sh
python opcplusplus/Test/Suite/Annotations/test.py --opcpp /path/to/opcplusplus --clang clang++
```

The test inspects declaration/tag pairs for all three tiers, including the default, opt-in, custom backend and stripped modes. For cross-host testing, generate [types.oh](../Test/Suite/Annotations/types.oh) twice with the same dialect and `-globmode`, using `-noattributes` on the second invocation. Supply the two index directories as `--generated Gen GenStripped` in place of `--opcpp`.
