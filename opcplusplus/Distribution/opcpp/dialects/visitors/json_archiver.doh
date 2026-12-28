//****************************************************************
// opC++ Schema-Guided Fast JSON Archiver (powered by simdjson)
//
// Requires:
//   - C++17 or newer (OPCPP_CXX17)
//   - opinclude "opc++dialect.doh" (or opc++compactdialect.doh /
//     opc++directdialect.doh) BEFORE this file
//   - Include path containing "simdjson/simdjson.h"
//     (e.g. Distribution/opcpp/headers)
//   - Define OPCPP_SIMDJSON_SOURCE in ONE .cpp translation unit
//     before including Generated.ocppindex (or compile simdjson.cpp
//     separately and link it once)
//
// Architecture:
//   - Emits shared json_type_desc and
//     json_field_desc tables (precomputed name_len + FNV-1a hash +
//     direct byte offset + shared per-type codec pointers)
//   - Works across ALL three dialect tiers (Standard, Compact, Direct)
//   - Uses simdjson::ondemand (zero DOM tree allocation, SIMD structural
//     indexing, exception-free error_code path)
//   - Expected-order O(1) cursor hint on object fields (1 memcmp when
//     keys arrive in declaration order, FNV-1a fallback otherwise)
//   - Flat-buffer std::to_chars JSON writer (compact or pretty-printed)
//   - Native columnar & row JSON support for Blood-style `SoA opstruct`
//
// Usage:
//   Dialect:
//     opinclude "visitors/json_archiver.doh"
//
//   C++:
//     std::string s = opcpp::json::save_json(my_obj);
//     bool ok       = opcpp::json::load_json(s, my_obj);
//
//     // Reusable parser + pre-padded input for maximum throughput:
//     simdjson::ondemand::parser parser;
//     simdjson::padded_string padded = simdjson::padded_string::load("data.json");
//     bool ok = opcpp::json::load_json(parser, padded, my_obj);
//
//     // SoA columnar (default) or row array:
//     std::string cols = opcpp::json::save_json(particles);
//     std::string rows = opcpp::json::save_json_rows(particles);
//     bool ok = opcpp::json::load_json(cols, particles); // auto-detects {} or []
//****************************************************************

