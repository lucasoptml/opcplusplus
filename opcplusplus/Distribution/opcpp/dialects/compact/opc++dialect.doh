//****************************************************************
// opC++ Compact Standard Dialect
//
// Drop-in replacement for opc++dialect.doh optimized for:
//   - Contiguous 32-byte (x64) / 20-byte (x86) data_field tables
//     in static storage (zero per-field dynamic initializers)
//   - Shared per-type visitor dispatch (zero per-field structs/functions)
//   - Data-driven class_type / struct_type / enum_type bases
//   - Collapsed polymorphic accessor vtables (class/struct/enum/bytes/unknown)
//   - O(1)-by-ID flat class_tracker / struct_tracker lookup
//   - FNV-1a hashed field lookup with zero std::string heap allocations
//   - Optional OPCPP_COMPACT_INTERNAL_ONLY mode to omit reflection strings
//****************************************************************

compatibility(c++11);
description("Use compact field tables and shared accessors for reflected C++ types.")
implements(reflection, compact);

code heading
{
	#ifndef OPCPP_STANDARD_DIALECT
	#define OPCPP_STANDARD_DIALECT
	#define OPCPP_COMPACT_DIALECT 1

	#include <string>
	#include <vector>
	#include <iterator>
	#include <cstddef>
	#include <cstring>

	// C++ standard version detection (works on MSVC without /Zc:__cplusplus as well as GCC/Clang)
	#if (defined(_MSVC_LANG) && _MSVC_LANG >= 201103L) || __cplusplus >= 201103L
		#define OPCPP_CXX11 1
		#include <type_traits>
		#include <cstdint>
		#define OPCPP_CONSTEXPR constexpr
	#else
		#define OPCPP_CONSTEXPR
	#endif
	#if (defined(_MSVC_LANG) && _MSVC_LANG >= 201402L) || __cplusplus >= 201402L
		#define OPCPP_CXX14 1
	#endif
	#if (defined(_MSVC_LANG) && _MSVC_LANG >= 201703L) || __cplusplus >= 201703L
		#define OPCPP_CXX17 1
	#endif
	#if (defined(_MSVC_LANG) && _MSVC_LANG >= 202002L) || __cplusplus >= 202002L
		#define OPCPP_CXX20 1
		#include <compare>
	#endif
	#if (defined(_MSVC_LANG) && _MSVC_LANG >= 202302L) || __cplusplus >= 202302L
		#define OPCPP_CXX23 1
	#endif
	#if (defined(_MSVC_LANG) && _MSVC_LANG > 202302L) || __cplusplus > 202302L
		#define OPCPP_CXX26 1
	#endif

	#if defined(OPCPP_CXX17) && !defined(OPCPP_NO_ATTRIBUTES)
		#define OPCPP_MAYBE_UNUSED [[maybe_unused]]
	#else
		#define OPCPP_MAYBE_UNUSED
	#endif
	#if defined(OPCPP_CXX20) && !defined(OPCPP_NO_ATTRIBUTES)
		#define OPCPP_LIKELY [[likely]]
		#define OPCPP_UNLIKELY [[unlikely]]
	#else
		#define OPCPP_LIKELY
		#define OPCPP_UNLIKELY
	#endif
	#ifndef OPCPP_COLD
		#if (defined(__GNUC__) || defined(__clang__)) && !defined(OPCPP_NO_ATTRIBUTES)
			#define OPCPP_COLD [[gnu::cold]]
		#elif defined(__GNUC__) || defined(__clang__)
			#define OPCPP_COLD __attribute__((cold))
		#else
			#define OPCPP_COLD
		#endif
	#endif

	#if defined(__GNUC__) || defined(__clang__)
		#define OPCPP_OFFSETOF(T, M) ((unsigned int)__builtin_offsetof(T, M))
	#else
		#define OPCPP_OFFSETOF(T, M) ((unsigned int)offsetof(T, M))
	#endif

	#ifdef OPCPP_COMPACT_INTERNAL_ONLY
		#define OPCPP_COMPACT_TYPE_NAME(lit) ""
		#define OPCPP_COMPACT_FIELD_NAME(reflect_expr, lit) ((const char*)0)
		#define OPCPP_COMPACT_ENUM_NAME(lit) ""
	#else
		#define OPCPP_COMPACT_TYPE_NAME(lit) (lit)
		#define OPCPP_COMPACT_FIELD_NAME(reflect_expr, lit) ((reflect_expr) ? (reflect_expr) : (lit))
		#define OPCPP_COMPACT_ENUM_NAME(lit) (lit)
	#endif
}

