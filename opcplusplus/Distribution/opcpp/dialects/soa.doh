//****************************************************************
// opC++ Structure-of-Arrays (SoA) Dialect Support
//
// Blood-style `SoA` modifier for `opstruct`:
//   SoA opstruct Particle { float x; float y; float z; int id; };
//   SoA op struct Particle { ... };
//   opstruct SoA Particle { ... };
//   op struct SoA Particle { ... };
//
// Generates for each `SoA opstruct`:
//   - T::SoA            / opcpp::SoA<T>          (std::vector-backed columns)
//   - T::SoA::View      / opcpp::SoAView<T>      (non-owning mutable array view)
//   - T::SoA::ConstView / opcpp::SoAConstView<T> (non-owning const array view)
//   - T::SoA::Ref       / opcpp::SoARef<T>       (mutable proxy element reference)
//   - T::SoA::ConstRef  / opcpp::SoAConstRef<T>  (const proxy element reference)
//   - each / each_disjoint on the owner and both views (C++11 and later)
//   - T::SoA::Iter / T::SoA::ConstIter           (random-access iterators)
//   - opcpp::SoATraits<T>, opcpp::is_soa<T>, opcpp::is_soa_v<T>
//
// Non-`SoA` opstructs emit zero additional code.
//****************************************************************

