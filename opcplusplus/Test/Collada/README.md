# COLLADA archive benchmark

This C++20 example uses the Direct dialect. It reads real COLLADA 1.4.1 and 1.5.0 documents, writes a DAE and reads it back, then exercises the opC++ JSON and sequential binary visitors on the same tree. [Collada.oh](Collada.oh) and parts of the adapter follow the opcplusplusFTL COLLADA sample. See [NOTICE](NOTICE).

Run from the repository root with an existing opC++ executable and Python 3.9+. On Windows use an x64 MSVC developer shell.

```powershell
python opcplusplus/Test/Collada/benchmark.py --opcpp opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe C:/assets/scan.dae C:/assets/animation.dae
```

On Linux, use `python3 opcplusplus/Test/Collada/benchmark.py --opcpp build/opcplusplus /path/to/asset.dae`. Set `--cxx` to select the host compiler. The runner uses a temporary build directory. No asset is bundled. Only run this experiment on trusted local data.

See the [mapped cache experiment](MAPPED.md) for a standalone reader, writer, file layout and comparison against the existing sequential format.

## What is timed

Each run imports the original input into a fresh owned tree. Export and import timers use memory buffers. File reading is reported separately. Each exported representation is decoded into another fresh tree, then every attribute, child, string, index and float bit pattern is compared outside the timers. Binary input must be fully consumed. JSON input includes copying into padded storage. Buffer reservation is inside each export timer. The generated C++ and executable are built once before timing.

COLLADA uses tag names, optional attributes and whitespace-separated arrays. The XML adapter uses the visitor's bundled TinyXML-2, Direct descriptors for common attributes, the XML escaping helpers, and batched numeric conversion. It produces a DAE, distinct from a generic XML dump of the C++ fields. The tree retains explicit default attributes and extra attributes. It decodes `float_array`, `int_array`, `p`, `v` and `vcount`. It validates numeric array and triangle counts. It skips layout, comments and processing instructions, rejects mixed element/text content and does not implement complete XSD validation or scene resolution.

## Optional archive layers

See [the whole-painting comparison](FAST_FIELDS.md) for the ordered `-doh` list, the equivalent project wrapper, and the measured runtime and code size of generated field access and batched JSON vectors. Run [compare_fields.py](compare_fields.py) to repeat the six-way test on a single file.

## Where to optimize next

1. **Repeated loads.** Convert interchange data once. Open the mapped cache for selective, read-only access. Use [explicit array ownership](MAPPED.md#edit-one-array) for sparse edits and Direct binary for fully editable loads. Measure cold storage, warm opening, first useful access and full traversal separately.
2. **First import.** Split the painting's XML time into parsing, DOM traversal, number conversion and allocation. Compare a streaming reader that fills reserved ranges directly with the current TinyXML-2 adapter. Check identical values, invalid inputs and retained metadata before timing. Profile JSON with the same breakdown, including input padding and parser reuse.
3. **Text output.** Measure a pre-sized output buffer, bulk integer formatting and float conversion separately. For large independent arrays, test per-worker chunks with deterministic concatenation. Include temporary memory, code size and final copy time in the comparison.
4. **CPU-specific code.** Inspect [compiler vectorization reports](https://llvm.org/docs/Vectorizers.html) and generated code first. Test SIMD only on a measured hot loop such as delimiter scanning or batches of decimal integers. Compare scalar, x86 AVX2 and Arm NEON implementations with a portable fallback. Preserve overflow checks, exact float round trips, malformed input behavior and safe tails. [MSVC inline assembly](https://learn.microsoft.com/en-us/cpp/assembler/inline/inline-assembler?view=msvc-170) is unavailable for x64 and Arm.

## Local baseline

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