code heading
{
	#ifndef OPCPP_JSON_ARCHIVER_DOH
	#define OPCPP_JSON_ARCHIVER_DOH

	#ifndef OPCPP_CXX17
		#error "visitors/json_archiver.doh requires C++17 or newer (simdjson)."
	#endif

	#include <array>
	#include <charconv>
	#include <cmath>
	#include <cstddef>
	#include <cstdint>
	#include <climits>
	#include <iterator>
	#include <cstdio>
	#include <cstring>
	#include <deque>
	#include <iostream>
	#include <istream>
	#include <limits>
	#include <list>
	#include <map>
	#include <memory>
	#include <optional>
	#include <ostream>
	#include <set>
	#include <string>
	#include <string_view>
	#include <type_traits>
	#include <unordered_map>
	#include <unordered_set>
	#include <utility>
	#include <vector>
	#ifdef OPCPP_CXX20
		#include <span>
	#endif

	#ifndef OPCPP_CONSTEXPR
		#define OPCPP_CONSTEXPR constexpr
	#endif

	#ifndef OPCPP_OFFSETOF
		#if defined(__GNUC__) || defined(__clang__)
			#define OPCPP_OFFSETOF(T, M) ((unsigned int)__builtin_offsetof(T, M))
		#else
			#define OPCPP_OFFSETOF(T, M) ((unsigned int)offsetof(T, M))
		#endif
	#endif

	#ifndef OPCPP_NOINLINE
		#if defined(_MSC_VER)
			#define OPCPP_NOINLINE __declspec(noinline)
		#elif defined(__GNUC__) || defined(__clang__)
			#define OPCPP_NOINLINE __attribute__((noinline))
		#else
			#define OPCPP_NOINLINE
		#endif
	#endif

	#ifndef OPCPP_SIMDJSON_HEADER
		#define OPCPP_SIMDJSON_HEADER
		#if defined(OPCPP_SIMDJSON_HEADER_PATH)
			#include OPCPP_SIMDJSON_HEADER_PATH
		#elif defined(__has_include)
			#if __has_include("simdjson/simdjson.h")
				#include "simdjson/simdjson.h"
			#elif __has_include("simdjson.h")
				#include "simdjson.h"
			#elif __has_include("../headers/simdjson/simdjson.h")
				#include "../headers/simdjson/simdjson.h"
			#else
				#include "simdjson/simdjson.h"
			#endif
		#else
			#include "simdjson/simdjson.h"
		#endif
	#endif

	namespace opcpp
	{
		namespace json
		{
			struct json_write_options
			{
				bool pretty         = false;
				int  indent_spaces  = 2;
				bool skip_transient = true;
				bool enum_as_string = true;
			};

			struct json_read_options
			{
				bool skip_transient       = true;
				bool allow_unknown_fields = true;
			};

			enum json_field_flags
			{
				JF_None      = 0u,
				JF_Transient = 1u << 0,
				JF_DirectFn  = 1u << 1, // codec receives owning object ptr (bitfields/refs/custom)
				JF_ReadOnly  = 1u << 2, // const data member: write only, skip on read
				JF_Static    = 1u << 3  // static/opstatic member: skipped in instance JSON
			};

			struct write_ctx;
			struct read_ctx;
			struct json_type_desc;

			struct json_codec
			{
				void (*write_fn)(write_ctx& ctx, const void* ptr);
				bool (*read_fn)(read_ctx& ctx, ::simdjson::ondemand::value& val, void* ptr);
			};

			namespace detail
			{
				static constexpr unsigned int fnv1a_cstr(const char* s)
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

				static inline unsigned int fnv1a_sv(std::string_view sv)
				{
					unsigned int h = 2166136261u;
					for (size_t i = 0u; i < sv.size(); ++i)
					{
						h ^= static_cast<unsigned char>(sv[i]);
						h *= 16777619u;
					}
					return h;
				}

				static constexpr unsigned int cstr_len(const char* s)
				{
					if (!s)
						return 0u;
					unsigned int n = 0u;
					while (s[n] != '\0')
						++n;
					return n;
				}

				static constexpr const char* pick_field_name(const char* reflect_name, const char* member_name)
				{
					return reflect_name ? reflect_name : member_name;
				}
			}

			/// Constant-initializable per-field JSON descriptor (one per reflected member).
			struct json_field_desc
			{
				const char*       name;
				unsigned int      name_len;
				unsigned int      name_hash;
				unsigned int      offset;
				unsigned int      flags;
				const json_codec* codec;

				constexpr json_field_desc()
					:
					name(NULL),
					name_len(0u),
					name_hash(0u),
					offset(0u),
					flags(JF_None),
					codec(NULL)
				{}

				constexpr json_field_desc(
					const char*       in_name,
					unsigned int      in_offset,
					unsigned int      in_flags,
					const json_codec* in_codec
				)
					:
					name(in_name),
					name_len(detail::cstr_len(in_name)),
					name_hash(detail::fnv1a_cstr(in_name)),
					offset(in_offset),
					flags(in_flags),
					codec(in_codec)
				{}

				[[nodiscard]] inline bool is_transient() const { return (flags & JF_Transient) != 0u; }
				[[nodiscard]] inline bool is_direct_fn() const { return (flags & JF_DirectFn) != 0u; }
				[[nodiscard]] inline bool is_read_only() const { return (flags & JF_ReadOnly) != 0u; }
				[[nodiscard]] inline bool is_static() const    { return (flags & JF_Static) != 0u; }
			};

			/// Constant-initializable per-type JSON descriptor (one per reflected member).
			struct json_type_desc
			{
				const char*                name;
				unsigned int               name_len;
				unsigned int               name_hash;
				unsigned int               field_count;
				bool                       is_class;
				const json_type_desc*    (*get_parent)();
				const json_field_desc*     fields;
				void*                    (*upcast_parent)(void*);
				void*                    (*from_class_base)(::opcpp::base::class_base*);
				::opcpp::base::class_base* (*to_class_base)(void*);

				constexpr json_type_desc(
					const char*                  in_name,
					unsigned int                 in_field_count,
					bool                         in_is_class,
					const json_type_desc*      (*in_get_parent)(),
					const json_field_desc*       in_fields,
					void*                      (*in_upcast_parent)(void*),
					void*                      (*in_from_class_base)(::opcpp::base::class_base*),
					::opcpp::base::class_base* (*in_to_class_base)(void*)
				)
					:
					name(in_name),
					name_len(detail::cstr_len(in_name)),
					name_hash(detail::fnv1a_cstr(in_name)),
					field_count(in_field_count),
					is_class(in_is_class),
					get_parent(in_get_parent),
					fields(in_fields),
					upcast_parent(in_upcast_parent),
					from_class_base(in_from_class_base),
					to_class_base(in_to_class_base)
				{}

				[[nodiscard]] inline const json_type_desc* parent() const
				{
					return get_parent ? (*get_parent)() : NULL;
				}
			};

			//----------------------------------------------------------
			// Flat-buffer JSON Writer (std::to_chars, zero std::ostream)
			//----------------------------------------------------------
			struct write_ctx
			{
				std::string&       out;
				json_write_options opts;
				int                depth;

				explicit write_ctx(std::string& in_out, const json_write_options& in_opts = json_write_options())
					:
					out(in_out),
					opts(in_opts),
					depth(0)
				{}

				inline void write_char(char c)
				{
					out.push_back(c);
				}

				inline void write_raw(const char* s, size_t n)
				{
					out.append(s, n);
				}

				inline void write_literal(const char* s)
				{
					out.append(s);
				}

				inline void write_newline_indent()
				{
					if (!opts.pretty)
						return;
					out.push_back('\n');
					const int spaces = depth * opts.indent_spaces;
					if (spaces > 0)
						out.append(static_cast<size_t>(spaces), ' ');
				}

				inline void write_colon()
				{
					if (opts.pretty)
						out.append(": ", 2u);
					else
						out.push_back(':');
				}

				inline void write_bool(bool v)
				{
					if (v)
						out.append("true", 4u);
					else
						out.append("false", 5u);
				}

				inline void write_null()
				{
					out.append("null", 4u);
				}

				template<typename IntT>
				inline void write_int(IntT v)
				{
					char buf[32];
					std::to_chars_result r = std::to_chars(buf, buf + sizeof(buf), v);
					if (r.ec == std::errc())
						out.append(buf, static_cast<size_t>(r.ptr - buf));
					else
						out.push_back('0');
				}

				inline void write_double(double v)
				{
					if (!std::isfinite(v)) OPCPP_UNLIKELY
					{
						write_null();
						return;
					}
					char buf[48];
				#if defined(__cpp_lib_to_chars) && __cpp_lib_to_chars >= 201611L
					std::to_chars_result r = std::to_chars(buf, buf + sizeof(buf), v);
					if (r.ec == std::errc())
					{
						out.append(buf, static_cast<size_t>(r.ptr - buf));
						return;
					}
				#endif
					int n = std::snprintf(buf, sizeof(buf), "%.17g", v);
					if (n > 0)
						out.append(buf, static_cast<size_t>(n));
				}

				inline void write_float(float v)
				{
					if (!std::isfinite(v)) OPCPP_UNLIKELY
					{
						write_null();
						return;
					}
					char buf[32];
				#if defined(__cpp_lib_to_chars) && __cpp_lib_to_chars >= 201611L
					std::to_chars_result r = std::to_chars(buf, buf + sizeof(buf), v);
					if (r.ec == std::errc())
					{
						out.append(buf, static_cast<size_t>(r.ptr - buf));
						return;
					}
				#endif
					int n = std::snprintf(buf, sizeof(buf), "%.9g", static_cast<double>(v));
					if (n > 0)
						out.append(buf, static_cast<size_t>(n));
				}

				inline void write_string_view(std::string_view s)
				{
					out.push_back('"');
					const char* data = s.data();
					const size_t len = s.size();
					size_t seg_start = 0u;
					for (size_t i = 0u; i < len; ++i)
					{
						const unsigned char c = static_cast<unsigned char>(data[i]);
						if (c < 0x20u || c == '"' || c == '\\') OPCPP_UNLIKELY
						{
							if (i > seg_start)
								out.append(data + seg_start, i - seg_start);
							switch (c)
							{
								case '"':  out.append("\\\"", 2u); break;
								case '\\': out.append("\\\\", 2u); break;
								case '\b': out.append("\\b", 2u);  break;
								case '\f': out.append("\\f", 2u);  break;
								case '\n': out.append("\\n", 2u);  break;
								case '\r': out.append("\\r", 2u);  break;
								case '\t': out.append("\\t", 2u);  break;
								default:
								{
									static const char hex[] = "0123456789abcdef";
									char esc[6] = { '\\', 'u', '0', '0', hex[(c >> 4) & 0xFu], hex[c & 0xFu] };
									out.append(esc, 6u);
									break;
								}
							}
							seg_start = i + 1u;
						}
					}
					if (len > seg_start)
						out.append(data + seg_start, len - seg_start);
					out.push_back('"');
				}

				inline void write_key(const char* name, unsigned int name_len)
				{
					write_string_view(std::string_view(name, name_len));
					write_colon();
				}

				OPCPP_NOINLINE void write_wstring(const std::wstring& ws)
				{
					std::string utf8;
					utf8.reserve(ws.size());
					for (size_t i = 0u; i < ws.size(); ++i)
					{
						uint32_t cp = static_cast<uint32_t>(ws[i]);
					#if WCHAR_MAX <= 0xFFFF
						if (cp >= 0xD800u && cp <= 0xDBFFu && i + 1u < ws.size())
						{
							uint32_t low = static_cast<uint32_t>(ws[i + 1u]);
							if (low >= 0xDC00u && low <= 0xDFFFu)
							{
								cp = 0x10000u + (((cp - 0xD800u) << 10) | (low - 0xDC00u));
								++i;
							}
						}
					#endif
						if (cp < 0x80u)
						{
							utf8.push_back(static_cast<char>(cp));
						}
						else if (cp < 0x800u)
						{
							utf8.push_back(static_cast<char>(0xC0u | (cp >> 6)));
							utf8.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
						}
						else if (cp < 0x10000u)
						{
							utf8.push_back(static_cast<char>(0xE0u | (cp >> 12)));
							utf8.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
							utf8.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
						}
						else
						{
							utf8.push_back(static_cast<char>(0xF0u | (cp >> 18)));
							utf8.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
							utf8.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
							utf8.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
						}
					}
					write_string_view(utf8);
				}
			};

			//----------------------------------------------------------
			// Read Session Context
			//----------------------------------------------------------
			struct read_ctx
			{
				json_read_options opts;

				explicit read_ctx(const json_read_options& in_opts = json_read_options())
					: opts(in_opts)
				{}

				static OPCPP_NOINLINE void utf8_to_wstring(std::string_view utf8, std::wstring& out)
				{
					out.clear();
					out.reserve(utf8.size());
					size_t i = 0u;
					const size_t n = utf8.size();
					while (i < n)
					{
						uint32_t cp = 0u;
						unsigned char c0 = static_cast<unsigned char>(utf8[i]);
						if (c0 < 0x80u)
						{
							cp = c0;
							i += 1u;
						}
						else if ((c0 & 0xE0u) == 0xC0u && i + 1u < n)
						{
							cp = ((c0 & 0x1Fu) << 6) | (static_cast<unsigned char>(utf8[i + 1u]) & 0x3Fu);
							i += 2u;
						}
						else if ((c0 & 0xF0u) == 0xE0u && i + 2u < n)
						{
							cp = ((c0 & 0x0Fu) << 12)
							   | ((static_cast<unsigned char>(utf8[i + 1u]) & 0x3Fu) << 6)
							   | (static_cast<unsigned char>(utf8[i + 2u]) & 0x3Fu);
							i += 3u;
						}
						else if ((c0 & 0xF8u) == 0xF0u && i + 3u < n)
						{
							cp = ((c0 & 0x07u) << 18)
							   | ((static_cast<unsigned char>(utf8[i + 1u]) & 0x3Fu) << 12)
							   | ((static_cast<unsigned char>(utf8[i + 2u]) & 0x3Fu) << 6)
							   | (static_cast<unsigned char>(utf8[i + 3u]) & 0x3Fu);
							i += 4u;
						}
						else
						{
							cp = c0;
							i += 1u;
						}
					#if WCHAR_MAX <= 0xFFFF
						if (cp <= 0xFFFFu)
						{
							out.push_back(static_cast<wchar_t>(cp));
						}
						else
						{
							cp -= 0x10000u;
							out.push_back(static_cast<wchar_t>(0xD800u | (cp >> 10)));
							out.push_back(static_cast<wchar_t>(0xDC00u | (cp & 0x3FFu)));
						}
					#else
						out.push_back(static_cast<wchar_t>(cp));
					#endif
					}
				}
			};

			namespace detail
			{
				// Polymorphic opclass JSON descriptor registry (maps runtime class_type* -> json_type_desc*)
				struct class_json_registry
				{
					struct entry
					{
						const ::opcpp::registration::class_type* ct;
						const json_type_desc*                    desc;
					};

					static std::vector<entry>& table()
					{
						static std::vector<entry> entries;
						return entries;
					}

					OPCPP_COLD static void register_class(const ::opcpp::registration::class_type* ct, const json_type_desc* desc)
					{
						if (!ct || !desc)
							return;
						auto& t = table();
						for (size_t i = 0u; i < t.size(); ++i)
						{
							if (t[i].ct == ct)
							{
								t[i].desc = desc;
								return;
							}
						}
						entry e;
						e.ct = ct;
						e.desc = desc;
						t.push_back(e);
					}

					[[nodiscard]] static const json_type_desc* find(const ::opcpp::registration::class_type* ct)
					{
						if (!ct)
							return NULL;
						const auto& t = table();
						for (size_t i = 0u; i < t.size(); ++i)
						{
							if (t[i].ct == ct)
								return t[i].desc;
						}
						return NULL;
					}
				};

				struct class_json_auto_register
				{
					OPCPP_COLD class_json_auto_register(const ::opcpp::registration::class_type* (*get_ct)(), const json_type_desc* desc)
					{
						if (get_ct)
							class_json_registry::register_class((*get_ct)(), desc);
					}
				};

				template<typename T>
				struct json_type_desc_accessor
				{
					static const json_type_desc* get() { return NULL; }
				};

				template<typename T>
				inline const json_type_desc* get_json_desc_thunk()
				{
					return json_type_desc_accessor<T>::get();
				}

				template<typename T, typename Enable = void>
				struct extract_reflected_parent
				{
					typedef void type;
				};

				template<typename T>
				struct extract_reflected_parent<T, std::void_t<typename T::Super>>
				{
					typedef typename T::Super raw_super;
					static constexpr bool is_reflected =
						(::opcpp::metadata::is_opclass<raw_super>::value != 0)
						|| (::opcpp::metadata::is_opstruct<raw_super>::value != 0);
					typedef typename std::conditional<is_reflected, raw_super, void>::type type;
				};

				template<typename Parent>
				struct select_json_parent_fn
				{
					static constexpr const json_type_desc* (*get())()
					{
						return &get_json_desc_thunk<Parent>;
					}
				};

				template<>
				struct select_json_parent_fn<void>
				{
					static constexpr const json_type_desc* (*get())() { return NULL; }
				};

				template<typename Derived, typename Parent>
				inline void* json_upcast_parent_thunk(void* derived_ptr)
				{
					return static_cast<Parent*>(static_cast<Derived*>(derived_ptr));
				}

				template<typename Derived, typename Parent>
				struct select_json_upcast_fn
				{
					static constexpr void* (*get())(void*)
					{
						return &json_upcast_parent_thunk<Derived, Parent>;
					}
				};

				template<typename Derived>
				struct select_json_upcast_fn<Derived, void>
				{
					static constexpr void* (*get())(void*) { return NULL; }
				};

				template<typename T>
				inline void* json_from_class_base_thunk(::opcpp::base::class_base* cb)
				{
					return static_cast<T*>(cb);
				}

				template<typename T>
				inline ::opcpp::base::class_base* json_to_class_base_thunk(void* p)
				{
					return static_cast< ::opcpp::base::class_base* >(static_cast<T*>(p));
				}

				template<typename T, bool IsClass>
				struct select_json_class_base_ops
				{
					static constexpr void* (*from_fn())(::opcpp::base::class_base*) { return NULL; }
					static constexpr ::opcpp::base::class_base* (*to_fn())(void*) { return NULL; }
				};

				template<typename T>
				struct select_json_class_base_ops<T, true>
				{
					static constexpr void* (*from_fn())(::opcpp::base::class_base*) { return &json_from_class_base_thunk<T>; }
					static constexpr ::opcpp::base::class_base* (*to_fn())(void*) { return &json_to_class_base_thunk<T>; }
				};

				template<typename Tag>
				struct json_field_spec;

				template<typename T, typename Enable = void>
				struct json_codec_ops;

				template<typename T>
				inline void write_value(write_ctx& ctx, const T& value);

				template<typename Input, typename T>
				inline bool read_value(read_ctx& ctx, Input& val, T& value);

				// Write all fields of an object hierarchy (parent -> derived) into an open JSON `{ ... }`
				inline void write_object_fields(write_ctx& ctx, const void* obj, const json_type_desc& desc, bool& first_field)
				{
					if (const json_type_desc* p = desc.parent())
					{
						const void* parent_obj = desc.upcast_parent ? (*desc.upcast_parent)(const_cast<void*>(obj)) : obj;
						write_object_fields(ctx, parent_obj, *p, first_field);
					}
					const char* base = static_cast<const char*>(obj);
					for (unsigned int i = 0u; i < desc.field_count; ++i)
					{
						const json_field_desc& f = desc.fields[i];
						if (f.is_static())
							continue;
						if (ctx.opts.skip_transient && f.is_transient())
							continue;
						if (!f.codec || !f.codec->write_fn)
							continue;

						if (!first_field)
							ctx.write_char(',');
						first_field = false;
						ctx.write_newline_indent();
						ctx.write_key(f.name, f.name_len);
						const void* field_ptr = f.is_direct_fn() ? obj : static_cast<const void*>(base + f.offset);
						(*f.codec->write_fn)(ctx, field_ptr);
					}
				}

				inline void write_object(write_ctx& ctx, const void* obj, const json_type_desc& desc, const char* type_tag = NULL)
				{
					if (!obj) OPCPP_UNLIKELY
					{
						ctx.write_null();
						return;
					}
					ctx.write_char('{');
					++ctx.depth;
					bool first_field = true;
					if (type_tag)
					{
						first_field = false;
						ctx.write_newline_indent();
						ctx.write_key("$type", 5u);
						ctx.write_string_view(type_tag);
					}
					write_object_fields(ctx, obj, desc, first_field);
					--ctx.depth;
					if (!first_field)
						ctx.write_newline_indent();
					ctx.write_char('}');
				}

				// Schema-guided simdjson::ondemand object reader with expected-order O(1) cursor hint
				inline bool read_object(read_ctx& ctx, ::simdjson::ondemand::object& obj, void* target_obj, const json_type_desc& desc)
				{
					if (!target_obj) OPCPP_UNLIKELY
						return false;

					struct level_info
					{
						const json_type_desc* desc;
						void*                 owner;
					};

					// Build parent-to-derived level table on stack (zero heap allocation)
					level_info rev_levels[16];
					unsigned int num_levels = 0u;
					const json_type_desc* cur = &desc;
					void* cur_obj = target_obj;
					while (cur && num_levels < 16u)
					{
						rev_levels[num_levels].desc  = cur;
						rev_levels[num_levels].owner = cur_obj;
						++num_levels;
						const json_type_desc* p = cur->parent();
						if (!p)
							break;
						if (num_levels == 16u) return false;
						if (cur->upcast_parent)
							cur_obj = (*cur->upcast_parent)(cur_obj);
						cur = p;
					}

					level_info levels[16];
					for (unsigned int i = 0u; i < num_levels; ++i)
						levels[i] = rev_levels[num_levels - 1u - i];

					unsigned int exp_level = 0u;
					unsigned int exp_field = 0u;

					auto advance_expected = [&](unsigned int lv, unsigned int fi)
					{
						exp_level = lv;
						exp_field = fi + 1u;
						while (exp_level < num_levels && exp_field >= levels[exp_level].desc->field_count)
						{
							++exp_level;
							exp_field = 0u;
						}
					};

					for (auto field_res : obj)
					{
						::simdjson::ondemand::field jf;
						if (std::move(field_res).get(jf)) OPCPP_UNLIKELY
							return false;

						std::string_view key;
						if (jf.unescaped_key().get(key)) OPCPP_UNLIKELY
							return false;

						if (key.size() == 5u && std::memcmp(key.data(), "$type", 5u) == 0)
							continue;

						const json_field_desc* matched = NULL;
						void* matched_owner = NULL;

						// Fast path: check expected-order cursor (1 memcmp, zero hashing!)
						if (exp_level < num_levels && exp_field < levels[exp_level].desc->field_count)
						{
							const json_field_desc& cand = levels[exp_level].desc->fields[exp_field];
							if (cand.name_len == key.size() && std::memcmp(cand.name, key.data(), key.size()) == 0)
							{
								matched = &cand;
								matched_owner = levels[exp_level].owner;
								advance_expected(exp_level, exp_field);
							}
						}

						// Fallback: FNV-1a hash scan across contiguous .rdata field tables
						if (!matched)
						{
							const unsigned int h = fnv1a_sv(key);
							for (unsigned int lv = 0u; lv < num_levels && !matched; ++lv)
							{
								const json_type_desc* td = levels[lv].desc;
								for (unsigned int fi = 0u; fi < td->field_count; ++fi)
								{
									const json_field_desc& cand = td->fields[fi];
									if (cand.name_hash == h && cand.name_len == key.size()
										&& std::memcmp(cand.name, key.data(), key.size()) == 0)
									{
										matched = &cand;
										matched_owner = levels[lv].owner;
										advance_expected(lv, fi);
										break;
									}
								}
							}
						}

						if (!matched)
						{
							if (!ctx.opts.allow_unknown_fields) OPCPP_UNLIKELY
								return false;
							continue;
						}

						if (matched->is_static() || matched->is_read_only())
							continue;
						if (ctx.opts.skip_transient && matched->is_transient())
							continue;
						if (!matched->codec || !matched->codec->read_fn)
							continue;

						auto& jval = jf.value();

						void* field_ptr = matched->is_direct_fn()
							? matched_owner
							: static_cast<void*>(static_cast<char*>(matched_owner) + matched->offset);
						if (!(*matched->codec->read_fn)(ctx, jval, field_ptr)) OPCPP_UNLIKELY
							return false;
					}

					return true;
				}

				//----------------------------------------------------------
				// Shared Type Codecs (1 static json_codec per unique C++ T)
				//----------------------------------------------------------
				template<typename T>
				struct codec_holder
				{
					static void write_thunk(write_ctx& ctx, const void* ptr)
					{
						json_codec_ops<T>::write(ctx, *static_cast<const T*>(ptr));
					}

					static bool read_thunk(read_ctx& ctx, ::simdjson::ondemand::value& val, void* ptr)
					{
						return json_codec_ops<T>::read(ctx, val, *static_cast<T*>(ptr));
					}

					static inline const json_codec instance = { &write_thunk, &read_thunk };

					static constexpr const json_codec* get()
					{
						return &instance;
					}
				};

				// bool
				template<>
				struct json_codec_ops<bool, void>
				{
					static void write(write_ctx& ctx, bool v) { ctx.write_bool(v); }
					template<class Input>
					static bool read(read_ctx&, Input& val, bool& out)
					{
						bool b = false;
						if (val.get_bool().get(b)) OPCPP_UNLIKELY
							return false;
						out = b;
						return true;
					}
				};

				// Signed & unsigned integral types (excluding bool)
				template<typename T>
				struct json_codec_ops<T, typename std::enable_if<std::is_integral<T>::value && !std::is_same<T, bool>::value>::type>
				{
					static void write(write_ctx& ctx, T v)
					{
						if constexpr (std::is_signed<T>::value)
							ctx.write_int(static_cast<long long>(v));
						else
							ctx.write_int(static_cast<unsigned long long>(v));
					}

					template<class Input>
					static bool read(read_ctx&, Input& val, T& out)
					{
						if constexpr (std::is_signed<T>::value)
						{
							int64_t v = 0;
							if (val.get_int64().get(v)) OPCPP_UNLIKELY
								return false;
							if (v < static_cast<int64_t>((std::numeric_limits<T>::min)())
								|| v > static_cast<int64_t>((std::numeric_limits<T>::max)())) OPCPP_UNLIKELY
								return false;
							out = static_cast<T>(v);
							return true;
						}
						else
						{
							uint64_t v = 0u;
							if (val.get_uint64().get(v)) OPCPP_UNLIKELY
								return false;
							if (v > static_cast<uint64_t>((std::numeric_limits<T>::max)())) OPCPP_UNLIKELY
								return false;
							out = static_cast<T>(v);
							return true;
						}
					}
				};

				// float
				template<>
				struct json_codec_ops<float, void>
				{
					static void write(write_ctx& ctx, float v) { ctx.write_float(v); }
					template<class Input>
					static bool read(read_ctx&, Input& val, float& out)
					{
						double d = 0.0;
						if (val.get_double().get(d)) OPCPP_UNLIKELY
							return false;
						constexpr auto limit = (std::numeric_limits<float>::max)();
						const double magnitude = std::abs(d);
						if (magnitude > limit) OPCPP_UNLIKELY
						{
							// A shortest decimal such as 3.4028235e38 can exceed FLT_MAX
							// as a double but still round to it. Never cast beyond the
							// finite range. The midpoint itself rounds to infinity.
							const double half_ulp = std::ldexp(1.0, std::numeric_limits<float>::max_exponent
																   - std::numeric_limits<float>::digits - 1);
							if (magnitude >= static_cast<double>(limit) + half_ulp) return false;
							out = d < 0 ? -limit : limit;
							return true;
						}
						out = static_cast<float>(d);
						return true;
					}
				};

				// double
				template<>
				struct json_codec_ops<double, void>
				{
					static void write(write_ctx& ctx, double v) { ctx.write_double(v); }
					template<class Input>
					static bool read(read_ctx&, Input& val, double& out)
					{
						double d = 0.0;
						if (val.get_double().get(d)) OPCPP_UNLIKELY
							return false;
						out = d;
						return true;
					}
				};

				// std::string
				template<>
				struct json_codec_ops<std::string, void>
				{
					static void write(write_ctx& ctx, const std::string& s) { ctx.write_string_view(s); }
					template<class Input>
					static bool read(read_ctx&, Input& val, std::string& out)
					{
						std::string_view sv;
						if (val.get_string().get(sv)) OPCPP_UNLIKELY
							return false;
						out.assign(sv.data(), sv.size());
						return true;
					}
				};

				// std::wstring
				template<>
				struct json_codec_ops<std::wstring, void>
				{
					static void write(write_ctx& ctx, const std::wstring& s) { ctx.write_wstring(s); }
					template<class Input>
					static bool read(read_ctx&, Input& val, std::wstring& out)
					{
						std::string_view sv;
						if (val.get_string().get(sv)) OPCPP_UNLIKELY
							return false;
						read_ctx::utf8_to_wstring(sv, out);
						return true;
					}
				};

				// A parser-backed view would dangle when the next document is read.
				template<>
				struct json_codec_ops<std::string_view, void>
				{
					static void write(write_ctx& ctx, std::string_view s) { ctx.write_string_view(s); }
					template<class Input>
					static bool read(read_ctx&, Input&, std::string_view&) { return false; }
				};

			#ifdef OPCPP_SOA_DOH
				// opcpp::soa_detail::soa_bool (used in SoA bool columns)
				template<>
				struct json_codec_ops< ::opcpp::soa_detail::soa_bool, void >
				{
					static void write(write_ctx& ctx, const ::opcpp::soa_detail::soa_bool& v)
					{
						ctx.write_bool(static_cast<bool>(v));
					}
					template<class Input>
					static bool read(read_ctx&, Input& val, ::opcpp::soa_detail::soa_bool& out)
					{
						bool b = false;
						if (val.get_bool().get(b)) OPCPP_UNLIKELY
							return false;
						out = b;
						return true;
					}
				};
			#endif

				// openum (writes string name or int; reads BOTH string name and int!)
				template<typename T>
				struct json_codec_ops<T, typename std::enable_if<::opcpp::metadata::is_openum<T>::value != 0>::type>
				{
					static void write(write_ctx& ctx, const T& v)
					{
						if (ctx.opts.enum_as_string)
						{
							std::string s;
							if (v.to_string(s))
							{
								ctx.write_string_view(s);
								return;
							}
						}
						ctx.write_int(v.to_int());
					}

					template<class Input>
					static bool read(read_ctx&, Input& val, T& out)
					{
						::simdjson::ondemand::json_type jt;
						if (val.type().get(jt)) OPCPP_UNLIKELY
							return false;
						if (jt == ::simdjson::ondemand::json_type::string)
						{
							std::string_view sv;
							if (val.get_string().get(sv)) OPCPP_UNLIKELY
								return false;
							std::string tmp(sv.data(), sv.size());
							return out.from_string(tmp);
						}
						if (jt == ::simdjson::ondemand::json_type::number)
						{
							int64_t iv = 0;
							if (val.get_int64().get(iv)) OPCPP_UNLIKELY
								return false;
							if (iv < (std::numeric_limits<int>::min)() || iv > (std::numeric_limits<int>::max)()) return false;
							return out.from_int(static_cast<int>(iv));
						}
						return false;
					}
				};

				// Plain C++ enum / enum class (non-openum)
				template<typename T>
				struct json_codec_ops<T, typename std::enable_if<std::is_enum<T>::value && ::opcpp::metadata::is_openum<T>::value == 0>::type>
				{
					typedef typename std::underlying_type<T>::type under_t;
					static void write(write_ctx& ctx, T v)
					{
						json_codec_ops<under_t>::write(ctx, static_cast<under_t>(v));
					}
					template<class Input>
					static bool read(read_ctx& ctx, Input& val, T& out)
					{
						under_t u = 0;
						if (!json_codec_ops<under_t>::read(ctx, val, u)) OPCPP_UNLIKELY
							return false;
						out = static_cast<T>(u);
						return true;
					}
				};

				template<typename T>
				struct table_object_json
				{
					static void write(write_ctx& ctx, const T& v)
					{
						const json_type_desc* td = json_type_desc_accessor<T>::get();
						if (td)
							write_object(ctx, &v, *td);
						else
							ctx.write_literal("{}");
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, T& out)
					{
						const json_type_desc* td = json_type_desc_accessor<T>::get();
						if (!td) OPCPP_UNLIKELY
							return false;
						::simdjson::ondemand::object obj;
						if (val.get_object().get(obj)) OPCPP_UNLIKELY
							return false;
						return read_object(ctx, obj, &out, *td);
					}
				};

				// An optional dialect layer can specialize object dispatch while
				// retaining the same schema, fallback codecs and archive API.
				template<class T, class Enable = void>
				struct object_json : table_object_json<T> {};

				// Embedded opstruct or opclass value
				template<typename T>
				struct json_codec_ops<T, typename std::enable_if<
					(::opcpp::metadata::is_opstruct<T>::value != 0 || ::opcpp::metadata::is_opclass<T>::value != 0)
					&& !std::is_pointer<T>::value
				>::type> : object_json<T> {};

				// Raw opclass* pointer (polymorphic via "$type" + class_tracker)
				template<typename T>
				struct json_codec_ops<T*, typename std::enable_if<::opcpp::metadata::is_opclass<T>::value != 0>::type>
				{
					static void write(write_ctx& ctx, T* const& ptr)
					{
						if (!ptr)
						{
							ctx.write_null();
							return;
						}
						::opcpp::base::class_base* cb = static_cast< ::opcpp::base::class_base* >(ptr);
						::opcpp::registration::class_type* ct = &cb->get_type();
						const json_type_desc* td = class_json_registry::find(ct);
						if (td && td->from_class_base)
						{
							write_object(ctx, (*td->from_class_base)(cb), *td, ct->get_name());
							return;
						}
						const json_type_desc* static_td = json_type_desc_accessor<T>::get();
						if (static_td)
							write_object(ctx, ptr, *static_td, ct->get_name());
						else
							ctx.write_null();
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, T*& out)
					{
						bool is_null = false;
						if (val.is_null().get(is_null)) OPCPP_UNLIKELY
							return false;
						if (is_null)
						{
							out = NULL;
							return true;
						}
						::simdjson::ondemand::object obj;
						if (val.get_object().get(obj)) OPCPP_UNLIKELY
							return false;

						// Peek for "$type" field to instantiate derived runtime type
						std::string_view type_name;
						const auto type_error = obj["$type"].get_string().get(type_name);
						if (type_error && type_error != ::simdjson::NO_SUCH_FIELD) return false;
						const bool has_type = !type_error;
						obj.reset();

						std::unique_ptr<T> candidate;
						const json_type_desc* td = NULL;
						void* target_ptr = NULL;

						if (has_type)
						{
							std::string tn(type_name.data(), type_name.size());
							::opcpp::registration::class_type* ct = ::opcpp::registration::class_tracker::get_type(tn);
							if (!ct) OPCPP_UNLIKELY
								return false;
							auto* created = ct->new_instance();
							if (!created) OPCPP_UNLIKELY
								return false;
							T* casted = ::opcpp::casting::class_cast<T>(created);
							if (!casted) OPCPP_UNLIKELY
							{
								delete created;
								return false;
							}
							td = class_json_registry::find(ct);
							if (td && td->from_class_base)
								target_ptr = (*td->from_class_base)(created);
							else
							{
								td = json_type_desc_accessor<T>::get();
								target_ptr = casted;
							}
							candidate.reset(casted);
						}
						else
						{
							if constexpr (std::is_default_constructible<T>::value && !std::is_abstract<T>::value)
							{
								candidate.reset(new T());
								td = json_type_desc_accessor<T>::get();
								target_ptr = candidate.get();
							}
							else
							{
								return false;
							}
						}

						if (!td || !target_ptr) OPCPP_UNLIKELY
							return false;
						if (!read_object(ctx, obj, target_ptr, *td)) return false;
						out = candidate.release();
						return true;
					}
				};

				// C-style array T[N]
				template<typename T, size_t N>
				struct json_codec_ops<T[N], void>
				{
					static void write(write_ctx& ctx, const T (&arr)[N])
					{
						ctx.write_char('[');
						for (size_t i = 0u; i < N; ++i)
						{
							if (i > 0u) ctx.write_char(',');
							write_value(ctx, arr[i]);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, T (&arr)[N])
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						size_t i = 0u;
						for (auto elem_res : jarr)
						{
							if (i >= N) OPCPP_UNLIKELY
								return false;
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							if (!read_value(ctx, ev, arr[i])) OPCPP_UNLIKELY
								return false;
							++i;
						}
						return i == N;
					}
				};

				// std::array<T, N>
				template<typename T, size_t N>
				struct json_codec_ops<std::array<T, N>, void>
				{
					static void write(write_ctx& ctx, const std::array<T, N>& arr)
					{
						ctx.write_char('[');
						for (size_t i = 0u; i < N; ++i)
						{
							if (i > 0u) ctx.write_char(',');
							write_value(ctx, arr[i]);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::array<T, N>& arr)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						size_t i = 0u;
						for (auto elem_res : jarr)
						{
							if (i >= N) OPCPP_UNLIKELY
								return false;
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							if (!read_value(ctx, ev, arr[i])) OPCPP_UNLIKELY
								return false;
							++i;
						}
						return i == N;
					}
				};

				// std::vector<T>
				template<typename T, typename Alloc, class Enable = void>
				struct vector_writer
				{
					template<class Container>
					static void write(write_ctx& ctx, const Container& vec)
					{
						ctx.write_char('[');
						const size_t n = vec.size();
						for (size_t i = 0u; i < n; ++i)
						{
							if (i > 0u) ctx.write_char(',');
							if constexpr (std::is_same<T, bool>::value)
								ctx.write_bool(static_cast<bool>(vec[i]));
							else
								write_value(ctx, vec[i]);
						}
						ctx.write_char(']');
					}
				};

				template<typename T, typename Alloc>
				struct json_codec_ops<std::vector<T, Alloc>, void> : vector_writer<T, Alloc>
				{
					template<class Input, class Container>
					static bool read(read_ctx& ctx, Input& val, Container& vec)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						vec.clear();
						for (auto elem_res : jarr)
						{
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							if constexpr (std::is_same<T, bool>::value)
							{
								bool b = false;
								if (ev.get_bool().get(b)) OPCPP_UNLIKELY
									return false;
								vec.push_back(b);
							}
							else
							{
								vec.emplace_back();
								if (!read_value(ctx, ev, vec.back())) OPCPP_UNLIKELY
									return false;
							}
						}
						return true;
					}
				};

				// std::deque<T>
				template<typename T, typename Alloc>
				struct json_codec_ops<std::deque<T, Alloc>, void>
				{
					static void write(write_ctx& ctx, const std::deque<T, Alloc>& d)
					{
						ctx.write_char('[');
						for (size_t i = 0u; i < d.size(); ++i)
						{
							if (i > 0u) ctx.write_char(',');
							write_value(ctx, d[i]);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::deque<T, Alloc>& d)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						d.clear();
						for (auto elem_res : jarr)
						{
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							d.emplace_back();
							if (!read_value(ctx, ev, d.back())) OPCPP_UNLIKELY
								return false;
						}
						return true;
					}
				};

				// std::list<T>
				template<typename T, typename Alloc>
				struct json_codec_ops<std::list<T, Alloc>, void>
				{
					static void write(write_ctx& ctx, const std::list<T, Alloc>& lst)
					{
						ctx.write_char('[');
						bool first = true;
						for (const auto& item : lst)
						{
							if (!first) ctx.write_char(',');
							first = false;
							write_value(ctx, item);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::list<T, Alloc>& lst)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						lst.clear();
						for (auto elem_res : jarr)
						{
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							lst.emplace_back();
							if (!read_value(ctx, ev, lst.back())) OPCPP_UNLIKELY
								return false;
						}
						return true;
					}
				};

				// std::set<T> & std::unordered_set<T>
				template<typename T, typename Cmp, typename Alloc>
				struct json_codec_ops<std::set<T, Cmp, Alloc>, void>
				{
					static void write(write_ctx& ctx, const std::set<T, Cmp, Alloc>& s)
					{
						ctx.write_char('[');
						bool first = true;
						for (const auto& item : s)
						{
							if (!first) ctx.write_char(',');
							first = false;
							write_value(ctx, item);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::set<T, Cmp, Alloc>& s)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						s.clear();
						for (auto elem_res : jarr)
						{
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							T item{};
							if (!read_value(ctx, ev, item)) OPCPP_UNLIKELY
								return false;
							s.insert(std::move(item));
						}
						return true;
					}
				};

				template<typename T, typename Hash, typename Eq, typename Alloc>
				struct json_codec_ops<std::unordered_set<T, Hash, Eq, Alloc>, void>
				{
					static void write(write_ctx& ctx, const std::unordered_set<T, Hash, Eq, Alloc>& s)
					{
						ctx.write_char('[');
						bool first = true;
						for (const auto& item : s)
						{
							if (!first) ctx.write_char(',');
							first = false;
							write_value(ctx, item);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::unordered_set<T, Hash, Eq, Alloc>& s)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						s.clear();
						for (auto elem_res : jarr)
						{
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							T item{};
							if (!read_value(ctx, ev, item)) OPCPP_UNLIKELY
								return false;
							s.insert(std::move(item));
						}
						return true;
					}
				};

				// std::pair<A, B>
				template<typename A, typename B>
				struct json_codec_ops<std::pair<A, B>, void>
				{
					static void write(write_ctx& ctx, const std::pair<A, B>& p)
					{
						ctx.write_char('[');
						write_value(ctx, p.first);
						ctx.write_char(',');
						write_value(ctx, p.second);
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::pair<A, B>& p)
					{
						::simdjson::ondemand::array jarr;
						if (val.get_array().get(jarr)) OPCPP_UNLIKELY
							return false;
						int idx = 0;
						for (auto elem_res : jarr)
						{
							::simdjson::ondemand::value ev;
							if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
								return false;
							if (idx == 0)
							{
								if (!read_value(ctx, ev, p.first)) OPCPP_UNLIKELY
									return false;
							}
							else if (idx == 1)
							{
								if (!read_value(ctx, ev, p.second)) OPCPP_UNLIKELY
									return false;
							}
							++idx;
						}
						return idx == 2;
					}
				};

				// std::map<K, V> (string keys -> JSON object, non-string keys -> [[k, v], ...])
				template<typename K, typename V, typename Cmp, typename Alloc>
				struct json_codec_ops<std::map<K, V, Cmp, Alloc>, void>
				{
					static void write(write_ctx& ctx, const std::map<K, V, Cmp, Alloc>& m)
					{
						if constexpr (std::is_same<K, std::string>::value)
						{
							ctx.write_char('{');
							++ctx.depth;
							bool first = true;
							for (const auto& kv : m)
							{
								if (!first) ctx.write_char(',');
								first = false;
								ctx.write_newline_indent();
								ctx.write_string_view(kv.first);
								ctx.write_colon();
								write_value(ctx, kv.second);
							}
							--ctx.depth;
							if (!first) ctx.write_newline_indent();
							ctx.write_char('}');
						}
						else
						{
							ctx.write_char('[');
							bool first = true;
							for (const auto& kv : m)
							{
								if (!first) ctx.write_char(',');
								first = false;
								ctx.write_char('[');
								write_value(ctx, kv.first);
								ctx.write_char(',');
								write_value(ctx, kv.second);
								ctx.write_char(']');
							}
							ctx.write_char(']');
						}
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::map<K, V, Cmp, Alloc>& m)
					{
						m.clear();
						if constexpr (std::is_same<K, std::string>::value)
						{
							::simdjson::ondemand::object obj;
							if (val.get_object().get(obj)) OPCPP_UNLIKELY
								return false;
							for (auto fres : obj)
							{
								::simdjson::ondemand::field jf;
								if (std::move(fres).get(jf)) OPCPP_UNLIKELY
									return false;
								std::string_view ksv;
								if (jf.unescaped_key().get(ksv)) OPCPP_UNLIKELY
									return false;
								auto& ev = jf.value();
								V& slot = m[std::string(ksv.data(), ksv.size())];
								if (!read_value(ctx, ev, slot)) OPCPP_UNLIKELY
									return false;
							}
							return true;
						}
						else
						{
							::simdjson::ondemand::array jarr;
							if (val.get_array().get(jarr)) OPCPP_UNLIKELY
								return false;
							for (auto elem_res : jarr)
							{
								::simdjson::ondemand::value ev;
								if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
									return false;
								std::pair<K, V> kv{};
								if (!read_value(ctx, ev, kv)) OPCPP_UNLIKELY
									return false;
								m.emplace(std::move(kv.first), std::move(kv.second));
							}
							return true;
						}
					}
				};

				// std::unordered_map<K, V>
				template<typename K, typename V, typename Hash, typename Eq, typename Alloc>
				struct json_codec_ops<std::unordered_map<K, V, Hash, Eq, Alloc>, void>
				{
					static void write(write_ctx& ctx, const std::unordered_map<K, V, Hash, Eq, Alloc>& m)
					{
						if constexpr (std::is_same<K, std::string>::value)
						{
							ctx.write_char('{');
							++ctx.depth;
							bool first = true;
							for (const auto& kv : m)
							{
								if (!first) ctx.write_char(',');
								first = false;
								ctx.write_newline_indent();
								ctx.write_string_view(kv.first);
								ctx.write_colon();
								write_value(ctx, kv.second);
							}
							--ctx.depth;
							if (!first) ctx.write_newline_indent();
							ctx.write_char('}');
						}
						else
						{
							ctx.write_char('[');
							bool first = true;
							for (const auto& kv : m)
							{
								if (!first) ctx.write_char(',');
								first = false;
								ctx.write_char('[');
								write_value(ctx, kv.first);
								ctx.write_char(',');
								write_value(ctx, kv.second);
								ctx.write_char(']');
							}
							ctx.write_char(']');
						}
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::unordered_map<K, V, Hash, Eq, Alloc>& m)
					{
						m.clear();
						if constexpr (std::is_same<K, std::string>::value)
						{
							::simdjson::ondemand::object obj;
							if (val.get_object().get(obj)) OPCPP_UNLIKELY
								return false;
							for (auto fres : obj)
							{
								::simdjson::ondemand::field jf;
								if (std::move(fres).get(jf)) OPCPP_UNLIKELY
									return false;
								std::string_view ksv;
								if (jf.unescaped_key().get(ksv)) OPCPP_UNLIKELY
									return false;
								auto& ev = jf.value();
								V& slot = m[std::string(ksv.data(), ksv.size())];
								if (!read_value(ctx, ev, slot)) OPCPP_UNLIKELY
									return false;
							}
							return true;
						}
						else
						{
							::simdjson::ondemand::array jarr;
							if (val.get_array().get(jarr)) OPCPP_UNLIKELY
								return false;
							for (auto elem_res : jarr)
							{
								::simdjson::ondemand::value ev;
								if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
									return false;
								std::pair<K, V> kv{};
								if (!read_value(ctx, ev, kv)) OPCPP_UNLIKELY
									return false;
								m.emplace(std::move(kv.first), std::move(kv.second));
							}
							return true;
						}
					}
				};

				// std::optional<T>
				template<typename T>
				struct json_codec_ops<std::optional<T>, void>
				{
					static void write(write_ctx& ctx, const std::optional<T>& opt)
					{
						if (!opt.has_value())
							ctx.write_null();
						else
							write_value(ctx, *opt);
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::optional<T>& opt)
					{
						bool is_null = false;
						if (val.is_null().get(is_null)) OPCPP_UNLIKELY
							return false;
						if (is_null)
						{
							opt.reset();
							return true;
						}
						opt.emplace();
						return read_value(ctx, val, *opt);
					}
				};

				// std::unique_ptr<T>
				template<typename T, typename Del>
				struct json_codec_ops<std::unique_ptr<T, Del>, void>
				{
					static void write(write_ctx& ctx, const std::unique_ptr<T, Del>& up)
					{
						if (!up)
							ctx.write_null();
						else if constexpr (::opcpp::metadata::is_opclass<T>::value != 0)
						{
							T* raw = up.get();
							json_codec_ops<T*>::write(ctx, raw);
						}
						else
							write_value(ctx, *up);
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::unique_ptr<T, Del>& up)
					{
						bool is_null = false;
						if (val.is_null().get(is_null)) OPCPP_UNLIKELY
							return false;
						if (is_null)
						{
							up.reset();
							return true;
						}
						if constexpr (::opcpp::metadata::is_opclass<T>::value != 0)
						{
							T* raw = NULL;
							if (!json_codec_ops<T*>::read(ctx, val, raw)) OPCPP_UNLIKELY
								return false;
							up.reset(raw);
							return true;
						}
						else if constexpr (std::is_default_constructible<T>::value)
						{
							std::unique_ptr<T, Del> tmp(new T());
							if (!read_value(ctx, val, *tmp)) OPCPP_UNLIKELY
								return false;
							up = std::move(tmp);
							return true;
						}
						else
						{
							return false;
						}
					}
				};

				// std::shared_ptr<T>
				template<typename T>
				struct json_codec_ops<std::shared_ptr<T>, void>
				{
					static void write(write_ctx& ctx, const std::shared_ptr<T>& sp)
					{
						if (!sp)
							ctx.write_null();
						else if constexpr (::opcpp::metadata::is_opclass<T>::value != 0)
						{
							T* raw = sp.get();
							json_codec_ops<T*>::write(ctx, raw);
						}
						else
							write_value(ctx, *sp);
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::shared_ptr<T>& sp)
					{
						bool is_null = false;
						if (val.is_null().get(is_null)) OPCPP_UNLIKELY
							return false;
						if (is_null)
						{
							sp.reset();
							return true;
						}
						if constexpr (::opcpp::metadata::is_opclass<T>::value != 0)
						{
							T* raw = NULL;
							if (!json_codec_ops<T*>::read(ctx, val, raw)) OPCPP_UNLIKELY
								return false;
							sp.reset(raw);
							return true;
						}
						else if constexpr (std::is_default_constructible<T>::value)
						{
							std::shared_ptr<T> tmp = std::make_shared<T>();
							if (!read_value(ctx, val, *tmp)) OPCPP_UNLIKELY
								return false;
							sp = std::move(tmp);
							return true;
						}
						else
						{
							return false;
						}
					}
				};

			#ifdef OPCPP_CXX20
				// std::span<T, Extent>
				template<typename T, size_t Extent>
				struct json_codec_ops<std::span<T, Extent>, void>
				{
					static void write(write_ctx& ctx, std::span<T, Extent> sp)
					{
						ctx.write_char('[');
						for (size_t i = 0u; i < sp.size(); ++i)
						{
							if (i > 0u) ctx.write_char(',');
							write_value(ctx, sp[i]);
						}
						ctx.write_char(']');
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, std::span<T, Extent>& sp)
					{
						if constexpr (std::is_const<T>::value)
						{
							return false;
						}
						else
						{
							::simdjson::ondemand::array jarr;
							if (val.get_array().get(jarr)) OPCPP_UNLIKELY
								return false;
							size_t i = 0u;
							for (auto elem_res : jarr)
							{
								if (i >= sp.size()) OPCPP_UNLIKELY
									return false;
								::simdjson::ondemand::value ev;
								if (std::move(elem_res).get(ev)) OPCPP_UNLIKELY
									return false;
								if (!read_value(ctx, ev, sp[i])) OPCPP_UNLIKELY
									return false;
								++i;
							}
							if constexpr (Extent == std::dynamic_extent)
								sp = sp.first(i);
							else if (i != Extent) OPCPP_UNLIKELY
								return false;
							return true;
						}
					}
				};
			#endif

				template<typename T, typename Enable = void>
				struct is_soa_container : std::false_type {};

			#ifdef OPCPP_SOA_DOH
				template<typename T>
				struct is_soa_container<T, std::void_t<typename T::value_type, typename T::view_type>>
					: std::integral_constant<bool,
						(::opcpp::is_soa<typename T::value_type>::value)
						&& std::is_same<T, typename ::opcpp::SoATraits<typename T::value_type>::SoA>::value>
				{};
			#endif

				// SoA JSON specialization hook (specialized per `SoA opstruct` below)
				template<typename T>
				struct soa_json_ops
				{
					static constexpr bool enabled = false;
				};

				// SoA container field codec (allows `Particle::SoA` as a reflected member)
				template<typename T>
				struct json_codec_ops<T, typename std::enable_if<is_soa_container<T>::value>::type>
				{
					static void write(write_ctx& ctx, const T& soa)
					{
						soa_json_ops<typename T::value_type>::save_columns(ctx, soa);
					}

					template<class Input>
					static bool read(read_ctx& ctx, Input& val, T& soa)
					{
						::simdjson::ondemand::json_type jt;
						if (val.type().get(jt)) OPCPP_UNLIKELY
							return false;
						if (jt == ::simdjson::ondemand::json_type::object)
						{
							::simdjson::ondemand::object obj;
							if (val.get_object().get(obj)) OPCPP_UNLIKELY
								return false;
							return soa_json_ops<typename T::value_type>::load_columns(ctx, soa, obj);
						}
						if (jt == ::simdjson::ondemand::json_type::array)
						{
							::simdjson::ondemand::array arr;
							if (val.get_array().get(arr)) OPCPP_UNLIKELY
								return false;
							return soa_json_ops<typename T::value_type>::load_rows(ctx, soa, arr);
						}
						return false;
					}
				};

				// Primary empty field-array storage (used automatically for 0-field opclass/opstruct)
				template<typename T>
				struct json_fields_storage
				{
					static constexpr unsigned int count = 0u;
					static constexpr const json_field_desc* ptr() { return NULL; }
				};

				// Project-specific selectors can expose a string or an STL vector
				// (e.g. opString and opArray). Reuse their typed codec without
				// guessing the wrapper's layout or serializing the wrapper bytes.
				template<typename T, typename Enable>
				struct json_codec_ops
				{
					using access = typename ::opcpp::accessors::selector<T>::type;
					static constexpr bool supported =
						std::is_base_of_v<::opcpp::accessors::string_info, access> ||
						std::is_base_of_v<::opcpp::accessors::wstring_info, access> ||
						std::is_base_of_v<::opcpp::accessors::vector_info, access>;

					static decltype(auto) payload(access& field)
					{
						if constexpr (std::is_base_of_v<::opcpp::accessors::string_info, access>)
							return field.get_string();
						else if constexpr (std::is_base_of_v<::opcpp::accessors::wstring_info, access>)
							return field.get_wstring();
						else
							return *static_cast<typename access::containertype*>(field.address());
					}
					static void write(write_ctx& ctx, const T& value)
					{
						if constexpr (supported)
						{
							auto field = ::opcpp::accessors::build_accessor(const_cast<T&>(value));
							write_value(ctx, payload(field));
						}
						else ctx.write_null();
					}
					template<class Input>
					static bool read(read_ctx& ctx, Input& val, T& value)
					{
						if constexpr (supported)
						{
							auto field = ::opcpp::accessors::build_accessor(value);
							return read_value(ctx, val, payload(field));
						}
						else return false;
					}
				};

				template<typename T>
				inline void write_value(write_ctx& ctx, const T& value)
				{
					typedef typename std::remove_cv<T>::type clean_t;
					json_codec_ops<clean_t>::write(ctx, value);
				}

				template<typename Input, typename T>
				inline bool read_value(read_ctx& ctx, Input& val, T& value)
				{
					typedef typename std::remove_cv<T>::type clean_t;
					return json_codec_ops<clean_t>::read(ctx, val, value);
				}

			}

			//----------------------------------------------------------
			// Public High-Level JSON API
			//----------------------------------------------------------

			template<typename T>
			[[nodiscard]] inline const json_type_desc* get_json_type_desc()
			{
				return detail::json_type_desc_accessor< typename std::remove_cv<T>::type >::get();
			}

			template<typename T, std::enable_if_t<!std::is_same_v<T, json_write_options>, int> = 0>
			inline void save_json(std::string& out, const T& value, const json_write_options& opts = json_write_options())
			{
				write_ctx ctx(out, opts);
				detail::write_value(ctx, value);
			}

			template<typename T>
			[[nodiscard]] inline std::string save_json(const T& value, const json_write_options& opts = json_write_options())
			{
				std::string out;
				out.reserve(256u);
				save_json(out, value, opts);
				return out;
			}

			template<typename T>
			inline void save_json(std::ostream& out, const T& value, const json_write_options& opts = json_write_options())
			{
				std::string buf = save_json(value, opts);
				out.write(buf.data(), static_cast<std::streamsize>(buf.size()));
			}

			// Explicit SoA row-array serializer (`[{"x":1,"y":2}, ...]`)
			template<typename SoAType>
			inline void save_json_rows(std::string& out, const SoAType& soa, const json_write_options& opts = json_write_options())
			{
				typedef typename std::remove_cv<SoAType>::type clean_t;
				write_ctx ctx(out, opts);
				detail::soa_json_ops<typename clean_t::value_type>::save_rows(ctx, soa);
			}

			template<typename SoAType>
			[[nodiscard]] inline std::string save_json_rows(const SoAType& soa, const json_write_options& opts = json_write_options())
			{
				std::string out;
				out.reserve(256u);
				save_json_rows(out, soa, opts);
				return out;
			}

			// Reusable parser + pre-padded input (zero copy, highest throughput!)
			template<typename T>
			[[nodiscard]] inline bool load_json(
				::simdjson::ondemand::parser& parser,
				::simdjson::padded_string_view padded,
				T& value,
				const json_read_options& opts = json_read_options()
			)
			{
				::simdjson::ondemand::document doc;
				if (parser.iterate(padded).get(doc)) OPCPP_UNLIKELY
					return false;
				read_ctx ctx(opts);
				// A scalar document cannot be converted to an ondemand::value.
				return detail::read_value(ctx, doc, value) && doc.at_end();
			}

			template<typename T>
			[[nodiscard]] inline bool load_json(
				const ::simdjson::padded_string& padded,
				T& value,
				const json_read_options& opts = json_read_options()
			)
			{
				::simdjson::ondemand::parser parser;
				return load_json(parser, ::simdjson::padded_string_view(padded), value, opts);
			}

			template<typename T>
			[[nodiscard]] inline bool load_json(
				std::string_view json_text,
				T& value,
				const json_read_options& opts = json_read_options()
			)
			{
				::simdjson::padded_string padded(json_text.data(), json_text.size());
				return load_json(padded, value, opts);
			}

			template<typename T>
			[[nodiscard]] inline bool load_json(const char* text, T& value,
				const json_read_options& opts = json_read_options())
			{
				return text && load_json(std::string_view(text), value, opts);
			}

			template<typename T>
			[[nodiscard]] inline bool load_json(
				const std::string& json_text,
				T& value,
				const json_read_options& opts = json_read_options()
			)
			{
				return load_json(std::string_view(json_text), value, opts);
			}

			template<typename T>
			[[nodiscard]] inline bool load_json(
				std::istream& in,
				T& value,
				const json_read_options& opts = json_read_options()
			)
			{
				std::string buf(
					(std::istreambuf_iterator<char>(in)),
					std::istreambuf_iterator<char>()
				);
				return load_json(std::string_view(buf), value, opts);
			}
		}

		namespace visitors
		{
			class json_save_archiver
			{
			public:
				explicit json_save_archiver(std::ostream& in_out, const ::opcpp::json::json_write_options& in_opts = ::opcpp::json::json_write_options())
					: out_stream(&in_out), out_str(NULL), opts(in_opts)
				{}

				explicit json_save_archiver(std::string& in_out, const ::opcpp::json::json_write_options& in_opts = ::opcpp::json::json_write_options())
					: out_stream(NULL), out_str(&in_out), opts(in_opts)
				{}

				template<typename T>
				void save(const T& data)
				{
					if (out_str)
						::opcpp::json::save_json(*out_str, data, opts);
					else if (out_stream)
						::opcpp::json::save_json(*out_stream, data, opts);
				}

				template<typename T>
				json_save_archiver& operator<<(const T& data)
				{
					save(data);
					return *this;
				}

			private:
				std::ostream*                   out_stream;
				std::string*                    out_str;
				::opcpp::json::json_write_options opts;
			};

			class json_load_archiver
			{
			public:
				explicit json_load_archiver(std::istream& in_stream, const ::opcpp::json::json_read_options& in_opts = ::opcpp::json::json_read_options())
					:
					padded([&]() {
						std::string buf((std::istreambuf_iterator<char>(in_stream)), std::istreambuf_iterator<char>());
						return ::simdjson::padded_string(buf.data(), buf.size());
					}()),
					opts(in_opts),
					last_ok(true)
				{}

				explicit json_load_archiver(std::string_view json_text, const ::opcpp::json::json_read_options& in_opts = ::opcpp::json::json_read_options())
					:
					padded(json_text.data(), json_text.size()),
					opts(in_opts),
					last_ok(true)
				{}

				template<typename T>
				bool load(T& data)
				{
					last_ok = ::opcpp::json::load_json(parser, ::simdjson::padded_string_view(padded), data, opts);
					return last_ok;
				}

				template<typename T>
				json_load_archiver& operator>>(T& data)
				{
					(void)load(data);
					return *this;
				}

				[[nodiscard]] bool ok() const { return last_ok; }

			private:
				::simdjson::ondemand::parser    parser;
				::simdjson::padded_string       padded;
				::opcpp::json::json_read_options opts;
				bool                            last_ok;
			};
		}
	}

	#define OPCPP_JSON_FIELD_SPEC_NORMAL(TAG, CLS, MEM) \
		template<> struct json_field_spec< TAG > { \
			typedef decltype(CLS::MEM) raw_type; \
			typedef typename std::remove_cv<raw_type>::type clean_type; \
			static constexpr unsigned int offset() { return OPCPP_OFFSETOF(CLS, MEM); } \
			static constexpr unsigned int flags() { \
				return (::opcpp::metadata::is_transient< TAG >::value ? ::opcpp::json::JF_Transient : 0u) \
				     | (std::is_const<raw_type>::value ? ::opcpp::json::JF_ReadOnly : 0u); \
			} \
			static constexpr const ::opcpp::json::json_codec* codec() { \
				return ::opcpp::json::detail::codec_holder<clean_type>::get(); \
			} \
		};

	#define OPCPP_JSON_FIELD_ENTRY(TAG, NAME_LIT) \
		::opcpp::json::json_field_desc( \
			::opcpp::json::detail::pick_field_name(::opcpp::metadata::reflect_name< TAG >::get_name(), NAME_LIT), \
			::opcpp::json::detail::json_field_spec< TAG >::offset(), \
			::opcpp::json::detail::json_field_spec< TAG >::flags(), \
			::opcpp::json::detail::json_field_spec< TAG >::codec() \
		)

	#endif //OPCPP_JSON_ARCHIVER_DOH
}

