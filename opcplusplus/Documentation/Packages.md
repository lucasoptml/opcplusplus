# Editable and read-only packages for the Direct dialect

The package SDK includes the opC++ dialects, matching C++ headers and the EA licenses.
A binary SDK also has the matching compiler in `bin/`. Start with the example in
`example/` in the SDK or `opcplusplus/Test/Package/` in a checkout.

## Opt in

Add one feature to the project's Direct dialect. Keep other archive includes if you use them.

```cpp
opinclude "opc++directdialect.doh"
opinclude "features/package.doh"
```

Keep writing ordinary declarations in the .oh file.

```cpp
opstruct Mesh
{
    std::vector<float> positions;
    std::vector<unsigned int> indices;
    std::string name;
};
```

Use the SDK's `dialects/` with `-d`, put `headers/` on the C++ include path,
and compile as C++20 or newer. No field annotations, allocator registration,
separate EA build or submodule checkout are needed by SDK consumers.

From the SDK's `example` directory in a Windows developer prompt, run

```bat
..\bin\opcplusplus.exe -d ..\dialects -doh Project.doh -oh Example.oh -gd Generated -globmode -force
cl /std:c++20 /EHsc /bigobj /utf-8 /I. /IGenerated /I..\headers main.cpp
main.exe
```

Use the package APIs in code that includes the generated headers.

```cpp
std::vector<unsigned char> image;
opcpp::save_package(image, source);
Mesh instance;
if (!opcpp::load_package(image, instance)) throw std::runtime_error("bad package");
if (!instance.positions.empty()) instance.positions[0] += 1.0f;
instance.positions.push_back(4.0f);
```

Ordinary construction, XML, JSON and sequential binary loading still work.
Use `load_package` to get editable attached arrays. A non-empty attached vector has
`v.attached() == true`. Re-saving captures edits to attached and detached arrays.

## Lazy read-only image proof of concept

For scenes that use only a few assets at a time, generate a separate data-only
view. This feature works on the original .oh declarations without the package
dialect or EASTL. Use the Direct dialect and add one feature.

```cpp
opinclude "opc++directdialect.doh"
opinclude "features/readonly.doh"
```

This generates `opcpp::readonly<Asset>` alongside the ordinary `Asset` type.
The view has getters for stored fields. It has no source object constructors,
mutators, game logic or runtime allocation hooks. Opening an image sets up a
mapping and a small owner. It never constructs an `Asset` or its children.

```cpp
// After the generated headers
#include <opcpp/readonly_file.hpp>

// The asset tool writes these bytes to a new .opr file.
std::vector<unsigned char> bytes;
opcpp::save_readonly(bytes, asset);

// The engine opens the file and reads only the requested fields.
auto image = opcpp::map_readonly<Asset>("level.opr");
const opcpp::readonly<Asset>& level = *image;
if (!level.children().empty()) {
    std::span<const float> xyz = level.children()[0].positions();
    draw(xyz);
}
```

Use `open_readonly<Asset>(std::move(bytes))` for resident bytes. Keep the
owning image alive and its file immutable while using any borrowed result.
Strings are `std::string_view`, numeric arrays are `std::span<const T>`, and
nested records and object arrays are lightweight accessors. Optionals wrap
the corresponding result type. Scalars are returned by value. Check array
bounds before indexing, especially for numeric spans.

The experimental OPR1 format stores field slots, child directories and strings
in the metadata region and groups bulk numeric data at the end. Offset and
length checks happen as fields are visited. A mismatched local record tag or
invalid offset throws. Opening the root does not validate the whole tree.
An optional second argument such as `require_sha256(expected)` verifies all
bytes up front and touches the entire file. See the trust requirements below.

Use same-schema, same-ABI value trees. This prototype covers reflected
structures, strings, vectors, optionals and scalars up to eight bytes.
Native, transient and static fields are omitted. Inheritance, pointers,
bitfields, polymorphic graphs and schema migration are outside this experiment.
For editable instances use the OPK format described below. OPR1 has no thaw
operation. It is also separate from the old handwritten COLLADA tree cache.

To try the shipped example in a Windows developer prompt, run these commands
from the SDK's `example` directory with a fresh output filename.

