// Explicit XML document bindings, independent of the legacy archive format.
verbatim code heading
{
    #ifdef OPCPP_CXX17
    opinclude "array_chars.hpp"
    opinclude "xml_schema.hpp"
    #endif
};

opmacro add_xml_schema(category_name)
{
    category category_name
    {
        description("Store a scalar field as an XML attribute. Use std::optional for absence.")
        datamodifier xml_attribute;
        description("Set the XML name independently of the JSON and reflected field names.")
        datamodifier xml_name();
        description("Preserve child order in a vector of tag names, including interleaved repeated tags.")
        datamodifier xml_order;
        description("Store a scalar or a vector of numbers or string tokens as the current element's text.")
        datamodifier xml_body;
        description("Store a vector of numbers or string tokens as whitespace-separated text in one child element.")
        datamodifier xml_list;
        description("Require a vector to have the size given by this sibling attribute.")
        datamodifier xml_count();

        location body { note xml_schema_friend; }
        location footer
        {
            datamap xml_names { is opreflect(); is not xml_name(); is not native; }
            datamap xml_overrides { is xml_name(); is not native; }
            datamap xml_order_tags { is xml_order; is not native; }
            datamap xml_attr_tags { is xml_attribute; is not native; }
            datamap xml_body_tags { is xml_body; is not native; }
            datamap xml_list_tags { is xml_list; is not native; }
            datamap xml_sizes { is xml_count(); is not native; }
            datamap xml_members
            {
                is not native;
                is not transient;
                is not static;
                is not opstatic;
            }
        }
    };

    note category_name::body::xml_schema_friend()
    {
        #ifdef OPCPP_CXX17
        template<class OPCPP_XML_OWNER> friend struct ::opcpp::xml::detail::schema;
        template<class OPCPP_XML_TAG> friend struct ::opcpp::xml::detail::length;
        #endif
    }

    note category_name::footer::xml_names::mapping(alt_scope, alt_class_name, member_name, opreflect)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::alias< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            static constexpr const char* name = opreflect;
        };
        #endif
    }

    note category_name::footer::xml_overrides::mapping(alt_scope, alt_class_name, member_name, xml_name)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::alias< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            static constexpr const char* name = xml_name;
        };
        #endif
    }

    note category_name::footer::xml_attr_tags::mapping(alt_scope, alt_class_name, member_name)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::binding< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            static constexpr auto kind = ::opcpp::xml::detail::role::attr;
        };
        #endif
    }

    note category_name::footer::xml_order_tags::mapping(alt_scope, alt_class_name, member_name)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::binding< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            static constexpr auto kind = ::opcpp::xml::detail::role::order;
        };
        #endif
    }

    note category_name::footer::xml_body_tags::mapping(alt_scope, alt_class_name, member_name)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::binding< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            static constexpr auto kind = ::opcpp::xml::detail::role::body;
        };
        #endif
    }

    note category_name::footer::xml_list_tags::mapping(alt_scope, alt_class_name, member_name)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::binding< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            static constexpr auto kind = ::opcpp::xml::detail::role::list;
        };
        #endif
    }

    note category_name::footer::xml_sizes::mapping(alt_scope, alt_class_name, member_name, xml_count)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::length< ::opcpp::fields alt_scope::alt_class_name::member_name >
        {
            template<class Object> static size_t get(const Object& object)
            {
                const auto n = object.xml_count;
                static_assert(std::is_integral_v<decltype(n)>, "xml_count needs an integer");
                if (n < 0 || static_cast<uintmax_t>(n) >= std::string_view::npos)
                    throw std::runtime_error("invalid XML count");
                return static_cast<size_t>(n);
            }
        };
        #endif
    }

    note category_name::footer::xml_members::start(scope, class_name)
    {
        #ifdef OPCPP_CXX17
        template<> struct opcpp::xml::detail::schema< scope::class_name >
        +{}
            template<class Object, class Visitor>
            static void visit(Object& object, Visitor& visitor)
            +{}
    }

    note category_name::footer::xml_members::mapping(alt_scope, alt_class_name, member_name)
    {
                visitor.template member< ::opcpp::fields alt_scope::alt_class_name::member_name,
                    ::opcpp::xml::detail::kind< ::opcpp::fields alt_scope::alt_class_name::member_name >(``member_name``) >(object, ``member_name``, object.member_name);
    }

    note category_name::footer::xml_members::end()
    {
            -{}
        -{};
        #endif
    }
};

expand add_xml_schema(opstruct);
expand add_xml_schema(opclass);
