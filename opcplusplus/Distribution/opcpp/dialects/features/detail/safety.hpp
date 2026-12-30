#ifndef OPCPP_SAFETY_HPP
#define OPCPP_SAFETY_HPP

#include <concepts>
#include <cstdint>
#include <ranges>
#include <source_location>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <utility>

namespace opcpp {
    struct BoundsError : std::out_of_range {
        const char* expression;
        std::source_location where;
        std::size_t size;

        BoundsError(const char* text, std::source_location location,
                    const std::string& index, std::size_t count)
            : std::out_of_range(std::string(location.file_name()) + "(" +
                  std::to_string(location.line()) + "): " + text + "[" + index +
                  "] outside sequence of size " + std::to_string(count)),
              expression(text), where(location), size(count) {}
    };

    namespace safety {
        // Use the original object. In particular, never copy an owning pointer.
        template<class T>
        constexpr decltype(auto) Access(T&& value, const char* text,
                std::source_location where = std::source_location::current()) {
#ifndef OPCPP_DISABLE_ACCESS_CHECKS
            if constexpr (requires { value.alive(); } || requires { static_cast<bool>(value); })
                ::opcpp::Access(value, text, where);
#endif
            return std::forward<T>(value);
        }

        // Keep container evaluation before index evaluation and preserve
        // references and proxies, including vector<bool>::reference.
        template<class C>
        struct Sequence {
            C& values;
            const char* text;
            std::source_location where;

            template<std::integral I>
            constexpr decltype(auto) operator[](I i) const {
                const auto count = std::ranges::size(values);
                if (static_cast<std::uintmax_t>(i) >= count) [[unlikely]]
                    throw BoundsError(text, where, std::to_string(i), count);
                return values[i];
            }
        };

        template<class C>
        constexpr decltype(auto) Index(C& values, const char* text,
                std::source_location where = std::source_location::current()) {
#ifndef OPCPP_DISABLE_ACCESS_CHECKS
            static_assert(!std::is_pointer_v<C>, "Safety requires a known bound. Use std::span for pointer indexing.");
            if constexpr (std::ranges::random_access_range<C> && std::ranges::sized_range<C>
                          && !requires { typename C::key_type; })
                return Sequence<C>{values, text, where};
            else
#endif
                return (values);
        }
    }
}

#define OPCPP_INDEX(values, i) (::opcpp::safety::Index((values), #values)[(i)])
#endif
