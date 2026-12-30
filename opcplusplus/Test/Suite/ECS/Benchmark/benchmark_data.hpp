#pragma once
#include <tuple>
#include <type_traits>

// Include after kernels.hpp and the generated workloads.oh declarations.
namespace workload {
template<class T>
T seed(unsigned i, unsigned count) {
    T a{};
    auto u = [i](unsigned salt) { return sim::unit(37u * i + salt); };
    a.p.x = 20.f * u(0) - 10.f;
    a.p.y = 2.f * u(1);
    a.p.z = 20.f * u(2) - 10.f;
    a.v.x = 4.f * u(3) - 2.f;
    a.v.y = 8.f * u(4) - 4.f;
    a.v.z = 4.f * u(5) - 2.f;
    if constexpr (requires { a.life; }) {
        a.life.seed = sim::mix(i);
        a.life.duration = 0.15f + 1.2f * u(6);
        a.life.age = a.life.duration * u(7);
        a.forces.ax = u(8) - 0.5f;
        a.forces.ay = 2.f * u(9);
        a.forces.az = u(10) - 0.5f;
        a.forces.drag = 0.25f + u(11);
        a.sprite.angle = u(12);
        a.sprite.spin = 2.f * u(13) - 1.f;
        sim::shade(a.life, a.sprite, 0.f);
    }
    if constexpr (requires { a.tag; }) {
        a.tag.id = i;
        a.tag.color = sim::mix(i) % 6;
        a.history.shot = u(6) - 0.8f;
        a.history.falling = u(7) - 0.8f;
        a.history.connected = u(8) - 0.7f;
        a.history.assisted = u(9) - 0.9f;
    }
    if constexpr (requires { a.links; }) {
        a.links.a = sim::mix(i + 19) % count;
        a.links.b = sim::mix(i + 23) % count;
        a.links.tension = 0.2f + u(14);
    }
    if constexpr (requires { a.ice; }) {
        a.ice.hits = i % 5;
        a.ice.countdown = 1 + i % 7;
    }
    if constexpr (requires { a.goo; }) {
        a.goo.resistance = 2.f * u(16);
        a.goo.lift = u(17);
    }
    if constexpr (requires { a.wild; }) {
        a.wild.delay = u(18) * 0.3f;
        a.wild.nextColor = (a.tag.color + 2) % 6;
    }
    return a;
}

// Compare each reflected scalar, including fields that should remain untouched.
// No padding bytes, tolerances or checksums are involved.
template<class T>
bool same(const T& a, const T& b) {
    if constexpr (std::is_arithmetic_v<T>) return a == b;
    else return std::apply([&](auto... c) { return (same(a.*c.ptr, b.*c.ptr) && ...); },
                           T::opcpp_ecs_columns());
}
} // namespace workload
