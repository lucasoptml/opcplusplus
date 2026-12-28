# Choosing archive features

Use one main dialect and either or both features. Each feature includes its own visitor. Here is a complete project dialect for Direct with fast JSON and XML.

```cpp
opinclude "opc++directdialect.doh"
opinclude "features/fast_json.doh"
opinclude "features/fast_xml.doh"
```

Or pass exactly those roots on the command line.

```powershell
opcplusplus -d path/to/dialects -doh "opc++directdialect.doh,features/fast_xml.doh,features/fast_json.doh" -oh Example.oh -gd Generated -globmode
```

The features work in either order after the base. Use C++17 or newer and keep the [same single-translation-unit library setup](../../Documentation/Archives.md#add-the-visitors). A binary archive still needs `visitors/binary_archiver.doh`. Replace an existing visitor include when enabling that format's feature. In particular, [ElementTree.doh](ElementTree.doh) already includes both plain visitors.

| Main dialect | [Fast JSON](../../Distribution/opcpp/dialects/features/fast_json.doh) | [Fast XML](../../Distribution/opcpp/dialects/features/fast_xml.doh) |
| --- | --- | --- |
| Standard or Compact | Batched numeric vectors | Batched output of ordinary XML tags |
| Direct | Same, plus generated object field dispatch | Same, plus typed attribute access for custom adapters |

The Direct features share one compiled member walk. Both can generate guarded source for it since opC++ macros are scoped to each root. Keep the same feature configuration across translation units. The older `visitors/fast_json_arrays.doh` and `direct/fast_fields.doh` entry points still support the controlled experiment below. Use those only with plain visitors.

The compiler now follows command-line order, resolving each root locally first and then through `-d`. Repeated normalized top-level paths keep their first position. An `opinclude` remains an explicit inclusion, so include each layer only once. A multi-root build records the selection in `Generated.dialects` alongside the generated files. Reordering or removing roots invalidates the previous selection, including when returning to a single root. Use a separate output directory for each configuration built concurrently.

A project wrapper or an ordered list is enough for these layers. A separate base dialect for every combination would duplicate the definitions. If independent extensions start pulling in overlapping dependencies, the next useful compiler feature would be declarations of required and provided capabilities, with diagnostics for conflicting bases, missing visitors and cycles before C++ generation.

## What changes

- The numeric writer batches digits and separators into a 4 KiB buffer for vectors of integers up to 64 bits, floats and doubles. It uses the scalar number format, writes nonfinite values as `null` and leaves booleans and nonnumeric types on the original path. Floating-point batching depends on the library's `to_chars` support. Readers are unchanged.
- The Direct layer generates typed member visits for reflected classes and structs. JSON uses them for eligible objects while retaining descriptor names, transient-field handling and the existing scalar codecs. Parents or field-count mismatches, including unsupported field layouts, fall back to the table implementation. Incoming keys are matched against the generated field walk. This may cost more for wide objects than the table reader's expected-order cursor.
- For XML, [the DAE adapter](dae.hpp) maps the nine known attributes directly into typed members and uses the same visits on output. Unknown attributes stay in the extra list. Both DAE paths use the same TinyXML-2 parser, numeric conversion and DAE writer. An application with its own XML schema must call the mapping helper to use it.
- Define `OPCPP_NO_FAST_JSON` or `OPCPP_NO_FAST_XML` before including the generated headers to isolate one field path. These defines leave numeric vector batching and ordinary XML tag batching enabled when selected through the features. XML attribute lookup needs reflected names.

## Generic XML and the older element-tree test

The standard XML visitor serializes reflected members with their own tags. The fast XML feature groups indentation, delimiters and a name into a single stream write for common tags, with a fallback for long names or deep nesting. On the [10,000-particle fixture](../Suite/Archives/main.cpp), the 614,516-byte generic XML document took **7.47 ms to write with the plain visitors and 3.23 ms with both features**. Loading took 10.45 ms in each case. The old field mapping plus JSON batching took 7.39 ms to write. This was a local MSVC x64 `/O2` test with six rotated measurements following one warm-up per build. Each measurement was the median of the fixture's seven iterations. See the [fixture build instructions](../../Documentation/Archives.md) and substitute the feature includes for the plain visitors.

The [default benchmark](README.md) now uses reflected document bindings. The earlier field-dispatch test below still uses a handwritten comparison. COLLADA stores named elements, optional attributes and whitespace-separated numeric arrays such as `<float_array>` and `<p>`. The [adapter](dae.hpp) understands that layout, preserves unknown attributes and checks counts. It builds the same owned [Element tree](ElementTree.oh) on every run. The **XML fields** experiment switches only how nine common attributes are read and written. The DAE writer already batches numbers and emits its own tags. The generic tag speedup above does not predict a DAE speedup.

## Reproduce the comparison

Run from the repository root in an x64 MSVC developer shell. Supply a local DAE and a new report path. The input scan is external to the repository.

```powershell
python opcplusplus/Test/Collada/compare_fields.py --opcpp opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe --runs 6 --report painting.json path/to/painting-4.dae
```

[The script](compare_fields.py) builds six executables with one shared simdjson object. Compile-time checks verify the selected paths. Every process reads the **entire** DAE, decodes it, exports and reimports XML, exports and imports JSON, and saves and loads sequential Direct binary. Each round trip compares the full tree, including all indices and float bits. It also checks totals and output lengths across variants. File reads and validation are outside the archive timers. The script warms up each executable once, then rotates the starting variant across six measured rounds. The report retains individual samples.

## Earlier element-tree painting results

Windows x64, MSVC 2022, C++20, `/O2`. All 42 processes verified. The 138,621,876-byte input contained 1,753,529 triangles, 6,462 elements, 7,075,446 floats and 10,521,174 indices. Output lengths were identical across variants at 137,743,111 bytes for XML, 138,915,762 for JSON and 71,235,607 for binary.

Median wall times in milliseconds. XML in reads the original painting. XML again reads the newly written DAE.

| Variant | XML in | XML out | XML again | JSON in | JSON out | Binary in | Binary out |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Table | 687.4 | 319.1 | 693.6 | 278.4 | 326.9 | 27.0 | 19.4 |
| JSON fields | 720.0 | 313.8 | 713.1 | 252.9 | 327.8 | 24.3 | 14.8 |
| XML fields | 711.9 | 316.1 | 703.1 | 255.4 | 328.1 | 25.7 | 16.8 |
| Both field paths | 694.7 | 315.6 | 686.6 | 252.7 | 329.8 | 30.2 | 18.9 |
| Numeric vectors | 727.6 | 311.7 | 718.1 | 258.8 | 297.5 | 26.3 | 17.9 |
| Both + vectors | 688.3 | 315.4 | 699.5 | 258.3 | 292.9 | 26.7 | 17.3 |

Sizes in bytes. Generated source includes both glob indexes and all generated C++ files. Machine code is the PE `.text` virtual size. Build time is one compile and link of the sample per variant, excluding opC++ generation and the shared simdjson compile.

| Variant | Generated source | EXE | Machine code | Extra code | C++ build (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Table | 885,843 | 1,002,496 | 800,100 | 0 | 4.00 |
| JSON fields | 922,054 | 1,010,176 | 807,492 | 7,392 | 4.98 |
| XML fields | 922,089 | 1,003,520 | 800,916 | 816 | 4.54 |
| Both field paths | 922,046 | 1,011,200 | 808,308 | 8,208 | 5.34 |
| Numeric vectors | 911,828 | 1,004,032 | 801,492 | 1,392 | 4.39 |
| Both + vectors | 947,972 | 1,012,736 | 809,572 | 9,472 | 4.89 |

**The repeatable gain was JSON export.** All six vector-only samples (288.1–323.4 ms) beat all six table samples (325.4–341.3 ms). Enabling everything saved another 4.6 ms at the median over vectors alone, with overlapping samples and 8,080 additional bytes of code.

Field dispatch alone did not show a reliable advantage. Even the XML-only variant, which retains the table JSON reader, nearly matched the best JSON import median. XML import was slower in the vector-only executable despite using the unchanged XML path. Treat those differences and the single build timings as local observations. The painting has 17.6 million numeric values but only a few thousand elements. A schema with many small records could have a different tradeoff.
