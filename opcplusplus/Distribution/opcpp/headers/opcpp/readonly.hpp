#pragma once
// Native-layout proof of concept. Readers borrow bytes from readonly_image.
#include <opcpp/package_checks.hpp>
#include <bit>
#include <cstddef>
#include <iterator>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

namespace opcpp {
template<class T> struct readonly;
template<class T> class package_vector;

namespace ro_detail {
using u64 = std::uint64_t;
using buffer = std::vector<unsigned char>;
struct slot { u64 offset, count; };
static_assert(sizeof(slot) == 16);
inline constexpr unsigned char signature[] = {
    'O','P','R',1, sizeof(std::size_t), sizeof(long), sizeof(wchar_t),
    std::endian::native == std::endian::little ? 1 : 2
};
// Signature, total bytes, numeric region start, root slot.
inline constexpr std::size_t root = 24;
inline constexpr std::size_t prefix = root + sizeof(slot);
template<std::size_t I> using index = std::integral_constant<std::size_t, I>;
template<class P> constexpr auto member(P ptr, std::string_view name) {
    return std::pair{ptr, name};
}
template<class T, class F>
constexpr void fields(F&& fn) {
    using R = readonly<T>;
    [&]<std::size_t... I>(std::index_sequence<I...>) {
        (fn(index<I>{}, R::opcpp_member(index<I>{})), ...);
    }(std::make_index_sequence<R::opcpp_count>{});
}

// A local type/layout discriminator, not an integrity check. Each visited
// child validates its own tag without walking the schema at open time.
template<class T>
inline constexpr u64 tag = [] {
    u64 hash = 14695981039346656037ull;
    auto add = [&](std::string_view text) {
        for (unsigned char c : text) hash = (hash ^ c) * 1099511628211ull;
        hash = (hash ^ 255u) * 1099511628211ull;
    };
    add(readonly<T>::opcpp_name);
    fields<T>([&](auto, auto item) { add(item.second); });
    return hash;
}();

template<class> inline constexpr bool sequence = false;
template<class T, class A> inline constexpr bool sequence<std::vector<T, A>> = true;
template<class T> inline constexpr bool sequence<package_vector<T>> = true;
template<class> inline constexpr bool maybe = false;
template<class T> inline constexpr bool maybe<std::optional<T>> = true;
template<class T> inline constexpr bool scalar = std::is_arithmetic_v<T> || std::is_enum_v<T>;
template<class T> inline constexpr bool bulk = scalar<T> && !std::is_same_v<T, bool> && sizeof(T) <= 8;

inline void require(bool ok) {
    if (!ok) throw std::runtime_error("invalid read-only image or mismatched schema");
}

// Numeric blobs are appended last. Metadata allocation never stores an
// address into the growing output vector.
struct writer {
    struct blob { std::size_t field; const void* data; std::size_t bytes; };
    buffer& out;
    std::vector<blob> deferred;

    std::size_t reserve_slots(std::size_t n) {
        const auto start = out.size();
        require(n <= (out.max_size() - start) / sizeof(slot));
        out.resize(start + n * sizeof(slot));
        return start;
    }
    void put(std::size_t pos, slot value) {
        std::memcpy(out.data() + pos, &value, sizeof(value));
    }
    template<class T>
    void encode(std::size_t pos, const T& value) {
        if constexpr (scalar<T>) {
            static_assert(sizeof(T) <= 8, "unsupported scalar width");
            if constexpr (std::is_same_v<T, bool>) out[pos] = value ? 1 : 0;
            else std::memcpy(out.data() + pos, &value, sizeof(T));
        } else if constexpr (std::is_same_v<T, std::string>) {
            put(pos, {out.size(), value.size()});
            out.insert(out.end(), value.begin(), value.end());
        } else if constexpr (maybe<T>) {
            if (value) {
                const auto at = reserve_slots(1);
                put(pos, {at, 1});
                encode(at, *value);
            }
        } else if constexpr (sequence<T>) {
            using E = typename T::value_type;
            if constexpr (bulk<E>) {
                if (!value.empty()) deferred.push_back({pos, value.data(), value.size() * sizeof(E)});
            } else {
                const auto at = reserve_slots(value.size());
                put(pos, {at, value.size()});
                for (std::size_t i = 0; i != value.size(); ++i)
                    encode<E>(at + i * sizeof(slot), value[i]);
            }
        } else {
            static_assert(requires { readonly<T>::opcpp_count; }, "readonly.doh needs a reflected value type");
            const auto at = reserve_slots(readonly<T>::opcpp_count);
            put(pos, {at, tag<T>});
            fields<T>([&](auto i, auto item) { encode(at + i * sizeof(slot), value.*item.first); });
        }
    }

