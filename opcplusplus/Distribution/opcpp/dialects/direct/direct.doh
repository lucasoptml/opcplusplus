//****************************************************************
// opC++ Compact Direct-Access & POD Reflection Layer
//
// Provides:
//   - Compile-time POD serializability traits (is_pod_serializable<T>,
//     auto-detected for tightly-packed trivially-copyable opstructs,
//     plus OPCPP_DECLARE_POD_SERIALIZABLE(Type) for custom POD types)
//   - Zero-dynamic-initializer static .rdata type_desc & field_desc tables
//   - Structured public direct-access API under opcpp::direct:
//       get_type_desc<T>()
//       for_each_field(...)
//       find_field_ptr<FieldT>(obj, name)
//       save_object / load_object / save_value / load_value
//       save_binary / load_binary
//   - High-speed type-erased write_sink / read_source with inline
//     flat-buffer fast path and write coalescing for external streams
//   - Shared non-templated bulk-POD fallback visitors for custom
//     selector<T> types (e.g. Beakiez opString/opArray/ref<T>),
//     bitfields, references, and reflected static members
//****************************************************************

extension direct_archive_includes;
extension direct_write_members;
extension direct_read_members;

code heading
{
	#ifndef OPCPP_DIRECT_TABLES_DOH
	#define OPCPP_DIRECT_TABLES_DOH
	extensionpoint direct_archive_includes;

	#include <utility>
	#ifdef OPCPP_CXX11
		#include <array>
	#endif
	#ifdef OPCPP_CXX17
		#include <cstddef>
		#include <string_view>
	#endif
	#ifdef OPCPP_CXX20
		#include <span>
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

	namespace opcpp
	{
		namespace direct
		{
			/// Classification of a reflected field for direct access and serialization.
			enum field_kind
			{
				FK_Unknown         = 0, // Non-serializable unknown C++ type (skipped by binary archiver)
				FK_RawPod          = 1, // Directly memcpy-able primitive, POD opstruct, POD array, or user POD
				FK_StdString       = 2, // std::string
				FK_StdWString      = 3, // std::wstring
				FK_Openum          = 4, // openum (serialized as 4-byte validated int)
				FK_OpStruct        = 5, // Embedded non-POD opstruct
				FK_OpClass         = 6, // Embedded opclass value member
				FK_Codec           = 7, // Typed direct codec (STL containers, smart ptrs, raw op pointers, etc.)
				FK_VisitorFallback = 8  // Custom selector<T> (e.g. Beakiez opString/opArray/ref<T>), bitfield, ref, static
			};

			/// Bitmask flags on field_desc.
			enum field_flags
			{
				FF_None      = 0u,
				FF_Transient = 1u << 0,
				FF_Pod       = 1u << 1,
				FF_Bitfield  = 1u << 2,
				FF_Reference = 1u << 3,
				FF_Static    = 1u << 4,
				FF_Pointer   = 1u << 5
			};

			/// Bitmask flags on type_desc.
			enum type_flags
			{
				TF_None         = 0u,
				TF_IsPod        = 1u << 0,
				TF_IsClass      = 1u << 1,
				TF_IsStruct     = 1u << 2,
				TF_IsSerializable = 1u << 3
			};

			struct field_desc;
			struct type_desc;
			struct archive_write_ctx;
			struct archive_read_ctx;

			/// Shared static codec pair for container / pointer / complex field types.
			struct field_codec
			{
				void (*save_fn)(archive_write_ctx& ctx, const void* field_ptr);
				bool (*load_fn)(archive_read_ctx& ctx, void* field_ptr);
			};

			/// Constant-initializable direct field descriptor (16 bytes on x64 / 12 bytes on x86;
			/// 4 fields per 64-byte cache line, zero dynamic initializers).
			/// Name and name_hash live in the parallel data_field table (type_desc::legacy_fields[i]).
			struct field_desc
			{
				typedef const type_desc*                (*sub_type_fn_t)();
				typedef ::opcpp::registration::enum_type*(*enum_type_fn_t)();

				union aux_union
				{
					const field_codec* codec;
					sub_type_fn_t      get_sub_type;
					enum_type_fn_t     get_enum_type;

					OPCPP_CONSTEXPR aux_union() : codec(NULL) {}
					OPCPP_CONSTEXPR aux_union(const field_codec* c) : codec(c) {}
					OPCPP_CONSTEXPR aux_union(sub_type_fn_t s) : get_sub_type(s) {}
					OPCPP_CONSTEXPR aux_union(enum_type_fn_t e) : get_enum_type(e) {}
				};

				unsigned int offset    : 22; // up to 4 MB struct offset
				unsigned int kind      : 4;  // field_kind (0..15)
				unsigned int flags     : 6;  // field_flags (FF_Transient..FF_Pointer)
				unsigned int byte_size;
				aux_union    aux;

				OPCPP_CONSTEXPR field_desc()
					:
					offset(0u),
					kind(static_cast<unsigned int>(FK_Unknown)),
					flags(static_cast<unsigned int>(FF_None)),
					byte_size(0u),
					aux()
				{}

				OPCPP_CONSTEXPR field_desc(
					unsigned int in_offset,
					unsigned int in_byte_size,
					unsigned int in_kind,
					unsigned int in_flags,
					aux_union    in_aux
				)
					:
					offset(in_offset),
					kind(in_kind),
					flags(in_flags),
					byte_size(in_byte_size),
					aux(in_aux)
				{}

				[[nodiscard]] bool is_transient() const
				{
					return (flags & FF_Transient) != 0u;
				}

				[[nodiscard]] bool is_pod() const
				{
					return (flags & FF_Pod) != 0u;
				}

				[[nodiscard]] bool is_pointer() const
				{
					return (flags & FF_Pointer) != 0u;
				}

				[[nodiscard]] bool has_direct_offset() const
				{
					return (flags & (FF_Bitfield | FF_Reference | FF_Static)) == 0u;
				}

				[[nodiscard]] field_kind get_kind() const
				{
					return static_cast<field_kind>(kind);
				}

				[[nodiscard]] const type_desc* sub_type() const
				{
					if (kind != static_cast<unsigned int>(FK_OpStruct) && kind != static_cast<unsigned int>(FK_OpClass))
						return NULL;
					return aux.get_sub_type ? (*aux.get_sub_type)() : NULL;
				}

				[[nodiscard]] ::opcpp::registration::enum_type* enum_type_info() const
				{
					if (kind != static_cast<unsigned int>(FK_Openum))
						return NULL;
					return aux.get_enum_type ? (*aux.get_enum_type)() : NULL;
				}

				[[nodiscard]] const field_codec* get_codec() const
				{
					return (kind == static_cast<unsigned int>(FK_Codec)) ? aux.codec : NULL;
				}

				[[nodiscard]] void* raw_ptr(void* owner_subobject) const
				{
					if (!owner_subobject || !has_direct_offset())
						return NULL;
					return reinterpret_cast<char*>(owner_subobject) + offset;
				}

				[[nodiscard]] const void* raw_ptr(const void* owner_subobject) const
				{
					if (!owner_subobject || !has_direct_offset())
						return NULL;
					return reinterpret_cast<const char*>(owner_subobject) + offset;
				}

				template<typename T>
				[[nodiscard]] T* as(void* owner_subobject) const
				{
					if (!has_direct_offset() || sizeof(T) != byte_size)
						return NULL;
					return reinterpret_cast<T*>(raw_ptr(owner_subobject));
				}

				template<typename T>
				[[nodiscard]] const T* as(const void* owner_subobject) const
				{
					if (!has_direct_offset() || sizeof(T) != byte_size)
						return NULL;
					return reinterpret_cast<const T*>(raw_ptr(owner_subobject));
				}
			};

			/// Constant-initializable direct type descriptor (zero dynamic initializers).
			struct type_desc
			{
				const char*                       name;
				unsigned int                      name_hash;
				unsigned int                      total_size;
				unsigned int                      field_count;
				unsigned int                      flags;
				const type_desc*                (*get_parent)();
				const field_desc*                 fields;
				const ::opcpp::fields::data_field* legacy_fields;
				void*                           (*upcast_parent)(void*);
				void*                           (*from_class_base)(::opcpp::base::class_base*);
				::opcpp::base::class_base*      (*to_class_base)(void*);

				OPCPP_CONSTEXPR type_desc(
					const char*                       in_name,
					unsigned int                      in_total_size,
					unsigned int                      in_field_count,
					unsigned int                      in_flags,
					const type_desc*                (*in_get_parent)(),
					const field_desc*                 in_fields,
					const ::opcpp::fields::data_field* in_legacy_fields,
					void*                           (*in_upcast_parent)(void*),
					void*                           (*in_from_class_base)(::opcpp::base::class_base*),
					::opcpp::base::class_base*      (*in_to_class_base)(void*)
				)
					:
					name(in_name),
					name_hash(::opcpp::fields::detail::fnv1a_hash(in_name)),
					total_size(in_total_size),
					field_count(in_field_count),
					flags(in_flags),
					get_parent(in_get_parent),
					fields(in_fields),
					legacy_fields(in_legacy_fields),
					upcast_parent(in_upcast_parent),
					from_class_base(in_from_class_base),
					to_class_base(in_to_class_base)
				{}

				[[nodiscard]] bool is_pod() const
				{
					return (flags & TF_IsPod) != 0u;
				}

				[[nodiscard]] bool is_class() const
				{
					return (flags & TF_IsClass) != 0u;
				}

				[[nodiscard]] bool is_struct() const
				{
					return (flags & TF_IsStruct) != 0u;
				}

				[[nodiscard]] bool is_serializable() const
				{
					return (flags & TF_IsSerializable) != 0u;
				}

				[[nodiscard]] const type_desc* parent() const
				{
					return get_parent ? (*get_parent)() : NULL;
				}

				[[nodiscard]] const char* field_name(unsigned int index) const
				{
					return (legacy_fields && index < field_count) ? legacy_fields[index].member_name() : NULL;
				}

				[[nodiscard]] const field_desc* find_local_field(const char* in_field_name) const
				{
					if (!in_field_name || !fields || !legacy_fields || field_count == 0u)
						return NULL;
					const unsigned int h = ::opcpp::fields::detail::fnv1a_hash(in_field_name);
					for (unsigned int i = 0u; i < field_count; ++i)
					{
						if (legacy_fields[i].get_name_hash() == h)
						{
							const char* fn = legacy_fields[i].member_name();
							if (fn && std::strcmp(fn, in_field_name) == 0)
								return &fields[i];
						}
					}
					return NULL;
				}

				/// Walk inheritance hierarchy to locate a named field and compute its exact owning subobject pointer.
				[[nodiscard]] const field_desc* find_field(const char* in_field_name, void* obj, void** out_owner) const
				{
					if (!in_field_name)
						return NULL;
					const unsigned int h = ::opcpp::fields::detail::fnv1a_hash(in_field_name);
					const type_desc* cur = this;
					void* cur_obj = obj;
					while (cur)
					{
						if (cur->fields && cur->legacy_fields)
						{
							for (unsigned int i = 0u; i < cur->field_count; ++i)
							{
								if (cur->legacy_fields[i].get_name_hash() == h)
								{
									const char* fn = cur->legacy_fields[i].member_name();
									if (fn && std::strcmp(fn, in_field_name) == 0)
									{
										if (out_owner)
											*out_owner = cur_obj;
										return &cur->fields[i];
									}
								}
							}
						}
						const type_desc* p = cur->parent();
						if (!p)
							break;
						if (cur_obj && cur->upcast_parent)
							cur_obj = (*cur->upcast_parent)(cur_obj);
						cur = p;
					}
					return NULL;
				}
			};

			namespace detail
			{
				template<typename T>
				struct type_desc_accessor
				{
					static const type_desc* get() { return NULL; }
				};

				template<typename T>
				inline const type_desc* get_type_desc_thunk()
				{
					return type_desc_accessor<T>::get();
				}

				template<typename Parent>
				struct select_parent_desc_fn
				{
					static OPCPP_CONSTEXPR const type_desc* (*get())()
					{
						return &get_type_desc_thunk<Parent>;
					}
				};

				template<>
				struct select_parent_desc_fn< ::opcpp::base::class_base >
				{
					static OPCPP_CONSTEXPR const type_desc* (*get())() { return NULL; }
				};

				template<>
				struct select_parent_desc_fn< ::opcpp::base::struct_base >
				{
					static OPCPP_CONSTEXPR const type_desc* (*get())() { return NULL; }
				};

				template<typename Derived, typename Parent>
				inline void* upcast_parent_thunk(void* derived_ptr)
				{
					return static_cast<Parent*>(static_cast<Derived*>(derived_ptr));
				}

				template<typename Derived, typename Parent>
				struct select_upcast_fn
				{
					static OPCPP_CONSTEXPR void* (*get())(void*)
					{
						return &upcast_parent_thunk<Derived, Parent>;
					}
				};

				template<typename Derived>
				struct select_upcast_fn<Derived, ::opcpp::base::class_base>
				{
					static OPCPP_CONSTEXPR void* (*get())(void*) { return NULL; }
				};

				template<typename Derived>
				struct select_upcast_fn<Derived, ::opcpp::base::struct_base>
				{
					static OPCPP_CONSTEXPR void* (*get())(void*) { return NULL; }
				};

				template<typename T>
				inline void* from_class_base_thunk(::opcpp::base::class_base* cb)
				{
					return static_cast<T*>(cb);
				}

				template<typename T>
				inline ::opcpp::base::class_base* to_class_base_thunk(void* p)
				{
					return static_cast< ::opcpp::base::class_base* >(static_cast<T*>(p));
				}

				template<typename T, bool IsClass>
				struct select_class_base_ops
				{
					static OPCPP_CONSTEXPR void* (*from_fn())(::opcpp::base::class_base*) { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::base::class_base* (*to_fn())(void*) { return NULL; }
				};

				template<typename T>
				struct select_class_base_ops<T, true>
				{
					static OPCPP_CONSTEXPR void* (*from_fn())(::opcpp::base::class_base*) { return &from_class_base_thunk<T>; }
					static OPCPP_CONSTEXPR ::opcpp::base::class_base* (*to_fn())(void*) { return &to_class_base_thunk<T>; }
				};

				// Lightweight pointer-deduplication table: zero heap allocations when unused
				struct write_ptr_table
				{
					std::vector<const void*>  ptrs;
					std::vector<unsigned int> buckets;

					static inline size_t hash_ptr(const void* p)
					{
						size_t x = reinterpret_cast<size_t>(p);
						x ^= (x >> 16);
						x *= static_cast<size_t>(0x45d9f3bu);
						x ^= (x >> 16);
						return x;
					}

					void rebuild_buckets(size_t new_cap)
					{
						buckets.assign(new_cap, 0u);
						const size_t mask = new_cap - 1u;
						for (size_t i = 0u; i < ptrs.size(); ++i)
						{
							size_t slot = hash_ptr(ptrs[i]) & mask;
							while (buckets[slot] != 0u)
								slot = (slot + 1u) & mask;
							buckets[slot] = static_cast<unsigned int>(i + 1u);
						}
					}

					bool find_or_insert(const void* p, int& out_index)
					{
						const size_t n = ptrs.size();
						if (buckets.empty())
						{
							for (size_t i = 0u; i < n; ++i)
							{
								if (ptrs[i] == p)
								{
									out_index = static_cast<int>(i);
									return true;
								}
							}
							out_index = static_cast<int>(n);
							ptrs.push_back(p);
							if (ptrs.size() > 16u)
								rebuild_buckets(64u);
							return false;
						}
						if ((n + 1u) * 2u > buckets.size())
							rebuild_buckets(buckets.size() * 2u);
						const size_t mask = buckets.size() - 1u;
						size_t slot = hash_ptr(p) & mask;
						while (buckets[slot] != 0u)
						{
							const unsigned int idx = buckets[slot] - 1u;
							if (ptrs[idx] == p)
							{
								out_index = static_cast<int>(idx);
								return true;
							}
							slot = (slot + 1u) & mask;
						}
						out_index = static_cast<int>(n);
						ptrs.push_back(p);
						buckets[slot] = static_cast<unsigned int>(n + 1u);
						return false;
					}
				};
			}

			/// Type-erased high-speed output sink with inline flat-buffer fast path
			/// and 512-byte stack coalescing buffer for external streams.
			struct write_sink
			{
				enum { kScratchSize = 512 };

				std::vector<unsigned char>* flat_buf;
				void*                       ctx;
				void                      (*write_fn)(void*, const void*, size_t);
				size_t                      scratch_used;
				unsigned char               scratch[kScratchSize];

				explicit write_sink(std::vector<unsigned char>& buffer)
					:
					flat_buf(&buffer),
					ctx(NULL),
					write_fn(NULL),
					scratch_used(0u)
				{}

				write_sink(void* in_ctx, void (*in_write_fn)(void*, const void*, size_t))
					:
					flat_buf(NULL),
					ctx(in_ctx),
					write_fn(in_write_fn),
					scratch_used(0u)
				{}

				~write_sink()
				{
					if (scratch_used > 0u) OPCPP_UNLIKELY
						flush();
				}

				OPCPP_NOINLINE void flush()
				{
					if (scratch_used > 0u && write_fn)
					{
						(*write_fn)(ctx, scratch, scratch_used);
						scratch_used = 0u;
					}
				}

				OPCPP_NOINLINE void write_bytes_slow(const void* src, size_t n)
				{
					if (flat_buf)
					{
						const unsigned char* p = static_cast<const unsigned char*>(src);
						flat_buf->insert(flat_buf->end(), p, p + n);
						return;
					}
					flush();
					if (n < static_cast<size_t>(kScratchSize))
					{
						std::memcpy(scratch, src, n);
						scratch_used = n;
					}
					else if (write_fn)
					{
						(*write_fn)(ctx, src, n);
					}
				}

				inline void write_bytes(const void* src, size_t n)
				{
					if (n == 0u) OPCPP_UNLIKELY
						return;
					if (!flat_buf && n <= static_cast<size_t>(kScratchSize) - scratch_used)
					{
						std::memcpy(scratch + scratch_used, src, n);
						scratch_used += n;
						return;
					}
					write_bytes_slow(src, n);
				}

				template<typename T>
				inline void write_pod(const T& v)
				{
					write_bytes(&v, sizeof(T));
				}

				OPCPP_NOINLINE void write_string(const std::string& s)
				{
					const size_t len = s.size();
					write_pod(len);
					if (len > 0u)
						write_bytes(s.data(), len);
				}

				OPCPP_NOINLINE void write_cstr(const char* s)
				{
					const size_t len = s ? std::strlen(s) : 0u;
					write_pod(len);
					if (len > 0u)
						write_bytes(s, len);
				}

				OPCPP_NOINLINE void write_wstring(const std::wstring& s)
				{
					const size_t len = s.size();
					write_pod(len);
					if (len > 0u)
						write_bytes(s.data(), len * sizeof(std::wstring::value_type));
				}

			#ifdef OPCPP_CXX17
				OPCPP_NOINLINE void write_string_view(std::string_view s)
				{
					const size_t len = s.size();
					write_pod(len);
					if (len > 0u)
						write_bytes(s.data(), len);
				}

				OPCPP_NOINLINE void write_wstring_view(std::wstring_view s)
				{
					const size_t len = s.size();
					write_pod(len);
					if (len > 0u)
						write_bytes(s.data(), len * sizeof(std::wstring_view::value_type));
				}
			#endif
			};

			/// Type-erased high-speed input source with inline flat-buffer cursor fast path.
			struct read_source
			{
				const unsigned char* cur;
				const unsigned char* end;
				void*                ctx;
				bool               (*read_fn)(void*, void*, size_t);
				bool                 failed;

				read_source(const unsigned char* data, size_t size)
					:
					cur(data),
					end(data ? (data + size) : NULL),
					ctx(NULL),
					read_fn(NULL),
					failed(false)
				{}

				read_source(void* in_ctx, bool (*in_read_fn)(void*, void*, size_t))
					:
					cur(NULL),
					end(NULL),
					ctx(in_ctx),
					read_fn(in_read_fn),
					failed(false)
				{}

				[[nodiscard]] inline bool is_flat() const
				{
					return cur != NULL;
				}

				[[nodiscard]] inline size_t flat_remaining() const
				{
					return cur ? static_cast<size_t>(end - cur) : 0u;
				}

				[[nodiscard]] inline bool ok() const
				{
					return !failed;
				}

				OPCPP_COLD OPCPP_NOINLINE bool read_bytes_external(void* dst, size_t n)
				{
					if (!read_fn || !(*read_fn)(ctx, dst, n)) OPCPP_UNLIKELY
					{
						failed = true;
						return false;
					}
					return true;
				}

				inline bool read_bytes(void* dst, size_t n)
				{
					if (n == 0u) OPCPP_UNLIKELY
						return !failed;
					if (failed) OPCPP_UNLIKELY
						return false;
					if (cur)
					{
						if (static_cast<size_t>(end - cur) < n) OPCPP_UNLIKELY
						{
							failed = true;
							return false;
						}
						std::memcpy(dst, cur, n);
						cur += n;
						return true;
					}
					return read_bytes_external(dst, n);
				}

				template<typename T>
				inline bool read_pod(T& v)
				{
					return read_bytes(&v, sizeof(T));
				}

				OPCPP_NOINLINE bool read_string(std::string& s)
				{
					size_t len = 0u;
					if (!read_pod(len)) OPCPP_UNLIKELY
						return false;
					if (cur && len > static_cast<size_t>(end - cur)) OPCPP_UNLIKELY
					{
						failed = true;
						return false;
					}
					s.resize(len);
					if (len > 0u)
						return read_bytes(&s[0], len);
					return true;
				}

				inline bool read_bytes_view(size_t n, const unsigned char*& out_ptr)
				{
					if (n == 0u) OPCPP_UNLIKELY
					{
						out_ptr = NULL;
						return !failed;
					}
					if (failed || !cur || static_cast<size_t>(end - cur) < n) OPCPP_UNLIKELY
					{
						out_ptr = NULL;
						failed = true;
						return false;
					}
					out_ptr = cur;
					cur += n;
					return true;
				}

				OPCPP_NOINLINE bool read_wstring(std::wstring& s)
				{
					size_t len = 0u;
					if (!read_pod(len)) OPCPP_UNLIKELY
						return false;
					const size_t elem_sz = sizeof(std::wstring::value_type);
					if (cur && len > static_cast<size_t>(end - cur) / elem_sz) OPCPP_UNLIKELY
					{
						failed = true;
						return false;
					}
					s.resize(len);
					if (len > 0u)
						return read_bytes(&s[0], len * elem_sz);
					return true;
				}

			#ifdef OPCPP_CXX17
				OPCPP_NOINLINE bool read_string_view(std::string_view& s)
				{
					size_t len = 0u;
					if (!read_pod(len))
						return false;
					if (len == 0u)
					{
						s = std::string_view();
						return true;
					}
					const unsigned char* ptr = NULL;
					if (!read_bytes_view(len, ptr))
						return false;
					s = std::string_view(reinterpret_cast<const char*>(ptr), len);
					return true;
				}

				OPCPP_NOINLINE bool read_wstring_view(std::wstring_view& s)
				{
					size_t len = 0u;
					if (!read_pod(len))
						return false;
					if (len == 0u)
					{
						s = std::wstring_view();
						return true;
					}
					const size_t elem_sz = sizeof(std::wstring_view::value_type);
					if (!cur || len > static_cast<size_t>(end - cur) / elem_sz)
					{
						failed = true;
						return false;
					}
					if ((reinterpret_cast<size_t>(cur) % alignof(std::wstring_view::value_type)) != 0u)
					{
						failed = true;
						return false;
					}
					const unsigned char* ptr = cur;
					cur += len * elem_sz;
					s = std::wstring_view(reinterpret_cast<const std::wstring_view::value_type*>(ptr), len);
					return true;
				}
			#endif
			};

			/// Write archive session state (stream sink + pointer-graph deduplication + fallback visitor).
			struct archive_write_ctx
			{
				write_sink&                 sink;
				detail::write_ptr_table     ptrs;
				::opcpp::base::visitor_base* fallback_visitor;

				extensionpoint direct_write_members;

				explicit archive_write_ctx(write_sink& in_sink, ::opcpp::base::visitor_base* in_fallback = NULL)
					:
					sink(in_sink),
					fallback_visitor(in_fallback)
				{}

				inline bool has_pointer(const void* ptr, int& out_index)
				{
					return ptrs.find_or_insert(ptr, out_index);
				}
			};

			/// Read archive session state (stream source + O(1) index->pointer table + fallback visitor).
			struct archive_read_ctx
			{
				read_source&                source;
				std::vector<void*>          loaded_ptrs;
				::opcpp::base::visitor_base* fallback_visitor;

				extensionpoint direct_read_members;

				explicit archive_read_ctx(read_source& in_source, ::opcpp::base::visitor_base* in_fallback = NULL)
					:
					source(in_source),
					fallback_visitor(in_fallback)
				{}

				inline bool has_index(int index, void*& out_ptr) const
				{
					if (index >= 0 && static_cast<size_t>(index) < loaded_ptrs.size())
					{
						out_ptr = loaded_ptrs[static_cast<size_t>(index)];
						return true;
					}
					return false;
				}

				inline void set_index(int index, void* ptr)
				{
					if (index < 0)
						return;
					const size_t idx = static_cast<size_t>(index);
					if (idx >= loaded_ptrs.size())
						loaded_ptrs.resize(idx + 1u, NULL);
					loaded_ptrs[idx] = ptr;
				}
			};

			//----------------------------------------------------------
			// Structured Public Direct-Access Entry Points
			//----------------------------------------------------------

			/// Retrieve the constant-initialized direct type_desc for any opclass or opstruct.
			/// Safe to call even during static initialization (zero dynamic init dependency).
			template<typename T>
			[[nodiscard]] inline const type_desc* get_type_desc()
			{
				return detail::type_desc_accessor< typename ::opcpp::metafunction::remove_cv<T>::type >::get();
			}

			/// Walk every reflected field of an object in parent-to-derived order,
			/// passing (const field_desc& field, void* owner_subobject) to fn.
			template<typename Fn>
			inline void for_each_field(const type_desc& desc, void* obj, Fn&& fn)
			{
				if (const type_desc* p = desc.parent())
				{
					void* parent_obj = (obj && desc.upcast_parent) ? (*desc.upcast_parent)(obj) : obj;
					for_each_field(*p, parent_obj, fn);
				}
				for (unsigned int i = 0u; i < desc.field_count; ++i)
				{
					fn(desc.fields[i], obj);
				}
			}

			template<typename Fn>
			inline void for_each_field(const type_desc& desc, const void* obj, Fn&& fn)
			{
				if (const type_desc* p = desc.parent())
				{
					const void* parent_obj = (obj && desc.upcast_parent) ? (*desc.upcast_parent)(const_cast<void*>(obj)) : obj;
					for_each_field(*p, parent_obj, fn);
				}
				for (unsigned int i = 0u; i < desc.field_count; ++i)
				{
					fn(desc.fields[i], obj);
				}
			}

			template<typename ObjT, typename Fn>
			inline void for_each_field(ObjT& obj, Fn&& fn)
			{
				if (const type_desc* desc = get_type_desc<ObjT>())
					for_each_field(*desc, static_cast<void*>(&obj), fn);
			}

			template<typename ObjT, typename Fn>
			inline void for_each_field(const ObjT& obj, Fn&& fn)
			{
				if (const type_desc* desc = get_type_desc<ObjT>())
					for_each_field(*desc, static_cast<const void*>(&obj), fn);
			}

			/// Direct typed field lookup by name (FNV-1a hashed, zero virtual calls, zero allocations).
			template<typename FieldT, typename ObjT>
			[[nodiscard]] inline FieldT* find_field_ptr(ObjT& obj, const char* field_name)
			{
				const type_desc* desc = get_type_desc<ObjT>();
				if (!desc)
					return NULL;
				void* owner = NULL;
				const field_desc* f = desc->find_field(field_name, static_cast<void*>(&obj), &owner);
				return f ? f->template as<FieldT>(owner) : NULL;
			}

			template<typename FieldT, typename ObjT>
			[[nodiscard]] inline const FieldT* find_field_ptr(const ObjT& obj, const char* field_name)
			{
				const type_desc* desc = get_type_desc<ObjT>();
				if (!desc)
					return NULL;
				void* owner = NULL;
				const field_desc* f = desc->find_field(field_name, const_cast<void*>(static_cast<const void*>(&obj)), &owner);
				return f ? f->template as<FieldT>(static_cast<const void*>(owner)) : NULL;
			}

			/// Direct schema-table object serializer with contiguous POD-run coalescing.
			OPCPP_NOINLINE inline void save_object(archive_write_ctx& ctx, const void* obj, const type_desc& desc)
			{
				if (!obj) OPCPP_UNLIKELY
					return;
				if (desc.is_pod())
				{
					ctx.sink.write_bytes(obj, desc.total_size);
					return;
				}
				if (const type_desc* p = desc.parent())
				{
					const void* parent_obj = desc.upcast_parent ? (*desc.upcast_parent)(const_cast<void*>(obj)) : obj;
					save_object(ctx, parent_obj, *p);
				}
				const char* base = static_cast<const char*>(obj);
				const field_desc* fields = desc.fields;
				const unsigned int count = desc.field_count;
				for (unsigned int i = 0u; i < count; ++i)
				{
					const field_desc& f = fields[i];
					if (f.flags & FF_Transient)
						continue;

					switch (f.kind)
					{
						case FK_RawPod:
						{
							const unsigned int run_off = f.offset;
							unsigned int run_len = f.byte_size;
							while (i + 1u < count
								&& fields[i + 1u].kind == static_cast<unsigned char>(FK_RawPod)
								&& !(fields[i + 1u].flags & FF_Transient)
								&& fields[i + 1u].offset == run_off + run_len)
							{
								run_len += fields[++i].byte_size;
							}
							ctx.sink.write_bytes(base + run_off, run_len);
							break;
						}
						case FK_StdString:
						{
							ctx.sink.write_string(*reinterpret_cast<const std::string*>(base + f.offset));
							break;
						}
						case FK_StdWString:
						{
							ctx.sink.write_wstring(*reinterpret_cast<const std::wstring*>(base + f.offset));
							break;
						}
						case FK_Openum:
						{
							int enum_val = 0;
							if (::opcpp::registration::enum_type* et = f.enum_type_info())
								enum_val = et->read_raw_int(base + f.offset);
							else if (f.byte_size == sizeof(int))
								std::memcpy(&enum_val, base + f.offset, sizeof(int));
							ctx.sink.write_pod(enum_val);
							break;
						}
						case FK_OpStruct:
						case FK_OpClass:
						{
							if (const type_desc* sub = f.sub_type())
								save_object(ctx, base + f.offset, *sub);
							break;
						}
						case FK_Codec:
						{
							if (const field_codec* c = f.get_codec())
							{
								if (c->save_fn)
									(*c->save_fn)(ctx, base + f.offset);
							}
							break;
						}
						case FK_VisitorFallback:
						{
							if (ctx.fallback_visitor && desc.legacy_fields)
								desc.legacy_fields[i].visit_direct(const_cast<void*>(obj), *ctx.fallback_visitor);
							break;
						}
						default:
							break;
					}
				}
			}

			/// Direct schema-table object deserializer with contiguous POD-run coalescing.
			OPCPP_NOINLINE inline bool load_object(archive_read_ctx& ctx, void* obj, const type_desc& desc)
			{
				if (!obj) OPCPP_UNLIKELY
					return false;
				if (desc.is_pod())
					return ctx.source.read_bytes(obj, desc.total_size);
				if (const type_desc* p = desc.parent())
				{
					void* parent_obj = desc.upcast_parent ? (*desc.upcast_parent)(obj) : obj;
					if (!load_object(ctx, parent_obj, *p))
						return false;
				}
				char* base = static_cast<char*>(obj);
				const field_desc* fields = desc.fields;
				const unsigned int count = desc.field_count;
				for (unsigned int i = 0u; i < count; ++i)
				{
					const field_desc& f = fields[i];
					if (f.flags & FF_Transient)
						continue;

					switch (f.kind)
					{
						case FK_RawPod:
						{
							const unsigned int run_off = f.offset;
							unsigned int run_len = f.byte_size;
							while (i + 1u < count
								&& fields[i + 1u].kind == static_cast<unsigned char>(FK_RawPod)
								&& !(fields[i + 1u].flags & FF_Transient)
								&& fields[i + 1u].offset == run_off + run_len)
							{
								run_len += fields[++i].byte_size;
							}
							if (!ctx.source.read_bytes(base + run_off, run_len))
								return false;
							break;
						}
						case FK_StdString:
						{
							if (!ctx.source.read_string(*reinterpret_cast<std::string*>(base + f.offset)))
								return false;
							break;
						}
						case FK_StdWString:
						{
							if (!ctx.source.read_wstring(*reinterpret_cast<std::wstring*>(base + f.offset)))
								return false;
							break;
						}
						case FK_Openum:
						{
							int enum_val = 0;
							if (!ctx.source.read_pod(enum_val))
								return false;
							if (::opcpp::registration::enum_type* et = f.enum_type_info())
							{
								int validated = 0;
								if (et->value_from_int(enum_val, validated))
									et->write_raw_int(base + f.offset, validated);
							}
							else if (f.byte_size == sizeof(int))
							{
								std::memcpy(base + f.offset, &enum_val, sizeof(int));
							}
							break;
						}
						case FK_OpStruct:
						case FK_OpClass:
						{
							if (const type_desc* sub = f.sub_type())
							{
								if (!load_object(ctx, base + f.offset, *sub))
									return false;
							}
							break;
						}
						case FK_Codec:
						{
							if (const field_codec* c = f.get_codec())
							{
								if (c->load_fn && !(*c->load_fn)(ctx, base + f.offset))
									return false;
							}
							break;
						}
						case FK_VisitorFallback:
						{
							if (ctx.fallback_visitor && desc.legacy_fields)
							{
								desc.legacy_fields[i].visit_direct(obj, *ctx.fallback_visitor);
								if (!ctx.source.ok())
									return false;
							}
							break;
						}
						default:
							break;
					}
				}
				return ctx.source.ok();
			}

			// Forward declarations for typed direct value codecs (implemented in footer after stlsupport.doh)
			template<typename T>
			inline void save_value(archive_write_ctx& ctx, const T& val);

			template<typename T>
			inline bool load_value(archive_read_ctx& ctx, T& val);

			//----------------------------------------------------------
			// Shared Non-Templated Bulk-POD Visitor Fallback
			//
			// Used automatically for custom selector<T> types (such as
			// Beakiez opString/opArray/opList/ref<T>/strong_pointer<T>),
			// bitfields, references, and reflected static fields.
			// Uses O(1) struct_type::is_pod() instead of runtime probing.
			//----------------------------------------------------------
			class fallback_save_visitor : public ::opcpp::base::visitor_base
			{
			public:
				explicit fallback_save_visitor(archive_write_ctx& in_ctx, bool in_check_transient = true)
					: ctx(in_ctx), check_transient(in_check_transient)
				{}

				inline bool skip(::opcpp::accessors::member_info& info) const
				{
					return check_transient && info.is_transient();
				}

				void visit(::opcpp::accessors::bool_info& info)
				{
					if (!skip(info)) ctx.sink.write_pod(info.get_bool());
				}

				void visit(::opcpp::accessors::int_info& info)
				{
					if (!skip(info)) ctx.sink.write_pod(info.get_int());
				}

				void visit(::opcpp::accessors::float_info& info)
				{
					if (!skip(info)) ctx.sink.write_pod(info.get_float());
				}

				void visit(::opcpp::accessors::double_info& info)
				{
					if (!skip(info)) ctx.sink.write_pod(info.get_double());
				}

				void visit(::opcpp::accessors::bytes_info& info)
				{
					if (!skip(info)) ctx.sink.write_bytes(info.address(), info.type_size());
				}

				void visit(::opcpp::accessors::string_info& info)
				{
					if (!skip(info)) ctx.sink.write_string(info.get_string());
				}

				void visit(::opcpp::accessors::wstring_info& info)
				{
					if (!skip(info)) ctx.sink.write_wstring(info.get_wstring());
				}

				void visit(::opcpp::accessors::string_view_info& info)
				{
					if (skip(info)) return;
					const size_t n = info.length();
					ctx.sink.write_pod(n);
					if (n > 0u)
						ctx.sink.write_bytes(info.char_data(), n * info.char_size());
				}

				void visit(::opcpp::accessors::span_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					const size_t n = info.size();
					ctx.sink.write_pod(n);
					if (n == 0u) return;
					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;
					if (inner->to< ::opcpp::accessors::bytes_info >()
						|| inner->to< ::opcpp::accessors::int_info >()
						|| inner->to< ::opcpp::accessors::float_info >()
						|| inner->to< ::opcpp::accessors::double_info >()
						|| inner->to< ::opcpp::accessors::bool_info >())
					{
						ctx.sink.write_bytes(info.element_data(), n * inner->type_size());
						return;
					}
					if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
					{
						if (si->get_type().is_pod())
						{
							ctx.sink.write_bytes(info.element_data(), n * si->type_size());
							return;
						}
					}
					fallback_save_visitor dv(ctx, false);
					for (bool ok = info.begin(); ok; ok = info.increment())
						inner->visit(dv);
				}

				void visit(::opcpp::accessors::unique_ptr_info& info)
				{
					if (skip(info)) return;
					const bool has = !info.is_null();
					ctx.sink.write_pod(has);
					if (has && info.get_inner())
					{
						fallback_save_visitor dv(ctx, false);
						info.get_inner()->visit(dv);
					}
				}

				void visit(::opcpp::accessors::shared_ptr_info& info)
				{
					if (skip(info)) return;
					const bool has = !info.is_null();
					ctx.sink.write_pod(has);
					if (has && info.get_inner())
					{
						fallback_save_visitor dv(ctx, false);
						info.get_inner()->visit(dv);
					}
				}

				void visit(::opcpp::accessors::enum_info& info)
				{
					if (skip(info)) return;
					int v = 0;
					info.to_int(v);
					ctx.sink.write_pod(v);
				}

				void visit(::opcpp::accessors::struct_info& info)
				{
					if (skip(info)) return;
					const type_desc* td = info.get_type().get_direct_desc();
					if (td)
						save_object(ctx, info.address(), *td);
					else
					{
						fallback_save_visitor fv(ctx, true);
						info.visit_data_members(fv);
					}
				}

				void visit(::opcpp::accessors::class_info& info)
				{
					if (skip(info)) return;
					::opcpp::base::class_base* cb = info.get_class();
					if (!cb) return;
					const type_desc* td = cb->get_type().get_direct_desc();
					if (td && td->from_class_base)
						save_object(ctx, (*td->from_class_base)(cb), *td);
					else
					{
						fallback_save_visitor fv(ctx, true);
						info.visit_data_members(fv);
					}
				}

				void visit(::opcpp::accessors::reference_info& info)
				{
					if (skip(info)) return;
					if (::opcpp::accessors::member_info* inner = info.get_inner())
					{
						fallback_save_visitor dv(ctx, false);
						inner->visit(dv);
					}
				}

				void visit(::opcpp::accessors::pair_info& info)
				{
					if (skip(info)) return;
					fallback_save_visitor dv(ctx, false);
					if (info.get_first())  info.get_first()->visit(dv);
					if (info.get_second()) info.get_second()->visit(dv);
				}

				void visit(::opcpp::accessors::optional_info& info)
				{
					if (skip(info)) return;
					const bool has = info.has_value();
					ctx.sink.write_pod(has);
					if (has && info.get_inner())
					{
						fallback_save_visitor dv(ctx, false);
						info.get_inner()->visit(dv);
					}
				}

				void visit(::opcpp::accessors::array_info& info)
				{
					if (skip(info)) return;
					const size_t n = info.size();
					if (n == 0u) return;
					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;
					if (inner->to< ::opcpp::accessors::bytes_info >()
						|| inner->to< ::opcpp::accessors::int_info >()
						|| inner->to< ::opcpp::accessors::float_info >()
						|| inner->to< ::opcpp::accessors::double_info >()
						|| inner->to< ::opcpp::accessors::bool_info >())
					{
						ctx.sink.write_bytes(info.address(), n * inner->type_size());
						return;
					}
					if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
					{
						if (si->get_type().is_pod())
						{
							ctx.sink.write_bytes(info.address(), n * si->type_size());
							return;
						}
					}
					fallback_save_visitor dv(ctx, false);
					for (bool ok = info.begin(); ok; ok = info.increment())
						inner->visit(dv);
				}

				void visit(::opcpp::accessors::vector_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					const size_t n = info.size();
					ctx.sink.write_pod(n);
					if (n == 0u) return;

					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;

					if (info.begin())
					{
						if (inner->to< ::opcpp::accessors::bytes_info >()
							|| inner->to< ::opcpp::accessors::int_info >()
							|| inner->to< ::opcpp::accessors::float_info >()
							|| inner->to< ::opcpp::accessors::double_info >())
						{
							ctx.sink.write_bytes(inner->address(), n * inner->type_size());
							return;
						}
						if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
						{
							if (si->get_type().is_pod())
							{
								ctx.sink.write_bytes(si->address(), n * si->type_size());
								return;
							}
						}
						fallback_save_visitor dv(ctx, false);
						for (bool ok = true; ok; ok = info.increment())
							inner->visit(dv);
					}
				}

				void visit(::opcpp::accessors::value_container_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					const size_t n = info.size();
					ctx.sink.write_pod(n);
					if (n == 0u) return;
					fallback_save_visitor dv(ctx, false);
					::opcpp::accessors::member_info* inner = info.get_inner();
					for (bool ok = info.begin(); ok; ok = info.increment())
						inner->visit(dv);
				}

				void visit(::opcpp::accessors::key_container_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					const size_t n = info.size();
					ctx.sink.write_pod(n);
					if (n == 0u) return;
					fallback_save_visitor dv(ctx, false);
					for (bool ok = info.begin(); ok; ok = info.increment())
					{
						info.get_key()->visit(dv);
						info.get_inner()->visit(dv);
					}
				}

				void visit(::opcpp::accessors::raw_pointer_info& info)
				{
					if (skip(info)) return;
					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;
					if (::opcpp::accessors::class_info* ci = inner->to< ::opcpp::accessors::class_info >())
					{
						if (!ci->is_serializable()) return;
						::opcpp::base::class_base* cb = ci->get_class();
						if (!cb || !cb->get_type().is_serializable())
						{
							const int null_idx = -1;
							ctx.sink.write_pod(null_idx);
							return;
						}
						int idx = 0;
						const bool indexed = ctx.has_pointer(static_cast<const void*>(cb), idx);
						ctx.sink.write_pod(idx);
						if (!indexed)
						{
							ctx.sink.write_cstr(cb->get_type().get_name());
							const type_desc* td = cb->get_type().get_direct_desc();
							if (td && td->from_class_base)
								save_object(ctx, (*td->from_class_base)(cb), *td);
							else
							{
								fallback_save_visitor fv(ctx, true);
								ci->visit_data_members(fv);
							}
						}
					}
					else if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
					{
						if (!si->is_serializable()) return;
						void* ptr = info.get_pointer();
						if (!ptr)
						{
							const int null_idx = -1;
							ctx.sink.write_pod(null_idx);
							return;
						}
						int idx = 0;
						const bool indexed = ctx.has_pointer(ptr, idx);
						ctx.sink.write_pod(idx);
						if (!indexed)
						{
							const type_desc* td = si->get_type().get_direct_desc();
							if (td)
								save_object(ctx, si->address(), *td);
							else
							{
								fallback_save_visitor fv(ctx, true);
								si->visit_data_members(fv);
							}
						}
					}
				}

			private:
				archive_write_ctx& ctx;
				bool               check_transient;
			};

			class fallback_load_visitor : public ::opcpp::base::visitor_base
			{
			public:
				explicit fallback_load_visitor(archive_read_ctx& in_ctx, bool in_check_transient = true)
					: ctx(in_ctx), check_transient(in_check_transient)
				{}

				inline bool skip(::opcpp::accessors::member_info& info) const
				{
					return check_transient && info.is_transient();
				}

				void visit(::opcpp::accessors::bool_info& info)
				{
					if (!skip(info)) ctx.source.read_pod(info.get_bool());
				}

				void visit(::opcpp::accessors::int_info& info)
				{
					if (!skip(info)) ctx.source.read_pod(info.get_int());
				}

				void visit(::opcpp::accessors::float_info& info)
				{
					if (!skip(info)) ctx.source.read_pod(info.get_float());
				}

				void visit(::opcpp::accessors::double_info& info)
				{
					if (!skip(info)) ctx.source.read_pod(info.get_double());
				}

				void visit(::opcpp::accessors::bytes_info& info)
				{
					if (!skip(info)) ctx.source.read_bytes(info.address(), info.type_size());
				}

				void visit(::opcpp::accessors::string_info& info)
				{
					if (!skip(info)) ctx.source.read_string(info.get_string());
				}

				void visit(::opcpp::accessors::wstring_info& info)
				{
					if (!skip(info)) ctx.source.read_wstring(info.get_wstring());
				}

				void visit(::opcpp::accessors::string_view_info& info)
				{
					if (skip(info)) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n))
						return;
					if (n == 0u)
					{
						info.set_string("", 0u);
						return;
					}
					const unsigned char* ptr = NULL;
					if (!ctx.source.read_bytes_view(n, ptr))
						return;
					info.set_string(reinterpret_cast<const char*>(ptr), n);
				}

				void visit(::opcpp::accessors::span_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n))
						return;
					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;
					bool is_pod_elem = (inner->to< ::opcpp::accessors::bytes_info >()
						|| inner->to< ::opcpp::accessors::int_info >()
						|| inner->to< ::opcpp::accessors::float_info >()
						|| inner->to< ::opcpp::accessors::double_info >()
						|| inner->to< ::opcpp::accessors::bool_info >());
					if (!is_pod_elem)
					{
						if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
							is_pod_elem = si->get_type().is_pod();
					}
					if (info.is_const_elements())
					{
						if (!info.is_dynamic_extent() || !is_pod_elem)
						{
							ctx.source.failed = true;
							return;
						}
						if (n == 0u)
						{
							if (!info.rebind_const_view(NULL, 0u))
								ctx.source.failed = true;
							return;
						}
						const size_t es = inner->type_size();
						const size_t align = info.element_alignment();
						if (!ctx.source.is_flat()
							|| n > ctx.source.flat_remaining() / es
							|| (align > 1u && (reinterpret_cast<size_t>(ctx.source.cur) % align) != 0u))
						{
							ctx.source.failed = true;
							return;
						}
						const unsigned char* ptr = NULL;
						if (!ctx.source.read_bytes_view(n * es, ptr) || !info.rebind_const_view(ptr, n))
							ctx.source.failed = true;
						return;
					}
					if (info.is_dynamic_extent())
					{
						if (n > info.size() || !info.shrink_dynamic_view(n))
						{
							ctx.source.failed = true;
							return;
						}
					}
					else if (n != info.size())
					{
						ctx.source.failed = true;
						return;
					}
					if (n == 0u) return;
					if (is_pod_elem)
					{
						ctx.source.read_bytes(info.element_data(), n * inner->type_size());
						return;
					}
					fallback_load_visitor dv(ctx, false);
					for (size_t k = 0u; k < n && ctx.source.ok(); ++k)
					{
						info.set_current(k);
						inner->visit(dv);
					}
				}

				void visit(::opcpp::accessors::unique_ptr_info& info)
				{
					if (skip(info)) return;
					bool has = false;
					if (!ctx.source.read_pod(has)) return;
					if (has)
					{
						if (info.allocate_default() && info.get_inner())
						{
							fallback_load_visitor dv(ctx, false);
							info.get_inner()->visit(dv);
						}
					}
					else
						info.reset();
				}

				void visit(::opcpp::accessors::shared_ptr_info& info)
				{
					if (skip(info)) return;
					bool has = false;
					if (!ctx.source.read_pod(has)) return;
					if (has)
					{
						if (info.allocate_default() && info.get_inner())
						{
							fallback_load_visitor dv(ctx, false);
							info.get_inner()->visit(dv);
						}
					}
					else
						info.reset();
				}

				void visit(::opcpp::accessors::enum_info& info)
				{
					if (skip(info)) return;
					int v = 0;
					if (ctx.source.read_pod(v))
						info.from_int(v);
				}

				void visit(::opcpp::accessors::struct_info& info)
				{
					if (skip(info)) return;
					const type_desc* td = info.get_type().get_direct_desc();
					if (td)
						load_object(ctx, info.address(), *td);
					else
					{
						fallback_load_visitor fv(ctx, true);
						info.visit_data_members(fv);
					}
				}

				void visit(::opcpp::accessors::class_info& info)
				{
					if (skip(info)) return;
					::opcpp::base::class_base* cb = info.get_class();
					if (!cb) return;
					const type_desc* td = cb->get_type().get_direct_desc();
					if (td && td->from_class_base)
						load_object(ctx, (*td->from_class_base)(cb), *td);
					else
					{
						fallback_load_visitor fv(ctx, true);
						info.visit_data_members(fv);
					}
				}

				void visit(::opcpp::accessors::reference_info& info)
				{
					if (skip(info)) return;
					if (::opcpp::accessors::member_info* inner = info.get_inner())
					{
						fallback_load_visitor dv(ctx, false);
						inner->visit(dv);
					}
				}

				void visit(::opcpp::accessors::pair_info& info)
				{
					if (skip(info)) return;
					fallback_load_visitor dv(ctx, false);
					if (info.get_first())  info.get_first()->visit(dv);
					if (info.get_second()) info.get_second()->visit(dv);
				}

				void visit(::opcpp::accessors::optional_info& info)
				{
					if (skip(info)) return;
					bool has = false;
					if (!ctx.source.read_pod(has)) return;
					if (has)
					{
						if (info.emplace_default() && info.get_inner())
						{
							fallback_load_visitor dv(ctx, false);
							info.get_inner()->visit(dv);
						}
					}
					else
						info.reset();
				}

				void visit(::opcpp::accessors::array_info& info)
				{
					if (skip(info)) return;
					const size_t n = info.size();
					if (n == 0u) return;
					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;
					if (inner->to< ::opcpp::accessors::bytes_info >()
						|| inner->to< ::opcpp::accessors::int_info >()
						|| inner->to< ::opcpp::accessors::float_info >()
						|| inner->to< ::opcpp::accessors::double_info >()
						|| inner->to< ::opcpp::accessors::bool_info >())
					{
						ctx.source.read_bytes(info.address(), n * inner->type_size());
						return;
					}
					if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
					{
						if (si->get_type().is_pod())
						{
							ctx.source.read_bytes(info.address(), n * si->type_size());
							return;
						}
					}
					fallback_load_visitor dv(ctx, false);
					for (size_t i = 0u; i < n; ++i)
					{
						info.set_current(i);
						inner->visit(dv);
						if (!ctx.source.ok()) return;
					}
				}

				void visit(::opcpp::accessors::vector_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n))
						return;
					info.clear();
					if (n == 0u) return;

					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;

					if (inner->to< ::opcpp::accessors::bool_info >())
					{
						if (ctx.source.is_flat() && n > ctx.source.flat_remaining())
						{
							ctx.source.failed = true;
							return;
						}
						info.reserve(n);
						for (size_t i = 0u; i < n && ctx.source.ok(); ++i)
						{
							bool b = false;
							if (!ctx.source.read_pod(b)) return;
							info.push_back(b);
						}
						return;
					}

					if (inner->to< ::opcpp::accessors::bytes_info >()
						|| inner->to< ::opcpp::accessors::int_info >()
						|| inner->to< ::opcpp::accessors::float_info >()
						|| inner->to< ::opcpp::accessors::double_info >())
					{
						const size_t elem_sz = inner->type_size();
						if (ctx.source.is_flat() && n > ctx.source.flat_remaining() / elem_sz)
						{
							ctx.source.failed = true;
							return;
						}
						info.resize(n);
						if (info.begin())
							ctx.source.read_bytes(inner->address(), n * elem_sz);
						return;
					}

					if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
					{
						if (si->get_type().is_pod())
						{
							const size_t elem_sz = si->type_size();
							if (ctx.source.is_flat() && n > ctx.source.flat_remaining() / elem_sz)
							{
								ctx.source.failed = true;
								return;
							}
							info.resize(n);
							if (info.begin())
								ctx.source.read_bytes(si->address(), n * elem_sz);
							return;
						}
					}

					info.reserve(n);
					fallback_load_visitor dv(ctx, false);
					for (size_t i = 0u; i < n; ++i)
					{
						if (!info.push_back_default())
							return;
						inner->visit(dv);
						if (!ctx.source.ok()) return;
					}
				}

				void visit(::opcpp::accessors::set_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n)) return;
					info.clear();
					fallback_load_visitor dv(ctx, false);
					for (size_t i = 0u; i < n && ctx.source.ok(); ++i)
						info.insert_visit(dv);
				}

				void visit(::opcpp::accessors::multiset_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n)) return;
					info.clear();
					fallback_load_visitor dv(ctx, false);
					for (size_t i = 0u; i < n && ctx.source.ok(); ++i)
						info.insert_visit(dv);
				}

				void visit(::opcpp::accessors::value_container_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n)) return;
					info.clear();
					fallback_load_visitor dv(ctx, false);
					::opcpp::accessors::member_info* inner = info.get_inner();
					for (size_t i = 0u; i < n; ++i)
					{
						if (!info.push_back_default())
							return;
						inner->visit(dv);
						if (!ctx.source.ok()) return;
					}
				}

				void visit(::opcpp::accessors::key_container_info& info)
				{
					if (skip(info) || !info.is_serializable()) return;
					size_t n = 0u;
					if (!ctx.source.read_pod(n)) return;
					info.clear();
					fallback_load_visitor dv(ctx, false);
					for (size_t i = 0u; i < n && ctx.source.ok(); ++i)
						info.insert_visit(dv, dv);
				}

				void visit(::opcpp::accessors::raw_pointer_info& info)
				{
					if (skip(info)) return;
					::opcpp::accessors::member_info* inner = info.get_inner();
					if (!inner) return;
					if (::opcpp::accessors::class_info* ci = inner->to< ::opcpp::accessors::class_info >())
					{
						if (!ci->is_serializable()) return;
						int idx = -1;
						if (!ctx.source.read_pod(idx)) return;
						if (idx == -1)
						{
							info.set_pointer_unsafe(NULL);
							return;
						}
						void* existing = NULL;
						if (ctx.has_index(idx, existing))
						{
							info.set_pointer_class(static_cast< ::opcpp::base::class_base* >(existing));
							return;
						}
						std::string classname;
						if (!ctx.source.read_string(classname)) return;
						::opcpp::registration::class_type* ct = ::opcpp::registration::class_tracker::get_type(classname);
						if (!ct) return;
						::opcpp::base::class_base* newobj = ct->new_instance();
						ctx.set_index(idx, static_cast<void*>(newobj));
						info.set_pointer_class(newobj);
						if (newobj)
						{
							const type_desc* td = ct->get_direct_desc();
							if (td && td->from_class_base)
								load_object(ctx, (*td->from_class_base)(newobj), *td);
							else
							{
								fallback_load_visitor fv(ctx, true);
								ci->visit_data_members(fv);
							}
						}
					}
					else if (::opcpp::accessors::struct_info* si = inner->to< ::opcpp::accessors::struct_info >())
					{
						if (!si->is_serializable()) return;
						int idx = -1;
						if (!ctx.source.read_pod(idx)) return;
						if (idx == -1)
						{
							info.set_pointer_unsafe(NULL);
							return;
						}
						void* existing = NULL;
						if (ctx.has_index(idx, existing))
						{
							info.set_pointer_struct(static_cast< ::opcpp::base::struct_base* >(existing));
							return;
						}
						::opcpp::base::struct_base* newobj = si->get_type().new_instance();
						ctx.set_index(idx, static_cast<void*>(newobj));
						info.set_pointer_struct(newobj);
						if (newobj)
						{
							const type_desc* td = si->get_type().get_direct_desc();
							if (td)
								load_object(ctx, si->address(), *td);
							else
							{
								fallback_load_visitor fv(ctx, true);
								si->visit_data_members(fv);
							}
						}
					}
				}

			private:
				archive_read_ctx& ctx;
				bool              check_transient;
			};
		}
	}

	#endif //OPCPP_DIRECT_TABLES_DOH
}