code heading
{
	#ifndef OPCPP_SOA_DOH
	#define OPCPP_SOA_DOH

	#include <vector>
	#include <cstddef>
	#include <stdexcept>
	#include <utility>
	#ifdef OPCPP_CXX20
		#include <span>
	#endif

	namespace opcpp
	{
		namespace soa_detail
		{
			struct ctor_tag {};
			struct soa_ref_base {};

			template<size_t I>
			struct index_tag {};

		#ifdef OPCPP_CXX11
			// Move the alias promise to individual function parameters. It never
			// applies to a stored View, operator[], or an ordinary each() call.
			#if defined(OPCPP_SOA_DISABLE_RESTRICT)
				#define OPCPP_SOA_RESTRICT
			#elif defined(_MSC_VER)
				#define OPCPP_SOA_RESTRICT __restrict
			#elif defined(__clang__) || defined(__GNUC__)
				#define OPCPP_SOA_RESTRICT __restrict__
			#else
				#define OPCPP_SOA_RESTRICT
			#endif

			template<class Row, class Fn, class... T>
			inline void disjoint_loop(size_t n, Fn& fn, T* OPCPP_SOA_RESTRICT ... columns)
			{
				for (size_t i = 0; i < n; ++i)
					fn(Row(ctor_tag(), columns[i]...));
			}

			#undef OPCPP_SOA_RESTRICT

			template<class Row, class Fn, class... T>
			inline void ordinary_loop(size_t n, Fn& fn, T* ... columns)
			{
				for (size_t i = 0; i < n; ++i)
					fn(Row(ctor_tag(), columns[i]...));
			}

			// An owner exposes growable vectors, whereas a view already holds
			// pointers. Check the parallel columns once before pointer arithmetic.
			template<class T>
			inline T* iteration_data(T* p, size_t)
			{
				if (!p) throw ::std::invalid_argument("SoA null column");
				return p;
			}

			template<class Vector>
			inline auto iteration_data(Vector& v, size_t n) -> decltype(v.data())
			{
				if (v.size() != n) throw ::std::length_error("SoA column length mismatch");
				return v.data();
			}

			template<bool Disjoint, class Row, class Fn, class... Columns>
			inline void each_range(size_t size, size_t first, size_t count, Fn& fn, Columns&... columns)
			{
				if (first > size || count > size - first) OPCPP_UNLIKELY
					throw ::std::out_of_range("SoA iteration range");
				if (!count) return;
				if (Disjoint)
					disjoint_loop<Row>(count, fn, (iteration_data(columns, size) + first)...);
				else
					ordinary_loop<Row>(count, fn, (iteration_data(columns, size) + first)...);
			}

			template<size_t... Is>
			struct index_seq {};

			template<size_t N, size_t... Is>
			struct make_index_seq_helper : make_index_seq_helper<N - 1, N - 1, Is...> {};

			template<size_t... Is>
			struct make_index_seq_helper<0, Is...>
			{
				typedef index_seq<Is...> type;
			};
		#endif

			// Contiguous 1-byte bool slot so `bool` fields work in SoA columns
			// without hitting std::vector<bool>'s bit-packed proxy specialization.
			struct soa_bool
			{
				unsigned char value;

				inline soa_bool() : value(0) {}
				inline soa_bool(bool b) : value(b ? 1 : 0) {}

				inline soa_bool& operator=(bool b)
				{
					value = b ? 1 : 0;
					return *this;
				}

				inline operator bool() const
				{
					return value != 0;
				}

				inline bool operator==(bool b) const { return (value != 0) == b; }
				inline bool operator!=(bool b) const { return (value != 0) != b; }
				inline bool operator==(const soa_bool& o) const { return (value != 0) == (o.value != 0); }
				inline bool operator!=(const soa_bool& o) const { return (value != 0) != (o.value != 0); }

				friend inline bool operator==(bool a, const soa_bool& b) { return a == (b.value != 0); }
				friend inline bool operator!=(bool a, const soa_bool& b) { return a != (b.value != 0); }
				friend inline void swap(soa_bool& a, soa_bool& b)
				{
					unsigned char tmp = a.value;
					a.value = b.value;
					b.value = tmp;
				}
			};

			template<class T>
			struct column_storage
			{
				typedef T                element_type;
				typedef T&               ref_type;
				typedef const T&         const_ref_type;
				typedef T*               ptr_type;
				typedef const T*         const_ptr_type;
				typedef ::std::vector<T> vector_type;

				static inline ptr_type data_ptr(vector_type& v)
				{
					return v.empty() ? NULL : &v[0];
				}

				static inline const_ptr_type data_ptr(const vector_type& v)
				{
					return v.empty() ? NULL : &v[0];
				}
			};

			template<>
			struct column_storage<bool>
			{
				typedef soa_bool                element_type;
				typedef soa_bool&               ref_type;
				typedef const soa_bool&         const_ref_type;
				typedef soa_bool*               ptr_type;
				typedef const soa_bool*         const_ptr_type;
				typedef ::std::vector<soa_bool> vector_type;

				static inline ptr_type data_ptr(vector_type& v)
				{
					return v.empty() ? NULL : &v[0];
				}

				static inline const_ptr_type data_ptr(const vector_type& v)
				{
					return v.empty() ? NULL : &v[0];
				}
			};

			template<class Ref>
			struct arrow_proxy
			{
				Ref ref;

				explicit inline arrow_proxy(Ref r) : ref(r) {}

				inline Ref* operator->() { return &ref; }
				inline const Ref* operator->() const { return &ref; }
			};

			// Random-access iterator backed directly by raw column pointers (View) + index.
			template<class View, class ValueT, class RefT>
			class soa_iterator
			{
			public:
				typedef ::std::random_access_iterator_tag iterator_category;
				typedef ValueT                            value_type;
				typedef ptrdiff_t                         difference_type;
				typedef arrow_proxy<RefT>                 pointer;
				typedef RefT                              reference;

				inline soa_iterator() : view_(), index_(0) {}
				inline soa_iterator(const View& v, size_t i) : view_(v), index_(i) {}

				template<class OtherView, class OtherRef>
				inline soa_iterator(const soa_iterator<OtherView, ValueT, OtherRef>& o)
					: view_(o.get_view()), index_(o.get_index())
				{}

				inline const View& get_view() const { return view_; }
				inline size_t      get_index() const { return index_; }

				inline RefT operator*() const
				{
					return view_[index_];
				}

				inline arrow_proxy<RefT> operator->() const
				{
					return arrow_proxy<RefT>(view_[index_]);
				}

				inline RefT operator[](difference_type n) const
				{
					return view_[static_cast<size_t>(static_cast<difference_type>(index_) + n)];
				}

				inline soa_iterator& operator++()
				{
					++index_;
					return *this;
				}

				inline soa_iterator operator++(int)
				{
					soa_iterator tmp(*this);
					++index_;
					return tmp;
				}

				inline soa_iterator& operator--()
				{
					--index_;
					return *this;
				}

				inline soa_iterator operator--(int)
				{
					soa_iterator tmp(*this);
					--index_;
					return tmp;
				}

				inline soa_iterator& operator+=(difference_type n)
				{
					index_ = static_cast<size_t>(static_cast<difference_type>(index_) + n);
					return *this;
				}

				inline soa_iterator& operator-=(difference_type n)
				{
					index_ = static_cast<size_t>(static_cast<difference_type>(index_) - n);
					return *this;
				}

				inline soa_iterator operator+(difference_type n) const
				{
					return soa_iterator(view_, static_cast<size_t>(static_cast<difference_type>(index_) + n));
				}

				friend inline soa_iterator operator+(difference_type n, const soa_iterator& it)
				{
					return it + n;
				}

				inline soa_iterator operator-(difference_type n) const
				{
					return soa_iterator(view_, static_cast<size_t>(static_cast<difference_type>(index_) - n));
				}

				template<class OtherView, class OtherRef>
				inline difference_type operator-(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return static_cast<difference_type>(index_) - static_cast<difference_type>(o.get_index());
				}

				template<class OtherView, class OtherRef>
				inline bool operator==(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return index_ == o.get_index();
				}

				template<class OtherView, class OtherRef>
				inline bool operator!=(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return index_ != o.get_index();
				}

				template<class OtherView, class OtherRef>
				inline bool operator<(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return index_ < o.get_index();
				}

				template<class OtherView, class OtherRef>
				inline bool operator<=(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return index_ <= o.get_index();
				}

				template<class OtherView, class OtherRef>
				inline bool operator>(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return index_ > o.get_index();
				}

				template<class OtherView, class OtherRef>
				inline bool operator>=(const soa_iterator<OtherView, ValueT, OtherRef>& o) const
				{
					return index_ >= o.get_index();
				}

			private:
				View   view_;
				size_t index_;
			};

			// Storage template specialized in `footer` for inner `SoA opstruct`s.
			template<class T>
			struct inner_soa_storage;
		}

		// Primary SoA traits template (false for all non-SoA types).
		template<class T, class Enable = void>
		struct SoATraits
		{
			static const bool enabled = false;
		};

		// Automatic specialization for top-level / namespaced `SoA opstruct`s.
		template<class T>
		struct SoATraits<T, typename T::opcpp_soa_tag>
		{
			static const bool enabled = true;
			typedef T                            value_type;
			typedef typename T::SoA              SoA;
			typedef typename T::SoA::View        View;
			typedef typename T::SoA::ConstView   ConstView;
			typedef typename T::SoA::Ref         Ref;
			typedef typename T::SoA::ConstRef    ConstRef;
			static const size_t field_count = T::soa_field_count;
		};

		template<class T>
		struct is_soa
		{
			static const bool value = SoATraits<T>::enabled;
		};

	#ifdef OPCPP_CXX17
		template<class T>
		inline constexpr bool is_soa_v = is_soa<T>::value;
	#endif

	#ifdef OPCPP_CXX11
		template<class T> using SoA          = typename SoATraits<T>::SoA;
		template<class T> using SoAView      = typename SoATraits<T>::View;
		template<class T> using SoAConstView = typename SoATraits<T>::ConstView;
		template<class T> using SoARef       = typename SoATraits<T>::Ref;
		template<class T> using SoAConstRef  = typename SoATraits<T>::ConstRef;
	#endif
	}

	#endif //OPCPP_SOA_DOH
}

//==========================================
// Register `SoA` category modifier and
// validation rules on `opstruct`
//==========================================

category opstruct
{
	description("Generates Blood-style Structure-of-Arrays (SoA) companion container and view accessor types.")
	categorymodifier SoA;

	error("SoA opstructs cannot use inheritance; declare all SoA fields directly in the opstruct.")
	disallow soa_inheritance
	{
		is SoA and not category_baseclass;
	}

	error("Bitfield members are not supported in SoA opstructs (mark as native or use an integer type).")
	disallow soa_bitfields
	{
		is SoA and data_bits() and not native and not static and not opstatic;
	}

	error("Reference members are not supported in SoA opstructs (mark as native or use a pointer).")
	disallow soa_references
	{
		is SoA and data_reference and not native and not static and not opstatic;
	}

	error("C-style array members are not supported in SoA opstructs (use std::array<T, N> or mark as native).")
	disallow soa_arrays
	{
		is SoA and data_array and not native and not static and not opstatic;
	}

	error("Const data members are not supported in SoA opstructs (mark as native or static).")
	disallow soa_const_fields
	{
		is SoA and const and not data_pointer and data_statement and not native and not static and not opstatic;
	}

	location body
	{
		note soa_decls
		{
			is SoA and not inner_type;
		}

		datamap soa_body_count
		{
			is SoA;
			is not inner_type;
			is not native;
			is not static;
			is not opstatic;
		}

		note soa_inner_friend
		{
			is SoA and inner_type;
		}
	}
};

