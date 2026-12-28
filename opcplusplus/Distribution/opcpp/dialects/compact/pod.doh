//****************************************************************
// opC++ Compile-Time POD Serializability Traits
//
// Pure compile-time metadata (zero runtime code, zero .rdata tables,
// zero dynamic initializers). Shared by both Compact and Direct
// reflection dialects.
//
// Provides:
//   - opcpp::metadata::is_pod_serializable<T>::value
//   - OPCPP_DECLARE_POD_SERIALIZABLE(Type) opt-in macro
//   - Automatic opstruct POD detection (checks trivial copyability,
//     packed size == sum of reflected field sizes, zero transient,
//     native, padding, bitfield, reference, or static members)
//****************************************************************

code heading
{
	#ifndef OPCPP_COMPACT_POD_DOH
	#define OPCPP_COMPACT_POD_DOH

	#ifdef OPCPP_CXX11
		#include <array>
	#endif

	namespace opcpp
	{
		namespace metadata
		{
			namespace detail
			{
			#ifdef OPCPP_CXX11
				template<typename T, bool IsDerived = (std::is_base_of< ::opcpp::base::struct_base, T >::value && !std::is_same< ::opcpp::base::struct_base, T >::value)>
				struct is_direct_opstruct
				{
					enum { value = 0 };
				};

				template<typename T>
				struct is_direct_opstruct<T, true>
				{
					enum { value = std::is_same< typename T::ThisType, T >::value ? 1 : 0 };
				};

				template<typename T, bool IsDirectOp = (is_direct_opstruct<T>::value != 0)>
				struct parent_pod_helper
				{
					static OPCPP_CONSTEXPR bool ok() { return false; }
					static OPCPP_CONSTEXPR size_t bytes() { return 0u; }
				};

				template<>
				struct parent_pod_helper< ::opcpp::base::struct_base, false >
				{
					static OPCPP_CONSTEXPR bool ok() { return true; }
					static OPCPP_CONSTEXPR size_t bytes() { return 0u; }
				};

				template<typename T>
				struct parent_pod_helper<T, true>
				{
					static OPCPP_CONSTEXPR bool ok() { return T::opcpp_pod_fields_ok(); }
					static OPCPP_CONSTEXPR size_t bytes() { return T::opcpp_pod_total_bytes(); }
				};

				template<typename T, bool IsDirectOp = (is_direct_opstruct<T>::value != 0)>
				struct opstruct_pod_check
				{
					enum { value = 0 };
				};

				template<typename T>
				struct opstruct_pod_check<T, true>
				{
					enum
					{
						value = (
							T::opcpp_pod_fields_ok()
							&& (T::opcpp_pod_total_bytes() == sizeof(T))
							&& (T::opcpp_pod_total_bytes() > 0u)
							&& std::is_trivially_copyable<T>::value
							&& std::is_trivially_copy_assignable<T>::value
						) ? 1 : 0
					};
				};
			#else
				template<typename T>
				struct parent_pod_helper
				{
					static bool ok() { return false; }
					static size_t bytes() { return 0u; }
				};

				template<typename T>
				struct opstruct_pod_check
				{
					enum { value = 0 };
				};
			#endif
			}

			/// Compile-time trait: true when T can be serialized/deserialized
			/// via a direct raw byte copy of sizeof(T) bytes with zero padding
			/// leakage, zero transient/native fields, and trivial copyability.
			template<typename T, typename Enable = void>
			struct is_pod_serializable
			{
				enum { value = detail::opstruct_pod_check<T>::value };
			};

			// Never treat const/volatile qualified types as raw-writable POD
			template<typename T> struct is_pod_serializable<const T, void>          { enum { value = 0 }; };
			template<typename T> struct is_pod_serializable<volatile T, void>       { enum { value = 0 }; };
			template<typename T> struct is_pod_serializable<const volatile T, void> { enum { value = 0 }; };

			// Built-in arithmetic primitives
			template<> struct is_pod_serializable<bool, void>               { enum { value = 1 }; };
			template<> struct is_pod_serializable<char, void>               { enum { value = 1 }; };
			template<> struct is_pod_serializable<signed char, void>        { enum { value = 1 }; };
			template<> struct is_pod_serializable<unsigned char, void>      { enum { value = 1 }; };
			template<> struct is_pod_serializable<short, void>              { enum { value = 1 }; };
			template<> struct is_pod_serializable<unsigned short, void>     { enum { value = 1 }; };
			template<> struct is_pod_serializable<int, void>                { enum { value = 1 }; };
			template<> struct is_pod_serializable<unsigned int, void>       { enum { value = 1 }; };
			template<> struct is_pod_serializable<long, void>               { enum { value = 1 }; };
			template<> struct is_pod_serializable<unsigned long, void>      { enum { value = 1 }; };
			template<> struct is_pod_serializable<long long, void>          { enum { value = 1 }; };
			template<> struct is_pod_serializable<unsigned long long, void> { enum { value = 1 }; };
			template<> struct is_pod_serializable<float, void>              { enum { value = 1 }; };
			template<> struct is_pod_serializable<double, void>             { enum { value = 1 }; };
		#ifdef OPCPP_CXX17
			template<> struct is_pod_serializable<std::byte, void>          { enum { value = 1 }; };
		#endif

			// Fixed C-arrays of POD elements
			template<typename T, size_t N>
			struct is_pod_serializable<T[N], void>
			{
				enum { value = is_pod_serializable<T>::value };
			};

		#ifdef OPCPP_CXX11
			// std::array of POD elements when tightly packed
			template<typename T, size_t N>
			struct is_pod_serializable<std::array<T, N>, void>
			{
				enum { value = (is_pod_serializable<T>::value && sizeof(std::array<T, N>) == sizeof(T) * N) ? 1 : 0 };
			};
		#endif
		}

	#ifdef OPCPP_CXX20
		namespace concepts
		{
			template<typename T>
			concept pod_serializable = (::opcpp::metadata::is_pod_serializable<T>::value != 0);

			template<typename T>
			concept opclass_type = (::opcpp::metadata::is_opclass< std::remove_cvref_t<T> >::value != 0);

			template<typename T>
			concept opstruct_type = (::opcpp::metadata::is_opstruct< std::remove_cvref_t<T> >::value != 0);

			template<typename T>
			concept openum_type = (::opcpp::metadata::is_openum< std::remove_cvref_t<T> >::value != 0);
		}
	#endif
	}

	// Opt-in macro for custom non-opstruct POD math/data types (e.g. glm::vec3)
	// or opstructs with custom copy constructors known to be memcpy-equivalent.
	#define OPCPP_DECLARE_POD_SERIALIZABLE(Type) \
		namespace opcpp { namespace metadata { \
			template<> struct is_pod_serializable< Type, void > { enum { value = 1 }; }; \
		}}

	#ifdef OPCPP_CXX11
		#define OPCPP_POD_CHECK_MEMBER(CLS, MEM) && (::opcpp::metadata::is_pod_serializable< decltype(CLS::MEM) >::value != 0)
		#define OPCPP_POD_SIZE_MEMBER(CLS, MEM)  + sizeof(CLS::MEM)
	#else
		#define OPCPP_POD_CHECK_MEMBER(CLS, MEM) && false
		#define OPCPP_POD_SIZE_MEMBER(CLS, MEM)  + 0u
	#endif

	#endif //OPCPP_COMPACT_POD_DOH
}

