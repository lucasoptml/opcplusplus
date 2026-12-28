// Optional standalone exhaustive check. Build with a C++17 compiler that
// supports std::to_chars(float). No generated files or third-party libraries.
#include "../../../Distribution/opcpp/dialects/features/detail/array_chars.hpp"
#include <charconv>
#include <cstdio>

int main() {
    static_assert(sizeof(float) == 4 && std::numeric_limits<float>::is_iec559);
    std::uint32_t checked = 0;
    // Include the neighboring floats outside the interval. Powers of two
    // use the scalar path because their rounding intervals are asymmetric.
    for (std::uint32_t bits = 0x3a83126eu; bits <= 0x47c35000u; ++bits) {
        const bool active = bits >= 0x3a83126fu && bits < 0x47c35000u && (bits & 0x7fffffu);
        for (unsigned sign = 0; sign <= 1; ++sign) {
            const auto repr = bits | (std::uint32_t{sign} << 31);
            float value;
            std::memcpy(&value, &repr, sizeof value);
            char out[18] = {}, reference[32];
            out[17] = '!';
            char* end = opcpp::archive_detail::try_write_float32(out, value);
            if (!active && !end && !out[0]) continue;
            auto expected = std::to_chars(reference, reference + sizeof reference, value);
            if (!active || !end || out[17] != '!' || expected.ec != std::errc{} ||
                end - out != expected.ptr - reference || std::memcmp(out, reference, end - out)) {
                std::fprintf(stderr, "float writer mismatch at %08x\n", static_cast<unsigned>(repr));
                return 1;
            }
            ++checked;
        }
    }
    std::printf("%u fast conversions match std::to_chars\n", static_cast<unsigned>(checked));
}
