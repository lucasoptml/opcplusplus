// A second request for the same flow must reuse the cached result.
category opstruct
{
	location body
	{
		functionmap second_flow
		{
			is system;
			is function_definition;
			is member_name("update");
			is function_body_flow();
		}
	}
};

note opstruct::body::second_flow::mapping(function_body_flow)
{
public:
	static constexpr void second_description(auto& flow)
	{
		function_body_flow
	}
}
