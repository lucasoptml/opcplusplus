#pragma once
#include <cstdint>

// The link pass reads one immutable snapshot published by every bubble.
// This is a synthetic update workload, with no Box2D, allocator or renderer.
struct Sample { float x, y, z; unsigned color; };
struct Frame { float dt; unsigned tick; Sample* samples; };

namespace sim {
inline unsigned mix(unsigned x) {
    x = (x ^ (x >> 16)) * 0x7feb352du;
    x = (x ^ (x >> 15)) * 0x846ca68bu;
    return x ^ (x >> 16);
}

inline float unit(unsigned x) { return float(mix(x) & 65535u) * (1.f / 65536.f); }

inline void move(auto& p, const auto& v, float dt) {
    p.x += v.x * dt;
    p.y += v.y * dt;
    p.z += v.z * dt;
}

inline void particle(auto& p, auto& v, auto& life, const auto& forces, const Frame& f) {
    life.age += f.dt;
    if (life.age >= life.duration) {
        life.seed = mix(life.seed + 1);
        life.age -= life.duration;
        p.x = unit(life.seed) - 0.5f;
        p.y = 0.1f;
        p.z = unit(life.seed + 1) - 0.5f;
        v.x = 3.f * p.x;
        v.y = 2.f + 4.f * unit(life.seed + 2);
        v.z = 3.f * p.z;
    }
    const float drag = 1.f - f.dt * forces.drag;
    v.x = (v.x + (forces.ax - 0.15f * p.z) * f.dt) * drag;
    v.y = (v.y + (forces.ay - 9.81f) * f.dt) * drag;
    v.z = (v.z + (forces.az + 0.15f * p.x) * f.dt) * drag;
    move(p, v, f.dt);
    if (p.y < 0.f) {
        p.y = -p.y;
        v.y *= -0.65f;
        v.x *= 0.8f;
        v.z *= 0.8f;
    }
}

inline void shade(const auto& life, auto& sprite, float dt) {
    const float t = life.age / life.duration;
    sprite.angle += dt * sprite.spin;
    sprite.size = 0.25f + 1.5f * t;
    sprite.alpha = (1.f - t) * (1.f - t);
    sprite.red = 1.f - 0.6f * t;
    sprite.green = 0.1f + 0.8f * sprite.alpha;
    sprite.blue = sprite.green * (1.f - t);
}

inline void history(const auto& tag, auto& h, const auto& v, const Frame& f) {
    const unsigned t = tag.id + f.tick;
    h.shot = (t & 63u) == 0 ? 0.2f : h.shot - f.dt;
    h.falling = v.y < -0.5f ? 0.15f : h.falling - f.dt;
    h.connected = (t & 7u) < 2 ? 0.4f : h.connected - f.dt;
    h.assisted = (t & 31u) == 3 ? 0.35f : h.assisted - f.dt;
}

inline void thaw(auto& ice) {
    if (ice.hits && --ice.countdown == 0) {
        --ice.hits;
        ice.countdown = 5;
    }
}
inline void lift(const auto& goo, auto& v, float dt) {
    v.y += (goo.lift - v.y * goo.resistance) * dt;
    v.x *= 1.f - dt * goo.resistance;
}
inline void morph(auto& wild, auto& tag, float dt) {
    wild.delay -= dt;
    if (wild.delay <= 0.f) {
        tag.color = wild.nextColor;
        wild.nextColor = (wild.nextColor + 1) % 6;
        wild.delay = 0.75f;
    }
}

inline void bubble(auto& p, auto& v, const auto& h, const auto* ice, float dt) {
    if (ice && ice->hits) return;
    v.y += (h.shot > 0.f ? 3.f : -0.8f) * dt;
    if (h.connected > 0.f) v.x *= 0.985f;
    if (h.assisted > 0.f) v.z *= 0.97f;
    move(p, v, dt);
}

inline void publish(const auto& tag, const auto& p, const Frame& f) {
    f.samples[tag.id] = {p.x, p.y, p.z, tag.color};
}

inline void pull(const auto& p, const auto& tag, const auto& links, auto& v, auto& h, const Frame& f) {
    const Sample& a = f.samples[links.a];
    const Sample& b = f.samples[links.b];
    const float k = links.tension * f.dt;
    v.x += (a.x + b.x - 2.f * p.x) * k;
    v.y += (a.y + b.y - 2.f * p.y) * k;
    v.z += (a.z + b.z - 2.f * p.z) * k;
    if (a.color == tag.color || b.color == tag.color) h.assisted = 0.5f;
}
inline void local(auto& tag, auto& h, auto& p, auto& v, auto* ice, const auto* goo,
                  auto* wild, const Frame& f) {
    history(tag, h, v, f);
    if (ice) thaw(*ice);
    if (goo) lift(*goo, v, f.dt);
    if (wild) morph(*wild, tag, f.dt);
    bubble(p, v, h, ice, f.dt);
    if (f.samples) publish(tag, p, f);
}
} // namespace sim
