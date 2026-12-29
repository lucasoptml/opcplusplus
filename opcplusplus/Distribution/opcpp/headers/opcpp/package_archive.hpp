#pragma once
// Included after the Direct codecs. Only package sessions redirect the
// vector payloads. Plain Direct archives retain their original format.
#include <opcpp/package_checks.hpp>
#include <opcpp/package_graph.hpp>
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
        const auto size = state.payload.size();
        const auto pad = (alignof(T) - state.used % alignof(T)) % alignof(T);
        if (offset < state.used || offset - state.used != pad || offset > size ||
            count > (size - offset) / sizeof(T) ||
            count > (std::numeric_limits<typename vector_type::size_type>::max)()) {
            ctx.source.failed = true;
            return false;
        }
        if (!state.attach(v, offset, count)) {
            ctx.source.failed = true;
            return false;
        }
        state.used = offset + count * sizeof(T);
        return true;
    }
};
}

namespace opcpp::package_detail {
// Native-layout prototype. Use matching schema and ABI on both ends.
inline constexpr unsigned char signature[] = {
    'O', 'P', 'K', 3, sizeof(std::size_t), sizeof(long), sizeof(wchar_t),
    std::endian::native == std::endian::little ? 1 : 2
};
static_assert(header_size == sizeof(signature) + 2 * sizeof(std::uint64_t));
}

namespace opcpp {
template<class T>
void save_package(std::vector<unsigned char>& out, const T& value) {
    out.assign(std::begin(package_detail::signature), std::end(package_detail::signature));
    out.resize(package_detail::header_size);
    std::vector<unsigned char> metadata;
    auto write = [&](package_detail::graph_writer& graph) {
        direct::write_sink sink(metadata);
        direct::archive_write_ctx ctx(sink);
        direct::fallback_save_visitor fallback(ctx, true);
        ctx.fallback_visitor = &fallback;
        ctx.package_output = &out;
        ctx.package_graph = &graph;
        direct::save_value(ctx, value);
        sink.flush();
    };
    package_detail::graph_writer graph;
    write(graph);
    if (graph.replay) {
        package_detail::graph_writer replay;
        replay.known = &graph.owners;
        metadata.clear();
        out.resize(package_detail::header_size);
        write(replay);
    }
    const std::uint64_t payload = out.size() - package_detail::header_size;
    std::memcpy(out.data() + sizeof(package_detail::signature), &payload, sizeof(payload));
    out.insert(out.end(), metadata.begin(), metadata.end());
    const std::uint64_t total = out.size();
    std::memcpy(out.data() + sizeof(package_detail::signature) + sizeof(payload), &total, sizeof(total));
}

namespace package_detail {
struct sections {
    package_bytes payload, metadata;
    unsigned char version = 0;
};

inline bool inspect(package_bytes input, const package_check& verify, sections& result) {
    // Version 1 has no total-length word. Its metadata must still be consumed exactly.
    constexpr std::size_t legacy_size = 16;
    if (input.size() < legacy_size || std::memcmp(input.data(), signature, 3) ||
        std::memcmp(input.data() + 4, signature + 4, 4)) return false;
    const auto version = input[3];
    if (version < 1 || version > signature[3]) return false;
    const auto prefix = version == 1 ? legacy_size : header_size;
    if (input.size() < prefix) return false;
    if (version >= 2) {
        std::uint64_t total;
        std::memcpy(&total, input.data() + legacy_size, sizeof(total));
        if (total != input.size()) return false;
    }
    std::uint64_t size;
    std::memcpy(&size, input.data() + sizeof(signature), sizeof(size));
    if (size > input.size() - prefix) return false;
    // Verify all bytes, including metadata, before Direct interprets any fields.
    if (verify && !verify(input)) return false;
    const auto n = static_cast<std::size_t>(size);
    result = {input.subspan(prefix, n), input.subspan(prefix + n), version};
    return true;
}

template<class T>
bool decode(const sections& parts, T& value, std::shared_ptr<const void> owner = {}) {
    reader state(parts.payload, std::move(owner));
    direct::read_source source(parts.metadata.data(), parts.metadata.size());
    direct::archive_read_ctx ctx(source);
    direct::fallback_load_visitor fallback(ctx, true);
    ctx.fallback_visitor = &fallback;
    ctx.package_input = &state;
    graph_reader graph;
    if (parts.version >= 3) ctx.package_graph = &graph;
    return direct::load_value(ctx, value) && source.ok() && !source.flat_remaining()
        && state.used == parts.payload.size() && graph.complete();
}
}

template<class T>
[[nodiscard]] bool load_package(package_bytes input, T& value, const package_check& verify = {}) {
    package_detail::sections parts;
    return package_detail::inspect(input, verify, parts) && package_detail::decode(parts, value);
}

// Own the immutable image and expose the constructed root through const access only.
// Keep the backing bytes immutable for the lifetime of the handle and its slices.
template<class T>
class readonly_package {
    std::shared_ptr<const void> owner_;
    package_detail::sections parts_;
    std::unique_ptr<T> root_;

public:
    readonly_package() = default;

    template<class Storage>
    static readonly_package open(std::shared_ptr<Storage> storage, const package_check& verify) {
        readonly_package result;
        if (!storage || !package_detail::inspect({storage->data(), storage->size()}, verify, result.parts_))
            return {};
        result.owner_ = std::move(storage);
        result.root_ = std::make_unique<T>();
        if (!package_detail::decode(result.parts_, *result.root_, result.owner_)) return {};
        return result;
    }
    explicit operator bool() const noexcept { return bool(root_); }
    const T* operator->() const noexcept { return root_.get(); }
    const T& operator*() const & noexcept { return *root_; }
    const T& operator*() const && = delete;
    [[nodiscard]] bool instantiate(T& value) const {
        // Reuse the verified immutable source. Each instance gets a private payload.
        return root_ && package_detail::decode(parts_, value);
    }
};

template<class T>
[[nodiscard]] readonly_package<T> load_package_readonly(
    std::shared_ptr<const std::vector<unsigned char>> image, const package_check& verify = {}) {
    return readonly_package<T>::open(std::move(image), verify);
}

template<class T>
[[nodiscard]] readonly_package<T> load_package_readonly(
    std::vector<unsigned char>&& image, const package_check& verify = {}) {
    return load_package_readonly<T>(
        std::make_shared<const std::vector<unsigned char>>(std::move(image)), verify);
}
} // namespace opcpp
