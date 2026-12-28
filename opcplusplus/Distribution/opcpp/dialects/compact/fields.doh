//****************************************************************
// Compact fields dialect
//
// Cache-friendly 32-byte (x64) / 20-byte (x86) data_field with
// compile-time FNV-1a name hash, byte offset, and shared per-type
// visitor dispatch. Retains legacy function-pointer fallback for
// custom categories such as opcomponent.
//****************************************************************

// Use extension data_field_members to add new
// data members to data_field.
extension data_field_members;

// Use extension data_field_defaults to setup
// default values for a field member.
extension data_field_defaults;

// Use extension data_field_values to setup
// values for a field member (legacy/component).
extension data_field_values;

// Use extension temp_field_members to
// add members to temp_field.
extension temp_field_members;

namespace opcpp
{
	namespace fields
	{
		using opcpp::base::class_base;
		using opcpp::base::visitor_base;
		using opcpp::accessors::member_info;
		using opcpp::base::boxed_struct;

		struct data_field;

		namespace detail
		{
			inline bool no_visit_class(OPCPP_MAYBE_UNUSED class_base* object, OPCPP_MAYBE_UNUSED visitor_base& visitor)
			{
				return false;
			}

			inline bool no_visit_struct(OPCPP_MAYBE_UNUSED const boxed_struct& boxed, OPCPP_MAYBE_UNUSED visitor_base& visitor)
			{
				return false;
			}

			// Compile-time (C++14+ loop, C++11 recursive) and runtime FNV-1a 32-bit string hash
		#ifdef OPCPP_CXX14
			static OPCPP_CONSTEXPR unsigned int fnv1a_hash(const char* s)
			{
				if (!s)
					return 0u;
				unsigned int h = 2166136261u;
				while (*s)
				{
					h ^= static_cast<unsigned char>(*s++);
					h *= 16777619u;
				}
				return h;
			}
		#elif defined(OPCPP_CXX11)
			static OPCPP_CONSTEXPR unsigned int fnv1a_step(const char* p, unsigned int h)
			{
				return *p ? fnv1a_step(p + 1, (h ^ static_cast<unsigned char>(*p)) * 16777619u) : h;
			}

			static OPCPP_CONSTEXPR unsigned int fnv1a_hash(const char* s)
			{
				return s ? fnv1a_step(s, 2166136261u) : 0u;
			}
		#else
			static inline unsigned int fnv1a_hash(const char* s)
			{
				if (!s)
					return 0u;
				unsigned int h = 2166136261u;
				while (*s)
				{
					h ^= static_cast<unsigned char>(*s++);
					h *= 16777619u;
				}
				return h;
			}
		#endif

			// Compute byte offset of Base subobject inside Derived (0 for single inheritance)
			template<class Derived, class Base>
			inline ptrdiff_t compute_base_offset()
			{
				const Derived* d = reinterpret_cast<const Derived*>(static_cast<size_t>(0x10000));
				const Base* b = static_cast<const Base*>(d);
				return reinterpret_cast<const char*>(b) - reinterpret_cast<const char*>(d);
			}

			// Shared visitor dispatch per unique member type (defined in compact/memberinfo.doh)
			template<typename T>
			OPCPP_COLD void visit_member_by_type(void* member_ptr, const data_field& field, visitor_base& visitor);

			// Per-field compile-time metadata specialization (zero runtime symbols for normal fields)
			template<class FieldTag>
			struct field_spec;
		}

		using detail::no_visit_class;
		using detail::no_visit_struct;

		/// Compact cache-friendly field descriptor (32 bytes on x64, 20 bytes on x86).
		struct data_field
		{
		protected:
			const char* field_name;

		public:
			typedef void (*visit_member_fn)(void* member_or_object_ptr, const data_field& field, visitor_base& visitor);
			typedef bool (*visit_object_type)(class_base* object,        visitor_base& visitor);
			typedef bool (*visit_struct_type)(const boxed_struct& boxed, visitor_base& visitor);

		protected:
			union
			{
				visit_member_fn   visit_member_function;
				visit_object_type visit_object_function;
			};

			union
			{
				const void*       owner_type;
				visit_struct_type visit_struct_function;
			};

			unsigned int name_hash;
			unsigned int offset         : 27;
			unsigned int transient      : 1;
			unsigned int is_compact     : 1;
			unsigned int is_direct_fn   : 1;
			unsigned int is_class_owner : 1;
			unsigned int is_valid_flag  : 1;

			extensionpoint data_field_members;

		public:

