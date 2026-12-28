# A read-only mapped archive for COLLADA

This prototype uses the [handwritten element-tree comparison](README.md#earlier-handwritten-comparison). The earlier benchmark found that 70.39 MB of the scan's 71.24 MB Direct archive is float and index data. The prototype keeps those arrays in the file. A reader can use a node ID to read one value without materializing the preceding elements. The existing Direct binary format remains available for programs that need a writable tree.

## Use it

From the repository root in an x64 MSVC developer shell, choose an unused output path.

```powershell
python opcplusplus/Test/Collada/benchmark.py --opcpp opcplusplus/Distribution/bin/win32/Release/opcplusplus.exe --save-cache scan.opdae C:/assets/scan.dae
cl /nologo /EHsc /std:c++20 /O2 opcplusplus/Test/Collada/read_cache.cpp
.\read_cache.exe scan.opdae 0
```

The runner also writes `scan.opdae.direct` for the sequential comparison. To time several inputs without retaining the files, use `--mapped` in place of `--save-cache scan.opdae`. The test performs a full comparison and corruption checks. The standalone [reader](read_cache.cpp) needs only C++20 and the two local reader headers. On Linux, compile it with `c++ -std=c++20 -O2 opcplusplus/Test/Collada/read_cache.cpp -o read_cache`.

```cpp
// Save from the reflected, owned tree.
auto image = dae_cache::encode(root);
dae_cache::write_new("level.opdae", image.bytes());

// The application can open a previously saved cache independently.
dae_cache::Archive cache("level.opdae");
const auto& view = cache.get();
auto rootRecord = view.node(0);
if (rootRecord.children.count) {
    auto child = view.child(0, 0);
    auto tag = view.text(child.tag);
}
```

Keep the archive alive for the lifetime of every borrowed range. IDs are local to one file. The example reports the ID of the largest index array so the standalone consumer can go directly to it. A future asset directory could map stable COLLADA IDs to these local IDs. Today a name lookup needs a metadata search.

## Edit one array

The cache stores a range of numbers for a vector. The C++ vector object itself, its allocation and its capacity only exist in the owning application. A read of `numbers[i]` copies a single value out of the mapped bytes. The archive also exposes a checked range as read-only bytes for bulk consumers.

Use `to_vector()` to detach one array when an editor needs ownership. It constructs a normal vector and copies the payload into its storage. This is an explicit copy. The vector can resize and survive the closing of the archive.

```cpp
std::vector<int> edited;
{
    dae_cache::Archive cache("level.opdae");
    const auto& view = cache.get();
    auto node = view.node(mesh_index_node_id);
    auto original = view.indices(node.indices);
    edited = original.to_vector();
    if (!edited.empty()) edited[0] = 42;
    // original still sees the immutable file contents.
}
// edited now owns its storage.
```

Here `mesh_index_node_id` is the local ID of a node containing indices. The painting's largest index array used 865,098 integers (3,460,392 bytes) out of a 71,859,160-byte cache. The benchmark edits and grows a detached copy of that array outside the timers and checks the original. Small synthetic cases cover empty arrays and bitwise copying of floats as well.

For a fully editable tree, load the sequential Direct archive. Even with a mapped input, that decoder builds owned strings, vectors and child objects. Its vector codec copies scalar payloads into live vector storage and decodes complex elements individually. Neither reader patches the private pointer fields of an STL object.

### Proposed field policies

Keep one portable file layout. Let the consumer choose how to open it, with optional per-field defaults in the dialect. The names below are design suggestions. There are no new modifier keywords in this release.

| Access pattern | Proposed API | Storage and lifetime |
| --- | --- | --- |
| Read-only asset | `view()` | Validated ranges and string views borrow a live archive. |
| Occasional edits | `edit()` | Detach just the requested field on the first edit. Keep the owned replacement in a per-document overlay keyed by node ID and field ID. Reads check that overlay first. |
| Frequent edits | `materialize()` | Create all required owned fields up front. Use a per-document arena or reusable allocations if measurements justify it. |

An explicit edit method avoids detaching on an innocent read through a non-const object. Mutable access to an owned vector follows normal iterator and reference invalidation rules. A document holding borrowed ranges must also hold the mapping alive. An already issued read-only view can stay a snapshot of the original.

Start the editor with numeric replacements of the same length. For resizing, validate related counts, triangle widths and references before saving. The current writer accepts an owned tree. A future overlay writer should plan a new image using updated lengths, stream unchanged sections from the original and write changed sections from the overlay. Verify the new image before publishing it, keeping the previous file available to readers. A private writable OS mapping could cover fixed-size patches, but it cannot grow a range or persist an edit by itself. In-place updates to shared files introduce consistency and crash recovery issues.

## Measurements

Windows x64 MSVC 2022 `/O2`, five runs, medians in ms. Files were created before reopening them, so the OS page cache could help. Each sample remaps the file. Both Direct columns include constructing and populating an owned tree. The mapped view leaves the data in the file.

| Workload | Cache MB | Encode | File read + Direct decode | Mapped Direct decode | Open + validate | Open + last index | Open + full numeric scan |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Scan | 71.86 | 13.75 | 82.76 | 48.56 | 0.76 | 0.76 | 24.21 |
| Animation | 4.19 | 2.56 | 6.42 | 5.24 | 1.19 | 1.19 | 1.43 |
| Grid | 109.13 | 20.32 | 127.11 | 67.98 | 0.28 | 0.28 | 34.77 |

Encode includes planning, allocating and filling one memory buffer. The one-time file write is reported separately. It varied considerably on this volume. The scan's first write took 789 ms in this run, including close, without a durability flush. The experiment measures warm reads. It does not establish cold-storage latency.

The last-index measurement includes mapping, checking the entire metadata directory and reading the final value in a preselected array. For the scan this was entry 865,097 in node 3,891. The full scan sums the bit patterns of **every** float and integer, including page faults during access. It includes opening and sampling. A separate reverse-order comparison checks every child, scalar, attribute, string and numeric byte against the source. Linux GCC under WSL and Windows MSVC produced byte-identical files for both real assets. Results on the WSL Windows mount were dominated by I/O. macOS is untested.

## Version 1 format

[Writer](mapped_writer.hpp) and [reader](mapped_view.hpp) share a checked section planner. Supported hosts are 64-bit little-endian with IEEE-754 binary32 and 32-bit integers. Layout assertions enforce the fixed sizes. A version change is required for any incompatible schema change, including a change in the attribute presence-bit order.

| Section | Layout |
| --- | --- |
| Header | 64 bytes. `OPDAEMAP`, u32 version, u32 node size, then six u64 values for file bytes, nodes, extra attributes, string bytes, floats and indices. |
| Nodes | 208 bytes each in breadth-first order, with root at index 0. Eight string ranges, four ranges for children, extras, floats and indices, then four u32 values for presence, count, offset and stride. |
| Extra attributes | Two string ranges per entry. |
| String storage | Concatenated UTF-8 bytes, length-delimited. No terminator is required. |
| Numeric storage | Separate float and signed index slabs, each starting on a 64-byte boundary. Padding is zeroed. |

Each range is a pair of u64 values giving the first element and count relative to its section. String indices count bytes. The save pass assigns child IDs and measures the sections before emission. It copies each numeric array once. The reader validates section sizes with division before multiplication, rejects truncation and trailing bytes, and checks that all ranges partition their sections. Breadth-first child ranges enforce a single connected tree without cycles or shared children.

Opening costs O(nodes + extra attributes) and constant auxiliary storage. No node pointers are patched. A fixed node lookup and indexed scalar access are O(1). Strings are borrowed `std::string_view` values. Numeric ranges expose read-only bytes, checked indexing and sequential iteration. Small `memcpy` loads avoid treating the mapped bytes as live C++ objects. Raw addresses, allocator state, native STL containers and vtables are never persisted.

[Mapping](mapped_file.hpp) owns a read-only [Windows file view](https://learn.microsoft.com/en-us/windows/win32/memory/creating-a-view-within-a-file) or a private [POSIX mapping](https://man7.org/linux/man-pages/man2/mmap.2.html). Backing files must remain immutable while mapped. The sample creates new files exclusively. For production, write to a unique temporary path, verify, then publish a new version atomically and retain existing mappings. A crash may leave an incomplete sample file. Bounds checks protect structure, and there is no payload checksum, origin authentication or DAE semantic validation in this reader. Rebuild the cache from a trusted source on version mismatch.

## Beakiez and generalization

I inspected the existing compiler XML for 66 BeakiezGame `.oh` files, excluding nested includes and function arguments. The 1,488 local object data declarations included 415 marked transient, 281 mentioning `ref`, 109 `opString`, 70 `opArray`, 19 `opList`, 16 `opMap` and 5 `opSet`. Counts overlap. This was a schema audit. The game object graph has not been serialized by this prototype.

- `Mealie.oh` stores `StomachSupportNames` as an array of static strings and marks the array of support actor pointers transient. Store string IDs or ranges, then rebuild runtime actor links on activation.
- `Balloon.oh` contains `opArray<float> Phases` and `opArray<opVector> Directions`. Use typed ranges with defined component order and width. A compiler's vector padding is outside the file contract.
- For persistent `ref<T>`, assign file-local object IDs before writing payloads. Reserve a null ID. Validate target type and bounds, and use an ID-to-live-object table for lazily instantiated objects. This handles aliases and cycles independently of the containment tree.
- Skip transient and native engine state. Rebuild handles, physics objects and caches through explicit initialization hooks. Freeze maps and sets as sorted arrays with defined key order where appropriate. Keep insertion order for lists.
- For editable data, materialize only touched objects into ordinary containers or an optional `std::pmr` arena. Keep an overlay keyed by object ID. No EASTL migration is needed. An arena helps group live allocations. It does not make stored STL pointers portable.

The current animation cache is 4.19 MB versus 2.72 MB for Direct. Its 14,641 fixed records alone take 3.05 MB. Before generalizing this format, measure a compact node directory with optional attribute blocks and interned names. For large meshes, prioritize an ID directory and direct streaming to a staged file to avoid keeping a second full-sized output buffer. A general dialect should generate the view and writer from the same explicit schema, version it, and keep the sequential visitor as a separate format.