code source
{
	#ifdef OPCPP_SIMDJSON_SOURCE
		#if defined(OPCPP_SIMDJSON_SOURCE_PATH)
			#include OPCPP_SIMDJSON_SOURCE_PATH
		#elif defined(__has_include)
			#if __has_include("simdjson/simdjson.cpp")
				#include "simdjson/simdjson.cpp"
			#elif __has_include("simdjson.cpp")
				#include "simdjson.cpp"
			#elif __has_include("../headers/simdjson/simdjson.cpp")
				#include "../headers/simdjson/simdjson.cpp"
			#else
				#include "simdjson/simdjson.cpp"
			#endif
		#else
			#include "simdjson/simdjson.cpp"
		#endif
	#endif
}

//==========================================
// Emit .rdata JSON reflection tables for opclass and opstruct
// (works across Standard, Compact, and Direct dialects)
//==========================================

opmacro add_json_reflection(category_name, is_class_flag)
{
	category category_name
	{
		location body
		{
			note json_friend;
		}

		location footer
		{
			note json_accessor;
		}

		location sourceheading
		{
			datamap json_spec_normal
			{
				is not native;
				is not data_bits();
				is not data_reference;
				is not static;
				is not opstatic;
			}

			datamap json_spec_bits
			{
				is not native;
				is data_bits();
			}

			datamap json_spec_ref
			{
				is not native;
				is data_reference;
				is not static;
				is not opstatic;
			}

			datamap json_spec_static
			{
				is not native;
				is static or opstatic;
				is not data_bits();
				is not data_reference;
			}
		}

		location source
		{
			datamap json_fields
			{
				is not native;
			}

			note json_type_desc_def;
		}
	};

	note category_name::body::json_friend()
	{
		template<class OPCPP_JSON_TAG> friend struct ::opcpp::json::detail::json_field_spec;
	}

	note category_name::footer::json_accessor(scope, class_name)
	{
		namespace opcpp
		{
			namespace json
			{
				namespace detail
				{
					template<>
					struct [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] OPCPP_API json_type_desc_accessor< scope::class_name >
					{
						[[nodiscard]] static const ::opcpp::json::json_type_desc* get();
					};
				}
			}
		}
	}

	note category_name::sourceheading::json_spec_normal::start()
	{
		namespace opcpp
		+{}
		namespace json
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::json_spec_normal::mapping(scope, class_name, alt_scope, alt_class_name, member_name)
	{
		OPCPP_JSON_FIELD_SPEC_NORMAL(::opcpp::fields alt_scope::alt_class_name::member_name, scope::class_name, member_name)
	}

	note category_name::sourceheading::json_spec_normal::end()
	{
		-{}
		-{}
		-{}
	}

	note category_name::sourceheading::json_spec_bits::start()
	{
		namespace opcpp
		+{}
		namespace json
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::json_spec_bits::mapping(scope, class_name, alt_scope, alt_class_name, member_name, data_type)
	{
		template<>
		struct json_field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
		{
			static constexpr unsigned int offset() { return 0u; }
			static constexpr unsigned int flags()
			{
				return ::opcpp::json::JF_DirectFn
				     | (::opcpp::metadata::is_transient< ::opcpp::fields alt_scope::alt_class_name::member_name >::value ? ::opcpp::json::JF_Transient : 0u);
			}
			static void write_bits(::opcpp::json::write_ctx& ctx, const void* obj)
			{
				const scope::class_name* o = static_cast<const scope::class_name*>(obj);
				data_type tmp = o->member_name;
				::opcpp::json::detail::write_value(ctx, tmp);
			}
			static bool read_bits(::opcpp::json::read_ctx& ctx, ::simdjson::ondemand::value& val, void* obj)
			{
				scope::class_name* o = static_cast<scope::class_name*>(obj);
				data_type tmp{};
				if (!::opcpp::json::detail::read_value(ctx, val, tmp)) OPCPP_UNLIKELY
					return false;
				o->member_name = tmp;
				return true;
			}
			static inline const ::opcpp::json::json_codec c = { &write_bits, &read_bits };
			static constexpr const ::opcpp::json::json_codec* codec() { return &c; }
		};
	}

	note category_name::sourceheading::json_spec_bits::end()
	{
		-{}
		-{}
		-{}
	}

	note category_name::sourceheading::json_spec_ref::start()
	{
		namespace opcpp
		+{}
		namespace json
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::json_spec_ref::mapping(scope, class_name, alt_scope, alt_class_name, member_name)
	{
		template<>
		struct json_field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
		{
			typedef typename std::remove_reference<decltype(scope::class_name::member_name)>::type val_type;
			static constexpr unsigned int offset() { return 0u; }
			static constexpr unsigned int flags()
			{
				return ::opcpp::json::JF_DirectFn
				     | (::opcpp::metadata::is_transient< ::opcpp::fields alt_scope::alt_class_name::member_name >::value ? ::opcpp::json::JF_Transient : 0u)
				     | (std::is_const<val_type>::value ? ::opcpp::json::JF_ReadOnly : 0u);
			}
			static void write_ref(::opcpp::json::write_ctx& ctx, const void* obj)
			{
				const scope::class_name* o = static_cast<const scope::class_name*>(obj);
				::opcpp::json::detail::write_value(ctx, o->member_name);
			}
			static bool read_ref(::opcpp::json::read_ctx& ctx, ::simdjson::ondemand::value& val, void* obj)
			{
				if constexpr (std::is_const<val_type>::value)
					return true;
				else
				{
					scope::class_name* o = static_cast<scope::class_name*>(obj);
					return ::opcpp::json::detail::read_value(ctx, val, o->member_name);
				}
			}
			static inline const ::opcpp::json::json_codec c = { &write_ref, &read_ref };
			static constexpr const ::opcpp::json::json_codec* codec() { return &c; }
		};
	}

	note category_name::sourceheading::json_spec_ref::end()
	{
		-{}
		-{}
		-{}
	}

	note category_name::sourceheading::json_spec_static::start()
	{
		namespace opcpp
		+{}
		namespace json
		+{}
		namespace detail
		+{}
	}

	note category_name::sourceheading::json_spec_static::mapping(alt_scope, alt_class_name, member_name)
	{
		template<>
		struct json_field_spec< ::opcpp::fields alt_scope::alt_class_name::member_name >
		{
			static constexpr unsigned int offset() { return 0u; }
			static constexpr unsigned int flags()  { return ::opcpp::json::JF_Static; }
			static constexpr const ::opcpp::json::json_codec* codec() { return NULL; }
		};
	}

	note category_name::sourceheading::json_spec_static::end()
	{
		-{}
		-{}
		-{}
	}

	note category_name::source::json_fields::start(scope, class_name)
	{
		namespace opcpp
		+{}
		namespace json
		+{}
		namespace detail
		+{}
		template<>
		struct [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] json_fields_storage< scope::class_name >
		+{}
			[[opcpp::generated]] static inline const ::opcpp::json::json_field_desc fields[] =
			+{}
	}

	note category_name::source::json_fields::mapping(alt_scope, alt_class_name, member_name)
	{
				OPCPP_JSON_FIELD_ENTRY(::opcpp::fields alt_scope::alt_class_name::member_name, ``member_name``),
	}

	note category_name::source::json_fields::end(map_count)
	{
			-{};
			static constexpr unsigned int count = map_count;
			static constexpr const ::opcpp::json::json_field_desc* ptr() { return fields; }
		-{};
		-{}
		-{}
		-{}
	}

	note category_name::source::json_type_desc_def(scope, alt_scope, alt_namespace_start, alt_namespace_end, class_name, alt_class_name)
	{
		namespace opcpp
		{
			namespace json
			{
				namespace tables
				{
					alt_namespace_start
					namespace alt_class_name
					{
						typedef scope::class_name Type;
						typedef ::opcpp::json::detail::extract_reflected_parent<Type>::type Parent;

						[[opcpp::generated]] static const ::opcpp::json::json_type_desc desc(
							``class_name``,
							::opcpp::json::detail::json_fields_storage<Type>::count,
							(is_class_flag != 0u),
							::opcpp::json::detail::select_json_parent_fn<Parent>::get(),
							::opcpp::json::detail::json_fields_storage<Type>::ptr(),
							::opcpp::json::detail::select_json_upcast_fn<Type, Parent>::get(),
							::opcpp::json::detail::select_json_class_base_ops<Type, (is_class_flag != 0u)>::from_fn(),
							::opcpp::json::detail::select_json_class_base_ops<Type, (is_class_flag != 0u)>::to_fn()
						);
					}
					alt_namespace_end
				}

				namespace detail
				{
					const ::opcpp::json::json_type_desc* json_type_desc_accessor< scope::class_name >::get()
					{
						return &::opcpp::json::tables alt_scope::alt_class_name::desc;
					}
				}
			}
		}
	}
};

expand add_json_reflection(opclass, 1u);
expand add_json_reflection(opstruct, 0u);

// Register opclass types for polymorphic `opclass*` JSON save/load
category opclass
{
	location source
	{
		note json_poly_register;
	}
};

note opclass::source::json_poly_register(scope, alt_scope, alt_namespace_start, alt_namespace_end, class_name, alt_class_name)
{
	namespace opcpp
	{
		namespace json
		{
			namespace tables
			{
				alt_namespace_start
				namespace alt_class_name
				{
					static const ::opcpp::registration::class_type* get_ct_thunk()
					{
						return ::opcpp::registration::get_class_type< scope::class_name >::get();
					}
					static ::opcpp::json::detail::class_json_auto_register poly_reg(&get_ct_thunk, &desc);
				}
				alt_namespace_end
			}
		}
	}
}

//==========================================
// Native Columnar & Row JSON support for `SoA opstruct`
//==========================================

category opstruct
{
	location footer
	{
		datamap soa_json_save_cols  { is SoA; is not native; is not static; is not opstatic; }
		datamap soa_json_save_rows  { is SoA; is not native; is not static; is not opstatic; }
		datamap soa_json_load_cols  { is SoA; is not native; is not static; is not opstatic; }
	}
};

note opstruct::footer::soa_json_save_cols::start(scope, class_name)
{
	namespace opcpp
	+{}
	namespace json
	+{}
	namespace detail
	+{}
	template<>
	struct [[opcpp::generated, opcpp::soa_of(scope::class_name)]] soa_json_ops< scope::class_name >
	+{}
		static constexpr bool enabled = true;
		// This map and json_fields have the same declaration order. Static
		// fields have a descriptor but no column in the SoA.
		static const json_field_desc* fields()
		{
			return json_type_desc_accessor< scope::class_name >::get()->fields;
		}
		static const json_field_desc& next_field(const json_field_desc*& cursor)
		{
			while (cursor->is_static()) ++cursor;
			return *cursor++;
		}
		typedef ::opcpp::SoATraits< scope::class_name >::SoA       SoA;
		typedef ::opcpp::SoATraits< scope::class_name >::ConstView ConstView;

		static void save_columns(write_ctx& ctx, const ConstView& v)
		+{}
			ctx.write_char('{');
			++ctx.depth;
			bool first = true;
			const auto* cursor = fields();
}

note opstruct::footer::soa_json_save_cols::mapping(member_name)
{
			if (const auto& field = next_field(cursor); !ctx.opts.skip_transient || !field.is_transient())
			{

				if (!first) ctx.write_char(',');
				first = false;
				ctx.write_newline_indent();
				ctx.write_key(field.name, field.name_len);
				ctx.write_char('[');
				for (size_t _i = 0u; _i < v.size(); ++_i)
				{
					if (_i > 0u) ctx.write_char(',');
					write_value(ctx, v.member_name[_i]);
				}
				ctx.write_char(']');
			}
}

note opstruct::footer::soa_json_save_cols::end()
{
			--ctx.depth;
			if (!first) ctx.write_newline_indent();
			ctx.write_char('}');
		-{}
}

note opstruct::footer::soa_json_save_rows::start()
{
		static void save_rows(write_ctx& ctx, const ConstView& v)
		+{}
			ctx.write_char('[');
			++ctx.depth;
			for (size_t _i = 0u; _i < v.size(); ++_i)
			+{}
				if (_i > 0u) ctx.write_char(',');
				ctx.write_newline_indent();
				ctx.write_char('{');
				++ctx.depth;
				bool first = true;
				const auto* cursor = fields();
}

note opstruct::footer::soa_json_save_rows::mapping(member_name)
{
				if (const auto& field = next_field(cursor); !ctx.opts.skip_transient || !field.is_transient())
				{

					if (!first) ctx.write_char(',');
					first = false;
					ctx.write_newline_indent();
					ctx.write_key(field.name, field.name_len);
					write_value(ctx, v.member_name[_i]);
				}
}

note opstruct::footer::soa_json_save_rows::end()
{
				--ctx.depth;
				if (!first) ctx.write_newline_indent();
				ctx.write_char('}');
			-{}
			--ctx.depth;
			if (!v.empty()) ctx.write_newline_indent();
			ctx.write_char(']');
		-{}
}

note opstruct::footer::soa_json_load_cols::start()
{
		static bool load_columns(read_ctx& ctx, SoA& result, ::simdjson::ondemand::object& obj)
		+{}
			SoA dst;
			size_t expected_count = 0u;
			bool   has_count      = false;
			for (auto fres : obj)
			+{}
				::simdjson::ondemand::field jf;
				if (std::move(fres).get(jf)) OPCPP_UNLIKELY
					return false;
				std::string_view key;
				if (jf.unescaped_key().get(key)) OPCPP_UNLIKELY
					return false;
				bool matched = false;
				const auto* cursor = fields();
}

note opstruct::footer::soa_json_load_cols::mapping(member_name)
{
				if (!matched)
				{

					const auto& field = next_field(cursor);
					if (key == std::string_view(field.name, field.name_len))
					{
						matched = true;
						if (!ctx.opts.skip_transient || !field.is_transient())
						{
							auto& jval = jf.value();
							if (!read_value(ctx, jval, dst.member_name)) OPCPP_UNLIKELY
								return false;
							if (!has_count) { expected_count = dst.member_name.size(); has_count = true; }
							else if (dst.member_name.size() != expected_count) OPCPP_UNLIKELY
								return false;
						}
					}
				}
}

note opstruct::footer::soa_json_load_cols::end(scope, class_name)
{
				if (!matched && !ctx.opts.allow_unknown_fields) OPCPP_UNLIKELY
					return false;
			-{}
			if (has_count)
			{
				dst.resize(expected_count);
			}
			result = std::move(dst);
			return true;
		-{}

		static bool load_rows(read_ctx& ctx, SoA& result, ::simdjson::ondemand::array& arr)
		+{}
			SoA dst;
			const json_type_desc* td = json_type_desc_accessor< scope::class_name >::get();
			if (!td) OPCPP_UNLIKELY
				return false;
			for (auto elem_res : arr)
			+{}
				::simdjson::ondemand::object row_obj;
				if (elem_res.get_object().get(row_obj)) OPCPP_UNLIKELY
					return false;
				scope::class_name tmp{};
				if (!read_object(ctx, row_obj, &tmp, *td)) OPCPP_UNLIKELY
					return false;
				dst.push_back(std::move(tmp));
			-{}
			result = std::move(dst);
			return true;
		-{}
	-{};
	-{}
	-{}
	-{}
}
