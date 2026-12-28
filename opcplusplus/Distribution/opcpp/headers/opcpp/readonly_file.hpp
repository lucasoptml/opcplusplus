#pragma once
#include <opcpp/readonly.hpp>
#include <opcpp/package_mapping.hpp>

namespace opcpp {
template<class T>
[[nodiscard]] readonly_image<T> map_readonly(const std::filesystem::path& path,
                                              const package_check& verify = {}) {
    return readonly_image<T>::open(std::make_shared<const package_detail::PackageFile>(path), verify);
}
} // namespace opcpp
