# Saving and loading reflected data

The JSON and XML archivers work with Standard, Compact and Direct. Both are
optional. They serialize application data at runtime. The compiler's own XML
metadata output is independent of these visitors.

## Add the visitors

Start a project dialect with one base dialect, then add the visitors you use.
This example uses Direct. Substitute `opc++dialect.doh` for Standard or
`opc++compactdialect.doh` for Compact.

```cpp
opinclude "opc++directdialect.doh"
opinclude "visitors/json_archiver.doh"
opinclude "visitors/xml_archiver.doh"
```

For the two optional fast paths, replace the two visitor lines above with
`opinclude "features/fast_json.doh"` and `opinclude "features/fast_xml.doh"`.
Either works alone. Standard and Compact get batched JSON vector and XML tag
output. In all three dialects, the fast JSON vector writer and XML document
writer format 32-bit `int` and `unsigned int` arrays directly in blocks with
a shared digit-pair table. The same layers accelerate `std::vector<float>`
on IEEE-754 binary32 platforms. For magnitudes in `[0.001f, 100000.f)` the writer
uses exact integer arithmetic to select the shortest fixed-point decimal.
Powers of two, values outside that range, scalar fields and doubles keep the
existing conversion. JSON still emits `null` for nonfinite numbers, and the
XML document writer rejects them. See the [float tests and measurements](../Test/Collada/README.md#float-array-writer).

Direct also generates typed field access. See the
[feature guide and measurements](../Test/Collada/FAST_FIELDS.md) for the
difference between ordinary reflected XML and application-specific schemas.

For JSON, use C++17 or newer and add
[`Distribution/opcpp/headers`](../Distribution/opcpp/headers/) to the C++
include path. Regenerate the project. In a glob-mode build, put the following
in one C++ source file. Other translation units include only the header index.

```cpp
#include "Generated.oohindex"
#define OPCPP_SIMDJSON_SOURCE
#define OPCPP_TINYXML2_SOURCE
#include "Generated.ocppindex"
```

Omit the macro for any visitor you leave out. If you already compile
`simdjson/simdjson.cpp` separately, omit `OPCPP_SIMDJSON_SOURCE` too.
For a separately linked TinyXML-2, define `OPCPP_TINYXML2_EXTERNAL` in
every translation unit before the generated header and supply `<tinyxml2.h>`.
Use a version with `PEDANTIC_WHITESPACE` support.

## JSON

Given this definition in a project `.oh` file,

```cpp
#include <string>

opclass Player {
public:
    opreflect("id") int player_id = 0;
    std::string name;
    transient int frame_counter = 0;
};
```

the following code writes `{"id":7,"name":"Ada"}` and loads it into a fresh object.

```cpp
Player player;
player.player_id = 7;
player.name = "Ada";
std::string text = opcpp::json::save_json(player);

Player copy;
bool ok = opcpp::json::load_json(text, copy);
```

The generator emits a field table with the reflected name, hash, offset or
accessor, and codec for each field. All three dialects use this table. The
simdjson On-Demand reader tries the next declared field first. Reordered keys
use a hash lookup and a name comparison. It skips unknown keys by default.
Set `json_read_options::allow_unknown_fields` to `false` to reject them.
Missing fields on an existing object keep their values. For all-or-nothing
updates, load into a fresh object and use it only after success. The reader
does not fully validate the contents of skipped values.

- `json_write_options` controls `pretty`, `indent_spaces`, `enum_as_string`
  and `skip_transient`. Both reading and writing skip transient fields by
  default. Native fields have no entries in the table.
- `save_json(buffer, value)` appends to a string. Clear the buffer before
  reusing it for another document. For repeated loads, pass a reusable
  `simdjson::ondemand::parser` and a `simdjson::padded_string` to
  `load_json(parser, padded, value)`.
- The reader accepts `openum` names and numbers. Polymorphic opclass pointers
  use a `"$type"` property. Prefer owning smart pointers for loaded objects.
- Use an owning string when loading. `std::string_view` is write-only.
  Custom selectors exposing string, wide string or vector accessors can reuse
  their payload's codec. Unsupported types write `null` and fail to load.
  Non-finite floating-point values also write `null`. The float reader accepts
  decimal spellings that round to the largest finite `float`, including
  `3.4028235e38` and its negative. Larger magnitudes at or beyond the overflow
  midpoint fail to load.

For a `SoA opstruct Particle`, the default `save_json(particles)` writes
`Particle::SoA` as columns such as `{"x":[1,2],"y":[3,4]}`.
`save_json_rows(particles)` writes `[{"x":1,"y":3},{"x":2,"y":4}]`.
`load_json(text, particles)` accepts either shape. Supplied columns must
have equal lengths.

## XML

The writer streams escaped text. Scope the writer so its destructor closes
the root tag before you use the result. The reader builds a TinyXML-2 tree
from a stream or a byte range.

```cpp
#include <sstream>

std::stringstream xml;
{
    opcpp::visitors::xml_save_archiver writer(xml, "Player");
    writer.save(player);
}
Player restored;
opcpp::visitors::xml_load_archiver reader(xml, "Player");
if (!reader.load(restored)) {
    std::cerr << reader.ErrorRow() << " " << reader.ErrorDescription() << '\n';
}
```

Use `xml_load_archiver(bytes.data(), bytes.size(), "Player")` for an
in-memory string. For a named value inside the root, call
`writer.save(value, "item")` and `reader.load(value, "item")`.
Check the output stream after the writer is destroyed for write errors.

**Migrating from TinyXML 1** — `load()` now returns `true` on success. The
previous implementation returned the error flag after visiting fields.
Review callers that used that flag. `Error()` still indicates failure.
`ErrorCol()` returns zero because TinyXML-2 reports lines only.
The old `OPCPP_TINYXML_SOURCE` macro still enables the bundled implementation.
The original visitor is archived in
[`xml_archiver_legacy_tinyxml.doh`](../Distribution/opcpp/dialects/visitors/xml_archiver_legacy_tinyxml.doh).
Select only one XML visitor per project.

## Bind an XML document to a reflected type

Include `features/fast_xml.doh` after Standard, Compact or Direct. The C++17
document API uses the same TinyXML-2 setup as the XML archive visitor. It lets a
schema describe which fields are attributes, which are children and which
contain text. The existing `xml_save_archiver` and `xml_load_archiver` retain
their archive format.

```cpp
opstruct Channel {
    xml_attribute std::string name;
    xml_attribute unsigned int count = 0;
    xml_body xml_count(count) std::vector<float> samples;
};

opstruct Measurement {
    xml_attribute opreflect("id") std::string identifier;
    std::vector<Channel> channel;
    xml_list std::vector<int> offsets;
    std::optional<std::string> description;
};
```

```xml
<measurement id="m1">
  <channel name="x" count="3">1 2.5 -0.25</channel>
  <offsets>0 1 4</offsets>
</measurement>
```

```cpp
Measurement value;
opcpp::xml::load_xml(input, "measurement", value);
std::string output;
opcpp::xml::save_xml(output, "measurement", value);
```

| Declaration | XML representation |
| --- | --- |
| Plain scalar, string or nested reflected member | One named child |
| `std::vector<T>` | Repeated same-name children, in vector order |
| `std::optional<T>` | Missing attribute or child resets the optional |
| `xml_attribute` | Scalar or string attribute |
| `xml_body` or the original member name `xml_text` | The containing element's own text, including vectors of numbers or string tokens |
| `xml_list` | A single named child containing whitespace-separated numbers or string tokens |
| `xml_count(n)` | Validate the vector length against an integer attribute on the same object on both load and save |
| `opreflect("wireName")` | Use the reflected name for XML too |
| `xml_name("wireName")` | Override the XML name alone, keeping JSON names distinct |
| `xml_order std::vector<std::string> sequence` | Record the names of the children in document order |
| `native`, `transient`, static fields | Omitted |

Use distinct names within each of the attribute and child groups. An attribute
and a child can share an XML name. Use at most one body and no child fields
alongside a body. String tokens in a list must be nonempty and contain no XML
whitespace. Attributes bind before text.

Children normally serialize in declaration order. For interleaved groups such
as transforms, add one `xml_order` member. On import it records a tag per child.
On export each tag consumes the next value of that field. The order is included
in JSON and binary and emits no extra XML element. When adding or deleting
children, update the sequence too, or clear it for declaration order. A stale
nonempty sequence raises an error.

The reader checks required fields, duplicate singletons, unexpected attributes and
children, numeric syntax and range. Use a fresh object if the old value must
survive an exception. Names must be valid trusted XML names. The API targets
local data members and finite numbers. Mixed content, pointer graphs, inherited fields, bitfields and XML namespace
resolution are outside this binding. Names including prefixes are matched
literally. Use the graph archive for pointer identity.

For numeric lists the fast path handles common short integers and decimals.
Other tokens use `std::from_chars`. To compare the same schema with only the
standard number conversion path, pass `opcpp::xml::number_mode::standard`
as the fourth argument to `load_xml`. Use `parse_xml(doc, input)` and
`bind_xml(doc, root, object)` separately to reuse a DOM or measure each stage.
The [COLLADA example](../Test/Collada/README.md) exercises the same API.

## Tests and timing

Run `opcplusplus/Test/Suite/run_tests.ps1 -RequireCppCompile` from a developer
shell to generate, compile and exercise [the fixture](../Test/Suite/Archives/)
with all three dialects. To time the fixture separately, run these PowerShell
commands from the repository root in an x64 MSVC developer shell. They use
the existing Release opC++ compiler and a new temporary directory.

```powershell
$dist = (Resolve-Path opcplusplus/Distribution).Path
$work = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))
Copy-Item opcplusplus/Test/Suite/Archives/* $work
Push-Location $work
try {
    @('opinclude "opc++directdialect.doh"', 'opinclude "visitors/json_archiver.doh"',
      'opinclude "visitors/xml_archiver.doh"', 'opinclude "Adapters.doh"') |
        Set-Content Project.doh -Encoding ascii
    & "$dist/bin/win32/Release/opcplusplus.exe" -d "$dist/opcpp/dialects" -doh Project.doh -oh Example.oh -globmode -gd Generated
    if ($LASTEXITCODE) { throw "Generation failed" }
    cl /nologo /EHsc /bigobj /std:c++20 /O2 /I. /IGenerated "/I$dist/opcpp/headers" /DOPCPP_SIMDJSON_SOURCE main.cpp /Fe:archives.exe
    if ($LASTEXITCODE) { throw "Compilation failed" }
    .\archives.exe --benchmark
} finally { Pop-Location }
```

The benchmark reports the median of seven in-memory runs for 10,000 particles.
It compares a vector of rows with the same data in SoA columns. JSON reuses a
parser and pre-padded input. XML creates a fresh document on each load. File
I/O, code generation and compilation are outside the timed sections.

## Bundled sources

- [simdjson 5.6.0](../Distribution/opcpp/headers/simdjson/) includes the
  amalgamated sources and the Apache 2.0 and MIT license files.
- [TinyXML-2 11.0.0](https://github.com/leethomason/tinyxml2/releases/tag/11.0.0)
  is bundled with its [zlib license](../Distribution/opcpp/headers/tinyxml2/LICENSE.txt).
  The local source guards the header include when opC++ has already embedded it.
