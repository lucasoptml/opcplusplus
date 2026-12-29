#pragma once

#include "ecs/flow.hpp"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <concepts>
#include <memory>
#include <span>
#include <stdexcept>
#include <string_view>
#include <tuple>
#include <type_traits>
#include <utility>
#include <vector>

namespace opcpp::ecs {

template<class T>
inline constexpr bool is_system = requires { T::opcpp_ecs_bindings(); };

namespace detail {
template<class Base>
constexpr bool supported_base() {
    if constexpr (requires { Base::opcpp_ecs_supported; }) return Base::opcpp_ecs_supported;
    else return true;
}

template<class Base>
constexpr auto inherited() {
    if constexpr (requires { Base::opcpp_ecs_columns(); }) return Base::opcpp_ecs_columns();
    else return std::tuple{};
}

template<class C, class T>
struct member {
    using type = T;
    T C::*ptr;
    std::string_view name;
};

template<class C, class T>
constexpr auto column(T C::*ptr, std::string_view name) { return member<C, T>{ptr, name}; }

template<class T>
struct binding {
    static constexpr bool optional = std::is_pointer_v<T>;
    static_assert(optional || std::is_lvalue_reference_v<T>, "Expected a component reference or pointer");
    using target = std::conditional_t<optional, std::remove_pointer_t<T>, std::remove_reference_t<T>>;
    using type = std::remove_cv_t<target>;
    std::string_view name;
};

// The address is an in-process type key, never a serialized identifier.
template<class T> inline constexpr unsigned char token = 0;
using key = const unsigned char*;
constexpr std::size_t missing = std::size_t(-1);
} // namespace detail

struct Access {
    std::string_view name;
    detail::key type;
    bool writable;
    bool optional;

