//****************************************************************
// Compact opstruct dialect
//
// Emits contiguous constant-initialized local_fields_storage[]
// arrays and delegates all virtual methods to struct_type.
//****************************************************************

//extension for struct_type instance
extension struct_type_instance_body;
extension struct_type_instance_constructor;

description("Declares a reflected value type with field metadata and accessors. Use opstruct or op struct.")
structprefix(op) category opstruct
{
};

note opstruct::identifier()
{
	struct OPCPP_ANNOTATE("opcpp.record.v1")
}

extension struct_base_body;

namespace opcpp
{
	namespace registration
	{
		class struct_type;
	}

	namespace accessors
	{
		struct struct_info;
	}

	namespace base
	{
		struct struct_base
		{
			typedef struct_base Super;
			typedef struct_base ThisType;

			static OPCPP_CONSTEXPR bool opcpp_pod_fields_ok()
			{
				return true;
			}

			static OPCPP_CONSTEXPR size_t opcpp_pod_total_bytes()
			{
				return 0u;
			}

			void visit_data_members(OPCPP_MAYBE_UNUSED visitor_base& visitor)
			{
			}

		#ifdef OPCPP_CXX20
			auto operator<=>(const struct_base&) const = default;
			bool operator==(const struct_base&) const = default;
		#endif

			extensionpoint struct_base_body
		};

		struct boxed_struct
		{
			template<class T>
			boxed_struct(T* instance)
				:
				object(instance),
				object_type(instance ? &instance->get_type() : NULL)
			{
			}

			boxed_struct(const boxed_struct& boxed)
				:
				object(boxed.object),
				object_type(boxed.object_type)
			{
			}

			struct_base* get_object() const
			{
				return object;
			}

			opcpp::registration::struct_type* get_type() const
			{
				return object_type;
			}

		private:
			boxed_struct(opcpp::registration::struct_type* instancetype, struct_base* instance)
				:
				object(instance),
				object_type(instancetype)
			{
			}

			friend struct opcpp::accessors::struct_info;

			opcpp::registration::struct_type* object_type;
			struct_base* object;
		};
	}

	namespace metadata
	{
		template<class c>
		struct is_opstruct
		{
			enum { value = false };
		};

		template<class c>
		struct is_opstruct<c*>
		{
			enum { value = is_opstruct<c>::value };
		};
	}

	namespace registration
	{
		using opcpp::fields::data_field;
		using opcpp::base::visitor_base;

		class struct_type;

		namespace detail
		{
			struct no_struct_type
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

				static struct_type* get_instance()
				{
					return NULL;
				}
			};

			template<class t>
			struct get_struct_type
			{
				static struct_type* get() { return NULL; }
				static void         static_visit(OPCPP_MAYBE_UNUSED struct_base* object, OPCPP_MAYBE_UNUSED visitor_base& visitor) {}
				static data_field*  static_get_field(OPCPP_MAYBE_UNUSED size_t index) { return NULL; }
				typedef no_struct_type type;
			};
		}

		using detail::get_struct_type;
		using detail::no_struct_type;
	}
}

//
// opstruct metadata notes
//

category opstruct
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

	location source
	{
		note id;
	}
};

note opstruct::heading::prototype(namespace_start,namespace_end,class_name)
{
	namespace_start

	struct class_name;

	namespace_end
}

note opstruct::footer::metadata(scope,class_name)
{
	namespace opcpp
	{
		namespace metadata
		{
			template<>
			struct is_opstruct< scope::class_name >
			{
				enum { value = true };
			};

			//opstruct unique id
			template<>
			struct OPCPP_API id< scope::class_name >
			{
				static void* get_id()
				{
					return &static_id;
				}
			private:
				static bool static_id;
			};
		}
	}
}

note opstruct::source::id(scope,class_name)
{
	bool opcpp::metadata::id< scope::class_name >::static_id = false;
}

//Super typedef
category opstruct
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

note opstruct::body::thistype(class_name)
{
public:
	typedef class_name ThisType;
}

note opstruct::body::super(parent_name)
{
public:
	typedef parent_name Super;
}

note opstruct::body::super_noparent()
{
public:
	typedef opcpp::base::struct_base Super;
}

note opstruct::noparent()
{
	public opcpp::base::struct_base
}

//generate member count function - opstruct
category opstruct
{
	location footer
	{
		datamap member_count
		{
			is not native;
		}
	}
};

note opstruct::footer::member_count::mapping()
{
}

note opstruct::footer::member_count::end(scope,class_name,map_count)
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

// setup the compact registration class - opstruct specific
category opstruct
{
	location sourceheading
	{
		note registration;
	}
};

