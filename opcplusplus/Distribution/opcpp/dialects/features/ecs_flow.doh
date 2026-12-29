// Optional layer after features/ecs.doh. Request the flow body only for
// defined system updates. A handwritten describe() can override the result.
requires(ecs);
compatibility(c++20);
description("Analyze ECS updates at compile time and diagnose unknown effects in the original .oh file.")
implements(ecs_flow);

category opstruct
{
	location body
	{
		functionmap ecs_flow
		{
			is system;
			is function_definition;
			is member_name("update");
			is function_body_flow();
		}
	}
};

note opstruct::body::ecs_flow::mapping(function_body_flow)
{
public:
	static constexpr void opcpp_ecs_describe(auto& flow)
	{
		function_body_flow
	}
}