    template<class T> constexpr bool is() const { return type == &detail::token<T>; }
};

// A declaration is an upper bound even when update() has arbitrary control flow.
template<class S>
consteval auto analyze() {
    static_assert(is_system<S>, "Expected a system opstruct");
    return std::apply([](auto... b) {
        return std::array<Access, sizeof...(b)>{
            Access{b.name, &detail::token<typename decltype(b)::type>,
                   !std::is_const_v<typename decltype(b)::target>, decltype(b)::optional}...
        };
    }, S::opcpp_ecs_bindings());
}

template<class A, class B>
consteval bool conflicts() {
    for (auto a : analyze<A>())
        for (auto b : analyze<B>())
            if (a.type == b.type && (a.writable || b.writable)) return true;
    return false;
}

// An explicit description overrides the optional generated companion.
template<class S>
concept DescribedSystem = is_system<S> && (
    requires(Flow<analyze<S>().size()>& flow) { { S::describe(flow) } -> std::same_as<void>; } ||
    requires(Flow<analyze<S>().size()>& flow) { { S::opcpp_ecs_describe(flow) } -> std::same_as<void>; });

template<DescribedSystem S>
consteval auto inspect_flow() {
    constexpr auto bindings = analyze<S>();
    Flow<bindings.size()> flow(bindings);
    if constexpr (requires { { S::describe(flow) } -> std::same_as<void>; })
        S::describe(flow);
    else
        S::opcpp_ecs_describe(flow);
    return flow.report();
}

template<DescribedSystem S>
consteval auto analyze_flow() {
    constexpr auto result = inspect_flow<S>();
    static_assert(!result.unguarded, "ECS flow: guard optional bindings before access");
    static_assert(!result.writes_const, "ECS flow: write through a read-only binding");
    static_assert(!result.invalid_jump, "ECS flow: Break or Continue outside a loop");
    return result;
}

// Requiring scalar values avoids aliasing a component through a run argument.
// This is eligibility for an explicit caller contract, not inferred purity.
template<class S, class... Args>
concept DisjointSystem = DescribedSystem<S> && (std::is_arithmetic_v<Args> && ...)
    && requires { static_cast<void (S::*)(Args...)>(&S::update); }
    && analyze_flow<S>().local();

// An optional rehearsal of the authored update on scalar/whole-column operands.
// Observations never narrow the scheduler's access set. No implicit bool conversion:
// evaluating a branch on an unknown component value would invent a path.
#ifdef OPCPP_ECS_TRACE
struct Observation {
    std::string_view name;
    unsigned reads = 0, writes = 0;
};

namespace detail {
struct operand {
    Observation* log = nullptr;
    constexpr operand() = default;
    constexpr explicit operand(Observation& o) : log(&o) {}
    template<class T> requires std::is_arithmetic_v<T>
    constexpr operand(T) {}
    constexpr operand(const operand& rhs) { rhs.read(); }
    constexpr void read() const { if (log) ++log->reads; }
    constexpr operand& operator=(const operand& rhs) {
        rhs.read();
        if (log) ++log->writes;
        return *this;
    }
    constexpr operand& operator+=(const operand& rhs) { read(); return *this = rhs; }
    constexpr operand& operator-=(const operand& rhs) { read(); return *this = rhs; }
    constexpr operand& operator*=(const operand& rhs) { read(); return *this = rhs; }
    constexpr operand& operator/=(const operand& rhs) { read(); return *this = rhs; }
    friend constexpr operand operator+(const operand& a, const operand& b) { a.read(); b.read(); return {}; }
    friend constexpr operand operator-(const operand& a, const operand& b) { a.read(); b.read(); return {}; }
    friend constexpr operand operator*(const operand& a, const operand& b) { a.read(); b.read(); return {}; }
    friend constexpr operand operator/(const operand& a, const operand& b) { a.read(); b.read(); return {}; }
};
} // namespace detail

template<class S, class... Args>
consteval auto trace(Args... args) {
    constexpr auto bindings = analyze<S>();
    std::array<Observation, bindings.size()> records{};
    for (std::size_t i = 0; i < records.size(); ++i) records[i].name = bindings[i].name;
    [&]<std::size_t... I>(std::index_sequence<I...>) {
        typename S::template opcpp_ecs_probe<detail::operand> probe{detail::operand(records[I])...};
        probe.update(args...);
    }(std::make_index_sequence<bindings.size()>{});
    return records;
}
#endif

namespace detail {
// Each column owns an aligned T[] allocation with just the live prefix constructed.
// Relocation is nonthrowing so adding/removing a component can commit atomically
// after allocating storage and constructing the new component.
struct storage {
    std::size_t count = 0;
    void* data = nullptr;
    virtual ~storage() = default;
    virtual void append(void* from) noexcept = 0;
    virtual void erase(std::size_t row, storage& last) noexcept = 0;
};

template<class T>
struct buffer final : storage {
    static_assert(std::is_nothrow_move_constructible_v<T> && std::is_nothrow_destructible_v<T>,
                  "ECS components must be nothrow move constructible and destructible");
    static_assert(!is_system<T>, "An ECS system cannot be stored as a component");
    static_assert(std::is_object_v<T> && std::same_as<T, std::remove_cv_t<T>> && !std::is_array_v<T>,
                  "ECS columns require mutable value types");
    std::size_t capacity;
    T* ptr() const { return static_cast<T*>(data); }
    explicit buffer(std::size_t n) : capacity(n) { data = std::allocator<T>{}.allocate(n); }
    ~buffer() override {
        std::destroy_n(ptr(), count);
        std::allocator<T>{}.deallocate(ptr(), capacity);
    }
    void append(void* from) noexcept override {
        std::construct_at(ptr() + count++, std::move(*static_cast<T*>(from)));
    }
    void erase(std::size_t row, storage& last) noexcept override {
        T* hole = ptr() + row;
        T* tail = static_cast<T*>(last.data) + --last.count;
        std::destroy_at(hole);
        if (hole != tail) {
            std::construct_at(hole, std::move(*tail));
            std::destroy_at(tail);
        }
    }
};

struct column_spec {
    key type;
    std::string_view role; // Only repeated component types need a named role.
    std::size_t bytes;
    std::unique_ptr<storage> (*make)(std::size_t);
    void* (*at)(storage&, std::size_t);

