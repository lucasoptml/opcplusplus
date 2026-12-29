// Asking about availability must not request the transformed body.
category opstruct
{
	location body
	{
		functionmap has_flow { is function_body_flow(); }
	}
};
note opstruct::body::has_flow::mapping()
{
	static_assert(true, "function definition");
}
