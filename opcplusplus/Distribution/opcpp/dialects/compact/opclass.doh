//****************************************************************
// Compact opclass dialect
//
// Emits contiguous constant-initialized local_fields_storage[]
// arrays and delegates all virtual methods to class_type.
//****************************************************************

//extension to allow you to add members to class_base
extension class_base_body;

//extension to allow you to add code to the class_base destructor
extension class_base_destructor;

//extension to allow you to add code to the class_base constructor
extension class_base_constructor;

//extension to allow you to add code to the class_type instance for opclasses
extension class_type_instance_body;
extension class_type_instance_constructor;

namespace opcpp
{
	namespace registration
	{
		class class_type;
	}

	namespace casting
	{
		namespace detail
		{
			struct cast_accessor;
		}
	}

	namespace base
	{
		class visitor_base;

		class class_base
		{
		public:
			typedef class_base Super;
			typedef class_base ThisType;

			virtual void visit_data_members(OPCPP_MAYBE_UNUSED visitor_base& visitor)
			{}

			virtual opcpp::registration::class_type& get_type() = NULL;

			class_base()
			{
				extensionpoint class_base_constructor
			}

			virtual ~class_base()
			{
				extensionpoint class_base_destructor
			}

		#ifdef OPCPP_CXX20
			auto operator<=>(const class_base&) const = default;
			bool operator==(const class_base&) const = default;
		#endif

			extensionpoint class_base_body

		private:
			virtual int get_id() = NULL;

			friend struct opcpp::casting::detail::cast_accessor;
		};
	}

	namespace registration
	{
		using opcpp::base::class_base;
		using opcpp::base::struct_base;
		using opcpp::base::visitor_base;
		using opcpp::fields::data_field;

		namespace detail
		{
			struct no_class_type
			{
				enum
				{
					total_field_count = 0,
					parent_field_count = 0,
					field_count = 0
				};

				static data_field* static_get_field(size_t)
				{
					return NULL;
				}

				template<class type>
				static void static_visit(OPCPP_MAYBE_UNUSED type* object, OPCPP_MAYBE_UNUSED visitor_base& visitor)
				{
				}

				static class_type* get_instance()
				{
					return NULL;
				}
			};

			template<class t>
			struct get_class_type
			{
				static class_type*  get() { return NULL; }
				static class_type*  get_class() { return NULL; }
				static void         static_visit(OPCPP_MAYBE_UNUSED class_base* object, OPCPP_MAYBE_UNUSED visitor_base& visitor) {}
				static data_field*  static_get_field(OPCPP_MAYBE_UNUSED size_t index) { return NULL; }
				typedef no_class_type type;
			};
		}

		using detail::get_class_type;
		using detail::no_class_type;
	}
}

//opclass Super typedef
description("Declares a reflected class with runtime type information and field access. Super names the parent class. Use opclass or op class.")
classprefix(op) category opclass
{
	location body
	{
		note thistype;

		note super
		{
			is not category_baseclass;
		}

		note super_noparent
		{
			is category_baseclass;
		}
	}
};

note opclass::identifier()
{
	class OPCPP_ANNOTATE("opcpp.record.v1")
}

note opclass::body::thistype(class_name)
{
public:
	typedef class_name ThisType;
}

note opclass::body::super(parent_name)
{
public:
	typedef parent_name Super;
}

note opclass::body::super_noparent()
{
public:
	typedef ::opcpp::base::class_base Super;
}

note opclass::noparent()
{
	public ::opcpp::base::class_base
}

//==========================================
// opclass Metadata
//==========================================

namespace opcpp
{
	namespace metadata
	{
		template<class c>
		struct is_opclass
		{
			enum { value = false };
		};

		template<class c>
		struct is_opclass<c*>
		{
			enum { value = is_opclass<c>::value };
		};
	}
}

category opclass
{
	location heading
	{
		note prototype
		{
			is not inner_type;
		}
	}

	location footer
	{
		note metadata;
	}

	location post
	{
		note friendfix
		{
			is inner_type;
		}
	}
};

note opclass::heading::prototype(namespace_start,namespace_end,class_name)
{
	namespace_start

	class class_name;

	namespace_end
}

note opclass::footer::metadata(scope,class_name)
{
	namespace opcpp
	{
		namespace metadata
		{
			template<>
			struct is_opclass< scope::class_name >
			{
				enum { value = true };
			};
		}
	}
}

note opclass::post::friendfix(alt_scope,alt_class_name)
{
	friend class opcpp::registration alt_scope::alt_class_name::type;
	template<class OPCPP_FIELD_TAG> friend struct ::opcpp::fields::detail::field_spec;
}

//generate member count function - opclass
category opclass
{
	location footer
	{
		datamap member_count
		{
			is not native;
		}
	}
};

note opclass::footer::member_count::mapping()
{
}

note opclass::footer::member_count::end(scope,class_name,map_count)
{
	namespace opcpp
	{
		namespace metadata
		{
			template<>
			struct field_count< scope::class_name >
			{
				enum
				{
					value = map_count,
					total = map_count + field_count< scope::class_name::Super::ThisType >::total,
				};
			};
		}
	}
}

// setup the compact registration class - opclass specific
category opclass
{
	location sourceheading
	{
		note registration;
	}
};