    bool operator==(const column_spec& b) const { return type == b.type && role == b.role; }
};

template<class T>
column_spec spec(std::string_view role = {}) {
    return {&token<T>, role, sizeof(T),
        [](std::size_t n) -> std::unique_ptr<storage> { return std::make_unique<buffer<T>>(n); },
        [](storage& s, std::size_t i) -> void* { return static_cast<T*>(s.data) + i; }};
}

using layout = std::vector<column_spec>;

template<class Recipe>
layout describe() {
    static_assert(!is_system<Recipe>, "Systems are views, not archetype recipes");
    static_assert(Recipe::opcpp_ecs_supported, "ECS recipes cannot contain reflected references or bit fields");
    constexpr auto cols = Recipe::opcpp_ecs_columns();
    layout result;
    std::apply([&](auto... c) {
        (result.push_back(spec<typename decltype(c)::type>(c.name)), ...);
    }, cols);
    for (auto& col : result) {
        if (std::count_if(result.begin(), result.end(), [&](auto& x){ return x.type == col.type; }) == 1)
            col.role = {};
        else if (std::count(result.begin(), result.end(), col) != 1)
            throw std::invalid_argument("ECS recipe repeats an inherited component name");
    }
    return result;
}

struct chunk {
    std::vector<std::unique_ptr<storage>> columns;
    std::vector<std::size_t> ids;
    chunk(const layout& fields, std::size_t capacity) : ids(capacity) {
        for (auto& field : fields) columns.push_back(field.make(capacity));
    }
};

struct table {
    layout fields;
    std::size_t capacity, size = 0;
    std::vector<std::unique_ptr<chunk>> chunks;