note opstruct::body::soa_decls()
{
public:
	typedef void opcpp_soa_tag;
	struct SoA;
	friend struct SoA;
}

note opstruct::body::soa_body_count::mapping()
{
}

note opstruct::body::soa_body_count::end(map_count)
{
public:
	static const size_t soa_field_count = map_count;
}

note opstruct::body::soa_inner_friend(scope, class_name)
{
	friend struct ::opcpp::soa_detail::inner_soa_storage< scope::class_name >;
}

// Keep const owners and ConstView read-only. A const View still refers to
// mutable elements, just like its operator[]. No callback copy is needed.
opmacro soa_iteration_methods(row_type, qualifier)
{
	#ifdef OPCPP_CXX11
		template<class SoaFn>
		inline void each(SoaFn&& _fn) qualifier
		{
			_soa_each<false, row_type>(*this, 0, size(), _fn);
		}

		template<class SoaFn>
		inline void each(size_t _first, size_t _count, SoaFn&& _fn) qualifier
		{
			_soa_each<false, row_type>(*this, _first, _count, _fn);
		}

		template<class SoaFn>
		inline void each_disjoint(SoaFn&& _fn) qualifier
		{
			_soa_each<true, row_type>(*this, 0, size(), _fn);
		}

		template<class SoaFn>
		inline void each_disjoint(size_t _first, size_t _count, SoaFn&& _fn) qualifier
		{
			_soa_each<true, row_type>(*this, _first, _count, _fn);
		}
	#endif
}

//==========================================
// Shared macro emitting `SoA` (with nested ConstRef, Ref, ConstView, View):
//   - `post`   for non-inner structs (`struct T::SoA`, immediately complete right after `};`)
//   - `footer` for inner structs (inside `opcpp::soa_detail::inner_soa_storage<T>`)
//==========================================

