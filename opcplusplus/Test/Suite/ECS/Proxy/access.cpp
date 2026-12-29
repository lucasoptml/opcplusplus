#include <string>
static int failures;
#define OPCPP_ON_ACCESS_ERROR(error) (++failures)
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <iostream>
#include <memory>

namespace ecs = opcpp::ecs;
using namespace demo;

int main()
{
    Position value{};
    int calls = 0;
    auto target = [&] { ++calls; return &value; };
    OPCPP_ACCESS(target())->y = 2;
    if (calls != 1 || value.y != 2) return 1;

    ecs::World world;
    auto e = world.spawn(Bubble{});
    ecs::ref<Position> position(e);
    ecs::proxy<Bubble> bubble(e);
    OPCPP_ACCESS(bubble)->velocity.y = 3;
    OPCPP_ACCESS(bubble)->Move(1);
    if (OPCPP_ACCESS(position)->y != 3) return 2;
    if (!OPCPP_ACCESS(e).alive()) return 3;

    Position* missing = nullptr;
#ifdef OPCPP_DISABLE_ACCESS_CHECKS
    if (OPCPP_ACCESS(missing) != nullptr || failures) return 4;
#else
    try {
        OPCPP_ACCESS(missing)->x = 1;
        return 4;
    } catch (const opcpp::AccessError& error) {
        if (std::string(error.expression) != "missing" || !error.where.line()) return 5;
    }
    auto expectFailure = [](auto&& obj) {
        try { (void)OPCPP_ACCESS(obj); }
        catch (const opcpp::AccessError&) { return true; }
        return false;
    };
    if (!expectFailure(std::unique_ptr<Position>{})) return 6;
    e.remove<Velocity>();
    if (!expectFailure(bubble) || !position) return 7;
    e.destroy();
    if (!expectFailure(e) || !expectFailure(position) || failures != 5) return 8;
#endif
    std::cout << "opC++ checked access passed\n";
}
