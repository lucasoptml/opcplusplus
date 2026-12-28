// Numeric array writers for the XML and JSON layers. Both callers flush
// before a token when fewer than 64 bytes remain in the output block.
#ifndef OPCPP_ARCHIVE_ARRAY_CHARS_HPP
#define OPCPP_ARCHIVE_ARRAY_CHARS_HPP
#include <array>
#include <cstdint>
#include <cstring>
#include <limits>
#include <type_traits>

namespace opcpp { namespace archive_detail {
inline constexpr char digit_pairs[] =
    "0001020304050607080910111213141516171819202122232425262728293031323334353637383940414243444546474849"
    "5051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899";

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
    const auto pair = [&](unsigned int x) {
        std::memcpy(p, digit_pairs + x * 2, 2);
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

// For ordinary binary32 values, write the shortest fixed-point decimal using
// integer arithmetic. x = significand * 2^-q. Choose the smallest k for which
// one ULP scaled by 10^k is in [1, 10). Then an integer in the rounding
// interval always exists, and at most one multiple of ten can be in it.
struct decimal_scale {
    std::uint64_t step;
    int places;
};

inline constexpr auto float_scales = [] {
    std::array<decimal_scale, 27> scales{};
    for (int q = 7; q <= 33; ++q) {
        std::uint64_t power = 1;
        int k = 0;
        while (power < (std::uint64_t{1} << q)) {
            power *= 10;
            ++k;
        }
        // Exact Q32 step = 5^k * 2^(32 + k - q). k is in [3, 10].
        scales[q - 7] = {(power >> k) << (32 + k - q), k};
    }
    return scales;
}();

// Returns null without touching the output for the scalar fallback. Caller
// supplies at least 17 writable bytes, including scratch past the logical end.
inline char* try_write_float32(char* p, float value) {
    if constexpr (sizeof(float) != 4 || !std::numeric_limits<float>::is_iec559)
        return nullptr;
    std::uint32_t bits;
    std::memcpy(&bits, &value, sizeof bits);
    const auto magnitude = bits & 0x7fffffffu;
    const auto fraction = bits & 0x7fffffu;
    // [0.001f, 100000.f) always uses fixed notation. Powers of two have
    // asymmetric intervals. Leave those, signed zeros and nonfinites to callers.
    if (magnitude < 0x3a83126fu || magnitude >= 0x47c35000u || fraction == 0)
        return nullptr;

    const auto q = 150 - (magnitude >> 23);
    const auto scale = float_scales[q - 7];
    const auto fixed = scale.step * (fraction | 0x800000u);
    const auto whole = static_cast<std::uint32_t>(fixed >> 32);

    // Test the nearest multiple of ten. Only even significands include the
    // endpoints. Unsigned subtraction tests both bounds in one comparison.
    const auto shorter = ((whole + 5) / 10) * 10;
    const auto radius = (scale.step >> 1) - (fraction & 1);
    const bool shorten = (std::uint64_t{shorter} << 32) - fixed + radius <= 2 * radius;
    // Otherwise round the exact scaled value to nearest, with ties to even.
    const auto nearest = static_cast<std::uint32_t>((fixed + 0x7fffffffu + (whole & 1)) >> 32);
    const auto n = shorten ? shorter : nearest;

    // n has seven to nine digits. Two leading zeros cover the smallest
    // magnitudes. The extra padding permits fixed-size copies on both sides
    // of the decimal point, even when only a few digits are significant.
    char pad[18] = {};
    pad[0] = pad[1] = '0';
    pad[2] = static_cast<char>('0' + n / 100000000);
    std::memcpy(pad + 3, digit_pairs + 2 * (n / 1000000 % 100), 2);
    std::memcpy(pad + 5, digit_pairs + 2 * (n / 10000 % 100), 2);
    std::memcpy(pad + 7, digit_pairs + 2 * (n / 100 % 100), 2);
    std::memcpy(pad + 9, digit_pairs + 2 * (n % 100), 2);
    const int point = 11 - scale.places;
    const int first = 2 + (n < 100000000) + (n < 10000000);
    const int start = first < point ? first : point - 1;
    *p = '-';
    p += bits >> 31;
    std::memcpy(p, pad + start, 5);
    p += point - start;
    *p++ = '.';
    std::memcpy(p, pad + point, 10);
    p += scale.places - static_cast<int>(shorten);
    while (p[-1] == '0') --p;
    return p - (p[-1] == '.');
}
} } // namespace opcpp::archive_detail
#endif
