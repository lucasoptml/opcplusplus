#include "Generated.oohindex"
using Particles = opcpp::SoA<demo::Particle>;

// Externally visible for separate compilation and easy assembly inspection.
extern "C" void update_ordinary(Particles& particles, float dt) {
    particles.each([dt](auto p) {
        p.x += p.vx * dt;
        p.y += p.vy * dt;
    });
}

extern "C" void update_disjoint(Particles& particles, float dt) {
    particles.each_disjoint([dt](auto p) {
        p.x += p.vx * dt;
        p.y += p.vy * dt;
    });
}
