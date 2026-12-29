//****************************************************************
// opC++ Fast Direct Binary Archiver
//
// Supersedes the legacy 2007 visitor-based binary archiver
// (archived as visitors/binary_archiver_legacy_visitor.doh).
//
// Architecture (3-tier automatic dispatch):
//   - Tier 3 - Direct Dialect (OPCPP_DIRECT_DIALECT):
//       Uses constant-initialized .rdata type_desc / field_desc[] tables,
//       compile-time POD bulk-copy (structs, vectors, arrays, contiguous
//       POD field runs), zero-alloc pointer-graph deduplication, and
//       automatic bulk-POD visitor fallback for custom selector<T> types
//       (such as Beakiez opString / opArray / ref<T>), bitfields, refs,
//       and reflected statics.
//   - Tier 2 - Compact Dialect (OPCPP_COMPACT_DIALECT without OPCPP_DIRECT_DIALECT):
//       Uses the modernized bulk-POD visitor with O(1) compile-time
//       struct_type::is_pod() (zero runtime has_complex_data_visitor probes)
//       and flat-buffer / stack-coalescing streams (minimum code size).
//   - Tier 1 - Standard Dialect (opc++dialect.doh):
//       Uses the C++11-C++26 clean modernized bulk-POD visitor backend
//       sharing the exact same public API and stream adapters.
//
// Supported streams:
//   - opcpp::visitors::binary_buffer_writer / binary_buffer_reader (fastest)
//   - std::streambuf (or std::ofstream / std::stringstream via .rdbuf())
//   - std::ostream / std::istream / std::stringstream
//   - Custom streams with .sputn() / .write() / .read() / .sgetn() / .rdbuf()
//     (e.g. Beakiez opstream_buffer, ofstream_encrypted, opEngineLoadStream,
//      ifstream_encrypted)
//****************************************************************