			data_field()
				:
				field_name(NULL),
				visit_object_function(&no_visit_class),
				visit_struct_function(&no_visit_struct),
				name_hash(0),
				offset(0),
				transient(0),
				is_compact(0),
				is_direct_fn(0),
				is_class_owner(0),
				is_valid_flag(0)
			{
				extensionpoint data_field_defaults;
			}

			// Constant-initializable compact descriptor constructor
			OPCPP_CONSTEXPR data_field(
				const char*     in_name,
				visit_member_fn in_visit,
				const void*     in_owner,
				unsigned int    in_offset,
				unsigned int    in_transient,
				unsigned int    in_direct_fn,
				unsigned int    in_class_owner
			)
				:
				field_name(in_name),
				visit_member_function(in_visit),
				owner_type(in_owner),
				name_hash(detail::fnv1a_hash(in_name)),
				offset(in_offset),
				transient(in_transient ? 1u : 0u),
				is_compact(1u),
				is_direct_fn(in_direct_fn ? 1u : 0u),
				is_class_owner(in_class_owner ? 1u : 0u),
				is_valid_flag(1u)
			{}

			// Fast internal visit when caller already holds the exact owning subobject pointer
			inline void visit_direct(void* owner_subobject, visitor_base& visitor) const
			{
				if (is_direct_fn)
					(*visit_member_function)(owner_subobject, *this, visitor);
				else
					(*visit_member_function)(reinterpret_cast<char*>(owner_subobject) + offset, *this, visitor);
			}

			// Defined in compact/registration.doh once class_type and struct_type are complete
			inline bool visit(class_base* object, visitor_base& visitor);
			inline bool visit(const boxed_struct& boxed, visitor_base& visitor);

			const char* member_name() const
			{
				return field_name;
			}

			unsigned int get_name_hash() const
			{
				return name_hash;
			}

			unsigned int get_offset() const
			{
				return offset;
			}

			bool is_valid() const
			{
				return is_valid_flag != 0 || field_name != 0;
			}

			bool is_transient() const
			{
				return transient != 0;
			}

			template<class type>
			type* get_value(class_base* object);

			template<class type>
			type* get_value(class_base& object)
			{
				return get_value<type>(&object);
			}
		};

		struct invalid_field : public data_field
		{
			static const invalid_field& get_instance()
			{
				return instance;
			}

		private:
			static invalid_field instance;
		};

		struct temp_field : public data_field
		{
		public:
			temp_field(const char* inname)
			{
				field_name = inname;
				name_hash = detail::fnv1a_hash(inname);
				is_valid_flag = (inname != 0) ? 1u : 0u;
			}

			void set_transient(bool value)
			{
				transient = value ? 1u : 0u;
			}

			extensionpoint temp_field_members;
		};
	}
}

code heading
{
#ifdef OPCPP_CXX11
	#define OPCPP_COMPACT_FIELD_SPEC(TAG, CLS, MEM, ...) \
		template<> struct field_spec< TAG > { \
			typedef typename ::opcpp::metafunction::remove_cv< decltype(CLS::MEM) >::type clean_type; \
			static OPCPP_CONSTEXPR unsigned int offset() { return OPCPP_OFFSETOF(CLS, MEM); } \
			static OPCPP_CONSTEXPR unsigned int byte_size() { return static_cast<unsigned int>(sizeof(clean_type)); } \
			static OPCPP_CONSTEXPR unsigned int is_direct() { return 0u; } \
			static OPCPP_CONSTEXPR unsigned char direct_flags() { return 0u; } \
			static OPCPP_CONSTEXPR ::opcpp::fields::data_field::visit_member_fn visit_fn() { return &::opcpp::fields::detail::visit_member_by_type< clean_type >; } \
		};
#else
	#define OPCPP_COMPACT_FIELD_SPEC(TAG, CLS, MEM, ...) \
		template<> struct field_spec< TAG > { \
			typedef typename ::opcpp::metafunction::remove_cv< __VA_ARGS__ >::type clean_type; \
			static unsigned int offset() { return OPCPP_OFFSETOF(CLS, MEM); } \
			static unsigned int byte_size() { return static_cast<unsigned int>(sizeof(clean_type)); } \
			static unsigned int is_direct() { return 0u; } \
			static unsigned char direct_flags() { return 0u; } \
			static ::opcpp::fields::data_field::visit_member_fn visit_fn() { return &::opcpp::fields::detail::visit_member_by_type< clean_type >; } \
		};
#endif

	#define OPCPP_COMPACT_FIELD_ENTRY(TAG, INST, NAME_LIT, IS_CLASS) \
		::opcpp::fields::data_field( \
			OPCPP_COMPACT_FIELD_NAME(::opcpp::metadata::reflect_name< TAG >::get_name(), NAME_LIT), \
			::opcpp::fields::detail::field_spec< TAG >::visit_fn(), \
			(INST), \
			::opcpp::fields::detail::field_spec< TAG >::offset(), \
			::opcpp::metadata::is_transient< TAG >::value, \
			::opcpp::fields::detail::field_spec< TAG >::is_direct(), \
			(IS_CLASS) \
		)
}

