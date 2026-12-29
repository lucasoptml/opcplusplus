#pragma once

#include <opcpp/ecs.hpp>

namespace opcpp::ecs {

namespace detail {
// Inherit the same named fields and methods as the recipe, including the
// prefix of columns belonging to its base. Direct's root has no columns.
template<class T, class = void> struct proxy_parent { using type = empty_view; };
template<class T> struct proxy_parent<T, std::void_t<typename T::template opcpp_ecs_proxy<T>>> {
    using type = typename T::template opcpp_ecs_proxy<T>;
};
template<class T> using proxy_base = typename proxy_parent<T>::type;

// A proxy may be followed inside a system. While any row is borrowed, do
// not let a method or its arguments move that row or start another pass.
class proxy_access {
    World& world_;

protected:
    explicit proxy_access(Entity e) : world_(*e.world_) { ++world_.active_borrows_; }
    ~proxy_access() { --world_.active_borrows_; }
    proxy_access(const proxy_access&) = delete;
    proxy_access& operator=(const proxy_access&) = delete;

public:
    struct field {
        key type;
        std::string_view name;
        bool repeated = false;
    };

    template<class Recipe>
    static constexpr auto fields() {
        static_assert(!is_system<Recipe> && Recipe::opcpp_ecs_supported,
                      "ECS proxies require an archetype recipe");
        auto result = std::apply([](auto... c) {
            return std::array<field, sizeof...(c)>{field{&token<typename decltype(c)::type>, c.name}...};
        }, Recipe::opcpp_ecs_columns());
        for (auto& f : result)
            for (auto& other : result)
                if (&f != &other && f.type == other.type) {
                    if (f.name == other.name) throw "ECS proxy repeats an inherited component name";
                    f.repeated = true;
                }
        return result;
    }

    // Resolve the current slot once. A derived table or a table with extra
    // components can satisfy the recipe. Never bind two roles to one column.
    template<class Recipe, std::size_t N>
    static chunk* locate(Entity e, std::array<std::size_t, N>& order, std::size_t& index) {
        if (!e.alive()) return nullptr;
        const auto& loc = e.world_->slots_[e.id_];
        const auto& t = *loc.owner;
        static constexpr auto required = fields<Recipe>();
        for (std::size_t i = 0; i < N; ++i) {
            const auto& f = required[i];
            auto col = f.repeated ? missing : t.find(f.type);
            if (col == missing) col = t.find(f.type, f.name);
            if (col == missing) return nullptr;
            order[i] = col;
        }
        index = loc.row % t.capacity;
        return &t.block(loc.row);
    }
};

template<class Recipe>
class proxy_borrow : private proxy_access {
    using view = typename Recipe::template opcpp_ecs_proxy<Recipe>;
    view fields_;
public:
    proxy_borrow(Entity e, row r) : proxy_access(e), fields_(r) {}
    view* operator->() { return &fields_; }
};
} // namespace detail

// Store the entity, never a component pointer or a permanent set of references.
template<class Recipe>
class proxy {
    Entity handle_;
public:
    proxy() = default;
    explicit proxy(Entity e) : handle_(e) {}
    Entity entity() const { return handle_; }

    explicit operator bool() const {
        std::array<std::size_t, detail::proxy_access::fields<Recipe>().size()> order;
        std::size_t index;
        return detail::proxy_access::locate<Recipe>(handle_, order, index) != nullptr;
    }

    auto borrow() const {
        std::array<std::size_t, detail::proxy_access::fields<Recipe>().size()> order;
        std::size_t index;
        auto block = detail::proxy_access::locate<Recipe>(handle_, order, index);
        if (!block) throw std::logic_error("Stale ECS proxy or missing recipe components");
        return detail::proxy_borrow<Recipe>(handle_, {*block, index, order.data()});
    }
    auto operator->() const { return borrow(); }
};

} // namespace opcpp::ecs