```bat
..\bin\opcplusplus.exe -d ..\dialects -doh Readonly.doh -oh Example.oh -gd Generated -globmode -force
cl /std:c++20 /EHsc /bigobj /utf-8 /I. /IGenerated /I..\headers readonly.cpp
readonly.exe example.opr
```

## Choose how to load an editable package

The same package bytes support three operations. No additional modifiers are needed.

| Operation | Numeric arrays | Other reflected fields |
| --- | --- | --- |
| `load_package(image, scene)` | One private, editable payload copy | Rebuilt by Direct |
| `load_package_readonly<Scene>(std::move(image))` | Borrow the transferred buffer | Rebuilt by Direct |
| `map_package_readonly<Scene>(path)` | Borrow a read-only Windows or POSIX file mapping | Rebuilt by Direct |

For example, open a level once and create an editable scene when needed.

```cpp
// After the generated headers
#include <opcpp/package_file.hpp>
#include <opcpp/package_sha256.hpp>

// expected is a 32-byte opcpp::package_digest from your trusted manifest.
auto level = opcpp::map_package_readonly<Scene>(path, opcpp::require_sha256(expected));
if (!level) throw std::runtime_error("invalid level");
render(*level); // const Scene&

Scene instance;
if (!level.instantiate(instance)) throw std::runtime_error("cannot instantiate level");
```

You can also pass a `std::shared_ptr<const std::vector<unsigned char>>` to
`load_package_readonly`. The handle owns the image and exposes a const root.
Keep the handle alive while using its references. Keep the underlying bytes
immutable. Do not write through another alias or modify or truncate a mapped
file. On POSIX, publish updates by replacing the file atomically. The handle
provides ordinary C++ const access for value trees. Pointers, mutable fields
and user methods can bypass that contract. Do not use them to write through
a read-only view.

`instantiate` uses the verified original bytes without hashing them again.
Each call rebuilds metadata and makes an independent writable numeric copy.
Use a fresh root for each instance. The view can go away once the call returns.
Edits within capacity stay in that instance's block. Growth beyond capacity
allocates owned storage for the affected vector. Other arrays stay attached.
Copying a vector gives an owned copy. Moving transfers its storage. Each
attached vector retains its backing allocation until it releases its slice.

## Self-contained game level

The `GameGraph` example saves a whole level through the regular Direct package
feature. Its `GameLevel.oh` defines a root, 32 sectors, 256 towers and 1,024
drones. The same file embeds 32 meshes, 16 materials and 8 RGBA textures.
Actors point at shared mesh objects, meshes point at materials and materials
point at textures. Each distinct object is stored once. Two separate meshes
with identical bytes would still be separate objects.

From the SDK's `example/GameGraph` directory in a Windows developer prompt,
choose a new filename and run

```bat
..\..\bin\opcplusplus.exe -d ..\..\dialects -doh Project.doh -oh GameLevel.oh -gd Generated -globmode -force
cl /std:c++20 /EHsc /bigobj /utf-8 /I. /IGenerated /I..\..\headers main.cpp /Fe:graph.exe
graph.exe write ridge.opk
graph.exe verify ridge.opk
```

Use only trusted files from this example. The reader needs only the package.
It checks all vertex, index, patrol and pixel data, derived types, cycles,
null links, shared references and the reset of transient renderer handles.
Opening the mapping constructs the full object graph. The large numeric arrays
borrow mapped bytes so the OS can page them in on demand. Each editable
instance rebuilds the graph and copies the numeric payload once. The test
edits one instance through a shared mesh and reloads the edits from an
in-memory checkpoint. It checks the second instance again after closing the
mapping and destroying the first.

The example uses default-constructible classes. Four lists on `Level` own
all the separately allocated actors, meshes, materials and textures. The
other pointers are non-owning links. The level destructor deletes each object
once. Use a fresh level for every load. The example does not resolve external
assets, upload to a GPU or stream individual objects. The separate OPR1
value-tree feature cannot represent these pointer cycles.

## Smart pointers and observers in OPK v3

Use ordinary C++ declarations. For example, a party can own an actor, expose
a raw selection and let children refer back to the parent weakly.

