// Macro lookup is local to each dialect input. Both features import this
// definition. Only the first active Direct feature supplies the C++ walk.
opmacro add_archive_walk(category_name, friend_note, member_map, enabled)
{
    category category_name
    {
        location body { note friend_note; }
        location footer
        {
            datamap member_map
            {
                is not native;
                is not static;
                is not opstatic;
                is not data_bits();
                is not data_reference;
            }
        }
    };

    note category_name::body::friend_note()
    {
        #ifdef enabled
        template<class OPCPP_FAST_OWNER> friend struct ::opcpp::direct::fast_fields;
        #endif
    }

    note category_name::footer::member_map::start(scope, class_name)
    {
        #ifdef enabled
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

    note category_name::footer::member_map::mapping(member_name, map_index)
    {
                if (!fn(map_index, object.member_name)) return false;
    }

    note category_name::footer::member_map::end(map_count)
    {
                return true;
            -{}
            static constexpr unsigned count = map_count;
        -{};
        -{}
        -{}
        #endif
    }
};
