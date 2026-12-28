opinclude "field_walk.doh"
// Either feature may come first. Generate one shared walk in Direct builds.
code heading
{
    #if defined(OPCPP_DIRECT_DIALECT) && defined(OPCPP_XML_SERIALIZE_DOH) && !defined(OPCPP_NO_FAST_XML)
    #ifndef OPCPP_CXX17
        #error "Direct archive field access requires C++17 or newer"
    #endif
    #ifndef OPCPP_DIRECT_FAST_FIELDS
    #define OPCPP_DIRECT_FAST_FIELDS 1
    #define OPCPP_XML_SUPPLIES_FIELD_WALK 1
    opinclude "field_walk.hpp"
    #endif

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

expand add_archive_walk(opstruct, xml_walk_friend, xml_walk_members, OPCPP_XML_SUPPLIES_FIELD_WALK);
expand add_archive_walk(opclass, xml_walk_friend, xml_walk_members, OPCPP_XML_SUPPLIES_FIELD_WALK);
