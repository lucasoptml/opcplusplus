#include "Generated.oohindex"
#include <algorithm>
#include <chrono>
#include <iostream>
#include <iomanip>

using Particles = opcpp::SoA<demo::Particle>;
extern "C" void update_disjoint(Particles&, float);

int main() {
    using clock = std::chrono::steady_clock;
    // Warm, repeatedly reused columns. Keep the external kernel in a separate
    // translation unit and build without LTO. All increments are exact here.
    for (std::size_t n : {8, 16, 64, 256, 4096}) {
        Particles table;
        table.resize(n);
        table.each([](auto p) { p.x = p.y = 0; p.vx = 1; p.vy = -2; });
        const int reps = std::min(1500000, int(24000000/n));
        for (int i=0; i<1000; ++i) update_disjoint(table, 0.5f);
        auto begin = clock::now();
        for (int i=0; i<reps; ++i) update_disjoint(table, 0.5f);
        auto elapsed = std::chrono::duration<double,std::nano>(clock::now()-begin);
        for (std::size_t i=0; i<n; ++i) {
            auto p=table.at(i);
            if (p.x != 0.5f*(1000+reps) || p.y != -(1000+reps)) return 1;
        }
        std::cout << n << " " << std::fixed << std::setprecision(4) << elapsed.count()/reps << "\n";
    }
}
