# Use opcplusplus.json

From a directory with an installed opC++ SDK on PATH, run `opcplusplus --init`.
It creates only `opcplusplus.json` and refuses to overwrite an existing file.
The default project uses Direct and targets `c++latest`. Put a file named
`Oh/Box.oh` in the project, for example

```cpp
opstruct Box { int count; };
```

Run `opcplusplus` in the same directory as the config. The compiler generates
one glob for the project, its XML and source maps. Add the generated directory
and the SDK's `opcpp/headers` directory to the native include path. Include
the header index wherever the types are needed. Include the implementation
index in **one** translation unit per project.

```cpp
#include "Generated.oohindex"

int main()
{
    Box box;
    box.count = 3;
    return box.count != 3;
}

#include "Generated.ocppindex"
```

## Split a codebase

Here a second project has separate inputs, output, dialect and language target.
Run `opcplusplus --project ui` to generate it independently.

```json
{
  "projects": {
    "default": {
      "dialect": "opc++directdialect.doh",
      "features": ["features/ecs.doh", "features/ecs_flow.doh"],
      "cppStandard": "c++latest",
      "headerDirectories": ["Oh"],
      "includeDirectories": ["."],
      "generatedDirectory": "Generated"
    },
    "ui": {
      "dialect": "opc++dialect.doh",
      "cppStandard": "c++17",
      "headerDirectories": ["UI/Oh"],
      "generatedDirectory": "Generated-ui"
    }
  }
}
```

Use a project name consisting of letters, numbers, underscores and hyphens,
starting with a letter, number or underscore. Use strict JSON. A project may
omit any setting. The defaults are Direct, no features, `c++latest`, `["Oh"]`,
`["."]` and a dedicated output directory. The directory defaults to
`Generated` for `default` or `Generated-<name>` for another project.
Keep each project's output in its own subdirectory. Each header directory
supplies its immediate `.oh` files. List additional folders explicitly.

## Resolve and override settings

The compiler looks for `opcplusplus.json` in its working directory. Pass
`--config path/to/opcplusplus.json` from elsewhere. Relative project paths
and command-line paths resolve from the config directory. No parent
directories are searched. `--no-config` ignores the file.

- `--project-json` prints resolved settings without generating code.
- `--doh MyGame.doh` replaces the base **and** all features for this invocation.
  Use `--doh MyGame.doh,features/ecs.doh` to specify an ordered list.
- `--cpp-standard c++17` and `--gd Gen` override the target and output.
- `--oh` or `--ohd` replaces the configured source list. For these explicit
  inputs, pass `--globmode --printxml --sourcemap` if you want those outputs.
- Extra `--d` directories precede configured includes. The local directory
  comes before include directories, and SDK dialects come last.
- Without a config, `opcplusplus --oh Box.oh` uses Direct and `c++latest`.
  The unconfigured feature listing still shows the entire catalog.

Both `-option` and `--option` work on all platforms. A target checks
declared requirements and controls legacy attribute output. It does not
run the native compiler or imply that every draft C++ feature is available.

## Choose features

Use `opcplusplus --available-features-json --project default`. Append a
compatible file to the project's `features` in dependency order. Use the
SDK-relative name for a bundled layer. Pick `features/ecs.doh` to follow the
latest ECS version or pin `features/ecs1.doh` or `features/ecs2.doh` instead.
Each version is complete. Replace older two-entry ECS lists with one entry.
Add `features/ecs_flow.doh` after ECS for optional flow analysis.
Run discovery again after each addition.

In VS Code, **Configure Project** initializes or opens the config, selects
a project, and changes its target. **Add Feature** writes a compatible layer.
**Browse Available Features** explains missing capabilities. Use
**Generate Project** after saving. An experimental layer such as
`features/experimental/readonly.doh` is opt-in and may change. See the
[dialect feature guide](DialectFeatures.md).

## Connect a native build

`opcplusplus --integration TOOL --project default` prints a recipe. Review
it before incorporating it. Keep the SDK executable on PATH. These commands
only print text and never run your build or edit your build files.

| TOOL | How to use the output |
| --- | --- |
| `msvc` | Save as a .cmd file. Run from a Visual Studio developer prompt with main.cpp. |
| `gcc` or `clang` | Save as a shell script. Run with sh from the project folder. |
| `cmake` | Add the custom target to CMakeLists.txt and use add_dependencies on the consuming target. |
| `make` or `makefile` | Include the rule in the Makefile and add the generator prerequisite to consuming objects. |
| `ninja` | Include the fragment and add its generation edge as an implicit input to consuming edges. |
| `msbuild` | Save beside the config as opcpp.targets and import it from the .vcxproj. |

The compiler recipes assume a small main.cpp. Set `OPCPP_HEADERS` to the
SDK header directory for layers that use runtime headers. MSVC uses
`/std:c++latest` for the latest target. GCC and Clang try recent standard
flags from newest to oldest. The build-system fragments only handle opC++
generation. Your application keeps its native compiler settings.

## Automation

Agents can use the same CLI commands or the VS Code `opcpp_project` tool
(`#opcppProject`). Use `inspect`, `features` and `integration` for discovery.
`init` and `addFeature` request confirmation before writing a config.
Use `opcpp_dialect` for the generated project's vocabulary and note arguments.
