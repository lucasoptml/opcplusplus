# Reflected XML benchmark

The default [runner](benchmark.py) compiles [Oh/Collada.oh](../../Oh/Collada.oh) with
[Collada.doh](Collada.doh). The C++20 sample binds the document to the nested
`ColladaFile1_4_1` declarations. Both the field bindings and the fast numeric
list path are part of [the shared XML feature](../../Documentation/Archives.md#bind-an-xml-document-to-a-reflected-type).
[The benchmark](reflected.cpp) supplies a root name, checks geometry and skinning,
and uses the same object for XML, JSON and sequential Direct binary.

```cpp
ColladaFile1_4_1 scene;
opcpp::xml::load_xml(input, "COLLADA", scene);
std::string output;
opcpp::xml::save_xml(output, "COLLADA", scene);
```

From the repository root in an x64 MSVC developer shell, use a current compiler
build with the nested-type fixes and Python 3.9+. Omit the asset to run the
bundled scene. Use `--compare` to build both implementations, then measure
the typed model, the handwritten tree and its mapped cache on the same inputs.

```powershell
$opcpp = "opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe"
python opcplusplus/Test/Collada/benchmark.py --opcpp $opcpp
python opcplusplus/Test/Collada/benchmark.py --opcpp $opcpp --compare --runs 5 C:/assets/animation.dae C:/assets/painting-4.dae
```

On Linux use `python3`, `--opcpp build/opcplusplus` and your local input path.
Set `--cxx` to select a C++ compiler. All generated files and the verification
export are kept in a temporary directory.

## Model and validation

[Collada.oh](../../Oh/Collada.oh) is the portable COLLADA 1.4.1 example. The same
source, array and accessor declarations describe geometry, skinning and animation.
The original [engine-specific conversion helpers](../../Oh/Legacy/Collada.oh.in)
remain available for reference. [HugeCollada.oh](../../Oh/HugeCollada.oh) is
a separate compiler stress input repeating the legacy declarations 29 times.

[HingedBanner.dae](HingedBanner.dae) is an original, self-contained test scene.
A two-joint skeleton bends the upper half of a textured mesh by 60 degrees
and returns it to its rest pose over one second. A second mesh forms a stand.
The 182 elements include a triangle list, a quad polylist, UVs, normals, materials,
an embedded 2×2 PNG data URI, a directional light, a camera, nested animation,
a clip, joint IDs, inverse bind matrices and eight influences for six vertices.
The camera has a translate/rotate/translate stack so grouping identical tags
would change its position. The input and the generated XML export were checked
against the [Khronos 1.4.1 XSD](https://www.khronos.org/files/collada_schema_1_4_1.xsd).
The benchmark itself needs no network access or XSD dependency.

Two generic bindings matter here. `xml_name("source")` maps the skin's source
children separately from its source attribute, keeping JSON keys distinct.
`xml_order` preserves the order of transforms, mesh children and root libraries
through all three archives. If editing those groups, update the order vector to
match, or clear it to emit declaration order.

This example covers a subset of 1.4.1. For example, physics, morph controllers,
vendor extensions and arbitrary shader profiles are outside the model. Unknown
fields are rejected. The example handles archival data only. It does not resolve
URLs, apply poses, render the scene or implement general XSD validation.

The typed runner warms up once and alternates the order of its two XML readers.
Both create a fresh DOM and typed object. The standard mode uses `std::from_chars`
for every list number. The fast mode handles short integers and exactly
representable decimal operands directly, with the same standard fallback.
Input file I/O, comparisons and scene checks are outside the timers. The harness
checks triangle indices, polygon and weight tuple counts, and bind matrix length.
It checks the expected scene counts for the bundled asset. Each XML, JSON and
binary round trip has to reproduce the same canonical XML bytes. The binary
reader must consume the entire buffer.

[An independent Python check](verify_xml.py) compares the input and exported
XML trees in order. It accepts whitespace between tokens and equivalent integer
and binary32 spellings, including the clip start and end times. Other attributes
must match exactly. Comments and processing instructions are outside the model.

## Float array writer

The XML document and JSON vector writers now share [binary32 formatting](../../Distribution/opcpp/dialects/features/detail/array_chars.hpp).
This is a separate before/after run on the same three inputs. Both versions
include the integer fast path. The baseline at `2a7a0f8` uses `std::to_chars`
for every float. Measurements are medians in milliseconds over five runs after
warm-up, MSVC 2022 x64 `/O2`, with both processes on the same logical processor.
Each timer includes reservation of the output buffer.

| Asset | XML before | XML after | JSON before | JSON after |
| --- | ---: | ---: | ---: | ---: |
| Painting | 217.83 | 149.69 | 214.01 | 151.00 |
| Beakiez animation | 2.176 | 1.896 | 2.257 | 2.064 |
| Hinged banner | 0.026 | 0.022 | 0.035 | 0.035 |

The painting took 31.3% less time to export as XML and 29.4% less time as
JSON. Both XML and JSON exports were byte-identical to their respective
baselines on all three assets.
JSON, binary and XML round trips all reproduced the same canonical XML.
The painting's XML and JSON outputs remained 137,740,489 and 137,809,839 bytes.
In this run, XML import took 300.81 ms, including a median 88.70 ms parsing
and 207.33 ms binding. JSON import took 253.11 ms. A separate reader fix accepts
the shortest decimal form of the largest finite float in JSON.

The bundled [simdjson formatter](../../Distribution/opcpp/headers/simdjson/simdjson.cpp)
accepts a `double`. Widening `0.1f` produces `0.10000000149011612`. In a separate
test of just the painting's 7,075,446 floats, including a space after each token,
simdjson took 131 ms versus 163 ms for the standard float formatter, but emitted
136,837,397 bytes versus 65,205,151. The direct binary32 prototype took 97 ms
and preserved the text. The shipping implementation uses no private simdjson
APIs or additional dependencies.

The [exhaustive test](../Suite/Archives/check_float_writer.cpp) checks all
444,627,694 accelerated inputs, counting both signs, against the platform's
`std::to_chars` and checks the fallback boundaries. It passed on MSVC and
GCC under WSL. Run it separately from the normal suite in an x64 developer
shell from the repository root.

```powershell
cl /nologo /std:c++17 /EHsc /O2 opcplusplus/Test/Suite/Archives/check_float_writer.cpp
.\check_float_writer.exe
```

## Restored schema measurements

This earlier comparison at `2a7a0f8` predates the float array writer.
Local medians in milliseconds from five measured runs on Windows x64, MSVC
2022, C++20, `/O2`. All timed processes in this comparison were restricted to
the same logical processor. The default runner leaves CPU affinity alone.
The painting is the complete 138,621,876-byte scan with 1,753,529 triangles,
7,075,446 geometry floats and 10,521,174 indices. The local Beakiez animation
has 14,641 elements, 536 channels, one clip and 10,962 skin influences.
Only the banner is included in this repository.

| Asset | Representation | XML in | XML out | JSON in | JSON out | Direct in | Direct out |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Painting | Reflected | 301.96 | 213.26 | 241.89 | 203.91 | 22.85 | 17.34 |
| Painting | Handwritten tree | 673.91 | 298.01 | 229.52 | 316.72 | 23.24 | 14.79 |
| Beakiez | Reflected | 10.02 | 2.10 | 4.55 | 2.30 | 1.42 | 0.921 |
| Beakiez | Handwritten tree | 12.62 | 6.51 | 11.51 | 9.21 | 3.35 | 3.80 |
| Banner | Reflected | 0.118 | 0.019 | 0.087 | 0.036 | 0.025 | 0.017 |
| Banner | Handwritten tree | 0.118 | 0.060 | 0.153 | 0.101 | 0.030 | 0.050 |

Both harnesses include reserving the input byte count in the Direct save timer.
They consume the same DAE. The handwritten comparison builds a different C++
tree, so the JSON and binary representations differ. Its XML adapter is handwritten. The handwritten tree uses the ordinary JSON and Direct visitors.
These are end-to-end comparisons. They do not isolate reflection overhead.
The reflected painting import took 684.62 ms with standard number conversion
in the same executable. The fast import's median parse time was 86.18 ms and
its median binding time was 211.54 ms. The total also includes DOM destruction.

A separate clean build of the restored model before the integer writer change
took 1.17 s for opC++ generation and 76.34 s for MSVC compile and link including
simdjson. The corresponding tree times were 0.31 s and 54.51 s. Absolute times
varied substantially between runs on this machine.

### Text writers

The fast XML and JSON features share a [decimal writer](../../Distribution/opcpp/dialects/features/detail/array_chars.hpp)
for vectors of 32-bit `int` and `unsigned int`. It writes digit pairs into the
existing block buffers. Floating-point values used the standard library in this run.
With the same restored model, the previous painting XML export took
263.71 ms and JSON took 247.43 ms.
The measured medians fell by 19.1% and 17.6% respectively.
Both versions emitted identical XML bytes. The new reflected painting export
was 137,740,489 bytes for XML, 137,809,839 for JSON and 70,538,106 for Direct.

### Mapped cache timings

The [mapped cache](MAPPED.md) is still specific to the handwritten tree.
Encode builds a contiguous image in memory. The file write is a single sample
including close, without a durability flush. Open maps and validates the
directory. Scan includes opening and reading every numeric value. The final
column decodes the sequential Direct file through a mapping into a fresh,
editable tree. The other read columns leave the arrays in the file. Recently
written files may be warm in the OS cache.

| Asset | Encode | First file write | Open | Open + scan | Direct mapped to owned |
| --- | ---: | ---: | ---: | ---: | ---: |
| Painting | 15.30 | 542.56 | 0.551 | 20.78 | 43.57 |
| Beakiez | 2.06 | 3.20 | 1.06 | 1.31 | 4.23 |
| Banner | 0.029 | 0.199 | 0.060 | 0.062 | 0.093 |

## Previous whole-painting measurements

These measurements used the earlier, reduced model at `053feae`.

The 138,621,876-byte file has 6,462 elements, 449 cameras, 450 top-level scene
nodes and 18 triangle groups. The geometry contains 1,753,529 triangles,
7,075,446 source floats and 10,521,174 indices. These are local medians in
milliseconds for six measured runs with MSVC 2022 x64, C++20 and `/O2`.

| Build | Standard XML in | Fast XML in | XML out | JSON in | JSON out | Binary in | Binary out |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Development run | 665.47 | 294.02 | 259.64 | 242.77 | 255.53 | 21.56 | 43.25 |
| Clean runner | 1,456.78 | 781.19 | 471.32 | 434.80 | 436.07 | 23.96 | 57.53 |

The short-number path reduced median whole-document import time by 56% and
46% respectively. It won each of the twelve measured pairs. Absolute times
varied widely between sessions. Compare columns within a row. These numbers
do not isolate a difference between compilers or XML parsers. Both runs used
the same TinyXML-2 library, reflected schema and data. In the clean run, the
fast path spent 234.05 ms in the initial parse and 525.01 ms in binding,
including lazy text processing. Total import also includes DOM destruction.

The exported XML, JSON and binary were 137,740,489, 137,741,586 and 70,485,358
bytes respectively. A clean local build took 0.47 s for opC++ generation and
64.30 s for one C++ compile and link including simdjson. A separate Linux GCC
correctness run under WSL produced identical XML bytes.

## Earlier handwritten comparison

`--tree` selects the older [element tree](ElementTree.oh) and [handwritten DAE
adapter](dae.hpp). That implementation was adapted from the opcplusplusFTL
example. See [NOTICE](NOTICE). The [mapped cache experiment](MAPPED.md) and
the [earlier field-dispatch comparison](FAST_FIELDS.md) use this implementation.
Both `--mapped` and `--save-cache` automatically select it.

```powershell
python opcplusplus/Test/Collada/benchmark.py --tree --opcpp opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe C:/assets/painting-4.dae
```

### What the comparison measures

Each run imports the original input into a fresh owned tree. Export and import timers use memory buffers. File reading is reported separately. Each exported representation is decoded into another fresh tree, then every attribute, child, string, index and float bit pattern is compared outside the timers. Binary input must be fully consumed. JSON input includes copying into padded storage. Buffer reservation is inside each export timer. The generated C++ and executable are built once before timing.

COLLADA uses tag names, optional attributes and whitespace-separated arrays. The XML adapter uses the visitor's bundled TinyXML-2, Direct descriptors for common attributes, the XML escaping helpers, and batched numeric conversion. It produces a DAE, distinct from a generic XML dump of the C++ fields. The tree retains explicit default attributes and extra attributes. It decodes `float_array`, `int_array`, `p`, `v` and `vcount`. It validates numeric array and triangle counts. It skips layout, comments and processing instructions, rejects mixed element/text content and does not implement complete XSD validation or scene resolution.

### Optional archive layers

See [the whole-painting comparison](FAST_FIELDS.md) for the ordered `-doh` list, the equivalent project wrapper, and the measured runtime and code size of generated field access and batched JSON vectors. Run [compare_fields.py](compare_fields.py) to repeat the six-way test on a single file.

## Where to optimize next

1. **Repeated loads.** Convert interchange data once. Open the mapped cache for selective, read-only access. Use [explicit array ownership](MAPPED.md#edit-one-array) for sparse edits and Direct binary for fully editable loads. Measure cold storage, warm opening, first useful access and full traversal separately.
2. **First import.** Split the painting's XML time into parsing, DOM traversal, number conversion and allocation. Compare a streaming reader that fills reserved ranges directly with the current TinyXML-2 adapter. Check identical values, invalid inputs and retained metadata before timing. Profile JSON with the same breakdown, including input padding and parser reuse.
3. **Text output.** Keep the byte-compatibility test for float arrays. Measure parallel formatting of independent arrays only if export still dominates. Include peak temporary storage, code size and deterministic concatenation costs.
4. **CPU-specific code.** Inspect [compiler vectorization reports](https://llvm.org/docs/Vectorizers.html) and generated code first. Test SIMD only on a measured hot loop such as delimiter scanning or batches of decimal integers. Compare scalar, x86 AVX2 and Arm NEON implementations with a portable fallback. Preserve overflow checks, exact float round trips, malformed input behavior and safe tails. [MSVC inline assembly](https://learn.microsoft.com/en-us/cpp/assembler/inline/inline-assembler?view=msvc-170) is unavailable for x64 and Arm.

### Historical element-tree timings

Windows x64 MSVC 2022 `/O2`, five iterations per asset, medians in ms. Sizes are decimal MB. Import in the XML column uses the original DAE. Exported XML is independently imported and compared in every run.

| Asset | Source MB | XML in | XML out | JSON in | JSON out | Direct in | Direct out |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Photogrammetry scan, 1,753,529 triangles | 138.62 | 693.17 | 316.90 | 261.60 | 327.48 | 23.94 | 16.54 |
| Beakiez animation, 14,641 elements | 1.72 | 13.16 | 6.54 | 11.48 | 9.60 | 3.18 | 3.20 |
| Generated grid, 2,097,152 triangles | 177.28 | 751.64 | 315.68 | 389.44 | 314.44 | 31.04 | 23.65 |

| Asset | DAE export MB | JSON MB | Direct MB | DAE reimport ms |
| --- | ---: | ---: | ---: | ---: |
| Scan | 137.74 | 138.92 | 71.24 | 702.38 |
| Animation | 1.45 | 4.05 | 2.72 | 12.27 |
| Grid | 176.73 | 176.74 | 109.12 | 754.02 |

The scan contained 6,462 nodes, 7,075,446 floats and 10,521,174 indices. Its arrays account for 70.39 MB of 32-bit payloads. The animation contained only 30,704 floats and 29,206 indices. Repeating the fixed element schema dominates that file. Each result is local to this workload, compiler and machine.

## Editable and read-only numeric packages

With a [staged package SDK](../../Documentation/Packages.md), pass
`--package-sdk <sdk>` and `--opcpp <sdk>/bin/opcplusplus` to `benchmark.py`.
The benchmark adds the package feature to the temporary Direct dialect. It
verifies each reconstructed scene by exporting XML, and checks that mesh
source floats and triangle indices stay attached to package storage.

On Windows x64 with MSVC /O2, five iterations after warm-up on the
138,621,876-byte painting gave these medians for a 70,545,954-byte v2
package. All paths used the same reflected model and unchanged .oh file.

| Operation | Median (ms) |
| --- | ---: |
| Sequential binary save / load | 14.22 / 21.12 |
| Direct binary save / load | 13.38 / 22.11 |
| Package save / editable load | 14.18 / 13.76 |
| Read-only open from resident bytes | 0.38 |
| Read-only open from a warm file mapping | 0.50 |
| Instantiate an editable scene from that mapping | 13.49 |
| Additional CRC32C pass (x64 SSE4.2) | 7.28 |
| Additional SHA-256 pass (Windows CNG) | 32.20 |

Open times include structural validation and object metadata reconstruction.
They exclude the subsequent full traversal, cold disk I/O, export checks
and optional integrity passes. The mapping is backed by a temporary file
written during warm-up. Both checksum measurements cover every byte of the
resident image. Hashing at open time can bring otherwise lazy pages into memory.

The animated, skinned banner produced a 6,007-byte package. Read-only open
from memory took 0.018 ms and file mapping took 0.138 ms. For small inputs
the cost of opening a file can exceed the cost of a simple editable load.

## Lazy typed views with readonly.doh

Run `python benchmark.py --opcpp <compiler> --readonly --runs 5 [asset.dae]`
from this directory. This adds `features/readonly.doh` to the temporary Direct
dialect and uses the unchanged reflected COLLADA model. The standalone test
has no dependency on EASTL or a staged package SDK.

Windows x64 MSVC /O2 medians over five measured runs after warm-up follow.
The full comparison visits every stored field, including optional children,
string arrays, animation and skin records, and compares all numeric buffers
against the XML-loaded scene. No reconstructed object tree is needed.

| Asset | OPR1 bytes | Save | Warm map and root | First mesh sample | Full comparison |
| --- | ---: | ---: | ---: | ---: | ---: |
| HingedBanner | 17,280 | 0.019 ms | 0.100 ms | 0.0017 ms | 0.011 ms |
| Painting | 70,803,200 | 12.631 ms | 0.127 ms | 0.0039 ms | 20.845 ms |

The sample checks the version and follows the first geometry's first source
to a single float when present. The full comparison includes reading the
reference scene. The warm open excludes the full checksum pass and any cold
storage latency. Save time measures the in-memory writer. This proof of
concept favors sparse reads. Its field directories can outweigh the data
itself for small scenes.