note opstruct::sourceheading::registration(parent_name,alt_scope,scope,class_name,alt_namespace_start,alt_namespace_end,alt_class_name)
{
	namespace opcpp
	{
		namespace registration
		{
			alt_namespace_start

			namespace alt_class_name
			{
				class [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] type : public struct_type
				{
				public:
					typedef scope::class_name                                    Type;
					typedef scope::class_name::Super::ThisType                   Parent;
					typedef opcpp::registration::get_struct_type<Parent>         ParentGetType;
					typedef opcpp::registration::get_struct_type<Parent>::type   ParentType;

					enum
					{
						field_count        = opcpp::metadata::field_count<Type>::value,
						parent_field_count = opcpp::metadata::field_count<Parent>::total,
						total_field_count  = static_cast<unsigned int>(parent_field_count) + field_count
					};

				#ifdef OPCPP_SMALL_METADATA
					static_assert(parent_field_count <= 65535u && field_count <= 65535u - parent_field_count,
						"OPCPP_SMALL_METADATA supports up to 65535 fields including inherited fields");
					static_assert(sizeof(Type) <= 0xffffffffu, "OPCPP_SMALL_METADATA requires a type smaller than 4 GiB");
				#endif

					static void static_visit(scope::class_name* object, visitor_base& visitor)
					{
						instance.visit_instance(object, visitor);
					}

					static data_field* static_get_field(size_t index)
					{
						return instance.get_field(index);
					}

					static data_field* static_get_field(const char* name)
					{
						return instance.get_field(name);
					}

					static type* get_instance()
					{
						return &instance;
					}

				private:
					OPCPP_COLD type()
						:
						struct_type(
							::opcpp::registration::detail::compact_type_tag(),
							OPCPP_COMPACT_TYPE_NAME(``class_name``),
							field_count ? local_fields_storage : NULL,
							field_count,
							parent_field_count,
							total_field_count,
							sizeof(Type),
							::opcpp::fields::detail::compute_base_offset<Type, ::opcpp::base::struct_base>(),
							::opcpp::metadata::is_serializable<Type>::value != 0,
							::opcpp::registration::detail::select_create_thunk<
								Type,
								::opcpp::base::struct_base*,
								::opcpp::metadata::has_default_constructor<Type>::value != 0
							>::get(),
							::opcpp::metadata::id<Type>::get_id(),
							::opcpp::metadata::is_pod_serializable<Type>::value != 0
						)
					{
						extensionpoint struct_type_instance_constructor;
						register_with_parent(ParentGetType::get());
					}

				private:
					[[opcpp::generated]] static data_field local_fields_storage[field_count ? field_count : 1];
					[[opcpp::generated]] static type instance;

					extensionpoint struct_type_instance_body;
				};
			}

			alt_namespace_end

			struct_type* get_struct_type< scope::class_name >::get()
			{
				return opcpp::registration alt_scope::alt_class_name::type::get_instance();
			}

			void get_struct_type< scope::class_name >::static_visit(scope::class_name* object, visitor_base& visitor)
			{
				opcpp::registration alt_scope::alt_class_name::type::static_visit(object, visitor);
			}
		}
	}

	inline void scope::class_name::visit_data_members(opcpp::base::visitor_base& visitor)
	{
		opcpp::registration alt_scope::alt_class_name::type::get_instance()->visit_instance(this, visitor);
	}
}

category opstruct
{
	location footer
	{
		note getstruct;
	}
};

note opstruct::footer::getstruct(scope,alt_scope,alt_namespace_start,alt_namespace_end,class_name,alt_class_name)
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
				struct [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] OPCPP_API get_struct_type< scope::class_name >
				{
					typedef opcpp::registration alt_scope::alt_class_name::type type;
					static struct_type* get();
					static void         static_visit(scope::class_name* object, visitor_base& visitor);
					static data_field*  static_get_field(size_t index)
					{
						struct_type* t = get();
						return t ? t->get_field(index) : NULL;
					}
				};
			}
		}
	}
}

// Contiguous constant-initialized field table in source (emitted BEFORE type::instance)
category opstruct
{
	location source
	{
		datamap compact_fields
		{
			is not native;
		}
	}
};

note opstruct::source::compact_fields::start(alt_scope,alt_class_name)
{
	::opcpp::fields::data_field opcpp::registration alt_scope::alt_class_name::type::local_fields_storage[
		opcpp::registration alt_scope::alt_class_name::type::field_count ?
		opcpp::registration alt_scope::alt_class_name::type::field_count : 1
	] =
	+{}
}

note opstruct::source::compact_fields::mapping(alt_scope,alt_class_name,member_name)
{
		OPCPP_COMPACT_FIELD_ENTRY(::opcpp::fields alt_scope::alt_class_name::member_name, &opcpp::registration alt_scope::alt_class_name::type::instance, ``member_name``, 0u),
}

note opstruct::source::compact_fields::end()
{
	-{};
}

// Inner type friend declarations
category opstruct
{
	location post
	{
		note friendfix
		{
			is inner_type;
		}
	}
};

note opstruct::post::friendfix(alt_scope,alt_class_name,scope)
{
	friend class opcpp::registration alt_scope::alt_class_name::type;
	template<class OPCPP_FIELD_TAG> friend struct ::opcpp::fields::detail::field_spec;
}

// Fix for opstructs whose default constructor is not public.
category opstruct
{
	location body
	{
		note private_constructor_fix;
	}
}

note opstruct::body::private_constructor_fix(class_name,scope)
{
	friend struct opcpp::registration::detail::create_instance< scope::class_name >;
}