    table(layout schema, std::size_t chunk_bytes) : fields(std::move(schema)) {
        std::size_t stride = sizeof(std::size_t);
        for (auto& c : fields) stride += c.bytes;
        capacity = (std::max)(std::size_t(1), chunk_bytes / stride);
    }
    std::size_t find(key type, std::string_view role = {}) const {
        for (std::size_t i = 0; i < fields.size(); ++i)
            if (fields[i].type == type && fields[i].role == role) return i;
        return missing;
    }
    void reserve(std::size_t n) {
        while (chunks.size() < n / capacity + (n % capacity != 0))
            chunks.push_back(std::make_unique<chunk>(fields, capacity));
    }
    chunk& block(std::size_t row) const { return *chunks[row / capacity]; }
    void* at(std::size_t col, std::size_t row) const {
        return fields[col].at(*block(row).columns[col], row % capacity);
    }
    void finish(std::size_t id) noexcept {
        block(size).ids[size % capacity] = id;
        ++size;
    }
    // Return the entity moved into the gap so the world can repair its handle.
    std::size_t erase(std::size_t row) noexcept {
        auto& dst = block(row);
        auto& last = block(--size);
        for (std::size_t i = 0; i < fields.size(); ++i)
            dst.columns[i]->erase(row % capacity, *last.columns[i]);
        return dst.ids[row % capacity] = last.ids[size % capacity];
    }
};

struct match {
    table* owner;
    std::vector<std::size_t> columns;
    bool distinct = true;
};

template<class S>
match bind(table& t) {
#ifdef OPCPP_ECS_REQUIRE_FLOW
    static_assert(DescribedSystem<S>, "ECS flow: provide describe(auto& flow) or enable features/ecs_flow.doh");
    if constexpr (DescribedSystem<S>) static_assert(analyze_flow<S>().valid());
#endif
    constexpr auto access = analyze<S>();
    match result{&t, {}};
    for (auto& b : access) {
        const bool repeated = std::count_if(access.begin(), access.end(),
            [&](auto& a){ return a.type == b.type; }) > 1;
        auto i = repeated ? missing : t.find(b.type);
        if (i == missing) i = t.find(b.type, b.name);
        if (i == missing && !b.optional) return {nullptr, {}};
        if (i != missing && std::find(result.columns.begin(), result.columns.end(), i) != result.columns.end())
            result.distinct = false;
        result.columns.push_back(i);
    }
    return result;
}

template<class B>
auto start(chunk& c, std::size_t col) {
    using T = typename B::target;
    return col == missing ? nullptr : static_cast<T*>(c.columns[col]->data);
}

template<class B>
decltype(auto) row_arg(typename B::target* p, std::size_t i) {
    if constexpr (B::optional) return p ? p + i : nullptr;
    else return (p[i]);
}

// Resolve every column once per chunk. The closure owns its base pointers,
// never a reference to the temporary binding tuple.
template<class S, class... B, std::size_t... I>
auto bind_chunk(const match* m, chunk& c, std::tuple<B...>, std::index_sequence<I...>) {
    return [enabled = m != nullptr, ...ptr = (m ? start<B>(c, m->columns[I]) : nullptr)]
           (std::size_t row, auto make_entity, auto&... args) {
        if (!enabled) return;
        S instance{{}, row_arg<B>(ptr, row)...};
        if constexpr (requires { instance.update(args...); }) instance.update(args...);
        else instance.update(make_entity(row), args...);
    };
}

template<class S>
auto bind_chunk(const match* m, chunk& c) {
    constexpr auto bindings = S::opcpp_ecs_bindings();
    return bind_chunk<S>(m, c, bindings,
        std::make_index_sequence<std::tuple_size_v<decltype(bindings)>>{});
}

template<class S, class MakeEntity, class... Args>
std::size_t execute(const match& m, MakeEntity make_entity, Args&... args) {
    auto& t = *m.owner;
    for (std::size_t first = 0; first < t.size; first += t.capacity) {
        auto& c = t.block(first);
        auto update = bind_chunk<S>(&m, c);
        auto count = (std::min)(t.capacity, t.size - first);
        for (std::size_t row = 0; row < count; ++row)
            update(row, [&](auto i) { return make_entity(c.ids[i]); }, args...);
    }
    return t.size;
}

// The alias promise belongs to one pointer parameter per actual column,
// scoped to this chunk. Never apply it to ordinary or fused execution.
#if defined(OPCPP_ECS_DISABLE_RESTRICT)
    #define OPCPP_ECS_RESTRICT
#elif defined(_MSC_VER)
    #define OPCPP_ECS_RESTRICT __restrict
#elif defined(__GNUC__) || defined(__clang__)
    #define OPCPP_ECS_RESTRICT __restrict__
#else
    #define OPCPP_ECS_RESTRICT
#endif

template<class S, class... B, class Fn, class... T>
inline void disjoint_loop(std::tuple<B...>, std::size_t n, Fn update,
                          T* OPCPP_ECS_RESTRICT ... columns) {
    for (std::size_t i = 0; i < n; ++i) {
        S instance{{}, row_arg<B>(columns, i)...};
        update(instance);
    }
}
#undef OPCPP_ECS_RESTRICT

template<class S, class... Args>
std::size_t execute_disjoint(const match& m, Args... args) {
    if (!m.distinct) throw std::logic_error("ECS disjoint bindings share a column");
    auto& t = *m.owner;
    constexpr auto bindings = S::opcpp_ecs_bindings();
    for (std::size_t first = 0; first < t.size; first += t.capacity) {
        auto& c = t.block(first);
        [&]<std::size_t... I>(std::index_sequence<I...>) {
            disjoint_loop<S>(bindings, (std::min)(t.capacity, t.size - first),
                [=](S& system) { system.update(args...); },
                start<std::tuple_element_t<I, decltype(bindings)>>(c, m.columns[I])...);
        }(std::make_index_sequence<std::tuple_size_v<decltype(bindings)>>{});
    }
    return t.size;
}
} // namespace detail

class World;
template<class Recipe> class Archetype;
namespace detail { class proxy_access; }

class Entity {
    friend class World;
    friend class detail::proxy_access;
    template<class> friend class Archetype;
    World* world_ = nullptr;
    std::size_t id_ = detail::missing;
    std::uint64_t generation_ = 0;
    Entity(World& w, std::size_t i, std::uint64_t g) : world_(&w), id_(i), generation_(g) {}
public:
    Entity() = default;
    bool operator==(const Entity&) const = default;
    bool alive() const;
    template<class T> bool has() const;
    template<class T> T* try_get() const;
    template<class T> T& get() const;
    template<class T, class... Args> T& add(Args&&... args) const;
    template<class T> void remove() const;
    void destroy() const;
};

class World {
    friend class Entity;
    friend class detail::proxy_access;
    template<class> friend class Archetype;
    struct slot {
        detail::table* owner = nullptr;
        std::size_t row = 0; // next free slot when unoccupied
        std::uint64_t generation = 1;
    };
    struct query {
        detail::key system;
        std::size_t scanned = 0;
        std::vector<detail::match> matches;
    };
    std::size_t chunk_bytes_ = 16 * 1024;
    std::vector<slot> slots_;
    std::size_t free_ = detail::missing;
    std::vector<std::unique_ptr<detail::table>> tables_;
    std::vector<query> queries_;
    // No structural change or nested update may invalidate an active row/plan.
    std::size_t active_borrows_ = 0;

