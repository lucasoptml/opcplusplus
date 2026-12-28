// Run "graph write level.opk", then "graph verify level.opk" in a fresh process.
#include <algorithm>
#include <array>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string_view>
#include <unordered_set>
#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <opcpp/package_file.hpp>

namespace {
using namespace game;
using opcpp::casting::class_cast;
constexpr unsigned sectors = 32, towers = 8, drones = 4;
constexpr unsigned perSector = 1 + towers * (1 + drones);
constexpr unsigned actorCount = 1 + sectors * perSector;
constexpr unsigned meshCount = 32, materialCount = 16, textureCount = 8;
constexpr unsigned cells = 32, side = cells + 1, pixels = 256;
constexpr unsigned vertices = side * side * 3, indices = cells * cells * 6;
constexpr unsigned texBytes = pixels * pixels * 4, patrolFloats = 6;

// Every array in this fixture is a multiple of four bytes with alignment <= 4.
constexpr size_t payloadBytes = meshCount * (vertices * sizeof(float) + indices * sizeof(unsigned))
    + textureCount * texBytes + sectors * towers * drones * patrolFloats * sizeof(float);

void check(bool ok, const char* message) {
    if (!ok) throw std::runtime_error(message);
}

unsigned char texel(unsigned id, unsigned i) {
    if (i % 4 == 3) return 255;
    unsigned x = i / 4 % pixels, y = i / 4 / pixels;
    return static_cast<unsigned char>((x ^ y) + id * 23 + (i % 4) * 71);
}

float coordinate(unsigned id, unsigned i) {
    unsigned x = i / 3 % side, y = i / 3 / side;
    if (i % 3 == 0) return float(x);
    if (i % 3 == 1) return float(y);
    return float(((x ^ y) + id) % 17) / 32;
}

unsigned vertexIndex(unsigned i) {
    constexpr unsigned triangle[] = {0, 1, side, 1, side + 1, side};
    unsigned cell = i / 6;
    return cell / cells * side + cell % cells + triangle[i % 6];
}

template<class T, class Base>
T* add(std::vector<Base*>& items) {
    auto ptr = std::make_unique<T>();
    ptr->id = static_cast<unsigned>(items.size());
    items.push_back(ptr.get());
    return ptr.release();
}

template<class T>
T* spawn(Level& level, Actor* parent) {
    T* a = add<T>(level.actors);
    a->name = "unit-" + std::to_string(a->id);
    a->renderHandle = 1234;
    a->position.x = float(a->id % 64);
    a->position.y = float(a->id / 64);
    a->position.z = 2.5f;
    a->parent = parent;
    if (parent) parent->children.push_back(a);
    return a;
}

void build(Level& level) {
    level.name = "Relay Ridge";
    for (unsigned i = 0; i < textureCount; ++i) {
        auto* t = add<Texture>(level.textures);
        t->width = t->height = pixels;
        t->rgba.resize(texBytes);
        for (unsigned j = 0; j < texBytes; ++j) t->rgba[j] = texel(i, j);
    }
    for (unsigned i = 0; i < materialCount; ++i) {
        auto* m = add<Material>(level.materials);
        m->name = "alloy-" + std::to_string(i);
        m->roughness = float(i) / materialCount;
        m->albedo = level.textures[i % textureCount];
    }
    for (unsigned i = 0; i < meshCount; ++i) {
        auto* m = add<Mesh>(level.meshes);
        m->material = level.materials[i % materialCount];
        m->positions.resize(vertices);
        m->indices.resize(indices);
        for (unsigned j = 0; j < vertices; ++j) m->positions[j] = coordinate(i, j);
        for (unsigned j = 0; j < indices; ++j) m->indices[j] = vertexIndex(j);
    }

    auto* root = level.root = spawn<Actor>(level, nullptr);
    root->target = root;
    for (unsigned s = 0; s < sectors; ++s) {
        auto* sector = spawn<Actor>(level, root);
        for (unsigned t = 0; t < towers; ++t) {
            auto* tower = spawn<Tower>(level, sector);
            unsigned key = s * towers + t;
            tower->ammo = 50 + key;
            tower->mesh = level.meshes[key % meshCount];
            tower->damagedMesh = level.meshes[(key + 1) % meshCount];
            for (unsigned d = 0; d < drones; ++d) {
                auto* drone = spawn<Drone>(level, tower);
                drone->mesh = level.meshes[(key + 16) % meshCount];
                drone->battery = 100.f - d;
                drone->patrol = {float(s), float(t), float(d), float(s + 1), float(t + 1), float(d + 1)};
                if (key == 0 && d == 0) level.player = drone;
            }
            // Mutual target pairs. Some towers have no target.
            for (unsigned d = 0; d < drones; ++d)
                tower->children[d]->target = tower->children[d ^ 1];
            if (t) tower->target = tower->children.front();
        }
    }
    for (unsigned s = 0; s < sectors; ++s)
        root->children[s]->target = root->children[(s + 1) % sectors];
}

void verify(const Level& level) {
    check(level.name == "Relay Ridge" && level.actors.size() == actorCount, "level contents");
    check(level.meshes.size() == meshCount && level.materials.size() == materialCount &&
          level.textures.size() == textureCount, "resource counts");
    for (unsigned i = 0; i < textureCount; ++i) {
        const auto* t = level.textures[i];
        check(t && t->id == i && t->width == pixels && t->height == pixels, "texture identity");
        check(t->rgba.attached() && t->rgba.size() == texBytes, "embedded texture");
        for (unsigned j = 0; j < texBytes; ++j) check(t->rgba[j] == texel(i, j), "texture pixels");
    }
    for (unsigned i = 0; i < materialCount; ++i) {
        const auto* m = level.materials[i];
        check(m && m->id == i && m->name == "alloy-" + std::to_string(i) &&
              m->roughness == float(i) / materialCount, "material data");
        check(m->albedo == level.textures[i % textureCount], "shared texture identity");
    }
    for (unsigned i = 0; i < meshCount; ++i) {
        const auto* m = level.meshes[i];
        check(m && m->id == i && m->material == level.materials[i % materialCount], "shared material identity");
        check(m->positions.attached() && m->indices.attached() &&
              m->positions.size() == vertices && m->indices.size() == indices, "mesh buffers");
        for (unsigned j = 0; j < vertices; ++j) check(m->positions[j] == coordinate(i, j), "vertex data");
        for (unsigned j = 0; j < indices; ++j) check(m->indices[j] == vertexIndex(j), "index data");
    }
    for (unsigned i = 0; i < actorCount; ++i) {
        const auto* a = level.actors[i];
        check(a && a->id == i && a->name == "unit-" + std::to_string(i), "actor identity");
        check(a->position.x == float(i % 64) && a->position.y == float(i / 64) &&
              a->position.z == 2.5f && a->renderHandle == -1, "position or transient handle");
    }
    const auto* root = level.root;
    check(root == level.actors[0] && !root->parent && !root->mesh && root->target == root &&
          root->children.size() == sectors, "root self-reference or null pointer");
    check(level.player == level.actors[3], "base and derived pointer alias");
    for (unsigned s = 0; s < sectors; ++s) {
        const unsigned start = 1 + s * perSector;
        const auto* sector = level.actors[start];
        check(root->children[s] == sector && sector->parent == root && sector->children.size() == towers &&
              sector->target == root->children[(s + 1) % sectors], "sector cycle");
        for (unsigned t = 0; t < towers; ++t) {
            unsigned key = s * towers + t, id = start + 1 + t * (1 + drones);
            const auto* tower = class_cast<Tower>(level.actors[id]);
            check(tower && tower == sector->children[t] && tower->parent == sector &&
                  tower->ammo == 50 + key && tower->children.size() == drones, "tower type or parent");
            check(tower->mesh == level.meshes[key % meshCount] &&
                  tower->damagedMesh == level.meshes[(key + 1) % meshCount], "tower mesh links");
            check(tower->target == (t ? tower->children.front() : nullptr), "nullable target");
            for (unsigned d = 0; d < drones; ++d) {
                const auto* drone = class_cast<Drone>(level.actors[id + 1 + d]);
                check(drone && drone == tower->children[d] && drone->parent == tower &&
                      drone->children.empty() && drone->battery == 100.f - d, "drone type or parent");
                check(drone->target == tower->children[d ^ 1] &&
                      drone->mesh == level.meshes[(key + 16) % meshCount], "drone cycle or shared mesh");
                const std::array<float, patrolFloats> path =
                    {float(s), float(t), float(d), float(s + 1), float(t + 1), float(d + 1)};
                check(drone->patrol.attached() && drone->patrol.size() == path.size() &&
                      std::equal(path.begin(), path.end(), drone->patrol.begin()), "drone patrol");
            }
        }
    }
}

void writeLevel(const std::filesystem::path& path) {
    check(!std::filesystem::exists(path), "choose a new package filename");
    std::vector<unsigned char> bytes;
    {
        Level level;
        build(level);
        opcpp::save_package(bytes, level);
    } // All source objects and buffers are gone before the file is written.
    opcpp::package_detail::sections parts;
    check(opcpp::package_detail::inspect(bytes, {}, parts), "invalid OPK header");
    check(parts.payload.size() == payloadBytes, "numeric resource data missing or duplicated");
    std::ofstream out(path, std::ios::binary);
    out.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    out.close();
    check(bool(out), "cannot write level package");
    std::cout << "wrote " << bytes.size() << " bytes, " << parts.payload.size() << " numeric payload bytes\n";
}

void verifyLevel(const std::filesystem::path& path) {
    Level survivor;
    {
        auto mapped = opcpp::map_package_readonly<Level>(path);
        check(bool(mapped), "cannot map game level");
        verify(*mapped);
        Level first;
        check(mapped.instantiate(first) && mapped.instantiate(survivor), "cannot instantiate level");
        verify(first);
        verify(survivor);

        std::unordered_set<const void*> identities;
        for (const Level* level : std::array<const Level*, 3>{&*mapped, &first, &survivor}) {
            auto unique = [&](const void* p) { check(identities.insert(p).second, "unexpected cross-instance alias"); };
            for (auto* a : level->actors) {
                unique(a);
                if (auto* drone = class_cast<Drone>(a)) unique(drone->patrol.data());
            }
            for (auto* m : level->meshes) { unique(m); unique(m->positions.data()); unique(m->indices.data()); }
            for (auto* m : level->materials) unique(m);
            for (auto* t : level->textures) { unique(t); unique(t->rgba.data()); }
        }

        // An edit propagates along aliases inside one instance only.
        auto* player = first.player;
        auto* other = player->target;
        player->mesh->positions[0] = -99;
        player->mesh->material->albedo->rgba[0] = 255;
        check(other->mesh->positions[0] == -99 && first.textures[0]->rgba[0] == 255, "edits lost through alias");
        player->mesh->positions.push_back(42);
        check(!other->mesh->positions.attached() && other->mesh->positions.back() == 42 &&
              other->mesh->indices.attached(), "growth did not detach just the edited array");
        player->battery = 0;
        player->target = nullptr;
        verify(*mapped);
        verify(survivor);

        // Save the edited graph as a checkpoint and reload from linear memory.
        std::vector<unsigned char> checkpoint;
        opcpp::save_package(checkpoint, first);
        Level restored;
        check(opcpp::load_package(checkpoint, restored), "cannot reload checkpoint");
        const auto* saved = restored.player;
        check(saved && saved->battery == 0 && !saved->target && saved->parent &&
              saved->parent->children.at(1)->target == saved, "checkpoint actor links");
        const auto* mesh = saved->mesh;
        check(mesh && mesh == saved->parent->children.at(1)->mesh && mesh->positions.attached() &&
              mesh->positions.size() == vertices + 1 && mesh->positions[0] == -99 &&
              mesh->positions.back() == 42 && mesh->material->albedo->rgba[0] == 255, "checkpoint assets");
    }
    verify(survivor); // Both the mapping and the other instance have been released.
    std::cout << "verified " << actorCount << " actors, " << meshCount << " meshes, "
              << materialCount << " materials, " << textureCount << " textures, two independent instances and a checkpoint\n";
}
} // namespace

int main(int argc, char** argv) try {
    check(argc == 3, "usage: graph write|verify level.opk");
    const std::string_view action = argv[1];
    if (action == "write") writeLevel(argv[2]);
    else if (action == "verify") verifyLevel(argv[2]);
    else throw std::runtime_error("expected write or verify");
    return 0;
} catch (const std::exception& ex) {
    std::cerr << ex.what() << '\n';
    return 1;
}
