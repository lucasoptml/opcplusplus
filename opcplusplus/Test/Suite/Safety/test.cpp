#include <array>
#include <iostream>
#include <map>
#include <memory>
#include <span>
#include <vector>
static int failures;
#define OPCPP_ON_ACCESS_ERROR(error) (++failures)
#include "Generated.oohindex"
#include "Generated.ocppindex"

#ifndef OPCPP_DISABLE_ACCESS_CHECKS
template<class Error, class F>
bool fails(F operation, const char* field)
{
    try { operation(); }
    catch (const Error& e) {
        return std::string(e.expression) == field && e.where.line() &&
            std::string(e.where.file_name()).ends_with("types.oh");
    }
    return false;
}
#endif

int main()
{
    Controller controller;
    if (controller.guard(nullptr)) return 21;
    auto owned = std::make_unique<Weapon>();
    if (controller.useSmart(owned) != 7 || !owned) return 22;
    Weapon weapon;
    Loadout actor;
    actor.weapons = {&weapon, nullptr};
    int i = 1;
    if (actor.take(i) != 5 || i != 2 || actor.multiply(3, 4) != 12) return 1;
    if (actor.pick(false) != 9 || actor.pick(true) != 3 || actor.indirect({&i}, 0) != 2) return 26;
    actor.store(false, nullptr, 4);
    int saved = 0;
    actor.store(true, &saved, 4);
    if (actor.sum(&i, &saved) != 6) return 28;
    if (actor.active() || actor.optional() || actor.score(2) != 9) return 2;
    if (actor.fire(0) != 7 || actor.hit(&weapon) != 7 || actor.get(&i) != 2) return 3;
    actor.select(0);
    if (actor.active() != 7 || actor.group(&actor, 0) != 7) return 4;
    if (actor.read({3, 4}, 1) != 4) return 5;
    std::vector<bool> mask(3);
    OPCPP_INDEX(mask, 1) = true;
    if (!mask[1]) return 6;
    std::map<int, int> map;
    OPCPP_INDEX(map, 42) = 4;
    if (map.at(42) != 4) return 7;
    std::array<int, 2> a{};
    std::span<int> s(a);
    OPCPP_INDEX(s, 0) = 12;
    if (OPCPP_INDEX(a, 0) != 12) return 8;
#ifndef OPCPP_DISABLE_ACCESS_CHECKS
    if (!fails<opcpp::AccessError>([&]{ actor.fire(1); }, "weapons")) return 9;
    if (!fails<opcpp::AccessError>([&]{ actor.hit(nullptr); }, "actor")) return 10;
    if (!fails<opcpp::AccessError>([&]{ actor.get(nullptr); }, "value")) return 11;
    if (!fails<opcpp::AccessError>([&]{ actor.group(nullptr, 0); }, "other")) return 12;
    if (!fails<opcpp::AccessError>([&]{ actor.group(&actor, 1); }, "weapons")) return 13;
    if (!fails<opcpp::AccessError>([&]{ controller.use(); }, "current")) return 23;
    if (!fails<opcpp::AccessError>([&]{ controller.useSmart({}); }, "p")) return 24;
    if (!fails<opcpp::AccessError>([&]{ controller.ref(nullptr); }, "p")) return 25;
    if (!fails<opcpp::AccessError>([&]{ actor.indirect({nullptr}, 0); }, "pointers")) return 27;
    if (!fails<opcpp::AccessError>([&]{ actor.sum(&i, nullptr); }, "b")) return 29;
    if (!fails<opcpp::AccessError>([&]{ actor.store(true, nullptr, 4); }, "dest")) return 30;
    if (failures != 11) return 14;
    if (!fails<opcpp::BoundsError>([&]{ actor.fire(2); }, "weapons")) return 15;
    if (!fails<opcpp::BoundsError>([&]{ actor.score(-1); }, "points")) return 16;
    if (!fails<opcpp::BoundsError>([&]{ actor.next(1); }, "points")) return 17;
    if (!fails<opcpp::BoundsError>([&]{ actor.read({}, 0); }, "items")) return 18;
    i = 3;
    if (!fails<opcpp::BoundsError>([&]{ actor.take(i); }, "points") || i != 4) return 19;
    try { (void)OPCPP_INDEX(s, -1); return 20; }
    catch (const std::out_of_range&) {}
#endif
    std::cout << "opC++ safety passed\n";
}