    void idle() const {
        if (active_borrows_) throw std::logic_error("ECS structural change or nested run during iteration or row borrow");
    }
    struct iteration {
        World& world;
        explicit iteration(World& w) : world(w) { w.idle(); ++w.active_borrows_; }
        ~iteration() { --world.active_borrows_; }
    };
    slot& require(Entity e) {
        if (e.world_ != this || !e.alive()) throw std::logic_error("Stale or foreign ECS handle");
        return slots_[e.id_];
    }
    detail::table& resolve(detail::layout fields) {
        idle();
        for (auto& t : tables_)
            if (std::is_permutation(fields.begin(), fields.end(), t->fields.begin(), t->fields.end()))
                return *t;
        tables_.push_back(std::make_unique<detail::table>(std::move(fields), chunk_bytes_));
        return *tables_.back();
    }
    template<class... T>
    Entity insert(detail::table& t, const std::array<std::size_t, sizeof...(T)>& order, T&... values) {
        iteration lock(*this);
        t.reserve(t.size + 1);
        auto id = free_;
        if (id == detail::missing) {
            id = slots_.size();
            slots_.emplace_back();
        } else free_ = slots_[id].row;
        auto& loc = slots_[id];
        loc.owner = &t;
        loc.row = t.size;
        auto& cols = t.block(t.size).columns;
        std::size_t i = 0;
        (cols[order[i++]]->append(std::addressof(values)), ...);
        t.finish(id);
        return Entity(*this, id, loc.generation);
    }
    void erase(slot& loc) noexcept {
        auto moved = loc.owner->erase(loc.row);
        slots_[moved].row = loc.row;
    }
    // Only add/remove call this. A newly introduced column consumes the one
    // pre-constructed value. All retained columns relocate by type and role.
    void migrate(Entity e, detail::layout fields, void* extra = nullptr) {
        auto& loc = require(e);
        auto& dest = resolve(std::move(fields));
        iteration lock(*this);
        dest.reserve(dest.size + 1);
        auto& src = *loc.owner;
        auto& columns = dest.block(dest.size).columns;
        for (std::size_t i = 0; i < dest.fields.size(); ++i) {
            auto& f = dest.fields[i];
            auto from = src.find(f.type, f.role);
            columns[i]->append(from == detail::missing ? extra : src.at(from, loc.row));
        }
        erase(loc);
        loc.owner = &dest;
        loc.row = dest.size;
        dest.finish(e.id_);
    }

    template<class S, class... Args>
    std::size_t execute(const detail::match& m, Args&... args) {
        return detail::execute<S>(m, [&](std::size_t id) {
            return Entity(*this, id, slots_[id].generation);
        }, args...);
    }

    template<class S>
    query& prepare() {
        auto i = std::find_if(queries_.begin(), queries_.end(),
            [](auto& q) { return q.system == &detail::token<S>; });
        auto& q = i == queries_.end() ? queries_.emplace_back(query{&detail::token<S>, 0, {}}) : *i;
        // Tables are append-only. A new archetype extends each cached plan once.
        while (q.scanned < tables_.size()) {
            auto m = detail::bind<S>(*tables_[q.scanned]);
            if (m.owner) q.matches.push_back(std::move(m));
            ++q.scanned;
        }
        return q;
    }
public:
    World() = default;
    explicit World(std::size_t chunk_bytes) : chunk_bytes_(chunk_bytes) {
        if (!chunk_bytes) throw std::invalid_argument("ECS chunk budget must be positive");
    }
    World(const World&) = delete;
    World& operator=(const World&) = delete;

    std::size_t archetype_count() const { return tables_.size(); }
    template<class Recipe> Archetype<Recipe> archetype();