code sourceheading
{
	#if defined(__clang__)
		#pragma clang diagnostic ignored "-Winvalid-offsetof"
	#elif defined(__GNUC__)
		#pragma GCC diagnostic ignored "-Winvalid-offsetof"
	#endif
}

opdefine NULL
{
	0
}

code heading
{
	//define OPCPP_API to get dll-linkage (msvc)
	#ifndef OPCPP_API
		#define OPCPP_API
	#endif
}

// Adds an extension point for
// extending opcpp namespace
extension opcpp_namespace;

namespace opcpp
{
	extensionpoint opcpp_namespace;
}

//==========================================
// forward declarations
//==========================================

opinclude "features/annotations.doh"
opinclude "forward.doh"

//==========================================
// support metafunction code
//==========================================

opinclude "metafunction.doh"

//==========================================
// restriction (disallows) on standard
// dialect types
//==========================================

opinclude "restrictions.doh"

//==========================================
// metadata support code
//==========================================

opinclude "metadata.doh"

//==========================================
// compact opclass support
//==========================================

opinclude "compact/opclass.doh"

//==========================================
// compact opstruct support
//==========================================

opinclude "compact/opstruct.doh"

//==========================================
// compact openum support
//==========================================

opinclude "compact/openum.doh"

//==========================================
// visitors
//==========================================

opinclude "visitors.doh"

//==========================================
// casting support
//==========================================

opinclude "casting.doh"

//==========================================
// accessor stuff
//==========================================

opinclude "accessors.doh"

// add accessors to opclass
expand add_accessors(opclass);

// add accessors to opstruct
expand add_accessors(opstruct);

//==========================================
// compact opreflect support (constexpr-ready)
//==========================================

opinclude "compact/opreflect.doh"

// add opreflect for opclass
expand add_opreflect(opclass);

// add opreflect for opstruct
expand add_opreflect(opstruct);

//==========================================
// opclass transient support
//==========================================

opinclude "transient.doh"

// add transient to opclass
expand add_transient(opclass);

// add transient to opstruct
expand add_transient(opstruct);

//==========================================
// opstatic support
//==========================================

opinclude "opstatic.doh"

// add opstatic to opclass
expand add_opstatic(opclass);

// add opstatic to opstruct
expand add_opstatic(opstruct);

//==========================================
// compact fields
//==========================================

opinclude "compact/fields.doh"

// add member_data for opclass
expand add_fields(opclass);

// add member_data for opstruct
expand add_fields(opstruct);

//==========================================
// compact registration support
//==========================================

opinclude "compact/registration.doh"

// register opclass
expand add_registration(opclass,class_type,class_base,get_class_type);

// register opstruct
expand add_registration(opstruct,struct_type,struct_base,get_struct_type);

//==========================================
// compact accessors
//==========================================

// add compact member_info accessor support header
opinclude "compact/memberinfo.doh"

// add stl support to member_info accessors
opinclude "stlsupport.doh"

//==========================================
// compile-time POD traits (zero runtime overhead)
//==========================================

opinclude "compact/pod.doh"

expand add_compact_opstruct_pod();

//==========================================
// Structure-of-Arrays (SoA) opstruct support
//==========================================

opinclude "soa.doh"

code heading
{
	#endif //OPCPP_STANDARD_DIALECT
}
