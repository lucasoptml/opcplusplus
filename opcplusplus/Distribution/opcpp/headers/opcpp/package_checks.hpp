#pragma once
#include <array>
#include <cstdint>
#include <cstring>
#include <functional>
#include <span>
#if defined(_M_X64) || defined(__x86_64__)
#if defined(_MSC_VER)
#include <intrin.h>
#else
#include <nmmintrin.h>
#endif
#endif

namespace opcpp {
using package_bytes = std::span<const unsigned char>;
// A level selects its own policy independently of the input file.
using package_check = std::function<bool(package_bytes)>;

namespace package_detail {
inline std::uint32_t crc32c_portable(package_bytes bytes) {
    static constexpr auto table = [] {
        std::array<std::uint32_t, 256> entries{};
        for (std::uint32_t i = 0; i < entries.size(); ++i) {
            auto value = i;
            for (unsigned bit = 0; bit < 8; ++bit)
                value = (value >> 1) ^ (value & 1 ? 0x82f63b78u : 0u);
            entries[i] = value;
        }
        return entries;
    }();
    std::uint32_t crc = ~0u;
    for (auto b : bytes) crc = (crc >> 8) ^ table[(crc ^ b) & 255u];
    return ~crc;
}

#if defined(_M_X64) || defined(__x86_64__)
#if !defined(_MSC_VER)
__attribute__((target("sse4.2")))
#endif
inline std::uint32_t crc32c_x64(package_bytes bytes) {
    std::uint64_t crc = ~0u;
    // Advancing a dynamic span per word costs a checked subspan on MSVC.
    const auto* p = bytes.data();
    auto remaining = bytes.size();
    while (remaining >= 8) {
        std::uint64_t word;
        std::memcpy(&word, p, sizeof(word));
        crc = _mm_crc32_u64(crc, word);
        p += sizeof(word);
        remaining -= sizeof(word);
    }
    auto tail = static_cast<std::uint32_t>(crc);
    for (; remaining; --remaining) tail = _mm_crc32_u8(tail, *p++);
    return ~tail;
}
#endif
}

inline std::uint32_t package_crc32c(package_bytes bytes) {
#if defined(_M_X64) || defined(__x86_64__)
#if defined(_MSC_VER)
    static const bool available = [] {
        int regs[4];
        __cpuid(regs, 1);
        return (regs[2] & (1 << 20)) != 0;
    }();
#else
    const bool available = __builtin_cpu_supports("sse4.2");
#endif
    if (available) return package_detail::crc32c_x64(bytes);
#endif
    return package_detail::crc32c_portable(bytes);
}

inline package_check require_crc32c(std::uint32_t expected) {
    return [expected](package_bytes bytes) { return package_crc32c(bytes) == expected; };
}
} // namespace opcpp
