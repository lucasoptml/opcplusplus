#pragma once
// OPK v3. Every pointer is an ID. The first edge also carries an ownership
// byte and a definition. Record the ID before descending so back-links work.
#include <atomic>
#include <map>
#include <unordered_map>
#include <unordered_set>

namespace opcpp::package_detail {
using object_id = std::uint32_t;
inline constexpr object_id null_id = UINT32_MAX;
enum class ownership : unsigned char { raw, unique, shared };
using class_base = ::opcpp::base::class_base;

template<class T> inline constexpr bool reflected_class = ::opcpp::metadata::is_opclass<T>::value != 0;
template<class T> using storage_type = std::conditional_t<reflected_class<T>, class_base, T>;
template<class T> inline char type_key = 0;

// Reject cycles made entirely of owning handles, including ones closed
// through a definition first seen via a raw or weak observer.
struct ownership_graph {
    object_id parent = null_id;
    std::unordered_map<object_id, std::vector<object_id>> children;

    bool link(object_id child) {
        if (parent == null_id) return true;
        if (child == parent) return false;
        if (children.contains(child)) {
            std::vector<object_id> pending{child};
            std::unordered_set<object_id> seen;
            while (!pending.empty()) {
                const auto id = pending.back();
                pending.pop_back();
                if (id == parent) return false;
                if (!seen.insert(id).second) continue;
                if (auto it = children.find(id); it != children.end())
                    pending.insert(pending.end(), it->second.begin(), it->second.end());
            }
        }
        children[parent].push_back(child);
        return true;
    }
};

using owner_map = std::map<std::weak_ptr<const void>, const void*, std::owner_less<>>;
struct graph_writer : ownership_graph {
    struct definition {
        object_id id;
        std::size_t tag;
        const void* type;
        std::weak_ptr<const void> owner;
    };
    std::unordered_map<const void*, definition> objects;
    owner_map owners;
    const owner_map* known = nullptr;
    owner_map unresolved;
    bool replay = false;

    template<class T>
    void write(direct::archive_write_ctx& ctx, const T* ptr, ownership kind,
               const std::shared_ptr<const void>& owner = {}, bool weak = false) {
        auto& sink = ctx.sink;
        if (!ptr) {
            if (owner.use_count()) throw std::invalid_argument("OPK: null alias with an owner");
            return sink.write_pod(null_id);
        }
        using storage = storage_type<T>;
        const storage* address = ptr;
        if constexpr (reflected_class<T>) {
            auto& runtime = const_cast<class_base*>(address)->get_type();
            if (!runtime.is_serializable()) return sink.write_pod(null_id);
            if (!runtime.get_name() || !*runtime.get_name())
                throw std::invalid_argument("OPK: polymorphic object requires a registered class name");
        }
        if (kind == ownership::shared) {
            if (!owner.use_count()) throw std::invalid_argument("OPK: shared pointer without an owner");
            if (weak && !owners.contains(owner)) {
                // Only serialize weak targets reachable through a strong edge.
                // A second walk handles forward weak links, even in containers
                // whose elements move. No fixup ever points at a temporary.
                if (!known) unresolved.emplace(owner, address);
                if (!known || !known->contains(owner)) return sink.write_pod(null_id);
            }
            if (!weak && !known && unresolved.contains(owner)) replay = true;
            auto [it, added] = owners.emplace(owner, address);
            if (!added && it->second != address)
                throw std::invalid_argument("OPK: aliasing shared subobjects require an adapter");
        }
        const auto id = objects.size();
        if (id >= null_id) throw std::length_error("OPK: too many objects");
        auto [it, inserted] = objects.try_emplace(address, definition{
            static_cast<object_id>(id), 0, &type_key<storage>, {}});
        auto& item = it->second;
        if (item.type != &type_key<storage>)
            throw std::invalid_argument("OPK: incompatible pointer types at one address");
        sink.write_pod(item.id);
        if (inserted) {
            item.tag = sink.flat_buf->size();
            sink.write_pod(ownership::raw);
        }
        if (kind != ownership::raw) {
            auto& tag = (*sink.flat_buf)[item.tag];
            if (tag != static_cast<unsigned char>(ownership::raw) &&
                (kind != ownership::shared || item.owner.owner_before(owner) || owner.owner_before(item.owner)))
                throw std::invalid_argument("OPK: conflicting object owners");
            if (!weak && !link(item.id))
                throw std::invalid_argument("OPK: ownership cycle, use a weak or raw back-link");
            tag = static_cast<unsigned char>(kind);
            item.owner = owner;
        }
        if (!inserted) return;
        const auto previous = std::exchange(parent, item.id);
        if constexpr (reflected_class<T>)
            sink.write_cstr(const_cast<class_base*>(address)->get_type().get_name());
        direct::save_value(ctx, *ptr);
        parent = previous;
    }
};

struct graph_reader : ownership_graph {
    struct definition {
        void* address = nullptr;
        const void* type = nullptr;
        ownership kind{};
        std::shared_ptr<void> shared;
        std::unique_ptr<void, void(*)(void*)> pending{nullptr, nullptr};
        bool claimed = false;
    };
    std::vector<definition> objects;