opmacro emit_soa_types(loc, inner_expr, soa_name)
{
	category opstruct
	{
		location loc
		{
			// ---- Outer `SoA` struct open ----
			note soa_open
			{
				is SoA and inner_expr;
			}

			datamap soa_each_columns      { is SoA; is inner_expr; is not native; is not static; is not opstatic; }

			// ---- 1. SoA::ConstRef ----
			datamap soa_cref_fields       { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cref_ctor_params  { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cref_ctor_inits   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cref_to_value     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }

			// ---- 2. SoA::Ref ----
			datamap soa_ref_fields        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_ctor_params   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_ctor_inits    { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_to_const      { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_to_value      { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_assign_val    { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_assign_move   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_assign_ref    { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_assign_cref   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_ref_swap          { is SoA; is inner_expr; is not native; is not static; is not opstatic; }

			// ---- 3. SoA::ConstView ----
			datamap soa_cview_fields      { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cview_def_ctor    { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cview_ptr_params  { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cview_ptr_inits   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cview_index       { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cview_subview     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_cview_spans       { is SoA; is inner_expr; is not native; is not static; is not opstatic; }

			// ---- 4. SoA::View ----
			datamap soa_view_fields       { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_def_ctor     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_ptr_params   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_ptr_inits    { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_to_cview     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_index        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_subview      { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_view_spans        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }

			// ---- 5. SoA container members & methods ----
			datamap soa_vec_fields        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_size          { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_reserve       { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_resize        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_resize_val    { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_clear         { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_shrink        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_swap          { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_push_copy     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_push_move     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_emplace_def   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_emplace_col   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_pop           { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_swap_remove   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_erase_one     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_erase_range   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_insert        { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_index_mut     { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_index_const   { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_view          { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_cview         { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
			datamap soa_vec_spans         { is SoA; is inner_expr; is not native; is not static; is not opstatic; }
		}
	};

	note opstruct::loc::soa_open(scope, class_name)
	{
		struct OPCPP_ANNOTATE("opcpp.soa_owner.v1") [[opcpp::generated, opcpp::soa_of(scope::class_name)]] soa_name
		+{}
			typedef scope::class_name value_type;
	}

	// One column expansion serves the container and both views.
	note opstruct::loc::soa_each_columns::start()
	{
		#ifdef OPCPP_CXX11
		private:
			template<bool SoaDisjoint, class SoaRow, class SoaRows, class SoaFn>
			static inline void _soa_each(SoaRows& _rows, size_t _first, size_t _count, SoaFn& _fn)
			+{}
				::opcpp::soa_detail::each_range<SoaDisjoint, SoaRow>+() _rows.size(), _first, _count, _fn
	}

	note opstruct::loc::soa_each_columns::mapping(member_name)
	{
					, _rows.member_name
	}

	note opstruct::loc::soa_each_columns::end()
	{
				-();
			-{}
		public:
		#endif
	}

	// ============================================================
	// 1. SoA::ConstRef
	// ============================================================

	note opstruct::loc::soa_cref_fields::start(scope, class_name)
	{
			struct OPCPP_ANNOTATE("opcpp.soa_const_ref.v1") [[opcpp::generated]] ConstRef : public ::opcpp::soa_detail::soa_ref_base
			+{}
				typedef scope::class_name value_type;
	}

	note opstruct::loc::soa_cref_fields::mapping(data_full_type, member_name)
	{
				OPCPP_ANNOTATE("opcpp.column_ref.v1") ::opcpp::soa_detail::column_storage< data_full_type >::const_ref_type member_name;
	}

	note opstruct::loc::soa_cref_ctor_params::start()
	{
				inline ConstRef+() ::opcpp::soa_detail::ctor_tag
	}

	note opstruct::loc::soa_cref_ctor_params::mapping(data_full_type, member_name)
	{
					, ::opcpp::soa_detail::column_storage< data_full_type >::const_ref_type _in_@member_name
	}

	note opstruct::loc::soa_cref_ctor_params::end()
	{
				-()
	}

	note opstruct::loc::soa_cref_ctor_inits::start()
	{
					: ::opcpp::soa_detail::soa_ref_base()
	}

	note opstruct::loc::soa_cref_ctor_inits::mapping(member_name)
	{
					, member_name(_in_@member_name)
	}

	note opstruct::loc::soa_cref_ctor_inits::end()
	{
				{}

			#ifdef OPCPP_CXX11
				ConstRef(const ConstRef&) = default;
			#endif
	}

	note opstruct::loc::soa_cref_to_value::start(scope, class_name)
	{
				[[nodiscard]] inline scope::class_name to_value() const
				+{}
					scope::class_name _v;
	}

	note opstruct::loc::soa_cref_to_value::mapping(member_name)
	{
					_v.member_name = member_name;
	}

	note opstruct::loc::soa_cref_to_value::end(scope, class_name)
	{
					return _v;
				-{}

				inline operator scope::class_name() const
				{
					return to_value();
				}
			-{};
	}

	// ============================================================
	// 2. SoA::Ref
	// ============================================================

	note opstruct::loc::soa_ref_fields::start(scope, class_name)
	{
			struct OPCPP_ANNOTATE("opcpp.soa_ref.v1") [[opcpp::generated]] Ref : public ::opcpp::soa_detail::soa_ref_base
			+{}
				typedef scope::class_name value_type;
	}

	note opstruct::loc::soa_ref_fields::mapping(data_full_type, member_name)
	{
				OPCPP_ANNOTATE("opcpp.column_ref.v1") ::opcpp::soa_detail::column_storage< data_full_type >::ref_type member_name;
	}

	note opstruct::loc::soa_ref_ctor_params::start()
	{
				inline Ref+() ::opcpp::soa_detail::ctor_tag
	}

	note opstruct::loc::soa_ref_ctor_params::mapping(data_full_type, member_name)
	{
					, ::opcpp::soa_detail::column_storage< data_full_type >::ref_type _in_@member_name
	}

	note opstruct::loc::soa_ref_ctor_params::end()
	{
				-()
	}

	note opstruct::loc::soa_ref_ctor_inits::start()
	{
					: ::opcpp::soa_detail::soa_ref_base()
	}

	note opstruct::loc::soa_ref_ctor_inits::mapping(member_name)
	{
					, member_name(_in_@member_name)
	}

	note opstruct::loc::soa_ref_ctor_inits::end()
	{
				{}

			#ifdef OPCPP_CXX11
				Ref(const Ref&) = default;
			#endif
	}

	note opstruct::loc::soa_ref_to_const::start()
	{
				inline operator ConstRef() const
				+{}
					return ConstRef+() ::opcpp::soa_detail::ctor_tag()
	}

	note opstruct::loc::soa_ref_to_const::mapping(member_name)
	{
						, member_name
	}

	note opstruct::loc::soa_ref_to_const::end()
	{
					-();
				-{}
	}

	note opstruct::loc::soa_ref_to_value::start(scope, class_name)
	{
				[[nodiscard]] inline scope::class_name to_value() const
				+{}
					scope::class_name _v;
	}

	note opstruct::loc::soa_ref_to_value::mapping(member_name)
	{
					_v.member_name = member_name;
	}

	note opstruct::loc::soa_ref_to_value::end(scope, class_name)
	{
					return _v;
				-{}

				inline operator scope::class_name() const
				{
					return to_value();
				}
	}

	note opstruct::loc::soa_ref_assign_val::start(scope, class_name)
	{
				inline Ref& operator=(const scope::class_name& _v)
				+{}
	}

	note opstruct::loc::soa_ref_assign_val::mapping(member_name)
	{
					member_name = _v.member_name;
	}

	note opstruct::loc::soa_ref_assign_val::end()
	{
					return *this;
				-{}
	}

	note opstruct::loc::soa_ref_assign_move::start(scope, class_name)
	{
			#ifdef OPCPP_CXX11
				inline Ref& operator=(scope::class_name&& _v)
				+{}
	}

	note opstruct::loc::soa_ref_assign_move::mapping(member_name)
	{
					member_name = ::std::move(_v.member_name);
	}

	note opstruct::loc::soa_ref_assign_move::end()
	{
					return *this;
				-{}
			#endif
	}

	note opstruct::loc::soa_ref_assign_ref::start()
	{
				inline Ref& operator=(const Ref& _o)
				+{}
	}

	note opstruct::loc::soa_ref_assign_ref::mapping(member_name)
	{
					member_name = _o.member_name;
	}

	note opstruct::loc::soa_ref_assign_ref::end()
	{
					return *this;
				-{}
	}

	note opstruct::loc::soa_ref_assign_cref::start()
	{
				inline Ref& operator=(const ConstRef& _o)
				+{}
	}

	note opstruct::loc::soa_ref_assign_cref::mapping(member_name)
	{
					member_name = _o.member_name;
	}

	note opstruct::loc::soa_ref_assign_cref::end()
	{
					return *this;
				-{}
	}

	note opstruct::loc::soa_ref_swap::start()
	{
				friend inline void swap(Ref _a, Ref _b)
				+{}
					using ::std::swap;
	}

	note opstruct::loc::soa_ref_swap::mapping(member_name)
	{
					swap(_a.member_name, _b.member_name);
	}

	note opstruct::loc::soa_ref_swap::end()
	{
				-{}
			-{};
	}

	// ============================================================
	// 3. SoA::ConstView
	// ============================================================

	note opstruct::loc::soa_cview_fields::start(scope, class_name)
	{
			struct OPCPP_ANNOTATE("opcpp.soa_const.v1") [[opcpp::generated]] ConstView
			+{}
				typedef scope::class_name                                                     value_type;
				typedef ConstRef                                                              reference;
				typedef ConstRef                                                              const_reference;
				typedef size_t                                                                size_type;
				typedef ptrdiff_t                                                             difference_type;
				typedef ::opcpp::soa_detail::soa_iterator<ConstView, value_type, ConstRef>    iterator;
				typedef iterator                                                              const_iterator;
				typedef iterator                                                              Iter;
				typedef const_iterator                                                        ConstIter;
	}

	note opstruct::loc::soa_cview_fields::mapping(data_full_type, member_name)
	{
				OPCPP_ANNOTATE("opcpp.column.v1") ::opcpp::soa_detail::column_storage< data_full_type >::const_ptr_type member_name;
	}

	note opstruct::loc::soa_cview_fields::end(map_count)
	{
				size_t count_;

				static const size_t field_count = map_count;
	}

	note opstruct::loc::soa_cview_def_ctor::start()
	{
				inline ConstView()
					:
	}

	note opstruct::loc::soa_cview_def_ctor::mapping(member_name)
	{
					member_name(NULL),
	}

	note opstruct::loc::soa_cview_def_ctor::end()
	{
					count_(0)
				{}
	}

	note opstruct::loc::soa_cview_ptr_params::start()
	{
				inline ConstView+()
	}

	note opstruct::loc::soa_cview_ptr_params::mapping(data_full_type, member_name)
	{
					::opcpp::soa_detail::column_storage< data_full_type >::const_ptr_type _in_@member_name,
	}

	note opstruct::loc::soa_cview_ptr_params::end()
	{
					size_t _soa_row_count
				-()
	}

	note opstruct::loc::soa_cview_ptr_inits::start()
	{
					:
	}

	note opstruct::loc::soa_cview_ptr_inits::mapping(member_name)
	{
					member_name(_in_@member_name),
	}

	note opstruct::loc::soa_cview_ptr_inits::end()
	{
					count_(_soa_row_count)
				{}

				[[nodiscard]] inline size_t size() const { return count_; }
				[[nodiscard]] inline bool   empty() const { return count_ == 0; }
	}

	note opstruct::loc::soa_cview_index::start()
	{
				inline ConstRef operator[](size_t _i) const
				+{}
					return ConstRef+() ::opcpp::soa_detail::ctor_tag()
	}

	note opstruct::loc::soa_cview_index::mapping(member_name)
	{
						, member_name[_i]
	}

	note opstruct::loc::soa_cview_index::end()
	{
					-();
				-{}

				inline ConstRef at(size_t _i) const
				{
					if (_i >= count_) OPCPP_UNLIKELY
						throw ::std::out_of_range("SoA::ConstView::at");
					return (*this)[_i];
				}

				inline ConstRef front() const { return (*this)[0]; }
				inline ConstRef back() const { return (*this)[count_ - 1]; }
	}

	note opstruct::loc::soa_cview_subview::start()
	{
				[[nodiscard]] inline ConstView subview(size_t _offset, size_t _count) const
				+{}
					if (_offset > count_)
						_offset = count_;
					if (_count > count_ - _offset)
						_count = count_ - _offset;
					return ConstView+()
	}

	note opstruct::loc::soa_cview_subview::mapping(member_name)
	{
						member_name ? (member_name + _offset) : NULL,
	}

	note opstruct::loc::soa_cview_subview::end()
	{
						_count
					-();
				-{}

				[[nodiscard]] inline ConstView subview(size_t _offset) const
				{
					return (_offset >= count_) ? subview(count_, 0) : subview(_offset, count_ - _offset);
				}

				[[nodiscard]] inline ConstView first(size_t _count) const { return subview(0, _count); }
				[[nodiscard]] inline ConstView last(size_t _count) const
				{
					return (_count >= count_) ? subview(0, count_) : subview(count_ - _count, _count);
				}

				inline iterator       begin() const { return iterator(*this, 0); }
				inline iterator       end() const { return iterator(*this, count_); }
				inline const_iterator cbegin() const { return const_iterator(*this, 0); }
				inline const_iterator cend() const { return const_iterator(*this, count_); }
	}

	note opstruct::loc::soa_cview_spans::start()
	{
			#ifdef OPCPP_CXX20
	}

	note opstruct::loc::soa_cview_spans::mapping(data_full_type, member_name)
	{
				[[nodiscard]] inline ::std::span< const ::opcpp::soa_detail::column_storage< data_full_type >::element_type > member_name@_span() const
				{
					return ::std::span< const ::opcpp::soa_detail::column_storage< data_full_type >::element_type >(member_name, count_);
				}
	}

	note opstruct::loc::soa_cview_spans::end()
	{
			#endif
			expand soa_iteration_methods(ConstRef, const)
			-{};
	}

	// ============================================================
	// 4. SoA::View
	// ============================================================

	note opstruct::loc::soa_view_fields::start(scope, class_name)
	{
			struct OPCPP_ANNOTATE("opcpp.soa.v1") [[opcpp::generated]] View
			+{}
				typedef scope::class_name                                                     value_type;
				typedef Ref                                                                   reference;
				typedef ConstRef                                                              const_reference;
				typedef size_t                                                                size_type;
				typedef ptrdiff_t                                                             difference_type;
				typedef ::opcpp::soa_detail::soa_iterator<View, value_type, Ref>              iterator;
				typedef ::opcpp::soa_detail::soa_iterator<ConstView, value_type, ConstRef>    const_iterator;
				typedef iterator                                                              Iter;
				typedef const_iterator                                                        ConstIter;
	}

	note opstruct::loc::soa_view_fields::mapping(data_full_type, member_name)
	{
				OPCPP_ANNOTATE("opcpp.column.v1") ::opcpp::soa_detail::column_storage< data_full_type >::ptr_type member_name;
	}

	note opstruct::loc::soa_view_fields::end(map_count)
	{
				size_t count_;

				static const size_t field_count = map_count;
	}

	note opstruct::loc::soa_view_def_ctor::start()
	{
				inline View()
					:
	}

	note opstruct::loc::soa_view_def_ctor::mapping(member_name)
	{
					member_name(NULL),
	}

	note opstruct::loc::soa_view_def_ctor::end()
	{
					count_(0)
				{}
	}

	note opstruct::loc::soa_view_ptr_params::start()
	{
				inline View+()
	}

	note opstruct::loc::soa_view_ptr_params::mapping(data_full_type, member_name)
	{
					::opcpp::soa_detail::column_storage< data_full_type >::ptr_type _in_@member_name,
	}

	note opstruct::loc::soa_view_ptr_params::end()
	{
					size_t _soa_row_count
				-()
	}

	note opstruct::loc::soa_view_ptr_inits::start()
	{
					:
	}

	note opstruct::loc::soa_view_ptr_inits::mapping(member_name)
	{
					member_name(_in_@member_name),
	}

	note opstruct::loc::soa_view_ptr_inits::end()
	{
					count_(_soa_row_count)
				{}

				[[nodiscard]] inline size_t size() const { return count_; }
				[[nodiscard]] inline bool   empty() const { return count_ == 0; }
	}

	note opstruct::loc::soa_view_to_cview::start()
	{
				[[nodiscard]] inline ConstView const_view() const
				+{}
					return ConstView+()
	}

	note opstruct::loc::soa_view_to_cview::mapping(member_name)
	{
						member_name,
	}

	note opstruct::loc::soa_view_to_cview::end()
	{
						count_
					-();
				-{}

				inline operator ConstView() const
				{
					return const_view();
				}
	}

	note opstruct::loc::soa_view_index::start()
	{
				inline Ref operator[](size_t _i) const
				+{}
					return Ref+() ::opcpp::soa_detail::ctor_tag()
	}

	note opstruct::loc::soa_view_index::mapping(member_name)
	{
						, member_name[_i]
	}

	note opstruct::loc::soa_view_index::end()
	{
					-();
				-{}

				inline Ref at(size_t _i) const
				{
					if (_i >= count_) OPCPP_UNLIKELY
						throw ::std::out_of_range("SoA::View::at");
					return (*this)[_i];
				}

				inline Ref front() const { return (*this)[0]; }
				inline Ref back() const { return (*this)[count_ - 1]; }

				inline void swap_elements(size_t _a, size_t _b) const
				{
					if (_a != _b)
					{
						using ::std::swap;
						swap((*this)[_a], (*this)[_b]);
					}
				}
	}

	note opstruct::loc::soa_view_subview::start()
	{
				[[nodiscard]] inline View subview(size_t _offset, size_t _count) const
				+{}
					if (_offset > count_)
						_offset = count_;
					if (_count > count_ - _offset)
						_count = count_ - _offset;
					return View+()
	}

	note opstruct::loc::soa_view_subview::mapping(member_name)
	{
						member_name ? (member_name + _offset) : NULL,
	}

	note opstruct::loc::soa_view_subview::end()
	{
						_count
					-();
				-{}

				[[nodiscard]] inline View subview(size_t _offset) const
				{
					return (_offset >= count_) ? subview(count_, 0) : subview(_offset, count_ - _offset);
				}

				[[nodiscard]] inline View first(size_t _count) const { return subview(0, _count); }
				[[nodiscard]] inline View last(size_t _count) const
				{
					return (_count >= count_) ? subview(0, count_) : subview(count_ - _count, _count);
				}

				inline iterator       begin() const { return iterator(*this, 0); }
				inline iterator       end() const { return iterator(*this, count_); }
				inline const_iterator cbegin() const { return const_iterator(const_view(), 0); }
				inline const_iterator cend() const { return const_iterator(const_view(), count_); }
	}

	note opstruct::loc::soa_view_spans::start()
	{
			#ifdef OPCPP_CXX20
	}

	note opstruct::loc::soa_view_spans::mapping(data_full_type, member_name)
	{
				[[nodiscard]] inline ::std::span< ::opcpp::soa_detail::column_storage< data_full_type >::element_type > member_name@_span() const
				{
					return ::std::span< ::opcpp::soa_detail::column_storage< data_full_type >::element_type >(member_name, count_);
				}
	}

	note opstruct::loc::soa_view_spans::end()
	{
			#endif
			expand soa_iteration_methods(Ref, const)
			-{};
	}

	// ============================================================
	// 5. SoA container members & methods
	// ============================================================

	note opstruct::loc::soa_vec_fields::start()
	{
			typedef Ref                                                                reference;
			typedef ConstRef                                                           const_reference;
			typedef View                                                               view_type;
			typedef ConstView                                                          const_view_type;
			typedef size_t                                                             size_type;
			typedef ptrdiff_t                                                          difference_type;
			typedef ::opcpp::soa_detail::soa_iterator<View, value_type, Ref>           iterator;
			typedef ::opcpp::soa_detail::soa_iterator<ConstView, value_type, ConstRef> const_iterator;
			typedef iterator                                                           Iter;
			typedef const_iterator                                                     ConstIter;
	}

	note opstruct::loc::soa_vec_fields::mapping(data_full_type, member_name)
	{
			OPCPP_ANNOTATE("opcpp.column_storage.v1") ::opcpp::soa_detail::column_storage< data_full_type >::vector_type member_name;
	}

	note opstruct::loc::soa_vec_fields::end(map_count)
	{
			static const size_t field_count = map_count;
	}

	note opstruct::loc::soa_vec_size::start()
	{
			inline size_t _soa_size_impl(...) const { return 0; }
			inline size_t _soa_cap_impl(...) const { return 0; }
	}

	note opstruct::loc::soa_vec_size::mapping(member_name, map_index)
	{
			inline size_t _soa_size_impl(::opcpp::soa_detail::index_tag< map_index >) const { return member_name.size(); }
			inline size_t _soa_cap_impl(::opcpp::soa_detail::index_tag< map_index >) const { return member_name.capacity(); }
	}

	note opstruct::loc::soa_vec_size::end()
	{
			[[nodiscard]] inline size_t size() const { return _soa_size_impl(::opcpp::soa_detail::index_tag<0>()); }
			[[nodiscard]] inline size_t capacity() const { return _soa_cap_impl(::opcpp::soa_detail::index_tag<0>()); }
			[[nodiscard]] inline bool   empty() const { return size() == 0; }
	}

	note opstruct::loc::soa_vec_reserve::start()
	{
			inline void reserve(size_t _n)
			+{}
	}

	note opstruct::loc::soa_vec_reserve::mapping(member_name)
	{
				member_name.reserve(_n);
	}

	note opstruct::loc::soa_vec_reserve::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_resize::start()
	{
			inline void resize(size_t _n)
			+{}
	}

	note opstruct::loc::soa_vec_resize::mapping(member_name)
	{
				member_name.resize(_n);
	}

	note opstruct::loc::soa_vec_resize::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_resize_val::start(scope, class_name)
	{
			inline void resize(size_t _n, const scope::class_name& _fill)
			+{}
	}

	note opstruct::loc::soa_vec_resize_val::mapping(member_name)
	{
				member_name.resize(_n, _fill.member_name);
	}

	note opstruct::loc::soa_vec_resize_val::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_clear::start()
	{
			inline void clear()
			+{}
	}

	note opstruct::loc::soa_vec_clear::mapping(member_name)
	{
				member_name.clear();
	}

	note opstruct::loc::soa_vec_clear::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_shrink::start()
	{
		#ifdef OPCPP_CXX11
			inline void shrink_to_fit()
			+{}
	}

	note opstruct::loc::soa_vec_shrink::mapping(member_name)
	{
				member_name.shrink_to_fit();
	}

	note opstruct::loc::soa_vec_shrink::end()
	{
			-{}
		#endif
	}

	note opstruct::loc::soa_vec_swap::start()
	{
			inline void swap(SoA& _other)
			+{}
	}

	note opstruct::loc::soa_vec_swap::mapping(member_name)
	{
				member_name.swap(_other.member_name);
	}

	note opstruct::loc::soa_vec_swap::end()
	{
			-{}

			friend inline void swap(SoA& _a, SoA& _b)
			{
				_a.swap(_b);
			}
	}

	note opstruct::loc::soa_vec_push_copy::start(scope, class_name)
	{
			inline void push_back(const scope::class_name& _v)
			+{}
	}

	note opstruct::loc::soa_vec_push_copy::mapping(member_name)
	{
				member_name.push_back(_v.member_name);
	}

	note opstruct::loc::soa_vec_push_copy::end(scope, class_name)
	{
			-{}

			inline void push(const scope::class_name& _v) { push_back(_v); }
	}

	note opstruct::loc::soa_vec_push_move::start(scope, class_name)
	{
		#ifdef OPCPP_CXX11
			inline void push_back(scope::class_name&& _v)
			+{}
	}

	note opstruct::loc::soa_vec_push_move::mapping(member_name)
	{
				member_name.push_back(::std::move(_v.member_name));
	}

	note opstruct::loc::soa_vec_push_move::end(scope, class_name)
	{
			-{}

			inline void push(scope::class_name&& _v) { push_back(::std::move(_v)); }
		#endif
	}

	note opstruct::loc::soa_vec_emplace_def::start()
	{
			inline void emplace_back()
			+{}
	}

	note opstruct::loc::soa_vec_emplace_def::mapping(data_full_type, member_name)
	{
			#ifdef OPCPP_CXX11
				member_name.emplace_back();
			#else
				member_name.push_back(::opcpp::soa_detail::column_storage< data_full_type >::element_type());
			#endif
	}

	note opstruct::loc::soa_vec_emplace_def::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_emplace_col::start()
	{
		#ifdef OPCPP_CXX11
	}

	note opstruct::loc::soa_vec_emplace_col::mapping(member_name, map_index)
	{
			template<class _U>
			inline void _soa_emplace_col(::opcpp::soa_detail::index_tag< map_index >, _U&& _val)
			{
				member_name.emplace_back(::std::forward<_U>(_val));
			}
	}

	note opstruct::loc::soa_vec_emplace_col::end()
	{
			template<size_t... _Is, class... _Args>
			inline void _soa_emplace_pack(::opcpp::soa_detail::index_seq<_Is...>, _Args&&... _args)
			{
				int _expand[] = { 0, (this->_soa_emplace_col(::opcpp::soa_detail::index_tag<_Is>(), ::std::forward<_Args>(_args)), 0)... };
				(void)_expand;
			}

			template<class... _Args>
			inline typename ::std::enable_if<(sizeof...(_Args) == field_count && sizeof...(_Args) > 0), void>::type
			emplace_back(_Args&&... _args)
			{
				this->_soa_emplace_pack(typename ::opcpp::soa_detail::make_index_seq_helper<sizeof...(_Args)>::type(), ::std::forward<_Args>(_args)...);
			}
		#endif
	}

	note opstruct::loc::soa_vec_pop::start()
	{
			inline void pop_back()
			+{}
	}

	note opstruct::loc::soa_vec_pop::mapping(member_name)
	{
				member_name.pop_back();
	}

	note opstruct::loc::soa_vec_pop::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_swap_remove::start()
	{
			inline void swap_remove(size_t _i)
			+{}
				const size_t _last = size() - 1;
				if (_i < _last)
				+{}
	}

	note opstruct::loc::soa_vec_swap_remove::mapping(member_name)
	{
				#ifdef OPCPP_CXX11
					member_name[_i] = ::std::move(member_name[_last]);
				#else
					member_name[_i] = member_name[_last];
				#endif
	}

	note opstruct::loc::soa_vec_swap_remove::end()
	{
				-{}
				pop_back();
			-{}
	}

	note opstruct::loc::soa_vec_erase_one::start()
	{
			inline void erase(size_t _i)
			+{}
	}

	note opstruct::loc::soa_vec_erase_one::mapping(member_name)
	{
				member_name.erase(member_name.begin() + static_cast<ptrdiff_t>(_i));
	}

	note opstruct::loc::soa_vec_erase_one::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_erase_range::start()
	{
			inline void erase(size_t _first, size_t _last)
			+{}
	}

	note opstruct::loc::soa_vec_erase_range::mapping(member_name)
	{
				member_name.erase(member_name.begin() + static_cast<ptrdiff_t>(_first), member_name.begin() + static_cast<ptrdiff_t>(_last));
	}

	note opstruct::loc::soa_vec_erase_range::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_insert::start(scope, class_name)
	{
			inline void insert(size_t _i, const scope::class_name& _v)
			+{}
	}

	note opstruct::loc::soa_vec_insert::mapping(member_name)
	{
				member_name.insert(member_name.begin() + static_cast<ptrdiff_t>(_i), _v.member_name);
	}

	note opstruct::loc::soa_vec_insert::end()
	{
			-{}
	}

	note opstruct::loc::soa_vec_index_mut::start()
	{
			inline Ref operator[](size_t _i)
			+{}
				return Ref+() ::opcpp::soa_detail::ctor_tag()
	}

	note opstruct::loc::soa_vec_index_mut::mapping(member_name)
	{
					, member_name[_i]
	}

	note opstruct::loc::soa_vec_index_mut::end()
	{
				-();
			-{}

			inline Ref at(size_t _i)
			{
				if (_i >= size()) OPCPP_UNLIKELY
					throw ::std::out_of_range("SoA::at");
				return (*this)[_i];
			}

			inline Ref front() { return (*this)[0]; }
			inline Ref back() { return (*this)[size() - 1]; }
	}

	note opstruct::loc::soa_vec_index_const::start()
	{
			inline ConstRef operator[](size_t _i) const
			+{}
				return ConstRef+() ::opcpp::soa_detail::ctor_tag()
	}

	note opstruct::loc::soa_vec_index_const::mapping(member_name)
	{
					, member_name[_i]
	}

	note opstruct::loc::soa_vec_index_const::end()
	{
				-();
			-{}

			inline ConstRef at(size_t _i) const
			{
				if (_i >= size()) OPCPP_UNLIKELY
					throw ::std::out_of_range("SoA::at");
				return (*this)[_i];
			}

			inline ConstRef front() const { return (*this)[0]; }
			inline ConstRef back() const { return (*this)[size() - 1]; }
	}

	note opstruct::loc::soa_vec_view::start()
	{
			[[nodiscard]] inline View view()
			+{}
				return View+()
	}

	note opstruct::loc::soa_vec_view::mapping(data_full_type, member_name)
	{
					::opcpp::soa_detail::column_storage< data_full_type >::data_ptr(member_name),
	}

	note opstruct::loc::soa_vec_view::end()
	{
					size()
				-();
			-{}

			inline operator View() { return view(); }

			[[nodiscard]] inline View subview(size_t _offset, size_t _count) { return view().subview(_offset, _count); }
			[[nodiscard]] inline View subview(size_t _offset) { return view().subview(_offset); }
			[[nodiscard]] inline View first(size_t _count) { return view().first(_count); }
			[[nodiscard]] inline View last(size_t _count) { return view().last(_count); }
	}

	note opstruct::loc::soa_vec_cview::start()
	{
			[[nodiscard]] inline ConstView const_view() const
			+{}
				return ConstView+()
	}

	note opstruct::loc::soa_vec_cview::mapping(data_full_type, member_name)
	{
					::opcpp::soa_detail::column_storage< data_full_type >::data_ptr(member_name),
	}

	note opstruct::loc::soa_vec_cview::end()
	{
					size()
				-();
			-{}

			[[nodiscard]] inline ConstView view() const { return const_view(); }
			inline operator ConstView() const { return const_view(); }

			[[nodiscard]] inline ConstView subview(size_t _offset, size_t _count) const { return const_view().subview(_offset, _count); }
			[[nodiscard]] inline ConstView subview(size_t _offset) const { return const_view().subview(_offset); }
			[[nodiscard]] inline ConstView first(size_t _count) const { return const_view().first(_count); }
			[[nodiscard]] inline ConstView last(size_t _count) const { return const_view().last(_count); }

			inline iterator       begin() { return iterator(view(), 0); }
			inline iterator       end() { return iterator(view(), size()); }
			inline const_iterator begin() const { return const_iterator(const_view(), 0); }
			inline const_iterator end() const { return const_iterator(const_view(), size()); }
			inline const_iterator cbegin() const { return const_iterator(const_view(), 0); }
			inline const_iterator cend() const { return const_iterator(const_view(), size()); }
	}

	note opstruct::loc::soa_vec_spans::start()
	{
		#ifdef OPCPP_CXX20
	}

	note opstruct::loc::soa_vec_spans::mapping(data_full_type, member_name)
	{
			[[nodiscard]] inline ::std::span< ::opcpp::soa_detail::column_storage< data_full_type >::element_type > member_name@_span()
			{
				return ::std::span< ::opcpp::soa_detail::column_storage< data_full_type >::element_type >(
					::opcpp::soa_detail::column_storage< data_full_type >::data_ptr(member_name), member_name.size());
			}

			[[nodiscard]] inline ::std::span< const ::opcpp::soa_detail::column_storage< data_full_type >::element_type > member_name@_span() const
			{
				return ::std::span< const ::opcpp::soa_detail::column_storage< data_full_type >::element_type >(
					::opcpp::soa_detail::column_storage< data_full_type >::data_ptr(member_name), member_name.size());
			}
	}

	note opstruct::loc::soa_vec_spans::end()
	{
		#endif
		expand soa_iteration_methods(Ref, &)
		expand soa_iteration_methods(ConstRef, const &)
		-{};
	}
}

// 1. Emit out-of-line `struct T::SoA` in `location post` for non-inner `SoA opstruct`s.
expand emit_soa_types(
	post,
	not inner_type,
	class_name::SoA
);

// 2. Emit specialized SoA storage + traits in `location footer` for inner `SoA opstruct`s.
category opstruct
{
	location footer
	{
		note soa_inner_open
		{
			is SoA and inner_type;
		}
	}
};

note opstruct::footer::soa_inner_open(scope, class_name)
{
	namespace opcpp
	+{}
		namespace soa_detail
		+{}
			template<>
			struct inner_soa_storage< scope::class_name >
			+{}
}

expand emit_soa_types(
	footer,
	inner_type,
	SoA
);

category opstruct
{
	location footer
	{
		note soa_inner_close
		{
			is SoA and inner_type;
		}
	}
};

note opstruct::footer::soa_inner_close(scope, class_name)
{
			-{};
		-{}

		template<>
		struct [[opcpp::generated, opcpp::soa_of(scope::class_name)]] SoATraits< scope::class_name, void >
		{
			static const bool enabled = true;
			typedef scope::class_name                                                value_type;
			typedef soa_detail::inner_soa_storage< scope::class_name >::SoA          SoA;
			typedef soa_detail::inner_soa_storage< scope::class_name >::SoA::View    View;
			typedef soa_detail::inner_soa_storage< scope::class_name >::SoA::ConstView ConstView;
			typedef soa_detail::inner_soa_storage< scope::class_name >::SoA::Ref     Ref;
			typedef soa_detail::inner_soa_storage< scope::class_name >::SoA::ConstRef ConstRef;
			static const size_t field_count = soa_detail::inner_soa_storage< scope::class_name >::SoA::field_count;
		};
	-{}
}
