#pragma once
// Included after the Direct codecs. Only package sessions redirect the
// vector payloads. Plain Direct archives retain their original format.
#include <bit>
#include <cstdint>

namespace opcpp::direct::detail {
template<class T>
struct codec_ops< ::opcpp::package_vector<T>> {
    using vector_type = ::opcpp::package_vector<T>;
    using normal = pod_vector_codec<T, vector_type>;

    static void save(archive_write_ctx& ctx, const void* field) {
        if (!ctx.package_output) return normal::save(ctx, field);
        const auto& v = *static_cast<const vector_type*>(field);
        auto& bytes = *ctx.package_output;
        const std::size_t count = v.size();
        ctx.sink.write_pod(count);
        if (!count) return;
        const std::size_t pad = (alignof(T) - bytes.size() % alignof(T)) % alignof(T);
        bytes.insert(bytes.end(), pad, 0);
        ctx.sink.write_pod(bytes.size() - ::opcpp::package_detail::header_size);
        const auto* first = reinterpret_cast<const unsigned char*>(v.data());
        bytes.insert(bytes.end(), first, first + count * sizeof(T));
    }

    static bool load(archive_read_ctx& ctx, void* field) {
        if (!ctx.package_input) return normal::load(ctx, field);
        auto& state = *ctx.package_input;
        auto& v = *static_cast<vector_type*>(field);
        std::size_t count, offset;
        if (!ctx.source.read_pod(count)) return false;
        if (!count) { v = vector_type{}; return true; }
        if (!ctx.source.read_pod(offset)) return false;
        // Require writer order and exact padding so two writable fields
        // can never alias, even if a directory entry is corrupt.
        const auto size = state.block.bytes().size();
        const auto pad = (alignof(T) - state.used % alignof(T)) % alignof(T);
        if (offset < state.used || offset - state.used != pad || offset > size ||
            count > (size - offset) / sizeof(T) ||
            count > (std::numeric_limits<typename vector_type::size_type>::max)()) {
            ctx.source.failed = true;
            return false;
        }
        state.block.attach(v, offset, count);
        state.used = offset + count * sizeof(T);
        return true;
    }
};
}

namespace opcpp::package_detail {
// Native-layout prototype. Use matching schema and ABI on both ends.
inline constexpr unsigned char signature[] = {
    'O', 'P', 'K', 1, sizeof(std::size_t), sizeof(long), sizeof(wchar_t),
    std::endian::native == std::endian::little ? 1 : 2
};
static_assert(header_size == sizeof(signature) + sizeof(std::uint64_t));
}

namespace opcpp {
template<class T>
void save_package(std::vector<unsigned char>& out, const T& value) {
    out.assign(std::begin(package_detail::signature), std::end(package_detail::signature));
    out.resize(package_detail::header_size);
    std::vector<unsigned char> metadata;
    direct::write_sink sink(metadata);
    direct::archive_write_ctx ctx(sink);
    direct::fallback_save_visitor fallback(ctx, true);
    ctx.fallback_visitor = &fallback;
    ctx.package_output = &out;
    direct::save_value(ctx, value);
    sink.flush();
    const std::uint64_t payload = out.size() - package_detail::header_size;
    std::memcpy(out.data() + sizeof(package_detail::signature), &payload, sizeof(payload));
    out.insert(out.end(), metadata.begin(), metadata.end());
}

template<class T>
[[nodiscard]] bool load_package(std::span<const unsigned char> input, T& value) {
    if (input.size() < package_detail::header_size ||
        std::memcmp(input.data(), package_detail::signature, sizeof(package_detail::signature)))
        return false;
    std::uint64_t size;
    std::memcpy(&size, input.data() + sizeof(package_detail::signature), sizeof(size));
    input = input.subspan(package_detail::header_size);
    if (size > input.size()) return false;
    auto payload = input.first(static_cast<std::size_t>(size));
    package_detail::reader state{package_block(std::as_bytes(payload))};
    auto metadata = input.subspan(payload.size());
    direct::read_source source(metadata.data(), metadata.size());
    direct::archive_read_ctx ctx(source);
    direct::fallback_load_visitor fallback(ctx, true);
    ctx.fallback_visitor = &fallback;
    ctx.package_input = &state;
    return direct::load_value(ctx, value) && source.ok() && !source.flat_remaining()
        && state.used == payload.size();
}
} // namespace opcpp
