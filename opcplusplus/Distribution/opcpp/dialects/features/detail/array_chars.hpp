// Shared by both fast archive layers. Only used in blocks with at least
// 11 writable bytes remaining, including the sign of a 32-bit minimum.
#ifndef OPCPP_ARCHIVE_ARRAY_CHARS_HPP
#define OPCPP_ARCHIVE_ARRAY_CHARS_HPP
#include <cstring>
#include <type_traits>

namespace opcpp { namespace archive_detail {
template<class T>
inline constexpr bool integer32 = sizeof(T) == 4 &&
    (std::is_same_v<T, int> || std::is_same_v<T, unsigned int>);

template<class T>
inline char* write_integer32(char* p, T value) {
    static_assert(integer32<T>);
    auto n = static_cast<unsigned int>(value);
    if constexpr (std::is_signed_v<T>) {
        if (value < 0) {
            *p++ = '-';
            n = 0u - n;
        }
    }
    static constexpr char pairs[] =
        "0001020304050607080910111213141516171819202122232425262728293031323334353637383940414243444546474849"
        "5051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899";
    const auto pair = [&](unsigned int x) {
        std::memcpy(p, pairs + x * 2, 2);
        p += 2;
    };
    const auto head = [&](unsigned int x) {
        if (x < 10) *p++ = static_cast<char>('0' + x);
        else pair(x);
    };
    if (n < 100) {
        head(n);
    } else if (n < 10000) {
        head(n / 100);
        pair(n % 100);
    } else if (n < 1000000) {
        head(n / 10000);
        pair(n / 100 % 100);
        pair(n % 100);
    } else {
        if (n < 100000000) head(n / 1000000);
        else {
            head(n / 100000000);
            pair(n / 1000000 % 100);
        }
        pair(n / 10000 % 100);
        pair(n / 100 % 100);
        pair(n % 100);
    }
    return p;
}
} } // namespace opcpp::archive_detail
#endif
