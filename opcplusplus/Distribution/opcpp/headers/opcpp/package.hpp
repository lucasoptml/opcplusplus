#pragma once
// Editable numeric arrays backed by a private, native-format package copy.
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <memory>
#include <optional>
#include <new>
#include <span>
#include <stdexcept>
#include <type_traits>
#include <utility>
#include <vector>

#if !__has_include(<EASTL/vector.h>) || !__has_include(<EABase/eabase.h>)
#error "features/package.doh needs the package SDK headers. Run scripts/package_sdk.py or use the packaged SDK."
#else
// Keep the standalone SDK header-only in debug builds too. Respect an
// application's existing EASTL assertion configuration.
#ifndef EASTL_ASSERT
#define EASTL_ASSERT(expr) assert(expr)
#endif
#ifndef EASTL_ASSERT_MSG
#define EASTL_ASSERT_MSG(expr, msg) assert((expr) && (msg))
#endif
#ifndef EASTL_FAIL_MSG
#define EASTL_FAIL_MSG(msg) assert(false && (msg))
#endif
#include <EASTL/vector.h>

namespace opcpp {
namespace package_detail {
struct reader;
struct graph_writer;
struct graph_reader;
template<class Base, class... Mixins> struct reflected_base;
template<class Base> struct reflected_base<Base> { using type = Base; };
template<class Base, class T> struct reflected_base<Base, std::enable_shared_from_this<T>> { using type = Base; };
template<class T>
inline constexpr bool eligible = (std::is_integral_v<T> && !std::is_same_v<T, bool>)
                             || std::is_same_v<T, float> || std::is_same_v<T, double>;

// The alias points to this vector's slice, while its control block owns
// the entire allocation. EASTL swaps allocators together with storage.
struct allocator {
    std::shared_ptr<const void> slice;
    allocator(const char* = nullptr) noexcept {}
    explicit allocator(std::shared_ptr<const void> storage) noexcept : slice(std::move(storage)) {}
    const char* get_name() const noexcept { return "opcpp.package"; }
    void set_name(const char*) noexcept {}
    void* allocate(std::size_t bytes, int = 0) { return ::operator new(bytes); }
    void* allocate(std::size_t bytes, std::size_t alignment, std::size_t offset, int = 0) {
        if (alignment > alignof(std::max_align_t) || offset != 0) throw std::bad_alloc();
        return allocate(bytes);
    }
    void deallocate(void* p, std::size_t) noexcept {
        if (p == slice.get()) slice.reset();
        else ::operator delete(p);
    }
    bool operator==(const allocator& rhs) const noexcept { return slice.get() == rhs.slice.get(); }
};
}

class package_block;

template<class T>
class package_vector : public eastl::vector<T, package_detail::allocator> {
    static_assert(package_detail::eligible<T>);
    using base = eastl::vector<T, package_detail::allocator>;
    friend class package_block;
    friend struct package_detail::reader;

    // This is the only code dependent on EASTL's protected vector layout.
    // Bind a fresh vector to a native numeric slice. The owner pins its storage.
    package_vector(const std::shared_ptr<const void>& owner, T* start, std::size_t count)
        : base(package_detail::allocator(std::shared_ptr<const void>(owner, start))) {
        this->mpBegin = start;
        this->mpEnd = this->internalCapacityPtr() = start + count;
    }
    using base::set_allocator;
    using base::get_allocator;
    using base::reset_lose_memory;

public:
    using base::base;
    using base::operator=;
    package_vector() = default;
    package_vector(const package_vector& rhs) : base(rhs, package_detail::allocator{}) {}
    package_vector(package_vector&& rhs) noexcept : base() { this->swap(rhs); }
    package_vector& operator=(const package_vector& rhs) {
        if (this != &rhs) package_vector(rhs).swap(*this);
        return *this;
    }
    package_vector& operator=(package_vector&& rhs) noexcept {
        if (this != &rhs) package_vector(std::move(rhs)).swap(*this);
        return *this;
    }
    bool attached() const noexcept {
        return this->data() && this->data() == this->get_allocator().slice.get();
    }
};

template<class T> struct packageme { using type = T; };
template<class T> struct packageme<std::vector<T>> {
    using type = std::conditional_t<package_detail::eligible<T>, package_vector<T>, std::vector<T>>;
};
template<class T, bool Skip = false>
using package_t = std::conditional_t<Skip, T, typename packageme<T>::type>;

// A caller supplies trusted native scalar representations and the layout.
// The block can outlive the loader and is released after the last slice.
class package_block {
    std::shared_ptr<std::byte[]> bytes_;
    std::size_t size_;

public:
    explicit package_block(std::span<const std::byte> input)
        : bytes_(new std::byte[input.size()]), size_(input.size()) {
        if (size_) std::memcpy(bytes_.get(), input.data(), size_);
    }
    std::span<const std::byte> bytes() const noexcept { return {bytes_.get(), bytes_ ? size_ : 0}; }

    template<class T>
    void attach(package_vector<T>& target, std::size_t offset, std::size_t count) const {
        if (!bytes_ || offset > size_ || offset % alignof(T) != 0 ||
            count > (size_ - offset) / sizeof(T) ||
            count > (std::numeric_limits<typename package_vector<T>::size_type>::max)())
            throw std::out_of_range("invalid package slice");
        if (!count) { target = package_vector<T>{}; return; }
        auto* start = reinterpret_cast<T*>(bytes_.get() + offset);
        target = package_vector<T>(bytes_, start, count);
    }
};
namespace package_detail {
inline constexpr std::size_t header_size = 24;
struct reader {
    std::optional<package_block> writable;
    std::shared_ptr<const void> owner;
    std::span<const unsigned char> payload;
    std::size_t used = 0;

    explicit reader(std::span<const unsigned char> bytes, std::shared_ptr<const void> backing)
        : owner(std::move(backing)), payload(bytes) {
        if (!owner) writable.emplace(std::as_bytes(payload));
    }

    template<class T>
    bool attach(package_vector<T>& target, std::size_t offset, std::size_t count) const {
        if (writable) {
            writable->attach(target, offset, count);
        } else {
            auto* start = payload.data() + offset;
            if (reinterpret_cast<std::uintptr_t>(start) % alignof(T)) return false;
            // EASTL stores T* even for const access. This path is private to
            // a const-only root and never writes or destroys scalar payloads.
            target = package_vector<T>(owner,
                const_cast<T*>(reinterpret_cast<const T*>(start)), count);
        }
        return true;
    }
};
}
} // namespace opcpp
#endif
