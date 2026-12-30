// Opt-in executable checks on reflected method bodies, independent of ECS.
requires(reflection);
compatibility(c++20);
description("Check pointer access and sequence indexing in reflected methods and report the failing source location.")
implements(safety);

code heading
{
    opinclude "detail/checked_access.hpp"
    opinclude "detail/safety.hpp"
}