code footer
{
	#ifndef OPCPP_DIRECT_CODECS_DOH
	#define OPCPP_DIRECT_CODECS_DOH

	namespace opcpp
	{
		namespace direct
		{
			//----------------------------------------------------------
			// Direct Typed Codecs & Field Classification Traits
			//----------------------------------------------------------
			namespace detail
			{
				template<typename InfoT>
				struct is_unknown_info
				{
					enum { value = 0 };
				};

				template<typename U>
				struct is_unknown_info< ::opcpp::accessors::unknown_info_type<U> >
				{
					enum { value = 1 };
				};

				template<typename T>
				struct can_default_construct
				{
				#ifdef OPCPP_CXX11
					enum { value = (std::is_default_constructible<T>::value && !std::is_abstract<T>::value) ? 1 : 0 };
				#else
					enum { value = (::opcpp::metadata::has_default_constructor<T>::value != 0) ? 1 : 0 };
				#endif
				};

				template<typename T>
				struct codec_ops;

				// Optional archive features may specialize this dispatcher for both
				// descriptor fields and values nested in containers.
				template<typename T>
				struct session_codec : codec_ops<T> {};

				template<typename T>
				struct codec_holder
				{
					static const field_codec instance;
				};

				template<typename T>
				const field_codec codec_holder<T>::instance = {
					&session_codec<T>::save,
					&session_codec<T>::load
				};

				template<typename T, bool NeedCodec>
				struct select_codec
				{
					static OPCPP_CONSTEXPR const field_codec* get() { return NULL; }
				};

				template<typename T>
				struct select_codec<T, true>
				{
					static OPCPP_CONSTEXPR const field_codec* get() { return &codec_holder<T>::instance; }
				};

				template<typename T, bool IsSubType>
				struct select_sub_type_fn
				{
					static OPCPP_CONSTEXPR const type_desc* (*get())() { return NULL; }
				};

				template<typename T>
				struct select_sub_type_fn<T, true>
				{
					static OPCPP_CONSTEXPR const type_desc* (*get())() { return &get_type_desc_thunk<T>; }
				};

				template<typename T, bool IsEnum>
				struct select_enum_type_fn
				{
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get())() { return NULL; }
				};

				template<typename T>
				struct select_enum_type_fn<T, true>
				{
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get())()
					{
						return &::opcpp::registration::get_enum_type<T>::get;
					}
				};

				// Primary classification for primitives, PODs, openum, opstruct, opclass,
				// custom selector<T> types (Beakiez), and unknown types.
				template<typename T, typename Enable = void>
				struct direct_traits
				{
					typedef typename ::opcpp::accessors::selector<T>::type selector_info_t;

					enum
					{
						is_pod    = ::opcpp::metadata::is_pod_serializable<T>::value ? 1 : 0,
						is_enum   = (!is_pod && ::opcpp::metadata::is_openum<T>::value) ? 1 : 0,
						is_struct = (!is_pod && !is_enum && ::opcpp::metadata::is_opstruct<T>::value) ? 1 : 0,
						is_class  = (!is_pod && !is_enum && !is_struct && ::opcpp::metadata::is_opclass<T>::value) ? 1 : 0,
						is_unk    = (!is_pod && !is_enum && !is_struct && !is_class && is_unknown_info<selector_info_t>::value) ? 1 : 0,
						kind      = is_pod    ? static_cast<int>(FK_RawPod)
						          : is_enum   ? static_cast<int>(FK_Openum)
						          : is_struct ? static_cast<int>(FK_OpStruct)
						          : is_class  ? static_cast<int>(FK_OpClass)
						          : is_unk    ? static_cast<int>(FK_Unknown)
						                      : static_cast<int>(FK_VisitorFallback),
						extra_flags = 0,
						needs_codec = 0
					};

					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())()
					{
						return select_sub_type_fn<T, (is_struct || is_class)>::get();
					}

					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())()
					{
						return select_enum_type_fn<T, (is_enum != 0)>::get();
					}

					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return NULL;
					}
				};

				// std::string
				template<>
				struct direct_traits<std::string, void>
				{
					enum { is_pod = 0, kind = FK_StdString, extra_flags = 0, needs_codec = 0 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active> static OPCPP_CONSTEXPR const field_codec* get_codec() { return NULL; }
				};

				// std::wstring
				template<>
				struct direct_traits<std::wstring, void>
				{
					enum { is_pod = 0, kind = FK_StdWString, extra_flags = 0, needs_codec = 0 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active> static OPCPP_CONSTEXPR const field_codec* get_codec() { return NULL; }
				};

			#ifdef OPCPP_CXX17
				// std::string_view (wire-compatible with std::string; zero-copy load from flat buffers)
				template<>
				struct direct_traits<std::string_view, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<std::string_view, Active>::get();
					}
				};

				// std::wstring_view (wire-compatible with std::wstring; zero-copy aligned load from flat buffers)
				template<>
				struct direct_traits<std::wstring_view, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<std::wstring_view, Active>::get();
					}
				};
			#endif

			#ifdef OPCPP_CXX20
				// std::span<T, Extent> (wire-compatible with std::vector<remove_const_t<T>>)
				template<typename T, size_t Extent>
				struct direct_traits<std::span<T, Extent>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<std::span<T, Extent>, Active>::get();
					}
				};
			#endif

				// Raw pointers T* (direct pointer-graph codec for opclass*/opstruct*)
				template<typename U>
				struct direct_traits<U*, void>
				{
					typedef typename ::opcpp::metafunction::remove_cv<U>::type clean_u;
					typedef typename ::opcpp::accessors::selector<U*>::type    selector_info_t;

					enum
					{
						is_pod      = 0,
						is_op_ptr   = (::opcpp::metadata::is_opclass<clean_u>::value || ::opcpp::metadata::is_opstruct<clean_u>::value) ? 1 : 0,
						is_unk      = (!is_op_ptr && is_unknown_info<selector_info_t>::value) ? 1 : 0,
						kind        = is_op_ptr ? static_cast<int>(FK_Codec)
						            : is_unk    ? static_cast<int>(FK_Unknown)
						                        : static_cast<int>(FK_VisitorFallback),
						extra_flags = static_cast<int>(FF_Pointer),
						needs_codec = is_op_ptr
					};

					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())()
					{
						return select_sub_type_fn<clean_u, (is_op_ptr != 0)>::get();
					}

					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }

					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<U*, (Active && needs_codec != 0)>::get();
					}
				};

				// Fixed C-arrays T[N]: POD -> FK_RawPod (single memcpy), complex -> FK_Codec
				template<typename T, size_t N>
				struct direct_traits<T[N], void>
				{
					enum
					{
						is_pod      = ::opcpp::metadata::is_pod_serializable<T>::value ? 1 : 0,
						kind        = is_pod ? static_cast<int>(FK_RawPod) : static_cast<int>(FK_Codec),
						extra_flags = 0,
						needs_codec = is_pod ? 0 : 1
					};
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<T[N], (Active && needs_codec != 0)>::get();
					}
				};

				// std::vector<T, A>
				template<typename T, typename A>
				struct direct_traits<std::vector<T, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<std::vector<T, A>, Active>::get();
					}
				};

			#ifdef OPCPP_CXX11
				// std::array<T, N>: POD -> FK_RawPod (single memcpy), complex -> FK_Codec
				template<typename T, size_t N>
				struct direct_traits<std::array<T, N>, void>
				{
					enum
					{
						is_pod      = ::opcpp::metadata::is_pod_serializable<std::array<T, N> >::value ? 1 : 0,
						kind        = is_pod ? static_cast<int>(FK_RawPod) : static_cast<int>(FK_Codec),
						extra_flags = 0,
						needs_codec = is_pod ? 0 : 1
					};
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<std::array<T, N>, (Active && needs_codec != 0)>::get();
					}
				};
			#endif

				// std::pair<A, B>
				template<typename A, typename B>
				struct direct_traits<std::pair<A, B>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec()
					{
						return select_codec<std::pair<A, B>, Active>::get();
					}
				};

			#ifdef OPCPP_STL_LIST
				template<typename T, typename A>
				struct direct_traits<std::list<T, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::list<T, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_DEQUE
				template<typename T, typename A>
				struct direct_traits<std::deque<T, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::deque<T, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_SET
				template<typename T, typename P, typename A>
				struct direct_traits<std::set<T, P, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::set<T, P, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_MULTISET
				template<typename T, typename P, typename A>
				struct direct_traits<std::multiset<T, P, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::multiset<T, P, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_MAP
				template<typename K, typename V, typename P, typename A>
				struct direct_traits<std::map<K, V, P, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::map<K, V, P, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_MULTIMAP
				template<typename K, typename V, typename P, typename A>
				struct direct_traits<std::multimap<K, V, P, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::multimap<K, V, P, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_UNORDERED_SET
				template<typename T, typename H, typename E, typename A>
				struct direct_traits<std::unordered_set<T, H, E, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::unordered_set<T, H, E, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_UNORDERED_MULTISET
				template<typename T, typename H, typename E, typename A>
				struct direct_traits<std::unordered_multiset<T, H, E, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::unordered_multiset<T, H, E, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_UNORDERED_MAP
				template<typename K, typename V, typename H, typename E, typename A>
				struct direct_traits<std::unordered_map<K, V, H, E, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::unordered_map<K, V, H, E, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_UNORDERED_MULTIMAP
				template<typename K, typename V, typename H, typename E, typename A>
				struct direct_traits<std::unordered_multimap<K, V, H, E, A>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::unordered_multimap<K, V, H, E, A>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_OPTIONAL
				template<typename T>
				struct direct_traits<std::optional<T>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::optional<T>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_MEMORY
				template<typename T, typename D>
				struct direct_traits<std::unique_ptr<T, D>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = FF_Pointer, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::unique_ptr<T, D>, Active>::get(); }
				};

				template<typename T>
				struct direct_traits<std::shared_ptr<T>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = FF_Pointer, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::shared_ptr<T>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_FLAT_SET
				template<typename K, typename C, typename KC>
				struct direct_traits<std::flat_set<K, C, KC>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::flat_set<K, C, KC>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_FLAT_MAP
				template<typename K, typename V, typename C, typename KC, typename VC>
				struct direct_traits<std::flat_map<K, V, C, KC, VC>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::flat_map<K, V, C, KC, VC>, Active>::get(); }
				};
			#endif

			#ifdef OPCPP_STL_INPLACE_VECTOR
				template<typename T, size_t N>
				struct direct_traits<std::inplace_vector<T, N>, void>
				{
					enum { is_pod = 0, kind = FK_Codec, extra_flags = 0, needs_codec = 1 };
					static OPCPP_CONSTEXPR const type_desc* (*get_sub_type_fn())() { return NULL; }
					static OPCPP_CONSTEXPR ::opcpp::registration::enum_type* (*get_enum_type_fn())() { return NULL; }
					template<bool Active>
					static OPCPP_CONSTEXPR const field_codec* get_codec() { return select_codec<std::inplace_vector<T, N>, Active>::get(); }
				};
			#endif

				// Constant-initializable field_desc factory (handles normal, bitfield, ref, and static specs)
				template<typename Traits, int Kind, bool Active>
				struct aux_union_builder
				{
					static OPCPP_CONSTEXPR field_desc::aux_union build()
					{
						return field_desc::aux_union();
					}
				};

				template<typename Traits, bool Active>
				struct aux_union_builder<Traits, FK_OpStruct, Active>
				{
					static OPCPP_CONSTEXPR field_desc::aux_union build()
					{
						return field_desc::aux_union(Traits::get_sub_type_fn());
					}
				};

				template<typename Traits, bool Active>
				struct aux_union_builder<Traits, FK_OpClass, Active>
				{
					static OPCPP_CONSTEXPR field_desc::aux_union build()
					{
						return field_desc::aux_union(Traits::get_sub_type_fn());
					}
				};

				template<typename Traits, bool Active>
				struct aux_union_builder<Traits, FK_Openum, Active>
				{
					static OPCPP_CONSTEXPR field_desc::aux_union build()
					{
						return field_desc::aux_union(Traits::get_enum_type_fn());
					}
				};

				template<typename Traits, bool Active>
				struct aux_union_builder<Traits, FK_Codec, Active>
				{
					static OPCPP_CONSTEXPR field_desc::aux_union build()
					{
						return field_desc::aux_union(Traits::template get_codec<Active>());
					}
				};

				template<typename FieldTag, typename Spec, typename CleanT>
				struct field_desc_builder
				{
					typedef direct_traits<CleanT> traits;
					enum
					{
						is_tr = ::opcpp::metadata::is_transient<FieldTag>::value ? 1 : 0,
						f_flags = (is_tr ? static_cast<int>(FF_Transient) : 0)
						        | (traits::is_pod ? static_cast<int>(FF_Pod) : 0)
						        | traits::extra_flags
					};

					static OPCPP_CONSTEXPR field_desc build()
					{
						return field_desc(
							Spec::offset(),
							Spec::byte_size(),
							static_cast<unsigned int>(traits::kind),
							static_cast<unsigned int>(f_flags),
							aux_union_builder<traits, traits::kind, (is_tr == 0)>::build()
						);
					}
				};

				template<typename FieldTag, typename Spec>
				struct field_desc_builder<FieldTag, Spec, void>
				{
					enum
					{
						is_tr = ::opcpp::metadata::is_transient<FieldTag>::value ? 1 : 0
					};

					static OPCPP_CONSTEXPR field_desc build()
					{
						return field_desc(
							0u,
							0u,
							static_cast<unsigned int>(FK_VisitorFallback),
							static_cast<unsigned int>(Spec::direct_flags() | (is_tr ? static_cast<unsigned int>(FF_Transient) : 0u)),
							field_desc::aux_union()
						);
					}
				};

				template<typename FieldTag, typename Spec>
				inline OPCPP_CONSTEXPR field_desc make_field_desc()
				{
					return field_desc_builder<FieldTag, Spec, typename Spec::clean_type>::build();
				}

				//----------------------------------------------------------
				// Typed Direct Value Save/Load Dispatchers
				//----------------------------------------------------------
				template<typename T, int Kind>
				struct value_dispatch
				{
					static inline void save(archive_write_ctx&, const T&) {}
					static inline bool load(archive_read_ctx& ctx, T&) { return ctx.source.ok(); }
				};

				// FK_RawPod
				template<typename T>
				struct value_dispatch<T, FK_RawPod>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						ctx.sink.write_bytes(&v, sizeof(T));
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						return ctx.source.read_bytes(&v, sizeof(T));
					}
				};

				// FK_StdString
				template<typename T>
				struct value_dispatch<T, FK_StdString>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						ctx.sink.write_string(v);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						return ctx.source.read_string(v);
					}
				};

				// FK_StdWString
				template<typename T>
				struct value_dispatch<T, FK_StdWString>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						ctx.sink.write_wstring(v);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						return ctx.source.read_wstring(v);
					}
				};

				// FK_Openum
				template<typename T>
				struct value_dispatch<T, FK_Openum>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						int iv = 0;
						if (::opcpp::registration::enum_type* et = ::opcpp::registration::get_enum_type<T>::get())
							iv = et->read_raw_int(&v);
						else
							iv = static_cast<int>(v.to_int());
						ctx.sink.write_pod(iv);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						int iv = 0;
						if (!ctx.source.read_pod(iv))
							return false;
						if (::opcpp::registration::enum_type* et = ::opcpp::registration::get_enum_type<T>::get())
						{
							int validated = 0;
							if (et->value_from_int(iv, validated))
								et->write_raw_int(&v, validated);
						}
						return true;
					}
				};

				// FK_OpStruct
				template<typename T>
				struct value_dispatch<T, FK_OpStruct>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						if (const type_desc* td = get_type_desc<T>())
							save_object(ctx, &v, *td);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						if (const type_desc* td = get_type_desc<T>())
							return load_object(ctx, &v, *td);
						return ctx.source.ok();
					}
				};

				// FK_OpClass (uses dynamic runtime type for polymorphic base-ref safety)
				template<typename T>
				struct value_dispatch<T, FK_OpClass>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						::opcpp::base::class_base* cb = const_cast<T*>(&v);
						const type_desc* td = cb->get_type().get_direct_desc();
						if (td && td->from_class_base)
							save_object(ctx, (*td->from_class_base)(cb), *td);
						else if (const type_desc* std_td = get_type_desc<T>())
							save_object(ctx, &v, *std_td);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						::opcpp::base::class_base* cb = &v;
						const type_desc* td = cb->get_type().get_direct_desc();
						if (td && td->from_class_base)
							return load_object(ctx, (*td->from_class_base)(cb), *td);
						if (const type_desc* std_td = get_type_desc<T>())
							return load_object(ctx, &v, *std_td);
						return ctx.source.ok();
					}
				};

				// FK_Codec
				template<typename T>
				struct value_dispatch<T, FK_Codec>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						session_codec<T>::save(ctx, &v);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						return session_codec<T>::load(ctx, &v);
					}
				};

				// FK_VisitorFallback (custom Beakiez selector<T> types at top level or nested)
				template<typename T>
				struct value_dispatch<T, FK_VisitorFallback>
				{
					static inline void save(archive_write_ctx& ctx, const T& v)
					{
						fallback_save_visitor fv(ctx, false);
						::opcpp::accessors::build_accessor(const_cast<T&>(v)).visit(fv);
					}
					static inline bool load(archive_read_ctx& ctx, T& v)
					{
						fallback_load_visitor fv(ctx, false);
						::opcpp::accessors::build_accessor(v).visit(fv);
						return ctx.source.ok();
					}
				};

				//----------------------------------------------------------
				// Codec Implementations (Containers, Pointers, Arrays, Pairs)
				//----------------------------------------------------------

				// Raw pointer codec: opclass* (polymorphic + pointer graph)
				template<typename U, bool IsClass, bool IsStruct>
				struct raw_ptr_codec
				{
					static inline void save(archive_write_ctx&, const void*) {}
					static inline bool load(archive_read_ctx& ctx, void*) { return ctx.source.ok(); }
				};

				template<typename U>
				struct raw_ptr_codec<U, true, false>
				{
					typedef typename ::opcpp::metafunction::remove_cv<U>::type clean_u;

					static void save(archive_write_ctx& ctx, const void* field_ptr)
					{
						U* ptr = *static_cast<U* const*>(field_ptr);
						if (!ptr)
						{
							const int null_idx = -1;
							ctx.sink.write_pod(null_idx);
							return;
						}
						::opcpp::base::class_base* cb = const_cast<clean_u*>(ptr);
						::opcpp::registration::class_type& rt = cb->get_type();
						if (!rt.is_serializable())
						{
							const int null_idx = -1;
							ctx.sink.write_pod(null_idx);
							return;
						}
						int idx = 0;
						const bool indexed = ctx.has_pointer(static_cast<const void*>(cb), idx);
						ctx.sink.write_pod(idx);
						if (!indexed)
						{
							ctx.sink.write_cstr(rt.get_name());
							const type_desc* td = rt.get_direct_desc();
							if (td && td->from_class_base)
								save_object(ctx, (*td->from_class_base)(cb), *td);
							else if (ctx.fallback_visitor)
								cb->visit_data_members(*ctx.fallback_visitor);
						}
					}

					static bool load(archive_read_ctx& ctx, void* field_ptr)
					{
						U*& ptr = *static_cast<U**>(field_ptr);
						int idx = -1;
						if (!ctx.source.read_pod(idx))
							return false;
						if (idx == -1)
						{
							ptr = NULL;
							return true;
						}
						void* existing = NULL;
						if (ctx.has_index(idx, existing))
						{
							::opcpp::base::class_base* cb = static_cast< ::opcpp::base::class_base* >(existing);
							ptr = cb ? ::opcpp::casting::class_cast<clean_u>(cb) : NULL;
							return true;
						}
						std::string classname;
						if (!ctx.source.read_string(classname))
							return false;
						::opcpp::registration::class_type* ct = ::opcpp::registration::class_tracker::get_type(classname);
						if (!ct)
						{
							ptr = NULL;
							return false;
						}
						::opcpp::base::class_base* newobj = ct->new_instance();
						ctx.set_index(idx, static_cast<void*>(newobj));
						ptr = newobj ? ::opcpp::casting::class_cast<clean_u>(newobj) : NULL;
						if (!newobj)
							return true;
						const type_desc* td = ct->get_direct_desc();
						if (td && td->from_class_base)
							return load_object(ctx, (*td->from_class_base)(newobj), *td);
						if (ctx.fallback_visitor)
							newobj->visit_data_members(*ctx.fallback_visitor);
						return ctx.source.ok();
					}
				};

				// Raw pointer codec: opstruct* (pointer graph)
				template<typename U>
				struct raw_ptr_codec<U, false, true>
				{
					typedef typename ::opcpp::metafunction::remove_cv<U>::type clean_u;

					static void save(archive_write_ctx& ctx, const void* field_ptr)
					{
						if (!::opcpp::metadata::is_serializable<clean_u>::value)
							return;
						U* ptr = *static_cast<U* const*>(field_ptr);
						if (!ptr)
						{
							const int null_idx = -1;
							ctx.sink.write_pod(null_idx);
							return;
						}
						int idx = 0;
						const bool indexed = ctx.has_pointer(static_cast<const void*>(ptr), idx);
						ctx.sink.write_pod(idx);
						if (!indexed)
							save_value<clean_u>(ctx, *ptr);
					}

					static bool load(archive_read_ctx& ctx, void* field_ptr)
					{
						if (!::opcpp::metadata::is_serializable<clean_u>::value)
							return true;
						U*& ptr = *static_cast<U**>(field_ptr);
						int idx = -1;
						if (!ctx.source.read_pod(idx))
							return false;
						if (idx == -1)
						{
							ptr = NULL;
							return true;
						}
						void* existing = NULL;
						if (ctx.has_index(idx, existing))
						{
							ptr = static_cast<clean_u*>(existing);
							return true;
						}
						::opcpp::registration::struct_type* st = ::opcpp::registration::get_struct_type<clean_u>::get();
						clean_u* newobj = st ? static_cast<clean_u*>(st->new_instance()) : NULL;
						ctx.set_index(idx, static_cast<void*>(newobj));
						ptr = newobj;
						if (!newobj)
							return true;
						return load_value<clean_u>(ctx, *newobj);
					}
				};

				template<typename U>
				struct codec_ops<U*>
				{
					typedef typename ::opcpp::metafunction::remove_cv<U>::type clean_u;
					typedef raw_ptr_codec<
						U,
						(::opcpp::metadata::is_opclass<clean_u>::value != 0),
						(::opcpp::metadata::is_opstruct<clean_u>::value != 0)
					> impl_t;

					static void save(archive_write_ctx& ctx, const void* p) { impl_t::save(ctx, p); }
					static bool load(archive_read_ctx& ctx, void* p)        { return impl_t::load(ctx, p); }
				};

				// Fixed C-arrays T[N] (non-POD elements)
				template<typename T, size_t N>
				struct codec_ops<T[N]>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const T* arr = static_cast<const T*>(p);
						for (size_t i = 0u; i < N; ++i)
							save_value<T>(ctx, arr[i]);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						T* arr = static_cast<T*>(p);
						for (size_t i = 0u; i < N; ++i)
						{
							if (!load_value<T>(ctx, arr[i]))
								return false;
						}
						return true;
					}
				};

				// std::vector<T, A> — POD bulk copy vs complex element loop (guarded for non-default-constructible T)
				template<typename T, typename A, bool IsPod, bool CanConstruct>
				struct vector_codec_impl
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::vector<T, A>& v = *static_cast<const std::vector<T, A>*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						for (size_t i = 0u; i < n; ++i)
							save_value<T>(ctx, v[i]);
					}
					static bool load(archive_read_ctx& ctx, void*)
					{
						size_t n = 0u;
						return ctx.source.read_pod(n);
					}
				};

				template<typename T, typename Container>
				struct pod_vector_codec
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const Container& v = *static_cast<const Container*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						if (n > 0u)
							ctx.sink.write_bytes(&v[0], n * sizeof(T));
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						Container& v = *static_cast<Container*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;
						if (n == 0u)
						{
							v.clear();
							return true;
						}
						if (ctx.source.is_flat() && n > ctx.source.flat_remaining() / sizeof(T))
						{
							ctx.source.failed = true;
							return false;
						}
					#ifdef OPCPP_CXX17
						if constexpr (sizeof(T) == 1u)
						{
							if (ctx.source.is_flat())
							{
								const unsigned char* src_ptr = NULL;
								if (!ctx.source.read_bytes_view(n, src_ptr))
									return false;
								const T* typed_ptr = reinterpret_cast<const T*>(src_ptr);
								v.assign(typed_ptr, typed_ptr + n);
								return true;
							}
						}
					#endif
						v.resize(n);
						return ctx.source.read_bytes(&v[0], n * sizeof(T));
					}
				};

				template<typename T, typename A>
				struct vector_codec_impl<T, A, true, true> : pod_vector_codec<T, std::vector<T, A> > {};

				template<typename T, typename A>
				struct vector_codec_impl<T, A, false, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::vector<T, A>& v = *static_cast<const std::vector<T, A>*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						for (size_t i = 0u; i < n; ++i)
							save_value<T>(ctx, v[i]);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::vector<T, A>& v = *static_cast<std::vector<T, A>*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;
						if (n == 0u)
						{
							v.clear();
							return true;
						}
						v.resize(n);
						for (size_t i = 0u; i < n; ++i)
						{
							if (!load_value<T>(ctx, v[i]))
								return false;
						}
						return true;
					}
				};

				template<typename T, typename A>
				struct codec_ops< std::vector<T, A> >
				{
					typedef vector_codec_impl<
						T, A,
						(::opcpp::metadata::is_pod_serializable<T>::value != 0),
						(can_default_construct<T>::value != 0)
					> impl_t;

					static void save(archive_write_ctx& ctx, const void* p) { impl_t::save(ctx, p); }
					static bool load(archive_read_ctx& ctx, void* p)        { return impl_t::load(ctx, p); }
				};

				// Bit-packed std::vector<bool, A> specialization (never calls .data())
				template<typename A>
				struct codec_ops< std::vector<bool, A> >
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::vector<bool, A>& v = *static_cast<const std::vector<bool, A>*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						for (size_t i = 0u; i < n; ++i)
						{
							const bool b = v[i];
							ctx.sink.write_pod(b);
						}
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::vector<bool, A>& v = *static_cast<std::vector<bool, A>*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;
						if (ctx.source.is_flat() && n > ctx.source.flat_remaining())
						{
							ctx.source.failed = true;
							return false;
						}
						v.resize(n);
						for (size_t i = 0u; i < n; ++i)
						{
							bool b = false;
							if (!ctx.source.read_pod(b))
								return false;
							v[i] = b;
						}
						return true;
					}
				};

			#ifdef OPCPP_CXX11
				// std::array<T, N> (non-POD elements)
				template<typename T, size_t N>
				struct codec_ops< std::array<T, N> >
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::array<T, N>& arr = *static_cast<const std::array<T, N>*>(p);
						for (size_t i = 0u; i < N; ++i)
							save_value<T>(ctx, arr[i]);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::array<T, N>& arr = *static_cast<std::array<T, N>*>(p);
						for (size_t i = 0u; i < N; ++i)
						{
							if (!load_value<T>(ctx, arr[i]))
								return false;
						}
						return true;
					}
				};
			#endif

				// std::pair<A, B>
				template<typename A, typename B>
				struct codec_ops< std::pair<A, B> >
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::pair<A, B>& pr = *static_cast<const std::pair<A, B>*>(p);
						save_value<A>(ctx, pr.first);
						save_value<B>(ctx, pr.second);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::pair<A, B>& pr = *static_cast<std::pair<A, B>*>(p);
						return load_value<A>(ctx, pr.first) && load_value<B>(ctx, pr.second);
					}
				};

				// Generic sequence container helper (std::list, std::deque)
				template<typename SeqT, typename T, bool CanConstruct>
				struct seq_container_codec
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const SeqT& c = *static_cast<const SeqT*>(p);
						const size_t n = c.size();
						ctx.sink.write_pod(n);
						for (typename SeqT::const_iterator it = c.begin(); it != c.end(); ++it)
							save_value<T>(ctx, *it);
					}
					static bool load(archive_read_ctx& ctx, void*)
					{
						size_t n = 0u;
						return ctx.source.read_pod(n);
					}
				};

				template<typename SeqT, typename T>
				struct seq_container_codec<SeqT, T, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const SeqT& c = *static_cast<const SeqT*>(p);
						const size_t n = c.size();
						ctx.sink.write_pod(n);
						for (typename SeqT::const_iterator it = c.begin(); it != c.end(); ++it)
							save_value<T>(ctx, *it);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						SeqT& c = *static_cast<SeqT*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;
						c.clear();
						for (size_t i = 0u; i < n; ++i)
						{
						#ifdef OPCPP_CXX11
							c.emplace_back();
						#else
							c.push_back(T());
						#endif
							if (!load_value<T>(ctx, c.back()))
								return false;
						}
						return true;
					}
				};

				// Generic set container helper (std::set, std::multiset, std::unordered_set, std::flat_set)
				template<typename SetT, typename T, bool CanConstruct>
				struct set_container_codec
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const SetT& c = *static_cast<const SetT*>(p);
						const size_t n = c.size();
						ctx.sink.write_pod(n);
						for (typename SetT::const_iterator it = c.begin(); it != c.end(); ++it)
							save_value<T>(ctx, *it);
					}
					static bool load(archive_read_ctx& ctx, void*)
					{
						size_t n = 0u;
						return ctx.source.read_pod(n);
					}
				};

				template<typename SetT, typename T>
				struct set_container_codec<SetT, T, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const SetT& c = *static_cast<const SetT*>(p);
						const size_t n = c.size();
						ctx.sink.write_pod(n);
						for (typename SetT::const_iterator it = c.begin(); it != c.end(); ++it)
							save_value<T>(ctx, *it);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						SetT& c = *static_cast<SetT*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;
						c.clear();
						for (size_t i = 0u; i < n; ++i)
						{
							T elem;
							if (!load_value<T>(ctx, elem))
								return false;
						#ifdef OPCPP_CXX11
							c.insert(std::move(elem));
						#else
							c.insert(elem);
						#endif
						}
						return true;
					}
				};

				// Generic map container helper (std::map, std::multimap, std::unordered_map, std::flat_map)
				template<typename MapT, typename K, typename V, bool CanConstruct>
				struct map_container_codec
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const MapT& c = *static_cast<const MapT*>(p);
						const size_t n = c.size();
						ctx.sink.write_pod(n);
						for (typename MapT::const_iterator it = c.begin(); it != c.end(); ++it)
						{
							save_value<K>(ctx, it->first);
							save_value<V>(ctx, it->second);
						}
					}
					static bool load(archive_read_ctx& ctx, void*)
					{
						size_t n = 0u;
						return ctx.source.read_pod(n);
					}
				};

				template<typename MapT, typename K, typename V>
				struct map_container_codec<MapT, K, V, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const MapT& c = *static_cast<const MapT*>(p);
						const size_t n = c.size();
						ctx.sink.write_pod(n);
						for (typename MapT::const_iterator it = c.begin(); it != c.end(); ++it)
						{
							save_value<K>(ctx, it->first);
							save_value<V>(ctx, it->second);
						}
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						MapT& c = *static_cast<MapT*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;
						c.clear();
						for (size_t i = 0u; i < n; ++i)
						{
							K k;
							V v;
							if (!load_value<K>(ctx, k) || !load_value<V>(ctx, v))
								return false;
						#ifdef OPCPP_CXX11
							c.emplace(std::move(k), std::move(v));
						#else
							c.insert(std::make_pair(k, v));
						#endif
						}
						return true;
					}
				};

			#ifdef OPCPP_STL_LIST
				template<typename T, typename A>
				struct codec_ops< std::list<T, A> > : seq_container_codec< std::list<T, A>, T, (can_default_construct<T>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_DEQUE
				template<typename T, typename A>
				struct codec_ops< std::deque<T, A> > : seq_container_codec< std::deque<T, A>, T, (can_default_construct<T>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_SET
				template<typename T, typename P, typename A>
				struct codec_ops< std::set<T, P, A> > : set_container_codec< std::set<T, P, A>, T, (can_default_construct<T>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_MULTISET
				template<typename T, typename P, typename A>
				struct codec_ops< std::multiset<T, P, A> > : set_container_codec< std::multiset<T, P, A>, T, (can_default_construct<T>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_MAP
				template<typename K, typename V, typename P, typename A>
				struct codec_ops< std::map<K, V, P, A> > : map_container_codec< std::map<K, V, P, A>, K, V, (can_default_construct<K>::value != 0 && can_default_construct<V>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_MULTIMAP
				template<typename K, typename V, typename P, typename A>
				struct codec_ops< std::multimap<K, V, P, A> > : map_container_codec< std::multimap<K, V, P, A>, K, V, (can_default_construct<K>::value != 0 && can_default_construct<V>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_UNORDERED_SET
				template<typename T, typename H, typename E, typename A>
				struct codec_ops< std::unordered_set<T, H, E, A> > : set_container_codec< std::unordered_set<T, H, E, A>, T, (can_default_construct<T>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_UNORDERED_MULTISET
				template<typename T, typename H, typename E, typename A>
				struct codec_ops< std::unordered_multiset<T, H, E, A> > : set_container_codec< std::unordered_multiset<T, H, E, A>, T, (can_default_construct<T>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_UNORDERED_MAP
				template<typename K, typename V, typename H, typename E, typename A>
				struct codec_ops< std::unordered_map<K, V, H, E, A> > : map_container_codec< std::unordered_map<K, V, H, E, A>, K, V, (can_default_construct<K>::value != 0 && can_default_construct<V>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_UNORDERED_MULTIMAP
				template<typename K, typename V, typename H, typename E, typename A>
				struct codec_ops< std::unordered_multimap<K, V, H, E, A> > : map_container_codec< std::unordered_multimap<K, V, H, E, A>, K, V, (can_default_construct<K>::value != 0 && can_default_construct<V>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_OPTIONAL
				template<typename T, bool CanConstruct>
				struct optional_codec_impl
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::optional<T>& opt = *static_cast<const std::optional<T>*>(p);
						const bool has = opt.has_value();
						ctx.sink.write_pod(has);
						if (has)
							save_value<T>(ctx, *opt);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::optional<T>& opt = *static_cast<std::optional<T>*>(p);
						bool has = false;
						if (!ctx.source.read_pod(has))
							return false;
						opt.reset();
						return true;
					}
				};

				template<typename T>
				struct optional_codec_impl<T, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::optional<T>& opt = *static_cast<const std::optional<T>*>(p);
						const bool has = opt.has_value();
						ctx.sink.write_pod(has);
						if (has)
							save_value<T>(ctx, *opt);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::optional<T>& opt = *static_cast<std::optional<T>*>(p);
						bool has = false;
						if (!ctx.source.read_pod(has))
							return false;
						if (has)
						{
							opt.emplace();
							return load_value<T>(ctx, *opt);
						}
						opt.reset();
						return true;
					}
				};

				template<typename T>
				struct codec_ops< std::optional<T> > : optional_codec_impl<T, (can_default_construct<T>::value != 0)> {};
			#endif

			#ifdef OPCPP_STL_MEMORY
				template<typename T, bool IsOpClass, bool CanConstruct>
				struct smart_ptr_alloc_ops
				{
					static void save_pointee(archive_write_ctx& ctx, const T* ptr)
					{
						const bool has = (ptr != NULL);
						ctx.sink.write_pod(has);
						if (has)
							save_value<T>(ctx, *ptr);
					}
					static bool load_pointee(archive_read_ctx& ctx, T*& out_ptr)
					{
						bool has = false;
						out_ptr = NULL;
						return ctx.source.read_pod(has);
					}
				};

				template<typename T, bool CanConstruct>
				struct smart_ptr_alloc_ops<T, true, CanConstruct>
				{
					static void save_pointee(archive_write_ctx& ctx, const T* ptr)
					{
						if (!ptr)
						{
							const bool has = false;
							ctx.sink.write_pod(has);
							return;
						}
						::opcpp::base::class_base* cb = const_cast<T*>(ptr);
						if (!cb->get_type().is_serializable())
						{
							const bool has = false;
							ctx.sink.write_pod(has);
							return;
						}
						const bool has = true;
						ctx.sink.write_pod(has);
						ctx.sink.write_cstr(cb->get_type().get_name());
						const type_desc* td = cb->get_type().get_direct_desc();
						if (td && td->from_class_base)
							save_object(ctx, (*td->from_class_base)(cb), *td);
					}
					static bool load_pointee(archive_read_ctx& ctx, T*& out_ptr)
					{
						bool has = false;
						out_ptr = NULL;
						if (!ctx.source.read_pod(has))
							return false;
						if (!has)
							return true;
						std::string classname;
						if (!ctx.source.read_string(classname))
							return false;
						::opcpp::registration::class_type* ct = ::opcpp::registration::class_tracker::get_type(classname);
						if (!ct)
							return false;
						::opcpp::base::class_base* newobj = ct->new_instance();
						if (!newobj)
							return true;
						out_ptr = ::opcpp::casting::class_cast<T>(newobj);
						if (!out_ptr)
						{
							delete newobj;
							return false;
						}
						const type_desc* td = ct->get_direct_desc();
						if (td && td->from_class_base)
							return load_object(ctx, (*td->from_class_base)(newobj), *td);
						return true;
					}
				};

				template<typename T>
				struct smart_ptr_alloc_ops<T, false, true>
				{
					static void save_pointee(archive_write_ctx& ctx, const T* ptr)
					{
						const bool has = (ptr != NULL);
						ctx.sink.write_pod(has);
						if (has)
							save_value<T>(ctx, *ptr);
					}
					static bool load_pointee(archive_read_ctx& ctx, T*& out_ptr)
					{
						bool has = false;
						out_ptr = NULL;
						if (!ctx.source.read_pod(has))
							return false;
						if (!has)
							return true;
						out_ptr = new T();
						return load_value<T>(ctx, *out_ptr);
					}
				};

				template<typename T, typename D>
				struct codec_ops< std::unique_ptr<T, D> >
				{
					typedef smart_ptr_alloc_ops<T, (::opcpp::metadata::is_opclass<T>::value != 0), (can_default_construct<T>::value != 0)> ops_t;

					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::unique_ptr<T, D>& up = *static_cast<const std::unique_ptr<T, D>*>(p);
						ops_t::save_pointee(ctx, up.get());
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::unique_ptr<T, D>& up = *static_cast<std::unique_ptr<T, D>*>(p);
						T* raw = NULL;
						const bool ok = ops_t::load_pointee(ctx, raw);
						up.reset(raw);
						return ok;
					}
				};

				template<typename T>
				struct codec_ops< std::shared_ptr<T> >
				{
					typedef smart_ptr_alloc_ops<T, (::opcpp::metadata::is_opclass<T>::value != 0), (can_default_construct<T>::value != 0)> ops_t;

					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::shared_ptr<T>& sp = *static_cast<const std::shared_ptr<T>*>(p);
						ops_t::save_pointee(ctx, sp.get());
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::shared_ptr<T>& sp = *static_cast<std::shared_ptr<T>*>(p);
						T* raw = NULL;
						const bool ok = ops_t::load_pointee(ctx, raw);
						sp.reset(raw);
						return ok;
					}
				};
			#endif

			#ifdef OPCPP_STL_FLAT_SET
				template<typename K, typename C, typename KC>
				struct codec_ops< std::flat_set<K, C, KC> > : set_container_codec< std::flat_set<K, C, KC>, K, (can_default_construct<K>::value != 0) > {};
			#endif

			#ifdef OPCPP_STL_FLAT_MAP
				template<typename K, typename V, typename C, typename KC, typename VC>
				struct codec_ops< std::flat_map<K, V, C, KC, VC> > : map_container_codec< std::flat_map<K, V, C, KC, VC>, K, V, (can_default_construct<K>::value != 0 && can_default_construct<V>::value != 0) > {};
			#endif

			#ifdef OPCPP_CXX17
				template<>
				struct codec_ops<std::string_view>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						ctx.sink.write_string_view(*static_cast<const std::string_view*>(p));
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						return ctx.source.read_string_view(*static_cast<std::string_view*>(p));
					}
				};

				template<>
				struct codec_ops<std::wstring_view>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						ctx.sink.write_wstring_view(*static_cast<const std::wstring_view*>(p));
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						return ctx.source.read_wstring_view(*static_cast<std::wstring_view*>(p));
					}
				};
			#endif

			#ifdef OPCPP_CXX20
				template<typename T, size_t Extent>
				struct codec_ops< std::span<T, Extent> >
				{
					typedef std::remove_cv_t<T> clean_t;

					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::span<T, Extent>& sp = *static_cast<const std::span<T, Extent>*>(p);
						const size_t n = sp.size();
						ctx.sink.write_pod(n);
						if (n == 0u)
							return;
						if constexpr (::opcpp::metadata::is_pod_serializable<clean_t>::value != 0)
						{
							ctx.sink.write_bytes(sp.data(), n * sizeof(clean_t));
						}
						else
						{
							for (size_t i = 0u; i < n; ++i)
								save_value<clean_t>(ctx, sp[i]);
						}
					}

					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::span<T, Extent>& sp = *static_cast<std::span<T, Extent>*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n))
							return false;

						if constexpr (std::is_const_v<T>)
						{
							if constexpr (Extent != std::dynamic_extent || ::opcpp::metadata::is_pod_serializable<clean_t>::value == 0)
							{
								ctx.source.failed = true;
								return false;
							}
							else
							{
								if (n == 0u)
								{
									sp = std::span<T, Extent>();
									return true;
								}
								if (!ctx.source.is_flat()
									|| n > ctx.source.flat_remaining() / sizeof(clean_t)
									|| (alignof(clean_t) > 1u && (reinterpret_cast<size_t>(ctx.source.cur) % alignof(clean_t)) != 0u))
								{
									ctx.source.failed = true;
									return false;
								}
								const unsigned char* ptr = NULL;
								if (!ctx.source.read_bytes_view(n * sizeof(clean_t), ptr))
									return false;
								sp = std::span<T, Extent>(reinterpret_cast<T*>(ptr), n);
								return true;
							}
						}
						else
						{
							if constexpr (Extent == std::dynamic_extent)
							{
								if (n > sp.size())
								{
									ctx.source.failed = true;
									return false;
								}
								sp = sp.first(n);
							}
							else
							{
								if (n != Extent)
								{
									ctx.source.failed = true;
									return false;
								}
							}
							if (n == 0u)
								return true;
							if constexpr (::opcpp::metadata::is_pod_serializable<clean_t>::value != 0)
							{
								return ctx.source.read_bytes(sp.data(), n * sizeof(clean_t));
							}
							else
							{
								for (size_t i = 0u; i < n; ++i)
								{
									if (!load_value<clean_t>(ctx, sp[i]))
										return false;
								}
								return true;
							}
						}
					}
				};
			#endif

			#ifdef OPCPP_STL_INPLACE_VECTOR
				template<typename T, size_t N, bool IsPod, bool CanConstruct>
				struct inplace_vector_codec_impl
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::inplace_vector<T, N>& v = *static_cast<const std::inplace_vector<T, N>*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						for (size_t i = 0u; i < n; ++i)
							save_value<T>(ctx, v[i]);
					}
					static bool load(archive_read_ctx& ctx, void*)
					{
						size_t n = 0u;
						return ctx.source.read_pod(n);
					}
				};

				template<typename T, size_t N>
				struct inplace_vector_codec_impl<T, N, true, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::inplace_vector<T, N>& v = *static_cast<const std::inplace_vector<T, N>*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						if (n > 0u)
							ctx.sink.write_bytes(v.data(), n * sizeof(T));
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::inplace_vector<T, N>& v = *static_cast<std::inplace_vector<T, N>*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n) || n > N)
						{
							ctx.source.failed = true;
							return false;
						}
						v.resize(n);
						if (n > 0u)
							return ctx.source.read_bytes(v.data(), n * sizeof(T));
						return true;
					}
				};

				template<typename T, size_t N>
				struct inplace_vector_codec_impl<T, N, false, true>
				{
					static void save(archive_write_ctx& ctx, const void* p)
					{
						const std::inplace_vector<T, N>& v = *static_cast<const std::inplace_vector<T, N>*>(p);
						const size_t n = v.size();
						ctx.sink.write_pod(n);
						for (size_t i = 0u; i < n; ++i)
							save_value<T>(ctx, v[i]);
					}
					static bool load(archive_read_ctx& ctx, void* p)
					{
						std::inplace_vector<T, N>& v = *static_cast<std::inplace_vector<T, N>*>(p);
						size_t n = 0u;
						if (!ctx.source.read_pod(n) || n > N)
						{
							ctx.source.failed = true;
							return false;
						}
						v.resize(n);
						for (size_t i = 0u; i < n; ++i)
						{
							if (!load_value<T>(ctx, v[i]))
								return false;
						}
						return true;
					}
				};

				template<typename T, size_t N>
				struct codec_ops< std::inplace_vector<T, N> > : inplace_vector_codec_impl<T, N, (::opcpp::metadata::is_pod_serializable<T>::value != 0), (can_default_construct<T>::value != 0)> {};
			#endif
			}

			//----------------------------------------------------------
			// Public save_value / load_value / save_binary / load_binary
			//----------------------------------------------------------
			template<typename T>
			inline void save_value(archive_write_ctx& ctx, const T& val)
			{
				typedef typename ::opcpp::metafunction::remove_cv<T>::type clean_t;
				detail::value_dispatch<clean_t, detail::direct_traits<clean_t>::kind>::save(ctx, val);
			}

			template<typename T>
			inline bool load_value(archive_read_ctx& ctx, T& val)
			{
				typedef typename ::opcpp::metafunction::remove_cv<T>::type clean_t;
				return detail::value_dispatch<clean_t, detail::direct_traits<clean_t>::kind>::load(ctx, val);
			}

			/// High-level structured entry point: serialize any reflected value into a flat byte buffer.
			template<typename T>
			inline void save_binary(std::vector<unsigned char>& out_buffer, const T& value)
			{
				write_sink sink(out_buffer);
				archive_write_ctx ctx(sink);
				fallback_save_visitor fallback(ctx, true);
				ctx.fallback_visitor = &fallback;
				save_value(ctx, value);
				sink.flush();
			}

			/// High-level structured entry point: deserialize any reflected value from a flat byte buffer.
			template<typename T>
			[[nodiscard]] inline bool load_binary(const unsigned char* data, size_t size, T& value)
			{
				read_source src(data, size);
				archive_read_ctx ctx(src);
				fallback_load_visitor fallback(ctx, true);
				ctx.fallback_visitor = &fallback;
				return load_value(ctx, value);
			}

			template<typename T>
			[[nodiscard]] inline bool load_binary(const std::vector<unsigned char>& in_buffer, T& value)
			{
				return load_binary(in_buffer.empty() ? NULL : &in_buffer[0], in_buffer.size(), value);
			}

		#ifdef OPCPP_CXX17
			namespace detail
			{
				inline void write_std_byte_vec_thunk(void* ctx, const void* src, size_t n)
				{
					std::vector<std::byte>* out = static_cast<std::vector<std::byte>*>(ctx);
					const std::byte* p = static_cast<const std::byte*>(src);
					out->insert(out->end(), p, p + n);
				}
			}

			template<typename T>
			inline void save_binary(std::vector<std::byte>& out_buffer, const T& value)
			{
				write_sink sink(static_cast<void*>(&out_buffer), &detail::write_std_byte_vec_thunk);
				archive_write_ctx ctx(sink);
				fallback_save_visitor fallback(ctx, true);
				ctx.fallback_visitor = &fallback;
				save_value(ctx, value);
				sink.flush();
			}

			template<typename T>
			[[nodiscard]] inline bool load_binary(const std::byte* data, size_t size, T& value)
			{
				return load_binary(reinterpret_cast<const unsigned char*>(data), size, value);
			}

			template<typename T>
			[[nodiscard]] inline bool load_binary(const std::vector<std::byte>& in_buffer, T& value)
			{
				return load_binary(in_buffer.empty() ? NULL : in_buffer.data(), in_buffer.size(), value);
			}

			template<typename T>
			[[nodiscard]] inline bool load_binary(std::string_view in_buffer, T& value)
			{
				return load_binary(reinterpret_cast<const unsigned char*>(in_buffer.data()), in_buffer.size(), value);
			}
		#endif

		#ifdef OPCPP_CXX20
			template<typename ByteT, size_t Extent, typename T>
			requires (std::is_same_v<std::remove_const_t<ByteT>, std::byte>
			       || std::is_same_v<std::remove_const_t<ByteT>, unsigned char>
			       || std::is_same_v<std::remove_const_t<ByteT>, char>)
			[[nodiscard]] inline bool load_binary(std::span<ByteT, Extent> in_buffer, T& value)
			{
				return load_binary(reinterpret_cast<const unsigned char*>(in_buffer.data()), in_buffer.size(), value);
			}
		#endif
		}
	}

	#define OPCPP_COMPACT_DIRECT_FIELD_ENTRY(TAG) \
		::opcpp::direct::detail::make_field_desc< \
			TAG, \
			::opcpp::fields::detail::field_spec< TAG > \
		>()

	#endif //OPCPP_DIRECT_CODECS_DOH
}

