#pragma once
// Include after the package-enabled generated header.
#include <opcpp/package_archive.hpp>
#include <opcpp/package_mapping.hpp>

namespace opcpp {
template<class T>
[[nodiscard]] readonly_package<T> map_package_readonly(
    const std::filesystem::path& path, const package_check& verify = {}) {
    return readonly_package<T>::open(std::make_shared<const package_detail::PackageFile>(path), verify);
}
} // namespace opcpp