    bool complete() const {
        for (const auto& obj : objects)
            if (obj.kind != ownership::raw && !obj.claimed) return false;
        return true;
    }

    template<class T>
    static bool create(direct::read_source& src, definition& obj) {
        using storage = storage_type<T>;
        obj.type = &type_key<storage>;
        storage* ptr = nullptr;
        if constexpr (reflected_class<T>) {
            std::string name;
            if (!src.read_string(name)) return false;
            auto* type = registration::class_tracker::get_type(name);
            auto* base = registration::get_class_type<T>::get();
            if (!type || !base || !type->is_serializable() || !type->is_child_of(*base)) return false;
            if (obj.kind == ownership::shared) {
                auto owned = type->package_new_shared();
                ptr = owned.get();
                obj.shared = std::move(owned);
            } else ptr = type->new_instance();
        } else if constexpr (std::is_default_constructible_v<T> && !std::is_abstract_v<T>) {
            if (obj.kind == ownership::shared) {
                auto owned = std::make_shared<T>();
                ptr = owned.get();
                obj.shared = std::move(owned);
            } else ptr = new T();
        }
        if (!ptr) return false;
        obj.address = ptr;
        if (obj.kind != ownership::shared)
            obj.pending = {ptr, [](void* p) { delete static_cast<storage*>(p); }};
        return true;
    }

    template<class T, class Handle>
    bool read(direct::archive_read_ctx& ctx, Handle& handle, ownership kind, bool weak = false) {
        auto& src = ctx.source;
        object_id id;
        if (!src.read_pod(id)) return false;
        if (id == null_id) {
            handle = Handle{};
            return true;
        }
        if (id > objects.size()) return false; // definitions must use the next dense ID
        const bool first = id == objects.size();
        if (first) {
            ownership declared;
            if (!src.read_pod(declared) || declared > ownership::shared ||
                (kind != ownership::raw && kind != declared)) return false;
            auto& obj = objects.emplace_back();
            obj.kind = declared;
            if (!create<T>(src, obj)) return false;
        }
        auto& obj = objects[id];
        if (obj.type != &type_key<storage_type<T>> ||
            (kind != ownership::raw && obj.kind != kind)) return false;
        T* typed;
        if constexpr (reflected_class<T>)
            typed = casting::class_cast<T>(static_cast<class_base*>(obj.address));
        else typed = static_cast<T*>(obj.address);
        if (!typed) return false;
        if constexpr (std::is_pointer_v<Handle>) {
            handle = typed;
            if (obj.kind == ownership::raw) obj.pending.release(); // caller's raw owner convention
        } else {
            if (!weak) {
                if ((kind == ownership::unique && obj.claimed) || !link(id)) return false;
                obj.claimed = true;
            }
            if constexpr (requires { handle.get_deleter(); }) {
                handle.reset(typed);
                obj.pending.release();
            } else {
                handle = std::shared_ptr<T>(obj.shared, typed);
            }
        }
        if (!first) return true;
        // Recursive reads can reallocate objects. Do not retain a reference to obj.
        const auto previous = std::exchange(parent, id);
        const bool ok = direct::load_value(ctx, *typed);
        parent = previous;
        return ok;
    }
};
} // namespace opcpp::package_detail