```cpp
opclass Actor
{
public:
    std::weak_ptr<Actor> parent;
    std::vector<std::shared_ptr<Actor>> children;
};

opstruct Party
{
    Actor* selected = nullptr;
    std::shared_ptr<Actor> leader;
    std::unique_ptr<Actor> guard;
};
```

Each package operation has its own object table. The first edge writes a
dense 32-bit ID, an ownership tag and the pointee. Polymorphic objects also
carry their registered class name. Later edges use the same ID. The writer
updates the first tag when a raw observer precedes its owner. The reader
registers an object before loading its fields so back-links work immediately.

- Use `unique_ptr<T>` with the default deleter for single ownership. A raw
  reflected pointer can observe the same object before or after that field.
- Use `shared_ptr<T>` for shared ownership. Aliases to the same object,
  including compatible base, derived and const handles, share one new control
  block per instance. A derived opclass may list
  `public std::enable_shared_from_this<Derived>` after its one reflected
  parent. The generated `Super` names only that parent. Additional reflected
  bases are unsupported.
- Use `weak_ptr<T>` for non-owning back-links. Empty, expired and external-only
  weak targets load empty. A live weak reference encountered before a shared
  owner can require a second serialization pass. Keep the graph stable during
  save. C++20 atomic shared and weak handles take individual snapshots.
- For raw-only reflected graphs, the application retains its own deletion
  convention. A raw observer of a smart-owned object must never delete it.
  Discard observers before their target is destroyed.
- A borrowed string view or const span can reference metadata pinned by a
  read-only OPK handle. Editable loads reject those views. Use owning strings
  and vectors for independent instances.

The writer throws `std::invalid_argument` on conflicting smart owners,
cycles of owning smart pointers, array owners, custom unique deleters and
detected aliases to different subobjects of a shared owner. Only whole
objects are supported. An isolated alias cannot be identified portably.
Shared deleter and allocator state are not serialized. Avoid pointers into
inline members, array slices, the by-value root and external resources.
Use an explicit adapter or a transient field for handles with special
construction or lifetime rules. The graph path covers typed Direct codecs.
Custom visitor implementations must define their own reference policy.

From the SDK's `example/PointerGraph` directory, use a Windows developer
prompt and a fresh output path.

```bat
..\..\bin\opcplusplus.exe -d ..\..\dialects -doh Project.doh -oh Pointers.oh -gd Generated -globmode -force
cl /std:c++20 /EHsc /bigobj /utf-8 /I. /IGenerated /I..\..\headers main.cpp /Fe:pointers.exe
pointers.exe team.opk
```

## Select integrity checks per level

Each load API accepts an optional final argument of type `opcpp::package_check`.
The loader chooses this policy, so changing the file cannot turn a required
check off. The check covers the entire image, including the header and metadata,
before the decoder constructs any fields.

- Omit the check for trusted local data. Structural checks still run.
- Pass `opcpp::require_crc32c(expected_crc)` for accidental corruption. Compute
  the reference with `opcpp::package_crc32c(image)` when publishing. x64 uses
  SSE4.2 when available, with a portable fallback.
- Pass `opcpp::require_sha256(expected_digest)` for tamper detection. Compute
  `opcpp::package_sha256(image)` in the trusted asset pipeline. Bind each
  level ID, version and digest in a signed manifest or ship the expected
  digest with trusted application code. A digest supplied alongside replaceable
  bytes gives no authenticity on its own.
- A custom verifier can accept a `std::span<const unsigned char>` and return
  `bool`, for example to check a detached signature with an existing engine API.

Both full checks read every byte, giving up lazy page access at open time.
Use a verified immutable source for repeated instantiation. A verifier failure
returns false or an empty handle. File mapping errors and hash provider errors
throw exceptions. Treat all failures as load failures.

SHA-256 is an optional include. It uses Windows CNG (MSVC auto-links bcrypt,
MinGW needs `-lbcrypt`), CommonCrypto on Apple platforms or OpenSSL EVP
elsewhere (install OpenSSL development headers and link `-lcrypto`).
The default package path and CRC32C have no crypto library dependency.

## Format and trust boundary