code source
{
	opcpp::fields::invalid_field opcpp::fields::invalid_field::instance;
};

//==========================================
// Adds compact fields to a category.
//==========================================

opmacro add_fields(category_name)
{
	category category_name
	{
		// Empty field tag prototypes (zero runtime overhead; required for opreflect/transient)
		location heading
		{
			datamap fields
			{
				is not native;
			}
		}

		// Single template friend grants field_spec access to all private/protected members
		location body
		{
			note field_friend;

			datamap fields
			{
				is not native;
			}
		}
	};

	note category_name::heading::fields::start(alt_namespace_start,alt_class_name)
	{
		namespace opcpp
		+{}
		namespace fields
		+{}

		alt_namespace_start

		namespace alt_class_name
		+{}
	}

	note category_name::heading::fields::mapping(member_name)
	{
		struct member_name;
	}

	note category_name::heading::fields::end(alt_namespace_end)
	{
		-{}
		-{}

		alt_namespace_end

		-{}
	}

	note category_name::body::field_friend()
	{
		template<class OPCPP_FIELD_TAG> friend struct ::opcpp::fields::detail::field_spec;
	}

	// Compact categories do not need per-field friend declarations
	note category_name::body::fields::mapping()
	{
	}

	//
	// Source Heading Information
	// Note names field_start / fields / field_visit / field_visit_bits / field_end
	// are preserved so custom categories like opcomponent can override them cleanly.
	//

	category category_name
	{
		location sourceheading
		{
			note field_start;

			datamap fields
			{
				is not native;
			}

			hidden datamap field_visit
			{
				is not native;
				is not data_bits();
			}

			hidden datamap field_visit_bits
			{
				is not native;
				is data_bits();
			}

			note field_end;

			// Compact compile-time field_spec specializations
			datamap field_spec_normal
			{
				is not native;
				is not data_bits();
				is not data_reference;
				is not static;
				is not opstatic;
			}

			datamap field_spec_bits
			{
				is not native;
				is data_bits();
			}

			datamap field_spec_ref
			{
				is not native;
				is data_reference;
				is not static;
				is not opstatic;
			}

			datamap field_spec_static
			{
				is not native;
				is static or opstatic;
				is not data_bits();
				is not data_reference;
			}
		}
	};

	note category_name::sourceheading::field_start(scope,class_name,alt_namespace_start,alt_class_name)
	{
		namespace opcpp
		+{}
		namespace fields
		+{}

		alt_namespace_start

		namespace alt_class_name
		+{}

		using ::opcpp::fields::data_field;
		using ::opcpp::base::visitor_base;
		using ::opcpp::base::class_base;
		using ::opcpp::metafunction::wraptype;
		typedef scope::class_name class_name;
	}

	// Empty for compact opclass/opstruct (overridden by opcomponent)
	note category_name::sourceheading::fields::mapping()
	{
	}

	note category_name::sourceheading::field_visit::mapping()
	{
	}

	note category_name::sourceheading::field_visit_bits::mapping()
	{
	}

	note category_name::sourceheading::field_end(alt_namespace_end)
	{
		-{}
		-{}

		alt_namespace_end

		-{}
	}

	// Normal member: pure compile-time offset + shared visit_member_by_type<T> (zero emitted functions)
	note category_name::sourceheading::field_spec_normal::start()
	{
		namespace opcpp
		+{}
		namespace fields
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::field_spec_normal::mapping(scope,class_name,alt_scope,alt_class_name,member_name,data_full_type)
	{
		OPCPP_COMPACT_FIELD_SPEC(::opcpp::fields alt_scope::alt_class_name::member_name, scope::class_name, member_name, data_full_type)
	}

	note category_name::sourceheading::field_spec_normal::end()
	{
		-{}
		-{}
		-{}
	}

	// Bitfield member: tiny per-bitfield copy-in/copy-out helper
	note category_name::sourceheading::field_spec_bits::start()
	{
		namespace opcpp
		+{}
		namespace fields
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::field_spec_bits::mapping(scope,class_name,alt_scope,alt_class_name,member_name,data_type,data_full_type)
	{
		template<>
		struct field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
		{
			typedef void clean_type;
			static OPCPP_CONSTEXPR unsigned int offset() { return 0u; }
			static OPCPP_CONSTEXPR unsigned int byte_size() { return 0u; }
			static OPCPP_CONSTEXPR unsigned int is_direct() { return 1u; }
			static OPCPP_CONSTEXPR unsigned char direct_flags() { return 4u; } // FF_Bitfield

			OPCPP_COLD static void visit(void* obj, const ::opcpp::fields::data_field& field, ::opcpp::base::visitor_base& visitor)
			{
				scope::class_name* object = static_cast<scope::class_name*>(obj);
				data_type temp = object->member_name;
				::opcpp::metafunction::wraptype< data_full_type >::type ref = ::opcpp::metafunction::wraptype< data_full_type >::wrap(temp);
				::opcpp::accessors::selector< data_full_type >::type info(field, ref);
				visitor.visit(info);
				object->member_name = temp;
			}

			static OPCPP_CONSTEXPR ::opcpp::fields::data_field::visit_member_fn visit_fn() { return &visit; }
		};
	}

	note category_name::sourceheading::field_spec_bits::end()
	{
		-{}
		-{}
		-{}
	}

	// Reference member: tiny per-reference helper
	note category_name::sourceheading::field_spec_ref::start()
	{
		namespace opcpp
		+{}
		namespace fields
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::field_spec_ref::mapping(scope,class_name,alt_scope,alt_class_name,member_name,data_full_type)
	{
		template<>
		struct field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
		{
			typedef void clean_type;
			#ifdef OPCPP_CXX11
			typedef decltype(scope::class_name::member_name) member_type;
			#else
			typedef data_full_type member_type;
			#endif

			static OPCPP_CONSTEXPR unsigned int offset() { return 0u; }
			static OPCPP_CONSTEXPR unsigned int byte_size() { return 0u; }
			static OPCPP_CONSTEXPR unsigned int is_direct() { return 1u; }
			static OPCPP_CONSTEXPR unsigned char direct_flags() { return 8u; } // FF_Reference

			OPCPP_COLD static void visit(void* obj, const ::opcpp::fields::data_field& field, ::opcpp::base::visitor_base& visitor)
			{
				scope::class_name* object = static_cast<scope::class_name*>(obj);
				typename ::opcpp::metafunction::wraptype< member_type >::type ref = ::opcpp::metafunction::wraptype< member_type >::wrap(object->member_name);
				typename ::opcpp::accessors::selector< member_type >::type info(field, ref);
				visitor.visit(info);
			}

			static OPCPP_CONSTEXPR ::opcpp::fields::data_field::visit_member_fn visit_fn() { return &visit; }
		};
	}

	note category_name::sourceheading::field_spec_ref::end()
	{
		-{}
		-{}
		-{}
	}

	// Reflected static data member: tiny helper addressing Class::member
	note category_name::sourceheading::field_spec_static::start()
	{
		namespace opcpp
		+{}
		namespace fields
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::field_spec_static::mapping(scope,class_name,alt_scope,alt_class_name,member_name,data_full_type)
	{
		template<>
		struct field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
		{
			typedef void clean_type;
			#ifdef OPCPP_CXX11
			typedef decltype(scope::class_name::member_name) member_type;
			#else
			typedef data_full_type member_type;
			#endif

			static OPCPP_CONSTEXPR unsigned int offset() { return 0u; }
			static OPCPP_CONSTEXPR unsigned int byte_size() { return 0u; }
			static OPCPP_CONSTEXPR unsigned int is_direct() { return 1u; }
			static OPCPP_CONSTEXPR unsigned char direct_flags() { return 16u; } // FF_Static

			OPCPP_COLD static void visit(void*, const ::opcpp::fields::data_field& field, ::opcpp::base::visitor_base& visitor)
			{
				typename ::opcpp::metafunction::wraptype< member_type >::type ref = ::opcpp::metafunction::wraptype< member_type >::wrap(scope::class_name::member_name);
				typename ::opcpp::accessors::selector< member_type >::type info(field, ref);
				visitor.visit(info);
			}

			static OPCPP_CONSTEXPR ::opcpp::fields::data_field::visit_member_fn visit_fn() { return &visit; }
		};
	}

	note category_name::sourceheading::field_spec_static::end()
	{
		-{}
		-{}
		-{}
	}
}
