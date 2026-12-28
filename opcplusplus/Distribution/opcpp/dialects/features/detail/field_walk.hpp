#include <string_view>

namespace opcpp { namespace direct {
    // Each generated visit preserves declaration order. The caller checks
    // the count against its table before relying on matching ordinals.
    template<class T> struct fast_fields
    {
        static constexpr unsigned count = 0;
        template<class Object, class Fn>
        static bool each(Object&, Fn&&) { return true; }
    };
} }
