// Optional JSON vector writer. Works with all three reflection tiers.
// Included by features/fast_json.doh.
code heading
{
    #ifndef OPCPP_JSON_ARCHIVER_DOH
        #error "Include visitors/json_archiver.doh before the numeric vector writer"
    #endif
    #define OPCPP_FAST_JSON_ARRAYS 1
    opinclude "array_chars.hpp"

    namespace opcpp { namespace json { namespace detail {
        template<class T, class Alloc>
        struct vector_writer<T, Alloc, std::enable_if_t<
            (std::is_integral_v<T> && !std::is_same_v<T, bool> && sizeof(T) <= 8)
        #if defined(__cpp_lib_to_chars) && __cpp_lib_to_chars >= 201611L
            || std::is_same_v<T, float> || std::is_same_v<T, double>
        #endif
        >>
        {
            template<class Container>
            static void write(write_ctx& ctx, const Container& values)
            {
                if (values.empty()) { ctx.write_literal("[]"); return; }
                // Keep the exact scalar wire format. Flush in blocks instead
                // of updating the output string for every comma and digit run.
                char buf[4096];
                char* p = buf;
                *p++ = '[';
                bool first = true;
                for (T value : values)
                {
                    if (p > buf + sizeof(buf) - 64)
                    {
                        ctx.write_raw(buf, static_cast<size_t>(p - buf));
                        p = buf;
                    }
                    if (!first) *p++ = ',';
                    first = false;
                    if constexpr (std::is_floating_point_v<T>)
                    {
                        if (!std::isfinite(value))
                        {
                            std::memcpy(p, "null", 4);
                            p += 4;
                            continue;
                        }
                    }
                    if constexpr (std::is_same_v<T, float>)
                    {
                        if (auto* end = ::opcpp::archive_detail::try_write_float32(p, value))
                        {
                            p = end;
                            continue;
                        }
                    }
                    if constexpr (::opcpp::archive_detail::integer32<T>)
                    {
                        p = ::opcpp::archive_detail::write_integer32(p, value);
                        continue;
                    }
                    // Promote character types to the same integer types as the scalar codec.
                    auto result = std::to_chars(p, buf + sizeof(buf), +value);
                    if (result.ec != std::errc())
                    {
                        ctx.write_raw(buf, static_cast<size_t>(p - buf));
                        p = buf;
                        write_value(ctx, value);
                    }
                    else p = result.ptr;
                }
                ctx.write_raw(buf, static_cast<size_t>(p - buf));
                ctx.write_char(']');
            }
        };
    } } }
}
