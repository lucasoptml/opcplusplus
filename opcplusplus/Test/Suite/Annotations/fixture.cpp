#include "Generated.oohindex"

namespace attr_fixture
{
    OPCPP_STAGE inline void damp(Particle& p, float drag) {
        p.vx *= drag;
        p.vy *= drag;
    }

    OPCPP_STAGE inline void move_particle(Particle& p, float dt) {
        p.x += p.vx * dt;
        p.y += p.vy * dt;
    }

    OPCPP_PIPELINE inline void advance(Particle& p, float dt, float drag) {
        accelerate(p, dt);
        damp(p, drag);
        move_particle(p, dt);
    }

    inline void untouched(Particle&) {}
}
