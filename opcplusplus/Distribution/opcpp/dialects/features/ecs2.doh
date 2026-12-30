// ECS 2 adds proxies to the archetype and system bindings from ECS 1.
opinclude "ecs1.doh"

// A proxy borrows the current row for a method call or field access,
// even after the entity changes tables.
requires(ecs);
compatibility(c++20);
description("ECS 2 adds generation-checked proxies for live fields and inline methods to ECS 1.")
implements(ecs_proxy);

code heading
{
    #include <opcpp/ecs/proxy.hpp>
}

category opstruct
{
    location body
    {
        datamap proxy_fields { is not system; is not native; is not static; is not opstatic; is not data_bits(); is not data_reference; }
        datamap proxy_init { is not system; is not native; is not static; is not opstatic; is not data_bits(); is not data_reference; }
        functionmap proxy_methods
        {
            is not system;
            is function_definition and inline and not function_const;
            is not static and not virtual and not function_operator;
            is default or public;
            is function_body_emitted();
        }
        functionmap proxy_const_methods
        {
            is not system;
            is function_definition and inline and function_const;
            is not static and not virtual and not function_operator;
            is default or public;
            is function_body_emitted();
        }
    }
};

note opstruct::body::proxy_fields::start()
{
public:
    template<class EcsOwner>
    struct opcpp_ecs_proxy : ::opcpp::ecs::detail::proxy_base<Super>
    +{}
}
note opstruct::body::proxy_fields::mapping(member_name)
{
        decltype(EcsOwner::member_name)& member_name;
}
note opstruct::body::proxy_init::start()
{
        explicit opcpp_ecs_proxy(::opcpp::ecs::detail::row& r)
            : ::opcpp::ecs::detail::proxy_base<Super>(r)
}
note opstruct::body::proxy_init::mapping(member_name)
{
            , member_name(r.next<decltype(EcsOwner::member_name)>())
}
note opstruct::body::proxy_init::end()
{
        {}
}

note opstruct::body::proxy_methods::mapping(function_return_type, member_name, function_arguments, function_body_emitted)
{
        function_return_type member_name(function_arguments)
        {
            function_body_emitted
        }
}
note opstruct::body::proxy_const_methods::mapping(function_return_type, member_name, function_arguments, function_body_emitted)
{
        function_return_type member_name(function_arguments) const
        {
            function_body_emitted
        }
}
note opstruct::body::proxy_const_methods::end()
{
    -{};
}