    template<class T>
    void save(const T& value) {
        out.assign(std::begin(signature), std::end(signature));
        out.resize(prefix);
        encode(root, value);
        // Start large numeric regions on their own page.
        if (!deferred.empty()) {
            const std::size_t align = deferred.front().bytes >= 4096 || out.size() >= 4096 ? 4096 : 8;
            out.insert(out.end(), (align - out.size() % align) % align, 0);
        }
        const auto boundary = out.size();
        for (auto b : deferred) {
            out.insert(out.end(), (8 - out.size() % 8) % 8, 0);
            put(b.field, {out.size(), b.bytes});
            const auto* data = static_cast<const unsigned char*>(b.data);
            out.insert(out.end(), data, data + b.bytes);
        }
        put(8, {out.size(), boundary});
    }
};

struct region {
    package_bytes bytes;
    std::size_t boundary;
    slot get(std::size_t pos) const {
        require(pos <= boundary && sizeof(slot) <= boundary - pos);
        slot s;
        std::memcpy(&s, bytes.data() + pos, sizeof(s));
        return s;
    }
    void check(std::size_t pos, u64 start, u64 n, std::size_t width) const {
        // Children always follow their referring slot. This also rules out cycles.
        require(start >= pos + sizeof(slot) && start <= boundary && n <= (boundary - start) / width);
    }
    template<class T> auto read(std::size_t pos) const;
};

class record {
    region image_;
    std::size_t start_;
public:
    record(region image, std::size_t start) : image_(image), start_(start) {}
protected:
    template<class T> auto opcpp_read(std::size_t i) const {
        return image_.read<std::remove_cv_t<T>>(start_ + i * sizeof(slot));
    }
};

// Each index lookup reads exactly one directory entry. The element is
// another borrowed record, a string view or a scalar value.
template<class E> struct range {
    region image;
    std::size_t first, length;
    std::size_t size() const noexcept { return length; }
    bool empty() const noexcept { return !length; }
    auto operator[](std::size_t i) const {
        if (i >= length) throw std::out_of_range("read-only array index");
        return image.read<E>(first + i * sizeof(slot));
    }
    struct iterator {
        const range* array;
        std::size_t i;
        auto operator*() const { return (*array)[i]; }
        iterator& operator++() { ++i; return *this; }
        bool operator==(const iterator&) const = default;
    };
    iterator begin() const { return {this, 0}; }
    iterator end() const { return {this, length}; }
};

template<class T>
auto region::read(std::size_t pos) const {
    const auto s = get(pos);
    if constexpr (std::is_same_v<T, bool>) {
        require(bytes[pos] <= 1);
        return bytes[pos] != 0;
    } else if constexpr (scalar<T>) {
        static_assert(sizeof(T) <= 8);
        T value;
        std::memcpy(&value, bytes.data() + pos, sizeof(T));
        return value;
    } else if constexpr (std::is_same_v<T, std::string>) {
        check(pos, s.offset, s.count, 1);
        return std::string_view(reinterpret_cast<const char*>(bytes.data() + s.offset), s.count);
    } else if constexpr (maybe<T>) {
        using E = typename T::value_type;
        using result = std::optional<decltype(read<E>(0))>;
        if (!s.count && !s.offset) return result{};
        require(s.count == 1);
        check(pos, s.offset, 1, sizeof(slot));
        return result{read<E>(s.offset)};
    } else if constexpr (sequence<T>) {
        using E = typename T::value_type;
        if constexpr (bulk<E>) {
            if (!s.count && !s.offset) return std::span<const E>{};
            require(s.offset >= boundary && s.offset <= bytes.size() && s.count <= bytes.size() - s.offset &&
                    s.count % sizeof(E) == 0);
            const auto* p = bytes.data() + s.offset;
            require(reinterpret_cast<std::uintptr_t>(p) % alignof(E) == 0);
            return std::span<const E>(reinterpret_cast<const E*>(p), s.count / sizeof(E));
        } else {
            check(pos, s.offset, s.count, sizeof(slot));
            return range<E>{*this, std::size_t(s.offset), std::size_t(s.count)};
        }
    } else {
        require(s.count == tag<T>);
        check(pos, s.offset, readonly<T>::opcpp_count, sizeof(slot));
        return readonly<T>(*this, s.offset);
    }
}
} // namespace ro_detail

template<class T>
void save_readonly(std::vector<unsigned char>& out, const T& value) {
    static_assert(requires { readonly<T>::opcpp_count; }, "select features/readonly.doh for this root");
    ro_detail::writer{out, {}}.save(value);
}

template<class T> class readonly_image {
    std::shared_ptr<const void> owner_;
    readonly<T> root_;
    readonly_image(std::shared_ptr<const void> owner, readonly<T> value)
        : owner_(std::move(owner)), root_(value) {}
public:
    template<class Storage>
    static readonly_image open(std::shared_ptr<Storage> owner, const package_check& verify) {
        using namespace ro_detail;
        require(bool(owner));
        const package_bytes bytes(owner->data(), owner->size());
        require(bytes.size() >= prefix && !std::memcmp(bytes.data(), signature, sizeof(signature)));
        const auto header = region{bytes, bytes.size()}.get(8);
        require(header.offset == bytes.size() && header.count >= prefix && header.count <= bytes.size());
        if (verify) require(verify(bytes));
        auto value = region{bytes, std::size_t(header.count)}.read<T>(root);
        return readonly_image(std::move(owner), value);
    }
    const readonly<T>* operator->() const & noexcept { return &root_; }
    const readonly<T>* operator->() const && = delete;
    const readonly<T>& operator*() const & noexcept { return root_; }
    const readonly<T>& operator*() const && = delete;
};

template<class T>
[[nodiscard]] readonly_image<T> open_readonly(std::vector<unsigned char>&& bytes,
                                              const package_check& verify = {}) {
    return readonly_image<T>::open(std::make_shared<const std::vector<unsigned char>>(std::move(bytes)), verify);
}
} // namespace opcpp
