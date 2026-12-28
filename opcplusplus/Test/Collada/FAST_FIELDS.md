# Choosing archive layers for a whole COLLADA scan

For the painting, use the existing Direct project with **only the numeric JSON writer**. It saved about 29 ms per export for 1,392 extra bytes of machine code. Generate typed field access separately when measuring another schema. Neither option changes the default dialect or requires different archive calls.

## Select one base, then add layers

From this directory, with the rebuilt compiler on PATH, choose one of these invocations. [Collada.doh](Collada.doh) already includes Direct, binary, JSON and XML.

```powershell
opcplusplus -d ../../Distribution/opcpp/dialects -doh "Collada.doh,visitors/fast_json_arrays.doh" -oh Collada.oh -gd Generated -globmode
opcplusplus -d ../../Distribution/opcpp/dialects -doh "Collada.doh,visitors/fast_json_arrays.doh,direct/fast_fields.doh" -oh Collada.oh -gd Generated -globmode
```

Alternatively, keep the same selection in a project file and pass just `-doh Project.doh`. This also avoids depending on multi-file ordering in older compilers.

```cpp
opinclude "opc++directdialect.doh"
opinclude "visitors/binary_archiver.doh"
opinclude "visitors/json_archiver.doh"
opinclude "visitors/xml_archiver.doh"
opinclude "visitors/fast_json_arrays.doh"
opinclude "direct/fast_fields.doh"
```

| Layer | Standard | Compact | Direct | Prerequisite |
| --- | --- | --- | --- | --- |
| [Batched vector output](../../Distribution/opcpp/dialects/visitors/fast_json_arrays.doh) | Yes | Yes | Yes | JSON visitor first |
| [Generated field access](../../Distribution/opcpp/dialects/direct/fast_fields.doh) | No | No | Yes | Place last, after the intended visitors |

The matrix covers the archive layers. The COLLADA adapter itself uses Direct. For another project choose **one** of `opc++dialect.doh`, `opc++compactdialect.doh` or `opc++directdialect.doh`. Use the same layer selection and C++ defines throughout a program.

The compiler now follows command-line order, resolving each root locally first and then through `-d`. Repeated normalized top-level paths keep their first position. An `opinclude` remains an explicit inclusion, so include each layer only once. A multi-root build records the selection in `Generated.dialects` alongside the generated files. Reordering or removing roots invalidates the previous selection, including when returning to a single root. Use a separate output directory for each configuration built concurrently.

A project wrapper or an ordered list is enough for these layers. A separate base dialect for every combination would duplicate the definitions. If independent extensions start pulling in overlapping dependencies, the next useful compiler feature would be declarations of required and provided capabilities, with diagnostics for conflicting bases, missing visitors and cycles before C++ generation.

## What changes

- The numeric writer batches digits and separators into a 4 KiB buffer for vectors of integers up to 64 bits, floats and doubles. It uses the scalar number format, writes nonfinite values as `null` and leaves booleans and nonnumeric types on the original path. Floating-point batching depends on the library's `to_chars` support. Readers are unchanged.
- The Direct layer generates typed member visits for reflected classes and structs. JSON uses them for eligible objects while retaining descriptor names, transient-field handling and the existing scalar codecs. Parents or field-count mismatches, including unsupported field layouts, fall back to the table implementation. Incoming keys are matched against the generated field walk. This may cost more for wide objects than the table reader's expected-order cursor.
- For XML, [the DAE adapter](dae.hpp) maps the nine known attributes directly into typed members and uses the same visits on output. Unknown attributes stay in the extra list. TinyXML-2, numeric text conversion and the general-purpose XML visitor are unchanged. An application with its own XML schema must call the mapping helper to use it.
- Define `OPCPP_NO_FAST_JSON` or `OPCPP_NO_FAST_XML` before including the generated headers to isolate one field path. The numeric writer is independently selected by its own file. XML attribute lookup needs reflected names.

## Reproduce the comparison

Run from the repository root in an x64 MSVC developer shell. Supply a local DAE and a new report path. The input scan is external to the repository.

```powershell
python opcplusplus/Test/Collada/compare_fields.py --opcpp opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe --runs 6 --report painting.json path/to/painting-4.dae
```

[The script](compare_fields.py) builds six executables with one shared simdjson object. Compile-time checks verify the selected paths. Every process reads the **entire** DAE, decodes it, exports and reimports XML, exports and imports JSON, and saves and loads sequential Direct binary. Each round trip compares the full tree, including all indices and float bits. It also checks totals and output lengths across variants. File reads and validation are outside the archive timers. The script warms up each executable once, then rotates the starting variant across six measured rounds. The report retains individual samples.

## Painting results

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
