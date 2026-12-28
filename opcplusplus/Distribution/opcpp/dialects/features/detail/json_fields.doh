opinclude "field_walk.doh"
// Either feature may come first. Generate one shared walk in Direct builds.
code heading
{
    #if defined(OPCPP_DIRECT_DIALECT) && defined(OPCPP_JSON_ARCHIVER_DOH) && !defined(OPCPP_NO_FAST_JSON)
    #ifndef OPCPP_CXX17
        #error "Direct archive field access requires C++17 or newer"
    #endif
    #ifndef OPCPP_DIRECT_FAST_FIELDS
    #define OPCPP_DIRECT_FAST_FIELDS 1
    #define OPCPP_JSON_SUPPLIES_FIELD_WALK 1
    opinclude "field_walk.hpp"
    #endif

    #define OPCPP_DIRECT_FAST_JSON 1
    namespace opcpp { namespace json { namespace detail {
        template<class T>
        struct object_json<T, std::enable_if_t<(::opcpp::direct::fast_fields<T>::count > 0)>>
        {
            using fields = ::opcpp::direct::fast_fields<T>;

            static bool eligible(const json_type_desc* schema)
            {
                return schema && fields::count == schema->field_count && !schema->parent();
            }

            static void write(write_ctx& ctx, const T& value)
            {
                const auto* schema = json_type_desc_accessor<T>::get();
                if (!eligible(schema)) return table_object_json<T>::write(ctx, value);
                ctx.write_char('{');
                ++ctx.depth;
                bool first = true;
                fields::each(value, [&](unsigned i, const auto& member) {
                    const auto& f = schema->fields[i];
                    if (ctx.opts.skip_transient && f.is_transient()) return true;
                    if (!first) ctx.write_char(',');
                    first = false;
                    ctx.write_newline_indent();
                    ctx.write_key(f.name, f.name_len);
                    write_value(ctx, member);
                    return true;
                });
                --ctx.depth;
                if (!first) ctx.write_newline_indent();
                ctx.write_char('}');
            }

            template<class Input>
            static bool read(read_ctx& ctx, Input& input, T& value)
            {
                const auto* schema = json_type_desc_accessor<T>::get();
                if (!eligible(schema)) return table_object_json<T>::read(ctx, input, value);
                ::simdjson::ondemand::object obj;
                if (input.get_object().get(obj)) return false;
                for (auto result : obj)
                {
                    ::simdjson::ondemand::field field;
                    if (std::move(result).get(field)) return false;
                    std::string_view key;
                    if (field.unescaped_key().get(key)) return false;
                    if (key == "$type") continue;
                    bool ok = true;
                    const bool unknown = fields::each(value, [&](unsigned i, auto& member) {
                        const auto& f = schema->fields[i];
                        if (key != std::string_view(f.name, f.name_len)) return true;
                        if constexpr (!std::is_const_v<std::remove_reference_t<decltype(member)>>)
                        {
                            if (!ctx.opts.skip_transient || !f.is_transient())
                                ok = read_value(ctx, field.value(), member);
                        }
                        return false;
                    });
                    if (!ok || (unknown && !ctx.opts.allow_unknown_fields)) return false;
                }
                return true;
            }
        };
    } } }
    #endif
}

expand add_archive_walk(opstruct, json_walk_friend, json_walk_members, OPCPP_JSON_SUPPLIES_FIELD_WALK);
expand add_archive_walk(opclass, json_walk_friend, json_walk_members, OPCPP_JSON_SUPPLIES_FIELD_WALK);
