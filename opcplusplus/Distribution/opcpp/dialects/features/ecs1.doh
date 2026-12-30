// Load after opc++directdialect.doh. Systems borrow their bindings for one row.
requires(direct);
compatibility(c++20);
description("Store components in archetype columns and run systems over matching entities.")
implements(ecs);

code heading
{
    #include <opcpp/ecs.hpp>
}

// A non-owning filter for existing opclass populations. The registry owns
// the inheritance ranges. Never treat an ID as authority to cast a pointer.
namespace opcpp
{
    namespace ecs
    {
        class ClassId
        {
        #if !defined(OPCPP_ECS_CLASS_ID_BITS) || OPCPP_ECS_CLASS_ID_BITS == 32
            using Storage = int;
        #elif OPCPP_ECS_CLASS_ID_BITS == 16
            using Storage = std::uint16_t;
        #elif OPCPP_ECS_CLASS_ID_BITS == 8
            using Storage = std::uint8_t;
        #else
            #error OPCPP_ECS_CLASS_ID_BITS must be 8, 16 or 32
        #endif

            static constexpr Storage invalid = static_cast<Storage>(-1);
            Storage value = invalid;

        public:
            ClassId() = default;
            explicit ClassId(::opcpp::base::class_base* actor)
            {
                if (!actor) return;
                int id = ::opcpp::casting::detail::cast_accessor::get_id(actor);
                if (id < 0) return;
                if constexpr (sizeof(Storage) < sizeof(int))
                {
                    if (id >= invalid) throw std::overflow_error("ClassId exceeds OPCPP_ECS_CLASS_ID_BITS");
                }
                value = static_cast<Storage>(id);
            }
            template<class T> bool is() const
            {
                const auto* type = ::opcpp::registration::get_class_type<T>::get();
                if (!type) return false;

                // Test both conditions without branching on each empty row.
                const unsigned match = type->contains_id(value);
                return match & static_cast<unsigned>(value != invalid);
            }
            template<class T> T* try_cast(::opcpp::base::class_base* actor) const
            {
                // For a selective callback, exit before touching the live actor.
                const auto* type = ::opcpp::registration::get_class_type<T>::get();
                if (!type || value == invalid || !type->contains_id(value)) return nullptr;
                return ::opcpp::casting::class_cast<T>(actor);
            }
        };
        // Never persist this bridge. The external owner must unlink the
        // actor (or destroy its entity) before releasing it.
        struct ActorLink
        {
            ::opcpp::base::class_base* actor = nullptr;
        };

        // One generation-checked handle, including after swap erase and
        // migration. Pointers returned by get() are short-lived borrows.
        template<class T>
        class ref
        {
            Entity handle;
        public:
            ref() = default;
            explicit ref(Entity entity) : handle(entity) {}
            Entity entity() const { return handle; }
            T* get() const
            {
                if constexpr (::std::is_base_of_v<::opcpp::base::class_base, T>)
                {
                    auto link = handle.try_get<ActorLink>();
                    return link ? ::opcpp::casting::class_cast<T>(link->actor) : nullptr;
                }
                else return handle.try_get<T>();
            }
            T& operator*() const { return *operator->(); }
            explicit operator bool() const { return get() != nullptr; }
            T* operator->() const
            {
                if (auto target = get()) return target;
                throw ::std::logic_error("Unresolved ECS reference");
            }
        };

        // ADL keeps existing unqualified class_cast<T>(actor) call sites.
        template<class T, class U>
        [[nodiscard]] T* class_cast(ref<U> source)
        {
            return ::opcpp::casting::class_cast<T>(source.get());
        }
    }
}

category opstruct
{
    description("Bind a temporary update() object to matching ECS component columns.")
    categorymodifier system;

    error("An ECS system must declare its own bindings without inheritance.")
    disallow ecs_base { is system and not category_baseclass; }

    error("System members must be component references or optional pointers.")
    disallow ecs_value
    {
        is system and data_statement and not data_reference and not data_pointer and not static and not opstatic;
    }

    location body
    {
        datamap ecs_unsupported { is not system; is not native; is not static; is not opstatic; is data_bits() or data_reference; }
        datamap ecs_columns
        {
            is not system;
            is not native;
            is not static;
            is not opstatic;
            is not data_bits();
            is not data_reference;
        }
        datamap ecs_view_fields { is not system; is not native; is not static; is not opstatic; is not data_bits(); is not data_reference; }
        datamap ecs_view_init { is not system; is not native; is not static; is not opstatic; is not data_bits(); is not data_reference; }
        datamap ecs_probe_vars { is system; is not static; is not opstatic; }
        functionmap ecs_probe_body { is system; is function_definition; is function_body(); is member_name("update"); }
        datamap ecs_bindings { is system; is not static; is not opstatic; }
    }
};