    template<class Recipe>
    Entity spawn(Recipe value) { return archetype<Recipe>().create(std::move(value)); }

    template<class S, class... Args>
    std::size_t run(Args&&... args) {
        iteration lock(*this);
        std::size_t count = 0;
        for (auto& m : prepare<S>().matches) count += execute<S>(m, args...);
        return count;
    }

    // Promise: all accesses to modified elements use the supplied row
    // bindings or references derived from them. No alternate lookups.
    template<class S, class... Args> requires DisjointSystem<S, Args...>
    std::size_t run_disjoint(Args... args) {
        iteration lock(*this);
        std::size_t count = 0;
        for (auto& m : prepare<S>().matches) count += detail::execute_disjoint<S>(m, args...);
        return count;
    }

    // Opt in only for row-local work. This removes the barrier between
    // systems, preserving declaration order within a row. Count callbacks.
    template<class... Systems, class... Args>
    std::size_t run_fused(Args&&... args) {
        static_assert(sizeof...(Systems) >= 2);
        iteration lock(*this);
        // Growing queries_ may move it. Finish all insertions before taking spans.
        (prepare<Systems>(), ...);
        std::array<std::span<const detail::match>, sizeof...(Systems)> plans{
            prepare<Systems>().matches...};
        std::size_t total = 0;
        for (auto& table : tables_) {
            std::array<const detail::match*, sizeof...(Systems)> matches{};
            std::size_t active = 0;
            for (std::size_t j = 0; j < plans.size(); ++j) {
                auto& plan = plans[j];
                if (!plan.empty() && plan.front().owner == table.get()) {
                    matches[j] = &plan.front();
                    plan = plan.subspan(1);
                    ++active;
                }
            }
            if (!active) continue;
            total += active * table->size;
            for (std::size_t first = 0; first < table->size; first += table->capacity) {
                auto& c = table->block(first);
                auto count = (std::min)(table->capacity, table->size - first);
                auto entity = [&](auto i) {
                    auto id = c.ids[i];
                    return Entity(*this, id, slots_[id].generation);
                };
                [&]<std::size_t... I>(std::index_sequence<I...>) {
                    std::apply([&](auto... update) {
                        for (std::size_t row = 0; row < count; ++row)
                            (update(row, entity, args...), ...);
                    }, std::tuple{detail::bind_chunk<Systems>(matches[I], c)...});
                }(std::index_sequence_for<Systems...>{});
            }
        }
        return total;
    }
};

inline bool Entity::alive() const {
    return world_ && world_->slots_[id_].owner && world_->slots_[id_].generation == generation_;
}

template<class T>
bool Entity::has() const {
    if (!alive()) return false;
    auto& cols = world_->slots_[id_].owner->fields;
    return std::any_of(cols.begin(), cols.end(), [](auto& c){ return c.type == &detail::token<T>; });
}

template<class T>
T* Entity::try_get() const {
    if (!alive()) return nullptr;
    auto& loc = world_->slots_[id_];
    auto col = loc.owner->find(&detail::token<T>);
    return col == detail::missing ? nullptr : static_cast<T*>(loc.owner->at(col, loc.row));
}

template<class T>
T& Entity::get() const {
    if (!world_) throw std::logic_error("Empty ECS handle");
    auto& loc = world_->require(*this);
    auto i = loc.owner->find(&detail::token<T>);
    if (i == detail::missing) throw std::logic_error("Missing or ambiguous component");
    return *static_cast<T*>(loc.owner->at(i, loc.row));
}

template<class T, class... Args>
T& Entity::add(Args&&... args) const {
    if (!world_) throw std::logic_error("Empty ECS handle");
    world_->idle();
    Entity self = *this;
    auto fields = world_->require(self).owner->fields;
    if (has<T>()) throw std::logic_error("Duplicate component");
    fields.push_back(detail::spec<T>());
    // Construct before moving any existing component, even if args alias a column.
    T value = [&] {
        World::iteration guard(*self.world_);
        return T(std::forward<Args>(args)...);
    }();
    self.world_->migrate(self, std::move(fields), std::addressof(value));
    return self.get<T>();
}

template<class T>
void Entity::remove() const {
    if (!world_) throw std::logic_error("Empty ECS handle");
    auto& src = *world_->require(*this).owner;
    auto i = src.find(&detail::token<T>);
    if (i == detail::missing) throw std::logic_error("Missing or ambiguous component");
    auto fields = src.fields;
    fields.erase(fields.begin() + i);
    world_->migrate(*this, std::move(fields));
}

inline void Entity::destroy() const {
    if (!world_) throw std::logic_error("Empty ECS handle");
    world_->idle();
    Entity self = *this;
    auto& loc = world_->require(self);
    World::iteration lock(*world_);
    self.world_->erase(loc);
    loc.owner = nullptr;
    ++loc.generation;
    loc.row = self.world_->free_;
    self.world_->free_ = self.id_;
}

namespace detail {
// Typed views share the recipe's precomputed column permutation. The base
// view consumes the inherited prefix, followed by each local field in order.
struct row {
    chunk& block;
    std::size_t index;
    const std::size_t* order;