namespace opcpp::direct::detail {
using package_detail::ownership;

template<class T>
struct session_codec<T*> {
    using U = std::remove_cv_t<T>;
    static void save(archive_write_ctx& ctx, const void* p) {
        if (!ctx.package_graph) return codec_ops<T*>::save(ctx, p);
        ctx.package_graph->write(ctx, *static_cast<T* const*>(p), ownership::raw);
    }
    static bool load(archive_read_ctx& ctx, void* p) {
        if (!ctx.package_graph) return codec_ops<T*>::load(ctx, p);
        return ctx.package_graph->read<U>(ctx, *static_cast<T**>(p), ownership::raw);
    }
};

// Accept a single object with normal deletion. Array lengths and stateful
// deleters cannot be inferred from a smart pointer.
template<class T> inline constexpr bool single_object = [] {
    if constexpr (!std::is_object_v<T> || std::is_array_v<T> || std::is_volatile_v<T> ||
                  std::is_pointer_v<T> || std::is_member_pointer_v<T>) return false;
    else return direct_traits<std::remove_const_t<T>>::kind != static_cast<int>(FK_Unknown);
}();

template<class P, class T, ownership Kind, bool Supported>
struct package_owner_codec {
    using U = std::remove_const_t<T>;
    static void save(archive_write_ctx& ctx, const void* p) {
        if constexpr (!Supported) {
            if (!ctx.package_graph) {
                if constexpr (single_object<T>)
                    return codec_ops<P>::save(ctx, p);
            }
            throw std::invalid_argument("OPK: pointer requires an explicit adapter");
        } else {
            const auto& handle = *static_cast<const P*>(p);
            if (!ctx.package_graph) {
                if constexpr (!std::is_const_v<T>) return codec_ops<P>::save(ctx, p);
                throw std::invalid_argument("const pointee requires a graph package");
            }
            if constexpr (Kind == ownership::shared)
                ctx.package_graph->write(ctx, handle.get(), Kind, handle);
            else ctx.package_graph->write(ctx, handle.get(), Kind);
        }
    }
    static bool load(archive_read_ctx& ctx, void* p) {
        if (!ctx.package_graph) {
            if constexpr (single_object<T> && !std::is_const_v<T>)
                return codec_ops<P>::load(ctx, p);
            return false;
        }
        if constexpr (Supported)
            return ctx.package_graph->read<U>(ctx, *static_cast<P*>(p), Kind);
        return false;
    }
};

template<class T, class D>
struct session_codec<std::unique_ptr<T,D>> : package_owner_codec<std::unique_ptr<T,D>, T,
    ownership::unique, single_object<T> && std::is_same_v<D, std::default_delete<T>>> {};
template<class T>
struct session_codec<std::shared_ptr<T>> : package_owner_codec<std::shared_ptr<T>, T,
    ownership::shared, single_object<T>> {};

template<class P>
struct package_pointer_traits {
    enum { is_pod = 0, kind = FK_Codec, extra_flags = FF_Pointer, needs_codec = 1 };
    template<bool Active>
    static OPCPP_CONSTEXPR const field_codec* get_codec() {
        return select_codec<P, Active>::get();
    }
};
template<class T>
struct direct_traits<std::weak_ptr<T>, void> : package_pointer_traits<std::weak_ptr<T>> {};
template<class T>
struct session_codec<std::weak_ptr<T>> {
    static void save(archive_write_ctx& ctx, const void* p) {
        if constexpr (single_object<T>) {
            if (ctx.package_graph) {
                auto owner = static_cast<const std::weak_ptr<T>*>(p)->lock();
                return ctx.package_graph->write(ctx, owner.get(), ownership::shared, owner, true);
            }
        }
        throw std::invalid_argument("weak pointer requires a single-object graph package");
    }
    static bool load(archive_read_ctx& ctx, void* p) {
        if constexpr (single_object<T>) {
            return ctx.package_graph && ctx.package_graph->read<std::remove_const_t<T>>(
                ctx, *static_cast<std::weak_ptr<T>*>(p), ownership::shared, true);
        }
        return false;
    }
};

// Atomic handles snapshot the same ownership graph. The caller still
// holds the scene stable for the complete save, including any replay.
template<class P>
struct atomic_pointer_codec {
    static void save(archive_write_ctx& ctx, const void* p) {
        if (!ctx.package_graph) throw std::invalid_argument("atomic pointer requires a graph package");
        auto snapshot = static_cast<const std::atomic<P>*>(p)->load();
        session_codec<P>::save(ctx, &snapshot);
    }
    static bool load(archive_read_ctx& ctx, void* p) {
        P snapshot;
        if (!ctx.package_graph || !session_codec<P>::load(ctx, &snapshot)) return false;
        static_cast<std::atomic<P>*>(p)->store(std::move(snapshot));
        return true;
    }
};
template<class T>
struct direct_traits<std::atomic<std::shared_ptr<T>>, void>
    : package_pointer_traits<std::atomic<std::shared_ptr<T>>> {};
template<class T>
struct direct_traits<std::atomic<std::weak_ptr<T>>, void>
    : package_pointer_traits<std::atomic<std::weak_ptr<T>>> {};
template<class T>
struct session_codec<std::atomic<std::shared_ptr<T>>> : atomic_pointer_codec<std::shared_ptr<T>> {};
template<class T>
struct session_codec<std::atomic<std::weak_ptr<T>>> : atomic_pointer_codec<std::weak_ptr<T>> {};

// Every supported graph edge consumes at least one ID. Check the count
// before Direct resizes the destination, even when all entries are null.
template<class T, class A>
struct session_codec<std::vector<T, A>> : codec_ops<std::vector<T, A>> {
    static bool load(archive_read_ctx& ctx, void* p) {
        if constexpr ((direct_traits<T>::extra_flags & static_cast<int>(FF_Pointer)) != 0) {
            if (ctx.package_graph) {
                std::size_t count;
                const auto left = ctx.source.flat_remaining();
                if (left < sizeof(count)) return false;
                std::memcpy(&count, ctx.source.cur, sizeof(count));
                if (count > (left - sizeof(count)) / sizeof(package_detail::object_id)) return false;
            }
        }
        return codec_ops<std::vector<T, A>>::load(ctx, p);
    }
};

// Direct may return views into the input metadata. Only a read-only handle
// pins those bytes. An independent editable root cannot keep such a view.
template<class View>
struct borrowed_codec : codec_ops<View> {
    static bool load(archive_read_ctx& ctx, void* p) {
        if (ctx.package_input && !ctx.package_input->owner) return false;
        return codec_ops<View>::load(ctx, p);
    }
};
template<> struct session_codec<std::string_view> : borrowed_codec<std::string_view> {};
template<> struct session_codec<std::wstring_view> : borrowed_codec<std::wstring_view> {};
template<class T, std::size_t N>
struct session_codec<std::span<const T, N>> : borrowed_codec<std::span<const T, N>> {};
} // namespace opcpp::direct::detail
