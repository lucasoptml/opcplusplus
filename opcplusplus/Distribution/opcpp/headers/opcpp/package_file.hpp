#pragma once
// Include after the package-enabled generated header.
#include <opcpp/package_archive.hpp>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <span>
#include <stdexcept>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace opcpp::package_detail {
// The backing file must remain immutable. All borrowed ranges expire at unmap.
class PackageFile {
    void* base = nullptr;
    size_t length = 0;

public:
    PackageFile(const PackageFile&) = delete;
    PackageFile& operator=(const PackageFile&) = delete;

    explicit PackageFile(const std::filesystem::path& file) {
#ifdef _WIN32
        HANDLE f = CreateFileW(file.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE,
                               nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (f == INVALID_HANDLE_VALUE) throw std::runtime_error("cannot open package");
        LARGE_INTEGER size{};
        if (!GetFileSizeEx(f, &size) || size.QuadPart <= 0 || uint64_t(size.QuadPart) > PTRDIFF_MAX) {
            CloseHandle(f);
            throw std::runtime_error("invalid package size");
        }
        length = size_t(size.QuadPart);
        HANDLE section = CreateFileMappingW(f, nullptr, PAGE_READONLY, 0, 0, nullptr);
        CloseHandle(f);
        if (!section) throw std::runtime_error("cannot create file mapping");
        base = MapViewOfFile(section, FILE_MAP_READ, 0, 0, length);
        CloseHandle(section);
        if (!base) throw std::runtime_error("cannot map package");
#else
        int fd = open(file.c_str(), O_RDONLY | O_CLOEXEC);
        if (fd < 0) throw std::runtime_error("cannot open package");
        struct stat info{};
        if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_size <= 0 ||
            uint64_t(info.st_size) > PTRDIFF_MAX) {
            close(fd);
            throw std::runtime_error("invalid package size");
        }
        length = size_t(info.st_size);
        base = mmap(nullptr, length, PROT_READ, MAP_PRIVATE, fd, 0);
        close(fd);
        if (base == MAP_FAILED) throw std::runtime_error("cannot map package");
#endif
    }

    ~PackageFile() {
#ifdef _WIN32
        UnmapViewOfFile(base);
#else
        munmap(base, length);
#endif
    }

    const unsigned char* data() const noexcept { return static_cast<const unsigned char*>(base); }
    std::size_t size() const noexcept { return length; }
};
} // namespace opcpp::package_detail

namespace opcpp {
template<class T>
[[nodiscard]] readonly_package<T> map_package_readonly(
    const std::filesystem::path& path, const package_check& verify = {}) {
    return readonly_package<T>::open(std::make_shared<const package_detail::PackageFile>(path), verify);
}
} // namespace opcpp