    template<class T>
    T& next() {
        auto& col = block.columns[*order++];
        return static_cast<T*>(col->data)[index];
    }
};

struct empty_view { explicit empty_view(row) {} };
template<class T, class = void> struct view_base { using type = empty_view; };
template<class T> struct view_base<T, std::void_t<typename T::template opcpp_ecs_view<T>>> {
    using type = typename T::template opcpp_ecs_view<T>;
};
template<class T> using base_view = typename view_base<T>::type;
} // namespace detail

template<class Recipe>
class Archetype {
    friend class World;
    World* world_;
    detail::table* table_;
    static constexpr auto members = Recipe::opcpp_ecs_columns();
    std::array<std::size_t, std::tuple_size_v<decltype(members)>> order_{};

    explicit Archetype(World& w, const detail::layout& schema) : world_(&w), table_(&w.resolve(schema)) {
        for (std::size_t i = 0; i < schema.size(); ++i)
            order_[i] = table_->find(schema[i].type, schema[i].role);
    }
public:
    std::size_t size() const { return table_->size; }
    std::size_t chunk_capacity() const { return table_->capacity; }
    void reserve(std::size_t n) { world_->idle(); table_->reserve(n); }
    void create_many(std::size_t n, const Recipe& value = {}) {
        if (n > detail::missing - size()) throw std::length_error("Too many ECS rows");
        reserve(size() + n);
        for (std::size_t i = 0; i < n; ++i) create(value);
    }
    Entity create(Recipe value = {}) const {
        return std::apply([&](auto... c) {
            return world_->insert(*table_, order_, (value.*c.ptr)...);
        }, members);
    }
    auto operator[](Entity entity) const {
        auto& loc = world_->require(entity);
        if (loc.owner != table_) throw std::logic_error("Entity belongs to another archetype");
        detail::row r{table_->block(loc.row), loc.row % table_->capacity, order_.data()};
        return typename Recipe::template opcpp_ecs_view<Recipe>(r);
    }
    template<class F>
    void each(F&& fn) const {
        World::iteration lock(*world_);
        for (std::size_t i = 0; i < size(); ++i) {
            auto id = table_->block(i).ids[i % table_->capacity];
            Entity e(*world_, id, world_->slots_[id].generation);
            fn(e, (*this)[e]);
        }
    }
    template<class S, class... Args> requires DisjointSystem<S, Args...>
    std::size_t run_disjoint(Args... args) const {
        World::iteration lock(*world_);
        for (auto& m : world_->prepare<S>().matches)
            if (m.owner == table_) return detail::execute_disjoint<S>(m, args...);
        throw std::logic_error("System requires components absent from this archetype");
    }
    template<class S, class... Args>
    std::size_t run(Args&&... args) const {
        World::iteration lock(*world_);
        for (auto& m : world_->prepare<S>().matches)
            if (m.owner == table_) return world_->execute<S>(m, args...);
        throw std::logic_error("System requires components absent from this archetype");
    }
};

template<class Recipe>
Archetype<Recipe> World::archetype() {
    return Archetype<Recipe>(*this, detail::describe<Recipe>());
}

} // namespace opcpp::ecs
