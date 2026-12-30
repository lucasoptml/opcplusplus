// Generate CompactTypes.oh with exactly one reflection dialect.
// Define BENCH_STANDARD for Standard or BENCH_BINARY for Direct save/load.
#ifdef BENCH_STANDARD
// The POD serialization hint is specific to Compact and Direct.
#define OPCPP_DECLARE_POD_SERIALIZABLE(Type)
#endif

#include <chrono>
#include <cstdio>
#include "Generated.oohindex"
#include "Generated.ocppindex"

int suite::compact::RefHolder::SharedCounter = 999;

struct Count : opcpp::base::visitor_base
{
    unsigned result = 0;

    void visit(opcpp::accessors::int_info& info) override
    {
        result += info.get_int();
    }
};

int main()
{
    using clock = std::chrono::steady_clock;
    suite::compact::Hero hero;
    Count visitor;

#ifdef BENCH_BINARY
    hero.Inventory.resize(256, 88);
    hero.Trail.resize(16);
    hero.PathPoints.emplace_back(2, 3);
    std::vector<unsigned char> buffer;
    suite::compact::Hero out;
    constexpr int cycles = 32000;
    const auto begin = clock::now();
    for (int i = 0; i < cycles; ++i)
    {
        buffer.clear();
        hero.Hp = i;
        opcpp::direct::save_binary(buffer, hero);
        if (!opcpp::direct::load_binary(buffer, out) || out.Hp != i) return 2;
        visitor.result += out.Hp;
    }
    const auto end = clock::now();
    if (out.Inventory != hero.Inventory || out.Stats != hero.Stats || out.PathPoints.size() != 1)
        return 3;
    constexpr unsigned expected = 511984000u;
#else
    constexpr int cycles = 240000;
    const auto begin = clock::now();
    for (int i = 0; i < cycles; ++i)
    {
        hero.Hp = i;
        hero.visit_data_members(visitor);
    }
    const auto end = clock::now();
    // Hp varies, Cache is zero and Secret is 777. Accumulate modulo 2^32.
    constexpr unsigned expected = 3216556224u;
#endif

    const auto ns = std::chrono::duration<double, std::nano>(end - begin).count() / cycles;
    std::printf("%.2f %u\n", ns, visitor.result);
    return visitor.result == expected ? 0 : 1;
}