//==========================================
// Compile-time POD layout probes emitted inside opstruct body
// (complete-class context; works for nested opstructs and private fields).
//==========================================

opmacro add_compact_opstruct_pod()
{
	category opstruct
	{
		location body
		{
			datamap pod_all_fields
			{
				is not native;
			}

			datamap pod_eligible_fields
			{
				is not native;
				is not transient;
				is not data_bits();
				is not data_reference;
				is not static;
				is not opstatic;
			}

			datamap pod_eligible_bytes
			{
				is not native;
				is not transient;
				is not data_bits();
				is not data_reference;
				is not static;
				is not opstatic;
			}
		}
	};

	note opstruct::body::pod_all_fields::mapping() {}

	note opstruct::body::pod_all_fields::end(map_count)
	{
	public:
		enum { opcpp_pod_local_field_count = map_count };
	}

	note opstruct::body::pod_eligible_fields::start()
	{
	public:
		// Defer nested member probes until the outermost object is complete.
		template<class OPCPP_SELF = ThisType>
		static OPCPP_CONSTEXPR bool opcpp_pod_fields_ok()
		+{}
			return ::opcpp::metadata::detail::parent_pod_helper< Super >::ok()
	}

	note opstruct::body::pod_eligible_fields::mapping(member_name)
	{
				OPCPP_POD_CHECK_MEMBER(OPCPP_SELF, member_name)
	}

	note opstruct::body::pod_eligible_fields::end(map_count)
	{
				&& (map_count == opcpp_pod_local_field_count);
		-{}
	}

	note opstruct::body::pod_eligible_bytes::start()
	{
	public:
		static OPCPP_CONSTEXPR size_t opcpp_pod_total_bytes()
		+{}
			return ::opcpp::metadata::detail::parent_pod_helper< Super >::bytes()
	}

	note opstruct::body::pod_eligible_bytes::mapping(member_name)
	{
				OPCPP_POD_SIZE_MEMBER(ThisType, member_name)
	}

	note opstruct::body::pod_eligible_bytes::end()
	{
				+ 0u;
		-{}
	}
};
