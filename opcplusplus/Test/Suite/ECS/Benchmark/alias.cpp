// Use the regression systems, including their mandatory flow descriptions.
#define OPCPP_ECS_REQUIRE_FLOW
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <charconv>
#include <chrono>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string_view>
#include <type_traits>

namespace ecs = opcpp::ecs;
using namespace demo;
using Clock = std::chrono::steady_clock;

namespace {
unsigned number(const char* arg, unsigned lo, unsigned hi) {
    std::string_view s(arg);
    unsigned n{};
    auto result = std::from_chars(s.data(), s.data() + s.size(), n);
    if (result.ec != std::errc{} || result.ptr != s.data() + s.size() || n < lo || n > hi)
        throw std::invalid_argument("Invalid alias benchmark parameter");
    return n;
}

template<class Recipe>
void bench(const char* name, unsigned n, unsigned trial, unsigned frames) {
    constexpr bool scalar = std::is_same_v<Recipe, Particle>;
    using System = std::conditional_t<scalar, Drift, Movement>;
    ecs::World world;
    auto table = world.archetype<Recipe>();
    table.create_many(n);
    // Dyadic values keep this reference exact through the largest frame count.
    auto visit = [&](bool init) {
        unsigned i = 0;
        table.each([&](ecs::Entity, auto row) {
            const float x = float(i % 31), v = float(i % 7) - 3;
            const bool frozen = std::is_same_v<Recipe, FrozenBubble> && (i % 4 == 0);
            float offset = frozen ? 0.f : 0.25f * float(frames + 2);
            if constexpr (scalar) {
                if (init) {
                    row.position = x;
                    row.velocity = v;
                    row.age = 5;
                } else if (row.position != x + v * offset || row.velocity != v || row.age != 5) {
                    throw std::runtime_error("Drift result mismatch");
                }
            } else {
                if (init) {
                    row.position.x = x;
                    row.position.y = -x;
                    row.velocity.x = v;
                    row.velocity.y = v + 1;
                    if constexpr (requires { row.ice; }) row.ice.hits = int(frozen);
                } else {
                    if (row.position.x != x + v * offset || row.position.y != -x + (v + 1) * offset
                        || row.velocity.x != v || row.velocity.y != v + 1)
                        throw std::runtime_error("Movement result mismatch");
                    if constexpr (requires { row.ice; })
                        if (row.ice.hits != int(frozen)) throw std::runtime_error("Ice modified");
                }
            }
            ++i;
        });
        if (i != n) throw std::runtime_error("Missing rows");
    };
    auto measure = [&](auto step) {
        visit(true);
        step();
        step();
        auto start = Clock::now();
        for (unsigned i = 0; i < frames; ++i) step();
        auto elapsed = Clock::now() - start;
        visit(false);
        return std::chrono::duration<double, std::nano>(elapsed).count() / frames;
    };
    auto ordinary = [&]{ return measure([&]{ world.run<System>(0.25f); }); };
    auto disjoint = [&]{ return measure([&]{ world.run_disjoint<System>(0.25f); }); };
    double a{}, b{};
    if (trial % 2) { b = disjoint(); a = ordinary(); }
    else { a = ordinary(); b = disjoint(); }
    std::cout << name << ',' << n << ',' << trial << ',' << frames << ','
              << std::fixed << std::setprecision(3) << a << ',' << b << '\n';
}
} // namespace

int main(int argc, char** argv) try {
    if (argc != 4) throw std::invalid_argument("Usage: alias rows trial frames");
    const auto n = number(argv[1], 1, 16000000);
    const auto trial = number(argv[2], 0, 1000);
    const auto frames = number(argv[3], 1, 1000000);
    std::cout << "case,entities,trial,frames,ordinary_ns,disjoint_ns\n";
    bench<Particle>("drift", n, trial, frames);
    bench<Bubble>("move", n, trial, frames);
    bench<FrozenBubble>("frozen", n, trial, frames);
} catch (const std::exception& e) {
    std::cerr << e.what() << '\n';
    return 1;
}