The writer emits a 24-byte native version 3 header with ABI tags, payload length
and total image size, followed by aligned numeric data and Direct metadata.
Version 3 adds the graph encoding above. Versions 1 and 2 use their original
Direct pointer encoding. Sharing lost in an old smart-pointer archive cannot
be recovered. Version 1 has a 16-byte header. All versions check ABI tags,
payload bounds, numeric vector offsets, alignment, counts, canonical packing
and full metadata consumption. Versions 2 and 3 also reject total length
mismatches before decoding. Version 3 checks dense IDs, compatible pointer
types and ownership as it decodes. It has no schema fingerprint yet.

Use the same schema and ABI on both ends. Mapped numeric access relies on
the host's native representation and aligned typed access to mapped storage. These checks do not make arbitrary
untrusted Direct metadata safe to parse. Require a trusted digest or signature
for downloaded or user-replaceable assets. The reader assumes valid object
types and allocation sizes in the trusted schema. There is no schema migration,
raw object dump, general graph relocation or engine post-load initialization.
A decode failure can leave a partially populated editable root. Discard it.
The older COLLADA element-tree cache (`.opdae`) is a different format.

## Which declarations change

Direct fields declared as default-allocator `std::vector<T>` become
`opcpp::package_vector<T>` for integral types except bool, plus float and
double. The adapter uses EASTL's protected vector storage and a custom allocator.
The pinned EASTL version matters. Each vector carries extra ownership state.

Strings, `vector<bool>`, object vectors, custom allocators and wrappers such as
`optional<vector<float>>` retain their original types. Numeric fields inside a
reflected child are eligible even when that child is in an ordinary object vector.
Existing `native` and `transient` fields opt out. Static fields, bitfields and
function signatures are left alone.

The generated member type and ABI change. Regenerate and rebuild all translation
units sharing a schema together. An API requiring an exact `std::vector<float>&`
will need adaptation. Use `std::span<float>` for contiguous element access or
a generic container parameter for operations that resize. Keep one consistent
EASTL version and assertion configuration if the application already uses EASTL.

## Custom dialects

A category may define an optional `membertype` note. The package feature uses
the following policy on both opstruct and opclass.

```cpp
note opstruct::membertype(data_type, native, transient)
{
    ::opcpp::package_t<data_type, native || transient>
}
```

`data_type` supplies the declared type. The compiler preserves the declarator,
initialization and built-in cv modifiers. A basic data modifier gives a boolean.
A valued modifier contributes the tokens from its parentheses, or no tokens
when absent. For example, a custom dialect could use the following rule in
place of the package policy.

```cpp
category opstruct { datamodifier embedded; datamodifier limit(); }
note opstruct::membertype(data_type, embedded, limit)
{
    choose<data_type, embedded, limits<limit>>
}
```

With appropriate C++ aliases, `embedded limit(42) int first;` selects
`choose<int, true, limits<42>>` and `int second;` selects
`choose<int, false, limits<>>`. Define modifier names before the note.
Use `override note` when replacing an existing note.

## For SDK maintainers

Ordinary compiler builds need neither EA dependency. For a Windows x64 compiler
with a static MSVC runtime, use the following commands at the repository root.

```bat
cmake -S . -B build-static -G "Visual Studio 17 2022" -A x64 -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded
cmake --build build-static --config Release
```

The resulting compiler is `build-static/Release/opcplusplus.exe`. Staging
preserves the compiler's existing mode, including the evaluation banner
when present. To stage the optional SDK,
run these commands at the repository root. Select a fresh output directory.

```sh
git submodule update --init --depth 1 -- third_party/EASTL third_party/EABase
python scripts/package_sdk.py package-sdk --compiler path/to/opcplusplus
python opcplusplus/Test/Package/test.py package-sdk
python opcplusplus/Test/Collada/benchmark.py --opcpp package-sdk/bin/opcplusplus --package-sdk package-sdk --runs 5
```

On Windows use `opcplusplus.exe` for the compiler path. Omit `--compiler` to
stage only dialects, headers, the example and licenses. The script copies
EASTL 3.27.01's include tree and EABase's Common headers from pinned submodules.
It never downloads dependencies or recurses into upstream test submodules.
Distribute the staged directory as a unit. Re-run the package and archive tests
when updating either pin.
