#pragma once
#include <filesystem>
#include <fstream>
#include <map>
#include <stdexcept>
#include <string>

// Resolution is scoped to one Convert call. Do not collapse '..' through a
// symlink or fold case on a case-sensitive volume.
namespace opIncludePaths {
using Path = std::filesystem::path;
inline Path cwd;
inline std::map<Path, bool> probes;
inline std::map<Path, std::string> inputs;
inline bool recording = false, trackMisses = false;

inline void Reset() {
    probes.clear();
    inputs.clear();
    cwd = std::filesystem::current_path();
    recording = trackMisses = false;
}

inline bool Exists(const Path& path) {
    auto [entry, first] = probes.try_emplace(cwd / path, false);
    if (first) entry->second = std::filesystem::exists(path);
    return entry->second;
}

inline void Record(const std::string& path, const char* bytes, size_t size) {
    if (recording) inputs.try_emplace(cwd / path, bytes, size);
}

inline bool DialectCurrent() {
    // Compare exact contents, including same-length edits and restored mtimes.
    // Native Windows edits on WSL mounts need not deliver inotify events.
    for (const auto& [file, contents] : inputs) {
        std::ifstream in(file, std::ios::binary);
        std::string bytes(contents.size(), '\0');
        if (!in || !in.read(bytes.data(), bytes.size()) || bytes != contents ||
            in.peek() != std::char_traits<char>::eof() || in.bad()) return false;
    }
    for (const auto& [file, found] : probes) {
        if (found) continue;
        std::error_code ec;
        if (std::filesystem::exists(file, ec) || ec) return false;
    }
    return true;
}

// Remember paths searched before the chosen include. A file created at one
// of these locations shadows the old result, even if no dependency changed.
inline void SaveMisses(const Path& output) {
    std::ofstream log(output / "opcpp.missing", std::ios::binary);
    for (const auto& [file, found] : probes)
        if (!found) log << file.string() << '\0';
    log.close();
    if (!log) throw std::runtime_error("Cannot record opC++ include search");
}
}