note opstruct::body::ecs_unsupported::mapping() {}
note opstruct::body::ecs_unsupported::end(map_count)
{
public:
    static constexpr bool opcpp_ecs_supported =
        map_count == 0 && ::opcpp::ecs::detail::supported_base<Super>();
}

note opstruct::body::ecs_columns::start()
{
public:
    static constexpr auto opcpp_ecs_columns()
    +{}
        return ::std::tuple_cat+() ::opcpp::ecs::detail::inherited<Super>(), ::std::tuple
        +{}
}

note opstruct::body::ecs_columns::mapping(member_name)
{
            ::opcpp::ecs::detail::column(&ThisType::member_name, ``member_name``),
}

note opstruct::body::ecs_columns::end()
{
        -{}-();
    -{}
}

note opstruct::body::ecs_view_fields::start()
{
    template<class EcsOwner>
    struct opcpp_ecs_view : ::opcpp::ecs::detail::base_view<typename EcsOwner::Super>
    +{}
}
note opstruct::body::ecs_view_fields::mapping(member_name)
{
        decltype(EcsOwner::member_name)& member_name;
}
note opstruct::body::ecs_view_init::start()
{
        explicit opcpp_ecs_view(::opcpp::ecs::detail::row& r)
            : ::opcpp::ecs::detail::base_view<typename EcsOwner::Super>(r)
}
note opstruct::body::ecs_view_init::mapping(member_name)
{
            , member_name(r.next<decltype(EcsOwner::member_name)>())
}
note opstruct::body::ecs_view_init::end()
{
        {}
    -{};
}

// Opt-in straight-line mock. Keep the actual C++ update unmodified.
note opstruct::body::ecs_probe_vars::start()
{
    #ifdef OPCPP_ECS_TRACE
    template<class Operand>
    struct opcpp_ecs_probe
    +{}
}
note opstruct::body::ecs_probe_vars::mapping(member_name)
{
        Operand member_name;
}
note opstruct::body::ecs_probe_body::mapping(function_body, function_arguments)
{
        constexpr void update(function_arguments)
        {
            function_body
        }
}
note opstruct::body::ecs_probe_body::end()
{
    -{};
    #endif
}

note opstruct::body::ecs_bindings::start()
{
public:
    static constexpr auto opcpp_ecs_bindings()
    +{}
        return ::std::tuple
        +{}
}

note opstruct::body::ecs_bindings::mapping(member_name)
{
            ::opcpp::ecs::detail::binding<decltype(ThisType::member_name)>{``member_name``},
}

note opstruct::body::ecs_bindings::end()
{
        -{};
    -{}
}

// Direct's normal factory assumes an implicit default constructor exists.
// A bound view has no independent lifetime or serializable state.
override note opstruct::footer::has_default_constructor(scope, class_name)
{
    namespace opcpp::metadata
    {
        template<> struct has_default_constructor<scope::class_name>
        {
            enum { value = !::opcpp::ecs::is_system<scope::class_name> };
        };
    }
}

code sourceheading
{
    namespace opcpp::ecs::detail {
        template<class Owner, class Field>
        constexpr ::opcpp::fields::data_field::visit_member_fn ecs_field_visitor()
        {
            if constexpr (is_system<Owner>)
                return [](void*, const ::opcpp::fields::data_field&, ::opcpp::base::visitor_base&) {};
            else
                return &::opcpp::fields::detail::visit_member_by_type<Field>;
        }
    }
}
// A const T* binding must never be handed to Compact's mutable pointer visitor.
// Keep ordinary member descriptors unchanged, and skip system pointer fields.
override note opstruct::sourceheading::field_spec_normal::mapping(scope,class_name,alt_scope,alt_class_name,member_name)
{
    template<> struct field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
    {
        using Owner = scope::class_name;
        using clean_type = ::std::remove_cv_t<decltype(Owner::member_name)>;
        static constexpr unsigned offset() { return OPCPP_OFFSETOF(Owner, member_name); }
        static constexpr unsigned byte_size() { return sizeof(clean_type); }
        static constexpr unsigned is_direct() { return 0u; }
        static constexpr unsigned char direct_flags() { return 0u; }
        static constexpr ::opcpp::fields::data_field::visit_member_fn visit_fn()
        {
            return ::opcpp::ecs::detail::ecs_field_visitor<Owner, clean_type>();
        }
    };
}
