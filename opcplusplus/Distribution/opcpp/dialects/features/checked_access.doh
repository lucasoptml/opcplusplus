// Optional C++20 checks at explicitly marked access sites.
requires(reflection);
compatibility(c++20);
description("Report null pointers and invalid handles with the original expression and source location.")
implements(checked_access);

code heading
{
    opinclude "detail/checked_access.hpp"
}
