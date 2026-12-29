# opC++ 0.11.0 preview

Generate C++ reflection and introspection code from `.oh` headers and `.doh` dialects. This preview ships the Standard, Compact and Direct dialects, binary, JSON and XML visitors, a two-header starter, and matching source. The optional engine package SDK is separate. The legacy `-license` argument has been removed.

**Windows x64** — extract the ZIP together, then add the directory containing `opcplusplus.exe` under `opcplusplus/bin/win32/Release` to PATH.

**Linux x64 and WSL** — use a glibc distribution such as Ubuntu 22.04 or newer. Download `install.sh` and `SHA256SUMS` from this release. Review the script and verify the checksum, then run

```sh
grep '  install.sh$' SHA256SUMS | sha256sum -c -
sh install.sh --version 0.11.0
export PATH="$HOME/.local/bin:$PATH"
opcplusplus -version
```

For offline installation also download the tarball. Use `sh install.sh --archive <file> --sha256 <digest>` with the archive digest from SHA256SUMS. An absolute `--prefix` overrides `~/.local`. Reuse the same prefix with `--rollback` or `--uninstall`. Uninstall removes managed versions, including changes inside their SDK directories. Work on a separate copy of the example.

Copy `examples/starter` out of the extracted tree (on Linux, `~/.local/lib/opcplusplus/current/examples/starter`). Follow its README to run generation and build with CMake and your C++20 toolchain. The VS Code extension bundles the same compiler for editing and generation.
