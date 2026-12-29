#include "Generated/Generated.oohindex"
#include <cstdio>

int main()
{
    opcpp::registration::class_tracker::initialize();
    Actor actor;
    auto& type = actor.get_type();
    if (!actor.alive() || !type.get_field("health") || !type.get_field("position"))
        return 1;
    std::printf("%s has %zu reflected fields, health = %d\n",
                type.get_name(), type.get_field_count(), actor.health);
}

#include "Generated/Generated.ocppindex"
