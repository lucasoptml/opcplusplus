# Your first opC++ project

Work in a writable copy of this folder. Open it as a trusted VS Code workspace and run **opC++: Generate Project**. Alternatively, run the following in this directory with the standalone compiler on PATH.

```sh
opcplusplus -doh Project.doh -ohd Oh -d . -gd Generated -globmode -printxml -sourcemap
```

Open `Oh/Actor.oh`, hover `tag`, and run **opC++: Peek Generated** over a declaration. Change the description in `Project.doh`, save it and regenerate. Unsaved checks are separate from project generation. Commit the inputs and ignore `Generated/` and `build/`.

To run the reflection example you also need CMake and a C++20 compiler. If opC++ is outside PATH, add `-DOPCPP_EXECUTABLE="/absolute/path/to/opcplusplus"` to the configure command. The extension's **Show Bundled Compiler Version** command prints the executable path.

```sh
cmake -S . -B build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
cmake --build build --config Release
ctest --test-dir build -C Release --output-on-failure
```

The test exercises two reflected fields across two input files. The generated source index belongs in exactly one translation unit. Ninja or Makefiles can also export compile commands for optional clangd assistance.
