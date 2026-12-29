#include "Generated.oohindex"
#include "Generated.ocppindex"
#include <iostream>
#include <stdexcept>
#include <type_traits>

using namespace squad;
using namespace opcpp::accessors;

void check(bool ok) {
    if (!ok) throw std::runtime_error("pointer reflection check failed");
}

struct Inspect : opcpp::base::visitor_base {
    int weak = 0, shared = 0, unique = 0, atomic = 0, raw = 0, count = 0;
    std::weak_ptr<const void> group;
    const void* expected;
    explicit Inspect(const void* p) : expected(p) {}

    void visit(pointer_info& i) override {
        ++count;
        auto view = i.read();
        check(view && !i.is_null());
        if (auto* r = i.to<raw_pointer_info>()) {
            ++raw;
            check(!i.to<smart_pointer_info>() && r->get_pointer() == expected);
            return;
        }
        check(i.to<smart_pointer_info>() != nullptr);
        if (i.to<unique_ptr_info>()) {
            ++unique;
            check(i.owner().expired() && view.get() != expected);
            return;
        }
        if (i.to<shared_ptr_info>()) {
            if (!shared) group = i.owner();
            ++shared;
        } else if (auto* w = i.to<weak_ptr_info>()) {
            ++weak;
            check(!w->expired() && w->cast<std::weak_ptr<int>>() == nullptr);
            if (i.is_atomic()) check(w->cast<std::atomic<std::weak_ptr<Actor>>>() != nullptr);
            else check(w->cast<std::weak_ptr<const Actor>>() != nullptr);
        } else {
            check(i.to<atomic_shared_ptr_info>() && i.is_atomic());
            ++atomic;
        }
        // The last field aliases a subobject. Its address differs but it
        // belongs to the same control block as the actor.
        check((view.get() == expected) == (shared < 2));
        check(!group.owner_before(view.owner()) && !view.owner().owner_before(group));
        check(!group.owner_before(i.owner()) && !i.owner().owner_before(group));
    }
};

int main() {
    static_assert(std::is_same_v<Scout::Super, Actor>);
    auto scout = std::make_shared<Scout>();
    Links scene;
    scene.guard = std::make_unique<Actor>();
    scene.leader = scout;
    scene.target = scout;
    scene.active.store(scout);
    scene.watched.store(scout);
    scene.observers.push_back(scout);
    scene.selected = scout.get();
    scene.range = std::shared_ptr<int>(scout, &scout->range);
    check(scout->shared_from_this() == scout);
    check(opcpp::casting::class_cast<Scout>(scene.leader.get()) == scout.get());
    Inspect v(scout.get());
    scene.visit_data_members(v);
    check(v.count == 7 && v.weak == 2 && v.shared == 2 && v.unique == 1 && v.atomic == 1 && v.raw == 1);
    auto field = build_accessor(scene.target);
    auto* observer = field.to<weak_ptr_info>();
    check(observer && observer->to<pointer_info>() && !observer->expired());
    scene.selected = nullptr;
    scene.range.reset();
    scene.leader.reset();
    scene.active.store(nullptr);
    {
        const auto pinned = observer->read();
        scout.reset();
        check(pinned.get() == v.expected && !observer->expired());
    }
    check(observer->expired() && !observer->read() && scene.observers.front().expired());
    check(!v.group.owner_before(observer->owner()) && !observer->owner().owner_before(v.group));
    std::cout << "Pointer reflection passed\n";
}