code heading
{
	#ifndef OPCPP_BINARY_SERIALIZE_DOH
	#if defined(OPCPP_DIRECT_DIALECT) && defined(OPCPP_DIRECT_NO_BINARY)
	#error "The Direct binary archiver requires binary support. Remove OPCPP_DIRECT_NO_BINARY."
	#endif
	#define OPCPP_BINARY_SERIALIZE_DOH

	#include <iostream>
	#include <streambuf>
	#include <string>
	#include <vector>
	#include <cstring>
	#ifdef OPCPP_CXX11
		#include <type_traits>
	#endif
	#ifdef OPCPP_CXX17
		#include <cstddef>
		#include <string_view>
	#endif
	#ifdef OPCPP_CXX20
		#include <span>
		#include <concepts>
	#endif

	namespace opcpp
	{
		namespace visitors
		{
			/// High-speed flat memory output stream (zero virtual calls).
			class binary_buffer_writer
			{
			public:
				binary_buffer_writer() {}

				explicit binary_buffer_writer(size_t reserve_bytes)
				{
					buf.reserve(reserve_bytes);
				}

				void clear() { buf.clear(); }
				void reserve(size_t n) { buf.reserve(n); }
				size_t size() const { return buf.size(); }
				bool empty() const { return buf.empty(); }

				const unsigned char* data() const { return buf.empty() ? NULL : &buf[0]; }
				unsigned char* data() { return buf.empty() ? NULL : &buf[0]; }

				std::vector<unsigned char>& raw_buffer() { return buf; }
				const std::vector<unsigned char>& raw_buffer() const { return buf; }

			#ifdef OPCPP_CXX17
				std::string_view as_string_view() const
				{
					return std::string_view(reinterpret_cast<const char*>(data()), buf.size());
				}
			#endif

			#ifdef OPCPP_CXX20
				std::span<const unsigned char> as_span() const
				{
					return std::span<const unsigned char>(data(), buf.size());
				}

				std::span<unsigned char> as_writable_span()
				{
					return std::span<unsigned char>(data(), buf.size());
				}

				std::span<const std::byte> as_bytes() const
				{
					return std::span<const std::byte>(reinterpret_cast<const std::byte*>(data()), buf.size());
				}
			#endif

				std::streamsize sputn(const char* src, std::streamsize n)
				{
					if (n > 0 && src)
					{
						const unsigned char* p = reinterpret_cast<const unsigned char*>(src);
						buf.insert(buf.end(), p, p + static_cast<size_t>(n));
					}
					return n;
				}

				binary_buffer_writer& write(const char* src, std::streamsize n)
				{
					sputn(src, n);
					return *this;
				}

			private:
				std::vector<unsigned char> buf;
			};

			/// High-speed flat memory input cursor (zero virtual calls, bounds-checked).
			class binary_buffer_reader
			{
			public:
				binary_buffer_reader(const unsigned char* in_data, size_t in_size)
					: base(in_data), cur(in_data), end(in_data ? (in_data + in_size) : NULL), failed(false)
				{}

				binary_buffer_reader(const char* in_data, size_t in_size)
					:
					base(reinterpret_cast<const unsigned char*>(in_data)),
					cur(reinterpret_cast<const unsigned char*>(in_data)),
					end(in_data ? (reinterpret_cast<const unsigned char*>(in_data) + in_size) : NULL),
					failed(false)
				{}

				explicit binary_buffer_reader(const std::vector<unsigned char>& vec)
					:
					base(vec.empty() ? NULL : &vec[0]),
					cur(vec.empty() ? NULL : &vec[0]),
					end(vec.empty() ? NULL : (&vec[0] + vec.size())),
					failed(false)
				{}

				explicit binary_buffer_reader(const binary_buffer_writer& writer)
					:
					base(writer.data()),
					cur(writer.data()),
					end(writer.data() ? (writer.data() + writer.size()) : NULL),
					failed(false)
				{}

			#ifdef OPCPP_CXX17
				binary_buffer_reader(const std::byte* in_data, size_t in_size)
					:
					base(reinterpret_cast<const unsigned char*>(in_data)),
					cur(reinterpret_cast<const unsigned char*>(in_data)),
					end(in_data ? (reinterpret_cast<const unsigned char*>(in_data) + in_size) : NULL),
					failed(false)
				{}

				explicit binary_buffer_reader(const std::vector<std::byte>& vec)
					:
					base(vec.empty() ? NULL : reinterpret_cast<const unsigned char*>(vec.data())),
					cur(vec.empty() ? NULL : reinterpret_cast<const unsigned char*>(vec.data())),
					end(vec.empty() ? NULL : (reinterpret_cast<const unsigned char*>(vec.data()) + vec.size())),
					failed(false)
				{}

				explicit binary_buffer_reader(std::string_view view)
					:
					base(reinterpret_cast<const unsigned char*>(view.data())),
					cur(reinterpret_cast<const unsigned char*>(view.data())),
					end(view.data() ? (reinterpret_cast<const unsigned char*>(view.data()) + view.size()) : NULL),
					failed(false)
				{}
			#endif

			#ifdef OPCPP_CXX20
				template<typename ByteT, size_t Extent>
				requires (std::is_same_v<std::remove_const_t<ByteT>, unsigned char>
				       || std::is_same_v<std::remove_const_t<ByteT>, std::byte>
				       || std::is_same_v<std::remove_const_t<ByteT>, char>)
				explicit binary_buffer_reader(std::span<ByteT, Extent> view)
					:
					base(reinterpret_cast<const unsigned char*>(view.data())),
					cur(reinterpret_cast<const unsigned char*>(view.data())),
					end(view.data() ? (reinterpret_cast<const unsigned char*>(view.data()) + view.size()) : NULL),
					failed(false)
				{}
			#endif

				const unsigned char* data() const { return base; }
				const unsigned char* current_ptr() const { return cur; }
				size_t size() const { return static_cast<size_t>(end - base); }
				size_t position() const { return static_cast<size_t>(cur - base); }
				size_t remaining() const { return static_cast<size_t>(end - cur); }
				bool ok() const { return !failed; }

			#ifdef OPCPP_CXX17
				std::string_view remaining_string_view() const
				{
					return std::string_view(reinterpret_cast<const char*>(cur), remaining());
				}
			#endif

			#ifdef OPCPP_CXX20
				std::span<const unsigned char> remaining_span() const
				{
					return std::span<const unsigned char>(cur, remaining());
				}

				std::span<const std::byte> remaining_bytes() const
				{
					return std::span<const std::byte>(reinterpret_cast<const std::byte*>(cur), remaining());
				}
			#endif

				void reset()
				{
					cur = base;
					failed = false;
				}

				void sync_cursor(const unsigned char* new_cur, bool is_failed)
				{
					if (new_cur >= base && new_cur <= end)
						cur = new_cur;
					if (is_failed)
						failed = true;
				}

				bool read(void* dst, size_t n)
				{
					if (n == 0u) return !failed;
					if (failed || remaining() < n)
					{
						failed = true;
						return false;
					}
					std::memcpy(dst, cur, n);
					cur += n;
					return true;
				}

			private:
				const unsigned char* base;
				const unsigned char* cur;
				const unsigned char* end;
				bool                 failed;
			};

			namespace detail
			{
				template<int N> struct overload_rank : overload_rank<N - 1> {};
				template<>      struct overload_rank<0> {};

				// Stream write dispatch (priority: sputn -> write -> rdbuf()->sputn)
				template<class S>
				inline auto write_to_stream_impl(S& s, const void* src, size_t n, overload_rank<2>)
					-> decltype(s.sputn(static_cast<const char*>(src), static_cast<std::streamsize>(n)), void())
				{
					s.sputn(static_cast<const char*>(src), static_cast<std::streamsize>(n));
				}

				template<class S>
				inline auto write_to_stream_impl(S& s, const void* src, size_t n, overload_rank<1>)
					-> decltype(s.write(static_cast<const char*>(src), static_cast<std::streamsize>(n)), void())
				{
					s.write(static_cast<const char*>(src), static_cast<std::streamsize>(n));
				}

				template<class S>
				inline auto write_to_stream_impl(S& s, const void* src, size_t n, overload_rank<0>)
					-> decltype(s.rdbuf()->sputn(static_cast<const char*>(src), static_cast<std::streamsize>(n)), void())
				{
					s.rdbuf()->sputn(static_cast<const char*>(src), static_cast<std::streamsize>(n));
				}

				template<class S>
				inline void write_stream_thunk(void* ctx, const void* src, size_t n)
				{
					write_to_stream_impl(*static_cast<S*>(ctx), src, n, overload_rank<2>());
				}

				// Stream read return-value status normalization
				inline bool read_status_ok(bool ok) { return ok; }
				inline bool read_status_ok(const std::ios& s) { return !s.fail(); }
				template<typename R>
				inline bool read_status_ok(const R&) { return true; }

			#ifdef OPCPP_CXX11
				template<class S, bool IsVoid = std::is_void<decltype(std::declval<S&>().read(static_cast<char*>(0), static_cast<std::streamsize>(0)))>::value>
				struct invoke_read_method
				{
					static inline bool call(S& s, void* dst, size_t n)
					{
						return read_status_ok(s.read(static_cast<char*>(dst), static_cast<std::streamsize>(n)));
					}
				};

				template<class S>
				struct invoke_read_method<S, true>
				{
					static inline bool call(S& s, void* dst, size_t n)
					{
						s.read(static_cast<char*>(dst), static_cast<std::streamsize>(n));
						return true;
					}
				};
			#endif

				// Stream read dispatch (priority: read -> sgetn -> rdbuf()->sgetn)
				template<class S>
				inline auto read_from_stream_impl(S& s, void* dst, size_t n, overload_rank<2>)
					-> decltype(s.read(static_cast<char*>(dst), static_cast<std::streamsize>(n)), bool())
				{
				#ifdef OPCPP_CXX11
					return invoke_read_method<S>::call(s, dst, n);
				#else
					s.read(static_cast<char*>(dst), static_cast<std::streamsize>(n));
					return true;
				#endif
				}

				template<class S>
				inline auto read_from_stream_impl(S& s, void* dst, size_t n, overload_rank<1>)
					-> decltype(s.sgetn(static_cast<char*>(dst), static_cast<std::streamsize>(n)), bool())
				{
					return s.sgetn(static_cast<char*>(dst), static_cast<std::streamsize>(n)) == static_cast<std::streamsize>(n);
				}

				template<class S>
				inline auto read_from_stream_impl(S& s, void* dst, size_t n, overload_rank<0>)
					-> decltype(s.rdbuf()->sgetn(static_cast<char*>(dst), static_cast<std::streamsize>(n)), bool())
				{
					return s.rdbuf()->sgetn(static_cast<char*>(dst), static_cast<std::streamsize>(n)) == static_cast<std::streamsize>(n);
				}

				template<class S>
				inline bool read_stream_thunk(void* ctx, void* dst, size_t n)
				{
					return read_from_stream_impl(*static_cast<S*>(ctx), dst, n, overload_rank<2>());
				}
			}

		#ifndef OPCPP_DIRECT_DIALECT
			//----------------------------------------------------------
			// Modernized Bulk-POD Visitor Backend for Tier 1 (Standard)
			// and Tier 2 (Pure Compact — uses O(1) struct_type::is_pod())
			//----------------------------------------------------------
			class has_complex_data_visitor : public ::opcpp::base::visitor_base
			{
			public:
				has_complex_data_visitor() : bresult(false), size(0u) {}

				bool get_result() const { return bresult; }
				size_t get_size() const { return size; }

				void handle_info(::opcpp::accessors::member_info& info)
				{
					if (info.is_transient()) bresult = true;
					size += info.type_size();
				}

				void visit(::opcpp::accessors::int_info& info)    { handle_info(info); }
				void visit(::opcpp::accessors::bytes_info& info)  { handle_info(info); }
				void visit(::opcpp::accessors::float_info& info)  { handle_info(info); }
				void visit(::opcpp::accessors::double_info& info) { handle_info(info); }
				void visit(::opcpp::accessors::bool_info& info)   { handle_info(info); }
				void visit(::opcpp::accessors::array_info& info)  { handle_info(info); }
				void visit(::opcpp::accessors::enum_info& info)   { handle_info(info); }

				void visit(::opcpp::accessors::struct_info& info)
				{
					if (info.is_transient() || !info.is_serializable()) bresult = true;
					else if (!bresult) info.visit_data_members(*this);
				}

				void visit(::opcpp::accessors::class_info& info)
				{
					if (info.is_transient() || !info.is_serializable()) bresult = true;
					else if (!bresult) info.visit_data_members(*this);
				}

				void visit(::opcpp::accessors::member_info&)
				{
					bresult = true;
				}

			private:
				bool   bresult;
				size_t size;
			};

			namespace detail
			{
				struct std_write_sink
				{
					enum { kScratchSize = 512 };
					std::vector<unsigned char>* flat_buf;
					void*                       ctx;
					void                      (*write_fn)(void*, const void*, size_t);
					size_t                      scratch_used;
					unsigned char               scratch[kScratchSize];

					explicit std_write_sink(std::vector<unsigned char>& b)
						: flat_buf(&b), ctx(NULL), write_fn(NULL), scratch_used(0u) {}
					std_write_sink(void* c, void (*fn)(void*, const void*, size_t))
						: flat_buf(NULL), ctx(c), write_fn(fn), scratch_used(0u) {}
					~std_write_sink() { flush(); }

					void flush()
					{
						if (scratch_used > 0u && write_fn)
						{
							(*write_fn)(ctx, scratch, scratch_used);
							scratch_used = 0u;
						}
					}

					void write_bytes(const void* src, size_t n)
					{
						if (n == 0u) return;
						if (flat_buf)
						{
							const unsigned char* p = static_cast<const unsigned char*>(src);
							flat_buf->insert(flat_buf->end(), p, p + n);
							return;
						}
						if (n <= static_cast<size_t>(kScratchSize) - scratch_used)
						{
							std::memcpy(scratch + scratch_used, src, n);
							scratch_used += n;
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

					template<typename T> void write_pod(const T& v) { write_bytes(&v, sizeof(T)); }
					void write_string(const std::string& s) { const size_t n = s.size(); write_pod(n); if (n) write_bytes(s.data(), n); }
					void write_cstr(const char* s) { const size_t n = s ? std::strlen(s) : 0u; write_pod(n); if (n) write_bytes(s, n); }
					void write_wstring(const std::wstring& s) { const size_t n = s.size(); write_pod(n); if (n) write_bytes(s.data(), n * sizeof(std::wstring::value_type)); }
				};

				struct std_read_source
				{
					const unsigned char* cur;
					const unsigned char* end;
					void*                ctx;
					bool               (*read_fn)(void*, void*, size_t);
					bool                 failed;

					std_read_source(const unsigned char* d, size_t n)
						: cur(d), end(d ? (d + n) : NULL), ctx(NULL), read_fn(NULL), failed(false) {}
					std_read_source(void* c, bool (*fn)(void*, void*, size_t))
						: cur(NULL), end(NULL), ctx(c), read_fn(fn), failed(false) {}

					bool is_flat() const { return cur != NULL; }
					size_t flat_remaining() const { return cur ? static_cast<size_t>(end - cur) : 0u; }
					bool ok() const { return !failed; }
					bool read_bytes_view(size_t n, const unsigned char*& out_ptr)
					{
						if (n == 0u) { out_ptr = NULL; return !failed; }
						if (failed || !cur || static_cast<size_t>(end - cur) < n) { out_ptr = NULL; failed = true; return false; }
						out_ptr = cur;
						cur += n;
						return true;
					}
					bool read_bytes(void* dst, size_t n)
					{
						if (n == 0u) return !failed;
						if (failed) return false;
						if (cur)
						{
							if (static_cast<size_t>(end - cur) < n) { failed = true; return false; }
							std::memcpy(dst, cur, n);
							cur += n;
							return true;
						}
						if (!read_fn || !(*read_fn)(ctx, dst, n)) { failed = true; return false; }
						return true;
					}

					template<typename T> bool read_pod(T& v) { return read_bytes(&v, sizeof(T)); }
					bool read_string(std::string& s)
					{
						size_t n = 0u;
						if (!read_pod(n)) return false;
						if (cur && n > static_cast<size_t>(end - cur)) { failed = true; return false; }
						s.resize(n);
						return n ? read_bytes(&s[0], n) : true;
					}
					bool read_wstring(std::wstring& s)
					{
						size_t n = 0u;
						if (!read_pod(n)) return false;
						const size_t es = sizeof(std::wstring::value_type);
						if (cur && n > static_cast<size_t>(end - cur) / es) { failed = true; return false; }
						s.resize(n);
						return n ? read_bytes(&s[0], n * es) : true;
					}
				};

				class std_save_visitor : public ::opcpp::base::visitor_base
				{
				public:
					std_save_visitor(std_write_sink& in_sink, std::vector<const void*>& in_ptrs, bool in_check_tr)
						: sink(in_sink), ptrs(in_ptrs), check_tr(in_check_tr) {}

					bool skip(::opcpp::accessors::member_info& i) const { return check_tr && i.is_transient(); }
					bool has_ptr(const void* p, int& idx)
					{
						for (size_t i = 0u; i < ptrs.size(); ++i)
						{
							if (ptrs[i] == p) { idx = static_cast<int>(i); return true; }
						}
						idx = static_cast<int>(ptrs.size());
						ptrs.push_back(p);
						return false;
					}

					void visit(::opcpp::accessors::bool_info& i)    { if (!skip(i)) sink.write_pod(i.get_bool()); }
					void visit(::opcpp::accessors::int_info& i)     { if (!skip(i)) sink.write_pod(i.get_int()); }
					void visit(::opcpp::accessors::float_info& i)   { if (!skip(i)) sink.write_pod(i.get_float()); }
					void visit(::opcpp::accessors::double_info& i)  { if (!skip(i)) sink.write_pod(i.get_double()); }
					void visit(::opcpp::accessors::bytes_info& i)   { if (!skip(i)) sink.write_bytes(i.address(), i.type_size()); }
					void visit(::opcpp::accessors::string_info& i)  { if (!skip(i)) sink.write_string(i.get_string()); }
					void visit(::opcpp::accessors::wstring_info& i) { if (!skip(i)) sink.write_wstring(i.get_wstring()); }
					void visit(::opcpp::accessors::string_view_info& i)
					{
						if (skip(i)) return;
						const size_t n = i.length();
						sink.write_pod(n);
						if (n > 0u) sink.write_bytes(i.char_data(), n * i.char_size());
					}
					void visit(::opcpp::accessors::span_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						const size_t n = i.size();
						sink.write_pod(n);
						if (!n) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (!in) return;
						if (in->to< ::opcpp::accessors::bytes_info >() || in->to< ::opcpp::accessors::int_info >()
							|| in->to< ::opcpp::accessors::float_info >() || in->to< ::opcpp::accessors::double_info >()
							|| in->to< ::opcpp::accessors::bool_info >())
						{
							sink.write_bytes(i.element_data(), n * in->type_size());
							return;
						}
					#ifdef OPCPP_COMPACT_DIALECT
						if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
							if (si->get_type().is_pod())
							{
								sink.write_bytes(i.element_data(), n * si->type_size());
								return;
							}
						}
					#endif
						std_save_visitor dv(sink, ptrs, false);
						for (bool ok = i.begin(); ok; ok = i.increment()) in->visit(dv);
					}
					void visit(::opcpp::accessors::unique_ptr_info& i)
					{
						if (skip(i)) return;
						const bool has = !i.is_null();
						sink.write_pod(has);
						if (has && i.get_inner()) { std_save_visitor dv(sink, ptrs, false); i.get_inner()->visit(dv); }
					}
					void visit(::opcpp::accessors::shared_ptr_info& i)
					{
						if (skip(i)) return;
						const bool has = !i.is_null();
						sink.write_pod(has);
						if (has && i.get_inner()) { std_save_visitor dv(sink, ptrs, false); i.get_inner()->visit(dv); }
					}
					void visit(::opcpp::accessors::enum_info& i)    { if (skip(i)) return; int v = 0; i.to_int(v); sink.write_pod(v); }
					void visit(::opcpp::accessors::struct_info& i)  { if (skip(i)) return; std_save_visitor fv(sink, ptrs, true); i.visit_data_members(fv); }
					void visit(::opcpp::accessors::class_info& i)   { if (skip(i)) return; std_save_visitor fv(sink, ptrs, true); i.visit_data_members(fv); }
					void visit(::opcpp::accessors::reference_info& i) { if (skip(i)) return; std_save_visitor dv(sink, ptrs, false); if (i.get_inner()) i.get_inner()->visit(dv); }
					void visit(::opcpp::accessors::pair_info& i)    { if (skip(i)) return; std_save_visitor dv(sink, ptrs, false); if (i.get_first()) i.get_first()->visit(dv); if (i.get_second()) i.get_second()->visit(dv); }
					void visit(::opcpp::accessors::optional_info& i)
					{
						if (skip(i)) return;
						const bool has = i.has_value();
						sink.write_pod(has);
						if (has && i.get_inner()) { std_save_visitor dv(sink, ptrs, false); i.get_inner()->visit(dv); }
					}

					void visit(::opcpp::accessors::array_info& i)
					{
						if (skip(i)) return;
						const size_t n = i.size();
						if (!n) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (in->to< ::opcpp::accessors::bytes_info >() || in->to< ::opcpp::accessors::int_info >()
							|| in->to< ::opcpp::accessors::float_info >() || in->to< ::opcpp::accessors::double_info >()
							|| in->to< ::opcpp::accessors::bool_info >())
						{
							sink.write_bytes(i.address(), n * in->type_size());
							return;
						}
					#ifdef OPCPP_COMPACT_DIALECT
						if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
							if (si->get_type().is_pod())
							{
								sink.write_bytes(i.address(), n * si->type_size());
								return;
							}
						}
					#endif
						std_save_visitor dv(sink, ptrs, false);
						for (bool ok = i.begin(); ok; ok = i.increment()) in->visit(dv);
					}

					void visit(::opcpp::accessors::vector_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						const size_t n = i.size();
						sink.write_pod(n);
						if (!n || !i.begin()) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (in->to< ::opcpp::accessors::bytes_info >() || in->to< ::opcpp::accessors::int_info >()
							|| in->to< ::opcpp::accessors::float_info >() || in->to< ::opcpp::accessors::double_info >())
						{
							sink.write_bytes(in->address(), n * in->type_size());
							return;
						}
						if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
						#ifdef OPCPP_COMPACT_DIALECT
							if (si->get_type().is_pod())
							{
								sink.write_bytes(si->address(), n * si->type_size());
								return;
							}
						#else
							has_complex_data_visitor hc;
							si->visit_data_members(hc);
							if (!hc.get_result() && hc.get_size() == si->type_size())
							{
								sink.write_bytes(si->address(), n * si->type_size());
								return;
							}
						#endif
						}
						std_save_visitor dv(sink, ptrs, false);
						for (bool ok = true; ok; ok = i.increment()) in->visit(dv);
					}

					void visit(::opcpp::accessors::value_container_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						const size_t n = i.size();
						sink.write_pod(n);
						std_save_visitor dv(sink, ptrs, false);
						for (bool ok = i.begin(); ok; ok = i.increment()) i.get_inner()->visit(dv);
					}

					void visit(::opcpp::accessors::key_container_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						const size_t n = i.size();
						sink.write_pod(n);
						std_save_visitor dv(sink, ptrs, false);
						for (bool ok = i.begin(); ok; ok = i.increment()) { i.get_key()->visit(dv); i.get_inner()->visit(dv); }
					}

					void visit(::opcpp::accessors::pointer_info& i)
					{
						if (skip(i)) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (::opcpp::accessors::class_info* ci = in->to< ::opcpp::accessors::class_info >())
						{
							if (!ci->is_serializable()) return;
							::opcpp::base::class_base* cb = ci->get_class();
							if (!cb || !cb->get_type().is_serializable()) { const int ni = -1; sink.write_pod(ni); return; }
							int idx = 0;
							const bool ex = has_ptr(cb, idx);
							sink.write_pod(idx);
							if (!ex) { sink.write_cstr(cb->get_type().get_name()); std_save_visitor fv(sink, ptrs, true); ci->visit_data_members(fv); }
						}
						else if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
							if (!si->is_serializable()) return;
							void* ptr = i.get_pointer();
							if (!ptr) { const int ni = -1; sink.write_pod(ni); return; }
							int idx = 0;
							const bool ex = has_ptr(ptr, idx);
							sink.write_pod(idx);
							if (!ex) { std_save_visitor fv(sink, ptrs, true); si->visit_data_members(fv); }
						}
					}

				private:
					std_write_sink&           sink;
					std::vector<const void*>& ptrs;
					bool                      check_tr;
				};

				class std_load_visitor : public ::opcpp::base::visitor_base
				{
				public:
					std_load_visitor(std_read_source& in_src, std::vector<void*>& in_ptrs, bool in_check_tr)
						: src(in_src), ptrs(in_ptrs), check_tr(in_check_tr) {}

					bool skip(::opcpp::accessors::member_info& i) const { return check_tr && i.is_transient(); }

					void visit(::opcpp::accessors::bool_info& i)    { if (!skip(i)) src.read_pod(i.get_bool()); }
					void visit(::opcpp::accessors::int_info& i)     { if (!skip(i)) src.read_pod(i.get_int()); }
					void visit(::opcpp::accessors::float_info& i)   { if (!skip(i)) src.read_pod(i.get_float()); }
					void visit(::opcpp::accessors::double_info& i)  { if (!skip(i)) src.read_pod(i.get_double()); }
					void visit(::opcpp::accessors::bytes_info& i)   { if (!skip(i)) src.read_bytes(i.address(), i.type_size()); }
					void visit(::opcpp::accessors::string_info& i)  { if (!skip(i)) src.read_string(i.get_string()); }
					void visit(::opcpp::accessors::wstring_info& i) { if (!skip(i)) src.read_wstring(i.get_wstring()); }
					void visit(::opcpp::accessors::string_view_info& i)
					{
						if (skip(i)) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						if (n == 0u) { i.set_string("", 0u); return; }
						const unsigned char* ptr = NULL;
						if (!src.read_bytes_view(n, ptr)) return;
						i.set_string(reinterpret_cast<const char*>(ptr), n);
					}
					void visit(::opcpp::accessors::span_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (!in) return;
						bool is_pod_elem = (in->to< ::opcpp::accessors::bytes_info >() || in->to< ::opcpp::accessors::int_info >()
							|| in->to< ::opcpp::accessors::float_info >() || in->to< ::opcpp::accessors::double_info >()
							|| in->to< ::opcpp::accessors::bool_info >());
					#ifdef OPCPP_COMPACT_DIALECT
						if (!is_pod_elem)
						{
							if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
								is_pod_elem = si->get_type().is_pod();
						}
					#endif
						if (i.is_const_elements())
						{
							if (!i.is_dynamic_extent() || !is_pod_elem) { src.failed = true; return; }
							if (n == 0u) { if (!i.rebind_const_view(NULL, 0u)) src.failed = true; return; }
							const size_t es = in->type_size();
							const size_t align = i.element_alignment();
							if (!src.is_flat() || n > src.flat_remaining() / es || (align > 1u && (reinterpret_cast<size_t>(src.cur) % align) != 0u))
							{
								src.failed = true;
								return;
							}
							const unsigned char* ptr = NULL;
							if (!src.read_bytes_view(n * es, ptr) || !i.rebind_const_view(ptr, n))
								src.failed = true;
							return;
						}
						if (i.is_dynamic_extent())
						{
							if (n > i.size() || !i.shrink_dynamic_view(n)) { src.failed = true; return; }
						}
						else if (n != i.size())
						{
							src.failed = true;
							return;
						}
						if (!n) return;
						if (is_pod_elem)
						{
							src.read_bytes(i.element_data(), n * in->type_size());
							return;
						}
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) { i.set_current(k); in->visit(dv); }
					}
					void visit(::opcpp::accessors::unique_ptr_info& i)
					{
						if (skip(i)) return;
						bool has = false;
						if (!src.read_pod(has)) return;
						if (has) { if (i.allocate_default() && i.get_inner()) { std_load_visitor dv(src, ptrs, false); i.get_inner()->visit(dv); } }
						else i.reset();
					}
					void visit(::opcpp::accessors::shared_ptr_info& i)
					{
						if (skip(i)) return;
						bool has = false;
						if (!src.read_pod(has)) return;
						if (has) { if (i.allocate_default() && i.get_inner()) { std_load_visitor dv(src, ptrs, false); i.get_inner()->visit(dv); } }
						else i.reset();
					}
					void visit(::opcpp::accessors::enum_info& i)    { if (skip(i)) return; int v = 0; if (src.read_pod(v)) i.from_int(v); }
					void visit(::opcpp::accessors::struct_info& i)  { if (skip(i)) return; std_load_visitor fv(src, ptrs, true); i.visit_data_members(fv); }
					void visit(::opcpp::accessors::class_info& i)   { if (skip(i)) return; std_load_visitor fv(src, ptrs, true); i.visit_data_members(fv); }
					void visit(::opcpp::accessors::reference_info& i) { if (skip(i)) return; std_load_visitor dv(src, ptrs, false); if (i.get_inner()) i.get_inner()->visit(dv); }
					void visit(::opcpp::accessors::pair_info& i)    { if (skip(i)) return; std_load_visitor dv(src, ptrs, false); if (i.get_first()) i.get_first()->visit(dv); if (i.get_second()) i.get_second()->visit(dv); }
					void visit(::opcpp::accessors::optional_info& i)
					{
						if (skip(i)) return;
						bool has = false;
						if (!src.read_pod(has)) return;
						if (has)
						{
							if (i.emplace_default() && i.get_inner())
							{
								std_load_visitor dv(src, ptrs, false);
								i.get_inner()->visit(dv);
							}
						}
						else
							i.reset();
					}

					void visit(::opcpp::accessors::array_info& i)
					{
						if (skip(i)) return;
						const size_t n = i.size();
						if (!n) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (in->to< ::opcpp::accessors::bytes_info >() || in->to< ::opcpp::accessors::int_info >()
							|| in->to< ::opcpp::accessors::float_info >() || in->to< ::opcpp::accessors::double_info >()
							|| in->to< ::opcpp::accessors::bool_info >())
						{
							src.read_bytes(i.address(), n * in->type_size());
							return;
						}
					#ifdef OPCPP_COMPACT_DIALECT
						if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
							if (si->get_type().is_pod())
							{
								src.read_bytes(i.address(), n * si->type_size());
								return;
							}
						}
					#endif
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) { i.set_current(k); in->visit(dv); }
					}

					void visit(::opcpp::accessors::vector_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						i.clear();
						if (!n) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (in->to< ::opcpp::accessors::bool_info >())
						{
							if (src.cur && n > static_cast<size_t>(src.end - src.cur)) { src.failed = true; return; }
							i.reserve(n);
							for (size_t k = 0u; k < n && src.ok(); ++k)
							{
								bool b = false;
								if (!src.read_pod(b)) return;
								i.push_back(b);
							}
							return;
						}
						if (in->to< ::opcpp::accessors::bytes_info >() || in->to< ::opcpp::accessors::int_info >()
							|| in->to< ::opcpp::accessors::float_info >() || in->to< ::opcpp::accessors::double_info >())
						{
							const size_t es = in->type_size();
							if (src.cur && n > static_cast<size_t>(src.end - src.cur) / es) { src.failed = true; return; }
							i.resize(n);
							if (i.begin()) src.read_bytes(in->address(), n * es);
							return;
						}
						if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
						#ifdef OPCPP_COMPACT_DIALECT
							if (si->get_type().is_pod())
							{
								const size_t es = si->type_size();
								if (src.cur && n > static_cast<size_t>(src.end - src.cur) / es) { src.failed = true; return; }
								i.resize(n);
								if (i.begin()) src.read_bytes(si->address(), n * es);
								return;
							}
						#else
							i.resize(n);
							if (i.begin())
							{
								has_complex_data_visitor hc;
								si->visit_data_members(hc);
								if (!hc.get_result() && hc.get_size() == si->type_size())
								{
									src.read_bytes(si->address(), n * si->type_size());
									return;
								}
								std_load_visitor fv(src, ptrs, true);
								for (bool ok = true; ok && src.ok(); ok = i.increment()) si->visit_data_members(fv);
							}
							return;
						#endif
						}
						i.reserve(n);
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) { if (!i.push_back_default()) return; in->visit(dv); }
					}

					void visit(::opcpp::accessors::set_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						i.clear();
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) i.insert_visit(dv);
					}

					void visit(::opcpp::accessors::multiset_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						i.clear();
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) i.insert_visit(dv);
					}

					void visit(::opcpp::accessors::value_container_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						i.clear();
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) { if (!i.push_back_default()) return; i.get_inner()->visit(dv); }
					}

					void visit(::opcpp::accessors::key_container_info& i)
					{
						if (skip(i) || !i.is_serializable()) return;
						size_t n = 0u;
						if (!src.read_pod(n)) return;
						i.clear();
						std_load_visitor dv(src, ptrs, false);
						for (size_t k = 0u; k < n && src.ok(); ++k) i.insert_visit(dv, dv);
					}

					void visit(::opcpp::accessors::pointer_info& i)
					{
						if (skip(i)) return;
						::opcpp::accessors::member_info* in = i.get_inner();
						if (::opcpp::accessors::class_info* ci = in->to< ::opcpp::accessors::class_info >())
						{
							if (!ci->is_serializable()) return;
							int idx = -1;
							if (!src.read_pod(idx)) return;
							if (idx == -1) { i.set_pointer_unsafe(NULL); return; }
							if (idx >= 0 && static_cast<size_t>(idx) < ptrs.size())
							{
								i.set_pointer_class(static_cast< ::opcpp::base::class_base* >(ptrs[static_cast<size_t>(idx)]));
								return;
							}
							std::string cn;
							if (!src.read_string(cn)) return;
							::opcpp::registration::class_type* ct = ::opcpp::registration::class_tracker::get_type(cn);
							if (!ct) return;
							::opcpp::base::class_base* obj = ct->new_instance();
							if (static_cast<size_t>(idx) >= ptrs.size()) ptrs.resize(static_cast<size_t>(idx) + 1u, NULL);
							ptrs[static_cast<size_t>(idx)] = obj;
							i.set_pointer_class(obj);
							if (obj) { std_load_visitor fv(src, ptrs, true); ci->visit_data_members(fv); }
						}
						else if (::opcpp::accessors::struct_info* si = in->to< ::opcpp::accessors::struct_info >())
						{
							if (!si->is_serializable()) return;
							int idx = -1;
							if (!src.read_pod(idx)) return;
							if (idx == -1) { i.set_pointer_unsafe(NULL); return; }
							if (idx >= 0 && static_cast<size_t>(idx) < ptrs.size())
							{
								i.set_pointer_struct(static_cast< ::opcpp::base::struct_base* >(ptrs[static_cast<size_t>(idx)]));
								return;
							}
							::opcpp::base::struct_base* obj = si->get_type().new_instance();
							if (static_cast<size_t>(idx) >= ptrs.size()) ptrs.resize(static_cast<size_t>(idx) + 1u, NULL);
							ptrs[static_cast<size_t>(idx)] = obj;
							i.set_pointer_struct(obj);
							if (obj) { std_load_visitor fv(src, ptrs, true); si->visit_data_members(fv); }
						}
					}

				private:
					std_read_source&   src;
					std::vector<void*>& ptrs;
					bool               check_tr;
				};
			}
		#endif // !OPCPP_DIRECT_DIALECT

			//----------------------------------------------------------
			// Public binary_save_archiver<streamtype>
			//----------------------------------------------------------
			template<class streamtype>
			class binary_save_archiver
			{
			public:
				explicit binary_save_archiver(streamtype& stream)
					:
				#ifdef OPCPP_DIRECT_DIALECT
					sink(make_sink(stream)),
					ctx(sink)
				#else
					sink(make_sink(stream))
				#endif
				{}

			#ifdef OPCPP_CXX11
				template<class othertype, typename std::enable_if<!std::is_base_of<streamtype, othertype>::value, int>::type = 0>
			#else
				template<class othertype>
			#endif
				explicit binary_save_archiver(othertype& stream)
					:
				#ifdef OPCPP_DIRECT_DIALECT
					sink(make_sink(*stream.rdbuf())),
					ctx(sink)
				#else
					sink(make_sink(*stream.rdbuf()))
				#endif
				{}

				void flush()
				{
					sink.flush();
				}

				template<class T>
				void save(const T& data)
				{
				#ifdef OPCPP_DIRECT_DIALECT
					::opcpp::direct::fallback_save_visitor fallback(ctx, true);
					ctx.fallback_visitor = &fallback;
					::opcpp::direct::save_value(ctx, data);
					ctx.fallback_visitor = NULL;
					sink.flush();
				#else
					detail::std_save_visitor visitor(sink, saved_ptrs, true);
					::opcpp::accessors::build_accessor(const_cast<T&>(data)).visit(visitor);
					sink.flush();
				#endif
				}

				template<class T>
				friend binary_save_archiver& operator << (binary_save_archiver& ar, const T& data)
				{
					ar.save(data);
					return ar;
				}

			private:
			#ifdef OPCPP_DIRECT_DIALECT
				typedef ::opcpp::direct::write_sink sink_t;
			#else
				typedef detail::std_write_sink      sink_t;
			#endif

				static inline sink_t make_sink(binary_buffer_writer& w)
				{
					return sink_t(w.raw_buffer());
				}

				template<class S>
				static inline sink_t make_sink(S& s)
				{
					return sink_t(static_cast<void*>(&s), &detail::write_stream_thunk<S>);
				}

				sink_t sink;
			#ifdef OPCPP_DIRECT_DIALECT
				::opcpp::direct::archive_write_ctx ctx;
			#else
				std::vector<const void*> saved_ptrs;
			#endif
			};

			//----------------------------------------------------------
			// Public binary_load_archiver<streamtype>
			//----------------------------------------------------------
			template<class streamtype>
			class binary_load_archiver
			{
			public:
				explicit binary_load_archiver(streamtype& stream)
					:
					flat_reader(get_flat_reader(stream)),
				#ifdef OPCPP_DIRECT_DIALECT
					source(make_source(stream)),
					ctx(source)
				#else
					source(make_source(stream))
				#endif
				{}

			#ifdef OPCPP_CXX11
				template<class othertype, typename std::enable_if<!std::is_base_of<streamtype, othertype>::value, int>::type = 0>
			#else
				template<class othertype>
			#endif
				explicit binary_load_archiver(othertype& stream)
					:
					flat_reader(NULL),
				#ifdef OPCPP_DIRECT_DIALECT
					source(make_source(*stream.rdbuf())),
					ctx(source)
				#else
					source(make_source(*stream.rdbuf()))
				#endif
				{}

				bool ok() const
				{
					return source.ok();
				}

				template<class T>
				bool load(T& data)
				{
				#ifdef OPCPP_DIRECT_DIALECT
					::opcpp::direct::fallback_load_visitor fallback(ctx, true);
					ctx.fallback_visitor = &fallback;
					const bool result = ::opcpp::direct::load_value(ctx, data);
					ctx.fallback_visitor = NULL;
					if (flat_reader)
						flat_reader->sync_cursor(source.cur, source.failed);
					return result;
				#else
					detail::std_load_visitor visitor(source, loaded_ptrs, true);
					::opcpp::accessors::build_accessor(data).visit(visitor);
					if (flat_reader)
						flat_reader->sync_cursor(source.cur, source.failed);
					return source.ok();
				#endif
				}

				template<class T>
				friend binary_load_archiver& operator >> (binary_load_archiver& ar, T& data)
				{
					ar.load(data);
					return ar;
				}

			private:
			#ifdef OPCPP_DIRECT_DIALECT
				typedef ::opcpp::direct::read_source source_t;
			#else
				typedef detail::std_read_source      source_t;
			#endif

				static inline binary_buffer_reader* get_flat_reader(binary_buffer_reader& r) { return &r; }
				template<class S>
				static inline binary_buffer_reader* get_flat_reader(S&) { return NULL; }

				static inline source_t make_source(binary_buffer_reader& r)
				{
					return source_t(r.current_ptr(), r.remaining());
				}

				template<class S>
				static inline source_t make_source(S& s)
				{
					return source_t(static_cast<void*>(&s), &detail::read_stream_thunk<S>);
				}

				binary_buffer_reader* flat_reader;
				source_t              source;
			#ifdef OPCPP_DIRECT_DIALECT
				::opcpp::direct::archive_read_ctx ctx;
			#else
				std::vector<void*> loaded_ptrs;
			#endif
			};

		#ifdef OPCPP_CXX17
			template<class streamtype>
			binary_save_archiver(streamtype&) -> binary_save_archiver<streamtype>;

			template<class streamtype>
			binary_load_archiver(streamtype&) -> binary_load_archiver<streamtype>;
		#endif
		}

	#ifdef OPCPP_CXX20
		namespace concepts
		{
			template<typename S>
			concept binary_write_stream =
				std::is_same_v<std::remove_cvref_t<S>, ::opcpp::visitors::binary_buffer_writer>
				|| requires(S& s, const char* p, std::streamsize n) { s.sputn(p, n); }
				|| requires(S& s, const char* p, std::streamsize n) { s.write(p, n); }
				|| requires(S& s, const char* p, std::streamsize n) { s.rdbuf()->sputn(p, n); };

			template<typename S>
			concept binary_read_stream =
				std::is_same_v<std::remove_cvref_t<S>, ::opcpp::visitors::binary_buffer_reader>
				|| requires(S& s, char* p, std::streamsize n) { s.read(p, n); }
				|| requires(S& s, char* p, std::streamsize n) { s.sgetn(p, n); }
				|| requires(S& s, char* p, std::streamsize n) { s.rdbuf()->sgetn(p, n); };
		}
	#endif
	}

	#endif //OPCPP_BINARY_SERIALIZE_DOH
}
