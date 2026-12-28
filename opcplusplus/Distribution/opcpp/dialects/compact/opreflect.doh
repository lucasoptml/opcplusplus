//****************************************************************
// Compact opreflect dialect (constexpr-capable reflect_name)
//****************************************************************

namespace opcpp
{
	namespace metadata
	{
		//specialized when opreflect is used
		template<class type>
		struct reflect_name
		{
			static OPCPP_CONSTEXPR const char* get_name()
			{
				return NULL;
			}
		};
	}
}

//==========================================
// Adds opreflect support.
//==========================================

opmacro add_opreflect(category_name)
{
	category category_name
	{
		description("Sets the field name used by reflection without changing its C++ identifier. Pass the name as a string literal.")
		datamodifier opreflect();

		location sourceheading
		{
			datamap opreflectmap
			{
				is not native;
				is opreflect();
			}
		}
	}

	note category_name::sourceheading::opreflectmap::start()
	{
		namespace opcpp
		+{}
		namespace metadata
		+{}
	}

	note category_name::sourceheading::opreflectmap::mapping(alt_scope,alt_class_name,member_name,opreflect)
	{
			template<>
			struct reflect_name< opcpp::fields alt_scope::alt_class_name::member_name >
			{
				static OPCPP_CONSTEXPR const char* get_name()
				{
					return opreflect;
				}
			};
	}

	note category_name::sourceheading::opreflectmap::end()
	{
		-{}
		-{}
	}
}
