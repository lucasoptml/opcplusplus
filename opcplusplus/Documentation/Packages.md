# Editable packages for the Direct dialect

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
Use `load_package` to get attached arrays. A non-empty attached vector has
`v.attached() == true`. Re-saving captures edits in either mode.

## Instantiation and read-only access

Construct the root normally and pass it to `load_package(image, instance)`.
The call populates that root and constructs its nested values through Direct.
There is no root factory or engine-specific post-load callback here. Use a fresh
root for each instance. A const reference to one of these instances still incurs
the numeric copy and object construction.

The separate COLLADA element-tree cache (`.opdae`) offers a read-only mapped
view. It reads a different format. This package reader cannot borrow an image's
arrays read-only, and no read-only reflected root is generated yet.

## What happens on load

1. The writer uses Direct reflection to walk the object. It emits a 16-byte
   native format header, an aligned numeric payload, then Direct metadata.
   Nonempty package vectors have count and offset records in that metadata.
2. The loader copies the numeric payload once into private writable storage.
   Direct still constructs strings, child objects, object vectors and other
   fields. It binds each eligible vector to a checked slice of that copy.
   Loading the same image twice gives independent instances. You can release
   the input image immediately after loading.
3. Element edits stay in the block. Capacity starts at the saved size.
   Growth beyond capacity allocates owned storage for that vector. Other
   vectors stay attached. Copying a vector gives an independent owned copy.
   Moving transfers its storage. Each attached allocator holds a shared
   reference, so even one remaining slice keeps the entire block alive.

This first format targets trusted, same-schema and same-ABI data. The header
checks a version and basic platform properties. It has no schema hash or
migration support. A failed load can leave a partially filled object. Discard
that object. The metadata traversal checks offsets in writer order. There is
no raw C++ object dump, arbitrary graph relocation, read-only mmap mode or
engine post-load initialization in this prototype.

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