//==========================================
// Emit constant-initialized direct_desc & local_direct_fields_storage
// for opclass and opstruct (zero dynamic initializers).
//==========================================

opmacro add_direct_reflection(category_name, is_class_flag)
{
	category category_name
	{
		location footer
		{
			note direct_accessor;
		}

		location sourceheading
		{
			note direct_accessor_def;
		}

		location source
		{
			datamap compact_direct_fields
			{
				is not native;
			}

			note compact_direct_desc;
		}
	};

	note category_name::footer::direct_accessor(scope,class_name)
	{
		namespace opcpp
		{
			namespace direct
			{
				namespace detail
				{
					template<>
					struct [[opcpp::generated, opcpp::reflection_for(scope::class_name)]] OPCPP_API type_desc_accessor< scope::class_name >
					{
						static const ::opcpp::direct::type_desc* get();
					};
				}
			}
		}
	}

	note category_name::sourceheading::direct_accessor_def(scope,alt_scope,class_name,alt_class_name)
	{
		namespace opcpp
		{
			namespace direct
			{
				namespace detail
				{
					const ::opcpp::direct::type_desc* type_desc_accessor< scope::class_name >::get()
					{
						return ::opcpp::registration alt_scope::alt_class_name::type::get_direct_desc();
					}
				}
			}
		}
	}

	note category_name::source::compact_direct_fields::start(alt_scope,alt_class_name)
	{
		const ::opcpp::direct::field_desc opcpp::registration alt_scope::alt_class_name::type::local_direct_fields_storage[
			opcpp::registration alt_scope::alt_class_name::type::field_count ?
			opcpp::registration alt_scope::alt_class_name::type::field_count : 1
		] =
		+{}
	}

	note category_name::source::compact_direct_fields::mapping(alt_scope,alt_class_name,member_name)
	{
			OPCPP_COMPACT_DIRECT_FIELD_ENTRY(::opcpp::fields alt_scope::alt_class_name::member_name),
	}

	note category_name::source::compact_direct_fields::end()
	{
		-{};
	}

	note category_name::source::compact_direct_desc(alt_scope,alt_class_name,class_name)
	{
		const ::opcpp::direct::type_desc opcpp::registration alt_scope::alt_class_name::type::direct_desc_storage =
			::opcpp::direct::type_desc(
				OPCPP_COMPACT_TYPE_NAME(``class_name``),
				static_cast<unsigned int>(sizeof(opcpp::registration alt_scope::alt_class_name::type::Type)),
				static_cast<unsigned int>(opcpp::registration alt_scope::alt_class_name::type::field_count),
				static_cast<unsigned int>(
					(is_class_flag ? ::opcpp::direct::TF_IsClass : ::opcpp::direct::TF_IsStruct)
					| (::opcpp::metadata::is_pod_serializable< opcpp::registration alt_scope::alt_class_name::type::Type >::value ? ::opcpp::direct::TF_IsPod : 0u)
					| (::opcpp::metadata::is_serializable< opcpp::registration alt_scope::alt_class_name::type::Type >::value ? ::opcpp::direct::TF_IsSerializable : 0u)
				),
				::opcpp::direct::detail::select_parent_desc_fn< opcpp::registration alt_scope::alt_class_name::type::Parent >::get(),
				opcpp::registration alt_scope::alt_class_name::type::field_count ? opcpp::registration alt_scope::alt_class_name::type::local_direct_fields_storage : NULL,
				opcpp::registration alt_scope::alt_class_name::type::field_count ? opcpp::registration alt_scope::alt_class_name::type::local_fields_storage : NULL,
				::opcpp::direct::detail::select_upcast_fn<
					opcpp::registration alt_scope::alt_class_name::type::Type,
					opcpp::registration alt_scope::alt_class_name::type::Parent
				>::get(),
				::opcpp::direct::detail::select_class_base_ops<
					opcpp::registration alt_scope::alt_class_name::type::Type,
					(is_class_flag != 0u)
				>::from_fn(),
				::opcpp::direct::detail::select_class_base_ops<
					opcpp::registration alt_scope::alt_class_name::type::Type,
					(is_class_flag != 0u)
				>::to_fn()
			);
	}
};

//==========================================
// Wire constant-initialized direct tables into compact type::instance
// (zero overhead in pure Compact dialect; zero extra dynamic initializers)
//==========================================

extendpoint class_type_instance_body
{
public:
	[[opcpp::generated]] [[nodiscard]] static const ::opcpp::direct::type_desc* get_direct_desc()
	{
		return &direct_desc_storage;
	}
private:
	[[opcpp::generated]] static const ::opcpp::direct::field_desc local_direct_fields_storage[field_count ? field_count : 1];
	[[opcpp::generated]] static const ::opcpp::direct::type_desc  direct_desc_storage;
};

extendpoint class_type_instance_constructor
{
	direct_desc = &direct_desc_storage;
};

extendpoint struct_type_instance_body
{
public:
	[[opcpp::generated]] [[nodiscard]] static const ::opcpp::direct::type_desc* get_direct_desc()
	{
		return &direct_desc_storage;
	}
private:
	[[opcpp::generated]] static const ::opcpp::direct::field_desc local_direct_fields_storage[field_count ? field_count : 1];
	[[opcpp::generated]] static const ::opcpp::direct::type_desc  direct_desc_storage;
};

extendpoint struct_type_instance_constructor
{
	direct_desc = &direct_desc_storage;
};