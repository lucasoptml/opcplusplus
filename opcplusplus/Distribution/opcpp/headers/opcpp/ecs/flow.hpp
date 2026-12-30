#pragma once

#include <array>
#include <cstddef>
#include <string_view>
#include <type_traits>

namespace opcpp::ecs {

// A flow description records possible effects within the modeled subset. The original declared bindings remain authoritative.
struct FlowAccess {
    std::string_view name;
    bool read = false, written = false, tested = false;
    bool dereferenced = false, indexed = false;
};

template<std::size_t N>
struct FlowReport {
    std::array<FlowAccess, N> fields{};
    bool external = false;
    std::string_view fallback_reason{};
    bool returns = false;
    bool falls_through = false;
    bool breaks = false, continues = false;
    bool unguarded = false, writes_const = false, invalid_jump = false;

    constexpr bool valid() const { return !unguarded && !writes_const && !invalid_jump; }
    constexpr bool local() const {
        // An index can reach shared storage or invoke a user-defined operator.
        for (const auto& field : fields)
            if (field.indexed) return false;
        return valid() && !external;
    }
};

// The only path facts carried between statements are the presence of optional
// bindings. They are fixed for a row. Data-dependent tests always fork.
template<std::size_t N>
class Flow {
    enum class Fact : unsigned char { unknown, present, absent };
    struct Path {
        bool live = false;
        std::array<Fact, N> facts{};
    };
    struct TestResult { Path yes, no; };
    struct Loop { Path exits, next; };

    std::array<bool, N> writable_{};
    FlowReport<N> report_{};
    Path here_{true};
    Loop* loop_ = nullptr;

    static constexpr Path merge(Path a, const Path& b) {
        if (!a.live) return b;
        if (!b.live) return a;
        for (std::size_t i = 0; i < N; ++i)
            if (a.facts[i] != b.facts[i]) a.facts[i] = Fact::unknown;
        return a;
    }

    constexpr std::size_t index(std::string_view name) const {
        for (std::size_t i = 0; i < N; ++i)
            if (report_.fields[i].name == name) return i;
        throw "Unknown ECS flow binding";
    }

    constexpr std::size_t require_present(std::string_view name) {
        auto i = index(name);
        if (here_.facts[i] != Fact::present) report_.unguarded = true;
        return i;
    }

    constexpr void access(std::string_view name, bool read, bool write) {
        if (!here_.live) return;
        auto i = require_present(name);
        if (write && !writable_[i]) report_.writes_const = true;
        if (read) report_.fields[i].read = true;
        if (write) report_.fields[i].written = true;
    }

    constexpr TestResult condition(bool value) const {
        return value ? TestResult{here_, {}} : TestResult{{}, here_};
    }
    constexpr TestResult condition(TestResult result) const { return result; }
    template<class F> requires std::is_invocable_v<F&>
    constexpr TestResult condition(F fn) { return condition(fn()); }

    template<class F>
    constexpr TestResult right(Path path, F fn) {
        if (!path.live) return {};
        auto saved = here_;
        here_ = path;
        auto result = condition(fn());
        here_ = saved;
        return result;
    }

    template<class F>
    constexpr Path branch(Path path, F fn) {
        here_ = path;
        if (here_.live) fn();
        return here_;
    }

    constexpr void jump(bool exit) {
        if (!here_.live) return;
        if (!loop_) report_.invalid_jump = true;
        else {
            Path& target = exit ? loop_->exits : loop_->next;
            target = merge(target, here_);
            if (exit) report_.breaks = true;
            else report_.continues = true;
        }
        here_.live = false;
    }

public:
    constexpr explicit Flow(const auto& bindings) {
        for (std::size_t i = 0; i < N; ++i) {
            report_.fields[i] = FlowAccess{bindings[i].name, false, false, false};
            writable_[i] = bindings[i].writable;
            if (!bindings[i].optional) here_.facts[i] = Fact::present;
        }
    }

    // Access paths are independent of the final read, write or update.
    constexpr void Access(std::string_view name) {
        if (here_.live) report_.fields[require_present(name)].dereferenced = true;
    }
    constexpr void Index(std::string_view name) {
        if (here_.live) report_.fields[require_present(name)].indexed = true;
    }
    constexpr void Read(std::string_view name) { access(name, true, false); }
    constexpr void Write(std::string_view name) { access(name, false, true); }
    constexpr void Update(std::string_view name) { access(name, true, true); }
    // A handle lookup, external argument, callback, global or unknown effect.
    constexpr void External(std::string_view reason = {}) {
        if (!here_.live) return;
        report_.external = true;
        if (report_.fallback_reason.empty()) report_.fallback_reason = reason;
    }

    constexpr TestResult Present(std::string_view name) {
        if (!here_.live) return {};
        auto i = index(name);
        report_.fields[i].tested = true;
        TestResult result{here_, here_};
        result.yes.live = here_.facts[i] != Fact::absent;
        result.no.live = here_.facts[i] != Fact::present;
        result.yes.facts[i] = Fact::present;
        result.no.facts[i] = Fact::absent;
        return result;
    }
    constexpr TestResult Unknown() const { return {here_, here_}; }
    constexpr TestResult Test(std::string_view name) {
        Read(name);
        return Unknown();
    }
    constexpr TestResult Not(auto test) {
        auto [yes, no] = condition(test);
        return {no, yes};
    }
    constexpr TestResult And(auto left, auto rhs) {
        auto [yes, no] = condition(left);
        auto r = right(yes, rhs);
        return {r.yes, merge(no, r.no)};
    }
    constexpr TestResult Or(auto left, auto rhs) {
        auto [yes, no] = condition(left);
        auto r = right(no, rhs);
        return {merge(yes, r.yes), r.no};
    }
    constexpr void If(auto test, auto then_path, auto else_path) {
        if (!here_.live) return;
        auto [yes, no] = condition(test);
        auto left = branch(yes, then_path);
        auto right = branch(no, else_path);
        here_ = merge(left, right);
    }
    constexpr void If(auto test, auto then_path) { If(test, then_path, []{}); }
    constexpr void Return() {
        if (here_.live) report_.returns = true;
        here_.live = false;
    }
    constexpr void Break() { jump(true); }
    constexpr void Continue() { jump(false); }

    // Known trip count. Carry continue edges to the next iteration, break
    // edges to the loop exit, and never bring a returned path back to life.
    constexpr void For(std::size_t count, auto body) {
        Loop loop{};
        auto outer = loop_;
        loop_ = &loop;
        for (std::size_t i = 0; i < count && here_.live; ++i) {
            loop.next = {};
            body(i);
            here_ = merge(here_, loop.next);
        }
        loop_ = outer;
        here_ = merge(here_, loop.exits);
    }

    // Zero or more iterations of a data-dependent range. One symbolic visit
    // covers the effects because values are unknown and presence is invariant.
    constexpr void ForEach(std::string_view range, auto body) {
        Read(range);
        auto empty = here_;
        For(1, [&](std::size_t) { body(); });
        here_ = merge(empty, here_);
    }

    constexpr auto report() const {
        auto result = report_;
        result.falls_through = here_.live;
        return result;
    }
};

} // namespace opcpp::ecs
