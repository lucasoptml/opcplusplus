// Optional last layer for the Direct dialect. Include after the visitors.
// Generate typed member access once for both JSON and application XML adapters.
code heading
{
    #ifndef OPCPP_DIRECT_DIALECT
        #error "direct/fast_fields.doh requires opc++directdialect.doh first"
    #endif
    #ifndef OPCPP_CXX17
        #error "direct/fast_fields.doh requires C++17 or newer"
    #endif
    #ifdef OPCPP_DIRECT_FAST_FIELDS
        #error "Include direct/fast_fields.doh only once"
    #endif
    #define OPCPP_DIRECT_FAST_FIELDS 1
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

    #if defined(OPCPP_JSON_ARCHIVER_DOH) && !defined(OPCPP_NO_FAST_JSON)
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

    #if defined(OPCPP_XML_SERIALIZE_DOH) && !defined(OPCPP_NO_FAST_XML)
    #ifdef OPCPP_COMPACT_INTERNAL_ONLY
        #error "Direct XML attribute mapping requires reflected names. Disable OPCPP_COMPACT_INTERNAL_ONLY or define OPCPP_NO_FAST_XML."
    #endif
    #define OPCPP_DIRECT_FAST_XML 1
    namespace opcpp { namespace direct {
        // Match a DAE-style XML attribute and pass the typed destination to
        // the adapter. Other XML schemas can supply their own value parser.
        template<class T, class F>
        bool visit_xml_attribute(const type_desc& schema, T& value, std::string_view key, F&& apply)
        {
            if (&schema != get_type_desc<T>() || schema.field_count != fast_fields<T>::count || schema.parent())
                return false;
            return !fast_fields<T>::each(value, [&](unsigned i, auto& member) {
                const char* name = schema.field_name(i);
                if (!name || key != name) return true;
                apply(i, member);
                return false;
            });
        }
    } }
    #endif
}

opmacro add_fast_fields(category_name)
{
    category category_name
    {
        location body { note fast_fields_friend; }
        location footer
        {
            datamap fast_members
            {
                is not native;
                is not static;
                is not opstatic;
                is not data_bits();
                is not data_reference;
            }
        }
    };

    note category_name::body::fast_fields_friend()
    {
        template<class OPCPP_FAST_OWNER> friend struct ::opcpp::direct::fast_fields;
    }

    note category_name::footer::fast_members::start(scope, class_name)
    {
        namespace opcpp
        +{}
        namespace direct
        +{}
        template<> struct fast_fields< scope::class_name >
        +{}
            template<class Object, class Fn>
            static bool each(Object& object, Fn&& fn)
            +{}
    }

    note category_name::footer::fast_members::mapping(member_name, map_index)
    {
                if (!fn(map_index, object.member_name)) return false;
    }

    note category_name::footer::fast_members::end(map_count)
    {
                return true;
            -{}
            static constexpr unsigned count = map_count;
        -{};
        -{}
        -{}
    }
};

expand add_fast_fields(opstruct);
expand add_fast_fields(opclass);
