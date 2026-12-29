#include <cstdlib>
#include <iostream>
#include <limits>
#include <thread>
#include <type_traits>
#include "Generated.oohindex"

using Particles = opcpp::SoA<demo::Particle>;
extern "C" void update_ordinary(Particles&, float);
extern "C" void update_disjoint(Particles&, float);

static void check(bool ok) {
    if (!ok) {
        std::cerr << "SoA iteration check failed\n";
        std::abort();
    }
}

template<class Exception, class F>
static void rejected(F fn) {
    try { fn(); }
    catch (const Exception&) { return; }
    check(false);
}

static void seed(Particles& a) {
    for (std::size_t i = 0; i < a.size(); ++i) {
        auto p = a.at(i);
        p.x = float(i);
        p.y = -float(i);
        p.vx = 3.0f;
        p.vy = -5.0f;
    }
}

static void verify(const Particles& a, std::size_t start, std::size_t count) {
    std::size_t i = 0;
    a.each([&](auto p) {
        static_assert(std::is_same_v<decltype(p), Particles::ConstRef>);
        const bool updated = i >= start && i - start < count;
        check(p.x == float(i) + (updated ? 1.5f : 0.0f));
        check(p.y == -float(i) - (updated ? 2.5f : 0.0f));
        check(p.vx == 3.0f && p.vy == -5.0f);
        ++i;
    });
    check(i == a.size());
}

static void chunk(Particles& a, std::size_t first, std::size_t n) {
    a.each_disjoint(first, n, [](auto p) {
        p.x += 0.5f * p.vx;
        p.y += 0.5f * p.vy;
    });
}

int main() {
    static_assert(Particles::field_count == 4);
    static_assert(!opcpp::is_soa_v<demo::Plain>);
    for (std::size_t n = 0; n <= 257; ++n) {
        Particles a;
        a.resize(n);
        seed(a);
        update_ordinary(a, 0.5f);
        verify(a, 0, n);
        seed(a);
        update_disjoint(a, 0.5f);
        verify(a, 0, n);
        seed(a);
        const auto start = n/3, len = n/2;
        chunk(a, start, len);
        chunk(a, n, 0);
        verify(a, start, len);
        std::size_t visits = 0;
        a.const_view().each_disjoint(start, len, [&](Particles::ConstRef) { ++visits; });
        check(visits == len);
        seed(a);
        a.subview(start, len).each_disjoint([](auto p) {
            p.x += p.vx * 0.5f;
            p.y += p.vy * 0.5f;
        });
        verify(a, start, len);
        rejected<std::out_of_range>([&]{ chunk(a, n, 1); });
        rejected<std::out_of_range>([&]{ chunk(a, n + 1, 0); });
        rejected<std::out_of_range>([&]{ chunk(a, start, std::numeric_limits<std::size_t>::max()); });
        rejected<std::out_of_range>([&]{ a.view().each(n, 1, [](auto) {}); });
    }

    Particles b;
    b.resize(5);
    seed(b);
    // Two access paths to the same modified element require ordinary each().
    auto head = b.at(0);
    b.each([head](auto p) { p.x += 1; head.x += 2; });
    check(head.x == 11 && b.at(4).x == 5);
    b.view().each(1, 2, [](auto p) { p.x += 1; });
    check(b.x[1] == 3 && b.x[2] == 4 && b.x[3] == 4);
    b.vy.pop_back();
    rejected<std::length_error>([&]{ b.each_disjoint([](auto) { check(false); }); });
    Particles::View empty;
    empty.each([](auto) { check(false); });
    empty.count_ = 1;
    rejected<std::invalid_argument>([&]{ empty.each([](auto) { check(false); }); });

    Particles c;
    c.resize(4099);
    seed(c);
    constexpr std::size_t split = 1997;
    std::thread worker([&]{ chunk(c, 0, split); });
    chunk(c, split, c.size() - split);
    worker.join();
    verify(c, 0, c.size());

    opcpp::SoA<demo::Counter> d;
    d.resize(11);
    d.each_disjoint([](auto r) { ++r.ticks; r.elapsed += 0.25; });
    std::as_const(d).each_disjoint([](auto r) { check(r.ticks == 1 && r.elapsed == 0.25); });

    demo::Flags::SoA flags;
    flags.resize(3);
    flags.each_disjoint([](auto r) { r.active = true; ++r.count; });
    flags.const_view().each([](auto r) { check(r.active && r.count == 1); });
    std::cout << "SoA iteration passed\n";
}
