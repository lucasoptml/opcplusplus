// A parallel, lazy view. Ordinary C++ declarations and archives stay unchanged.
requires(direct);
compatibility(c++20);
description("Generate lazy read-only views of binary images for reflected records.")
implements(readonly);

code heading
{
    #define OPCPP_READONLY_DOH 1
    #include <opcpp/readonly.hpp>
}

opmacro add_readonly(category_name)
{
    category category_name
    {
        location body { note readonly_friend; }
        location footer
        {
            datamap readonly_members
            {
                is not native;
                is not transient;
                is not static;
                is not opstatic;
            }
        }
    };

    note category_name::body::readonly_friend()
    {
        template<class> friend struct ::opcpp::readonly;
    }

    note category_name::footer::readonly_members::start(scope, class_name)
    {
        template<> struct opcpp::readonly< scope::class_name > : ::opcpp::ro_detail::record
        +{}
            using ::opcpp::ro_detail::record::record;
            using opcpp_source = scope::class_name;
            static constexpr std::string_view opcpp_name = ``scope`` "::" ``class_name``;
    }

    note category_name::footer::readonly_members::mapping(member_name, data_type, map_index)
    {
            static constexpr auto opcpp_member(::opcpp::ro_detail::index<map_index>)
            {
                return ::opcpp::ro_detail::member(&opcpp_source::member_name,
                    ``member_name`` ":" ``data_type``);
            }
            template<class Owner = opcpp_source>
            auto member_name() const
            {
                static_assert(std::is_same_v<Owner, opcpp_source>);
                return this->template opcpp_read<decltype(Owner::member_name)>(map_index);
            }
    }

    note category_name::footer::readonly_members::end(map_count)
    {
            static constexpr std::size_t opcpp_count = map_count;
            template<std::size_t I>
            auto opcpp_get(::opcpp::ro_detail::index<I> i) const
            {
                using field_type = std::remove_cvref_t<decltype(std::declval<opcpp_source>().*opcpp_member(i).first)>;
                return this->template opcpp_read<field_type>(I);
            }
        -{};
    }
};

expand add_readonly(opstruct);
expand add_readonly(opclass);