note opclass::sourceheading::registration(parent_name,alt_scope,scope,class_name,alt_namespace_start,alt_namespace_end,alt_class_name)
{
	namespace opcpp
	{
		namespace registration
		{
			alt_namespace_start

			namespace alt_class_name
			{
				using ::opcpp::base::class_base;
				using ::opcpp::registration::class_type;
				using ::opcpp::base::visitor_base;
				using ::opcpp::fields::data_field;

				class [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] type : public class_type
				{
				public:
					typedef scope::class_name                                    Type;
					typedef scope::class_name::Super::ThisType                   Parent;
					typedef ::opcpp::registration::get_class_type<Parent>        ParentGetType;
					typedef ::opcpp::registration::get_class_type<Parent>::type  ParentType;

					enum
					{
						field_count        = ::opcpp::metadata::field_count<Type>::value,
						parent_field_count = ::opcpp::metadata::field_count<Parent>::total,
						total_field_count  = static_cast<unsigned int>(parent_field_count) + field_count
					};

				#ifdef OPCPP_SMALL_METADATA
					static_assert(parent_field_count <= 65535u && field_count <= 65535u - parent_field_count,
						"OPCPP_SMALL_METADATA supports up to 65535 fields including inherited fields");
					static_assert(sizeof(Type) <= 0xffffffffu, "OPCPP_SMALL_METADATA requires a type smaller than 4 GiB");
				#endif

					static void static_visit(scope::class_name* object, visitor_base& visitor)
					{
						instance.visit_hierarchy(object, visitor);
					}

					static data_field* static_get_field(size_t index)
					{
						return instance.get_field(index);
					}

					static data_field* static_get_field(const char* name)
					{
						return instance.get_field(name);
					}

					static int static_get_id()
					{
						return instance.get_id();
					}

					static int static_get_id_range()
					{
						return instance.get_id_range();
					}

					static type* get_instance()
					{
						return &instance;
					}

					static bool static_contains_id(int id)
					{
						return instance.contains_id(id);
					}

				private:
					OPCPP_COLD type()
						:
						class_type(
							::opcpp::registration::detail::compact_type_tag(),
							OPCPP_COMPACT_TYPE_NAME(``class_name``),
							field_count ? local_fields_storage : NULL,
							field_count,
							parent_field_count,
							total_field_count,
							sizeof(Type),
							::opcpp::fields::detail::compute_base_offset<Type, class_base>(),
							::opcpp::metadata::is_serializable<Type>::value != 0,
							::opcpp::registration::detail::select_create_thunk<
								Type,
								class_base*,
								::opcpp::metadata::has_default_constructor<Type>::value != 0
							>::get(),
							false
						)
					{
						extensionpoint class_type_instance_constructor;
						register_with_parent(ParentGetType::get_class());
					}

				private:
					[[opcpp::generated]] static data_field local_fields_storage[field_count ? field_count : 1];
					[[opcpp::generated]] static type instance;

					extensionpoint class_type_instance_body;
				};
			}

			alt_namespace_end

			class_type* get_class_type< scope::class_name >::get()
			{
				return opcpp::registration alt_scope::alt_class_name::type::get_instance();
			}

			void get_class_type< scope::class_name >::static_visit(scope::class_name* object, visitor_base& visitor)
			{
				opcpp::registration alt_scope::alt_class_name::type::static_visit(object, visitor);
			}
		}
	}

	void scope::class_name::visit_data_members(::opcpp::base::visitor_base& visitor)
	{
		opcpp::registration alt_scope::alt_class_name::type::get_instance()->visit_hierarchy(this, visitor);
	}
}

category opclass
{
	location heading
	{
		note getclass;
	}
};

note opclass::heading::getclass(scope,alt_scope,alt_namespace_start,alt_namespace_end,class_name,alt_class_name)
{
	namespace opcpp
	{
		namespace registration
		{
			alt_namespace_start

			namespace alt_class_name
			{
				class type;
			}

			alt_namespace_end

			namespace detail
			{
				template<>
				struct [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] OPCPP_API get_class_type< scope::class_name >
				{
					static class_type* get();
					static class_type* get_class() { return get(); }
					static void        static_visit(scope::class_name* object, visitor_base& visitor);
					static data_field* static_get_field(size_t index)
					{
						class_type* t = get();
						return t ? t->get_field(index) : NULL;
					}

					typedef opcpp::registration alt_scope::alt_class_name::type type;
				};
			}
		}
	}
}

// Contiguous constant-initialized field table in source (emitted BEFORE type::instance)
category opclass
{
	location source
	{
		datamap compact_fields
		{
			is not native;
		}
	}
};

note opclass::source::compact_fields::start(alt_scope,alt_class_name)
{
	::opcpp::fields::data_field opcpp::registration alt_scope::alt_class_name::type::local_fields_storage[
		opcpp::registration alt_scope::alt_class_name::type::field_count ?
		opcpp::registration alt_scope::alt_class_name::type::field_count : 1
	] =
	+{}
}

note opclass::source::compact_fields::mapping(alt_scope,alt_class_name,member_name)
{
		OPCPP_COMPACT_FIELD_ENTRY(::opcpp::fields alt_scope::alt_class_name::member_name, &opcpp::registration alt_scope::alt_class_name::type::instance, ``member_name``, 1u),
}

note opclass::source::compact_fields::end()
{
	-{};
}
