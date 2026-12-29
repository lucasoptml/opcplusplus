//****************************************************************
// Copyright © 2008 opGames LLC - All Rights Reserved
//
// Authors: Lucas Ellis
//
// File: stlsupport.doh
// Date: 07/25/2007
//
// Description:
//
// STL support for member_info accessors
//****************************************************************

//TODO: improve this,
//		need insert access, (hard, need casting)
//		push_back, front, pop 
//		algorithms (only a few are possible)
//			reverse
//			rotate
//			shuffle
//			sort <- I'd say for sure...might need more adapters...

//
// STL auto-detection
//

//TODO: need to improve w/ multiple projects (and dlls etc)
opmacro guard_start(name)
{
#ifdef OPCPP_STL_@name
#ifndef OPCPP_GUARD_@name
#define OPCPP_GUARD_@name
};

opmacro guard_end
{
#endif
#endif
};

opmacro guard_meta_start(name)
{
#ifdef OPCPP_STL_@name
#ifndef OPCPP_GUARD_META_@name
#define OPCPP_GUARD_META_@name
};

opmacro guard_meta_end
{
#endif
#endif
};



code heading
{
// A weak or atomic handle cannot safely expose a bare get_pointer().
// lock() pins a snapshot only for as long as the caller keeps it.
#ifdef OPCPP_CXX11
namespace opcpp
{
    namespace accessors
    {
        struct snapshot_pointer_info : smart_pointer_info
        {
            explicit snapshot_pointer_info(const data_field& field) : smart_pointer_info(field) {}
            virtual std::shared_ptr<const void> lock() const = 0;
            snapshot read() override { return snapshot(lock()); }
            bool is_null() override { return !lock(); }
            virtual const void* handle_type() const = 0;

            template<class Handle>
            static const void* token()
            {
                static char key;
                return &key;
            }

            template<class Handle>
            Handle* cast()
            {
                return handle_type() == token<Handle>() ? static_cast<Handle*>(address()) : NULL;
            }
        };

        struct weak_ptr_info : snapshot_pointer_info
        {
            explicit weak_ptr_info(const data_field& field) : snapshot_pointer_info(field) {}
            void visit(visitor_base& visitor) override { visitor.visit(*this); }
            bool expired() const { return owner().expired(); }
        };

        struct atomic_shared_ptr_info : snapshot_pointer_info
        {
            explicit atomic_shared_ptr_info(const data_field& field) : snapshot_pointer_info(field) {}
            void visit(visitor_base& visitor) override { visitor.visit(*this); }
        };
    }
}
#endif
}

code footer
{
	// Visual Studio / MSVC STL:
#ifdef _DEQUE_
#define OPCPP_STL_DEQUE
#endif
#ifdef _VECTOR_
#define OPCPP_STL_VECTOR
#endif
#ifdef _LIST_
#define OPCPP_STL_LIST
#endif
#ifdef _SET_
#define OPCPP_STL_SET
#define OPCPP_STL_MULTISET
#endif
#ifdef _MAP_
#define OPCPP_STL_MAP
#define OPCPP_STL_MULTIMAP
#endif
#ifdef _UTILITY_
#define OPCPP_STL_PAIR
#endif
#ifdef _UNORDERED_SET_
#define OPCPP_STL_UNORDERED_SET
#define OPCPP_STL_UNORDERED_MULTISET
#endif
#ifdef _UNORDERED_MAP_
#define OPCPP_STL_UNORDERED_MAP
#define OPCPP_STL_UNORDERED_MULTIMAP
#endif
#ifdef _ARRAY_
#define OPCPP_STL_ARRAY
#endif
#ifdef _MEMORY_
#define OPCPP_STL_MEMORY
#endif
#ifdef _OPTIONAL_
#define OPCPP_STL_OPTIONAL
#endif
#ifdef _STRING_VIEW_
#define OPCPP_STL_STRING_VIEW
#endif
#ifdef _SPAN_
#define OPCPP_STL_SPAN
#endif
#ifdef _FLAT_SET_
#define OPCPP_STL_FLAT_SET
#endif
#ifdef _FLAT_MAP_
#define OPCPP_STL_FLAT_MAP
#endif
#ifdef _INPLACE_VECTOR_
#define OPCPP_STL_INPLACE_VECTOR
#endif

	// G++ / libstdc++ (3, 4, and modern GCC 5-14+):
#if defined(_STL_DEQUE_H) || defined(_DEQUE_H) || defined(_GLIBCXX_DEQUE)
#define OPCPP_STL_DEQUE
#endif
#if defined(_STL_VECTOR_H) || defined(_VECTOR_H) || defined(_GLIBCXX_VECTOR)
#define OPCPP_STL_VECTOR
#endif
#if defined(_STL_LIST_H) || defined(_LIST_H) || defined(_GLIBCXX_LIST)
#define OPCPP_STL_LIST
#endif
#if defined(_STL_SET_H) || defined(_SET_H) || defined(_GLIBCXX_SET)
#define OPCPP_STL_SET
#endif
#if defined(_STL_MULTISET_H) || defined(_MULTISET_H) || defined(_GLIBCXX_SET)
#define OPCPP_STL_MULTISET
#endif
#if defined(_STL_MAP_H) || defined(_MAP_H) || defined(_GLIBCXX_MAP)
#define OPCPP_STL_MAP
#endif
#if defined(_STL_MULTIMAP_H) || defined(_MULTIMAP_H) || defined(_GLIBCXX_MAP)
#define OPCPP_STL_MULTIMAP
#endif
#if defined(_STL_PAIR_H) || defined(_PAIR_H) || defined(_GLIBCXX_UTILITY)
#define OPCPP_STL_PAIR
#endif
#ifdef _GLIBCXX_UNORDERED_SET
#define OPCPP_STL_UNORDERED_SET
#define OPCPP_STL_UNORDERED_MULTISET
#endif
#ifdef _GLIBCXX_UNORDERED_MAP
#define OPCPP_STL_UNORDERED_MAP
#define OPCPP_STL_UNORDERED_MULTIMAP
#endif
#ifdef _GLIBCXX_ARRAY
#define OPCPP_STL_ARRAY
#endif
#ifdef _GLIBCXX_MEMORY
#define OPCPP_STL_MEMORY
#endif
#ifdef _GLIBCXX_OPTIONAL
#define OPCPP_STL_OPTIONAL
#endif
#ifdef _GLIBCXX_STRING_VIEW
#define OPCPP_STL_STRING_VIEW
#endif
#ifdef _GLIBCXX_SPAN
#define OPCPP_STL_SPAN
#endif
#ifdef _GLIBCXX_FLAT_SET
#define OPCPP_STL_FLAT_SET
#endif
#ifdef _GLIBCXX_FLAT_MAP
#define OPCPP_STL_FLAT_MAP
#endif
#ifdef _GLIBCXX_INPLACE_VECTOR
#define OPCPP_STL_INPLACE_VECTOR
#endif

	// Clang / libc++ (Android NDK, iOS Xcode, macOS, Emscripten):
#ifdef _LIBCPP_DEQUE
#define OPCPP_STL_DEQUE
#endif
#ifdef _LIBCPP_VECTOR
#define OPCPP_STL_VECTOR
#endif
#ifdef _LIBCPP_LIST
#define OPCPP_STL_LIST
#endif
#ifdef _LIBCPP_SET
#define OPCPP_STL_SET
#define OPCPP_STL_MULTISET
#endif
#ifdef _LIBCPP_MAP
#define OPCPP_STL_MAP
#define OPCPP_STL_MULTIMAP
#endif
#ifdef _LIBCPP_UTILITY
#define OPCPP_STL_PAIR
#endif
#ifdef _LIBCPP_UNORDERED_SET
#define OPCPP_STL_UNORDERED_SET
#define OPCPP_STL_UNORDERED_MULTISET
#endif
#ifdef _LIBCPP_UNORDERED_MAP
#define OPCPP_STL_UNORDERED_MAP
#define OPCPP_STL_UNORDERED_MULTIMAP
#endif
#ifdef _LIBCPP_ARRAY
#define OPCPP_STL_ARRAY
#endif
#ifdef _LIBCPP_MEMORY
#define OPCPP_STL_MEMORY
#endif
#ifdef _LIBCPP_OPTIONAL
#define OPCPP_STL_OPTIONAL
#endif
#ifdef _LIBCPP_STRING_VIEW
#define OPCPP_STL_STRING_VIEW
#endif
#ifdef _LIBCPP_SPAN
#define OPCPP_STL_SPAN
#endif
#ifdef _LIBCPP_FLAT_SET
#define OPCPP_STL_FLAT_SET
#endif
#ifdef _LIBCPP_FLAT_MAP
#define OPCPP_STL_FLAT_MAP
#endif
#ifdef _LIBCPP_INPLACE_VECTOR
#define OPCPP_STL_INPLACE_VECTOR
#endif

	namespace opcpp
	{
		namespace accessors
		{
			namespace detail
			{
				//
				// Selectors for single value container infos
				//

				expand guard_start(VECTOR)

				template<typename t, typename a, typename Container = std::vector<t,a>>
				struct vector_info_type : single_container_info< Container, vector_info>
				{
					typedef single_container_info< Container, vector_info> super;

					using super::data;
					using super::current;
					using super::inner;

					vector_info_type()
					{}

					vector_info_type(Container& indata)
						:
						super(invalid_field::get_instance(),indata)
					{}

					vector_info_type(const data_field& f, Container& indata)
						: 
						super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new vector_info_type<t,a,Container>(*this);
					}

					//implement vector_info virtuals
					void reserve(size_t value)
					{
						data->reserve(value);
					}

					void resize(size_t value)
					{
						data->resize(value);
					}

					bool seek(size_t index)
					{
						if(index >= data->size())
							return false;

						current = data->begin()+index;
						this->call_set_data(inner,&*current);

						return true;
					}
				};

				template<typename data_type, typename a>
				struct selector< std::vector<data_type,a> >
				{
					typedef vector_info_type<data_type,a> type;
				};

				//special handling for vector<bool> - not supported yet.
				template<typename a>
				struct selector< std::vector<bool,a> >
				{
					typedef unknown_info_type< std::vector< bool,a > > type;
				};

				template<typename type, typename a>
				struct select_member_cast< std::vector<type,a> >
				{
					static bool can_cast(vector_info* info)
					{
						return run_member_cast<type>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(vector_info* vect = info_cast<vector_info>(info))
							return can_cast(vect);
						return false;
					}
				};

				expand guard_end

				expand guard_start(LIST)

				template<typename t, typename a>
				struct list_info_type : single_container_info< std::list<t,a>, list_info >
				{
					typedef single_container_info< std::list<t,a>, list_info > super;

					list_info_type()
					{
					}

					list_info_type(std::list<t,a>& indata)
						:
					super(invalid_field::get_instance(),indata)
					{}

					list_info_type(const data_field& f, std::list<t,a>& indata)
						: 
					super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new list_info_type<t,a>(*this);
					}	
				};
				template<typename data_type, typename a>
				struct selector< std::list<data_type,a> >
				{
					typedef list_info_type<data_type,a> type;
				};

				template<typename type, typename a>
				struct select_member_cast< std::list<type,a> >
				{
					static bool can_cast(list_info* info)
					{
						return run_member_cast<type>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(list_info* c = info_cast<list_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(DEQUE)

				template<typename t, typename a>
				struct deque_info_type : single_container_info< std::deque<t,a>, deque_info>
				{
					typedef single_container_info< std::deque<t,a>, deque_info> super;

					using super::data;
					using super::current;
					using super::inner;

					deque_info_type()
					{}


					deque_info_type(std::deque<t,a>& indata)
						:
					super(invalid_field::get_instance(),indata)
					{}

					deque_info_type(const data_field& f, std::deque<t,a>& indata)
						: 
					super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new deque_info_type<t,a>(*this);
					}

					void resize(size_t value)
					{
						data->resize(value);
					}

					bool seek(size_t index)
					{
						if(index >= data->size())
							return false;

						current = data->begin()+index;
						this->call_set_data(inner,&*current);

						return true;
					}
				};

				template<typename data_type, typename a>
				struct selector< std::deque<data_type,a> >
				{
					typedef deque_info_type<data_type,a> type;
				};

				template<typename type, typename a>
				struct select_member_cast< std::deque<type,a> >
				{
					static bool can_cast(deque_info* info)
					{
						return run_member_cast<type>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(deque_info* c = info_cast<deque_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(SET)

				template<typename t, typename p, typename a>
				struct set_info_type : single_container_info< std::set<t,p,a>, set_info >
				{
					typedef single_container_info< std::set<t,p,a>, set_info > super;

					using super::data;

					set_info_type()
					{}

					set_info_type(std::set<t,p,a>& indata)
						:
					super(invalid_field::get_instance(),indata)
					{}

					set_info_type(const data_field& f, std::set<t,p,a>& indata)
						: 
					super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new set_info_type<t,p,a>(*this);
					}

					virtual bool insert_default()
					{
						return false;
					}

					virtual bool insert_visit(visitor_base& visitor)
					{
						return run_insert_visit<t,typename super::innertype>::type::insert(*data,visitor);
					}
				};

				template<typename data_type, typename p, typename a>
				struct selector< std::set<data_type,p,a> >
				{
					typedef set_info_type<data_type,p,a> type;
				};

				template<typename type, typename p, typename a>
				struct select_member_cast< std::set<type,p,a> >
				{
					static bool can_cast(set_info* info)
					{
						return run_member_cast<type>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(set_info* c = info_cast<set_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(MULTISET)

				template<typename t, typename p, typename a>
				struct multiset_info_type : single_container_info< std::multiset<t,p,a>, multiset_info>
				{
					typedef single_container_info< std::multiset<t,p,a>, multiset_info> super;

					using super::data;

					multiset_info_type()
					{}

					multiset_info_type(std::multiset<t,p,a>& indata)
						: 
					super(invalid_field::get_instance(),indata)
					{}

					multiset_info_type(const data_field& f, std::multiset<t,p,a>& indata)
						: 
					super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new multiset_info_type<t,p,a>(*this);
					}

					virtual bool insert_default()
					{
						return false;
					}

					virtual bool insert_visit(visitor_base& visitor)
					{
						return run_insert_visit<t,typename super::innertype>::type::insert(*data,visitor);
					}
				};

				template<typename data_type, typename p, typename a>
				struct selector< std::multiset<data_type,p,a> >
				{
					typedef multiset_info_type<data_type,p,a> type;
				};

				template<typename type, typename p, typename a>
				struct select_member_cast< std::multiset<type,p,a> >
				{
					static bool can_cast(set_info* info)
					{
						return run_member_cast<type>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(set_info* c = info_cast<set_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

					//
					// Selectors for pair container infos
					//

				expand guard_start(MAP)

				template<typename k, typename t, typename p, typename a>
				struct map_info_type : pair_container_info< std::map<k,t,p,a>, map_info >
				{
					typedef pair_container_info< std::map<k,t,p,a>, map_info > super;

					map_info_type()
					{}

					map_info_type(std::map<k,t,p,a>& indata)
						: 
					super(invalid_field::get_instance(),indata)
					{}

					map_info_type(const data_field& f, std::map<k,t,p,a>& indata)
						: 
					super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new map_info_type<k,t,p,a>(*this);
					}

					virtual bool insert_default()
					{
						return false;
					}
				};

				template<typename key, typename value, typename p, typename a>
				struct selector< std::map<key,value,p,a> >
				{
					typedef map_info_type<key,value,p,a> type;
				};

				template<typename key, typename value, typename p, typename a>
				struct select_member_cast< std::map<key,value,p,a> >
				{
					static bool can_cast(map_info* info)
					{
						return	run_member_cast<key>::can_cast(info->get_key())
							&&		run_member_cast<value>::can_cast(info->get_value());
					}

					static bool can_cast(member_info* info)
					{
						if(map_info* c = info_cast<map_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(MULTIMAP)

				template<typename k, typename t, typename p, typename a>
				struct multimap_info_type : pair_container_info< std::multimap<k,t,p,a>, multimap_info >
				{
					typedef pair_container_info< std::multimap<k,t,p,a>, multimap_info > super;

					multimap_info_type()
					{}

					multimap_info_type(std::multimap<k,t,p,a>& indata)
						:
						super(invalid_field::get_instance(),indata)
					{}

					multimap_info_type(const data_field& f, std::multimap<k,t,p,a>& indata)
						:
						super(f,indata)
					{}

					virtual member_info* new_copy()
					{
						return new multimap_info_type<k,t,p,a>(*this);
					}

					virtual bool insert_default()
					{
						return false;
					}
				};

				template<typename key, typename value, typename p, typename a>
				struct selector< std::multimap<key,value,p,a> >
				{
					typedef multimap_info_type<key,value,p,a> type;
				};

				template<typename key, typename value, typename p, typename a>
				struct select_member_cast< std::multimap<key,value,p,a> >
				{
					static bool can_cast(multimap_info* info)
					{
						return	run_member_cast<key>  ::can_cast(info->get_key())
						&&		run_member_cast<value>::can_cast(info->get_value());
					}

					static bool can_cast(member_info* info)
					{
						if(multimap_info* c = info_cast<multimap_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

					expand guard_start(PAIR)

					template<typename first, typename second>
				struct selector< std::pair<first,second> >
				{
					typedef pair_info_type< std::pair<first,second> > type;
				};

				template<typename first, typename second>
				struct select_member_cast< std::pair<first,second> >
				{
					static bool can_cast(pair_info* info)
					{
						return	run_member_cast<first> ::can_cast(info->get_first())
						&&		run_member_cast<second>::can_cast(info->get_second());
					}

					static bool can_cast(member_info* info)
					{
						if(pair_info* c = info_cast<pair_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

#ifdef OPCPP_CXX11
				expand guard_start(UNORDERED_SET)

				template<typename t, typename h, typename eq, typename a>
				struct unordered_set_info_type : single_container_info< std::unordered_set<t,h,eq,a>, unordered_set_info >
				{
					typedef single_container_info< std::unordered_set<t,h,eq,a>, unordered_set_info > super;

					using super::data;

					unordered_set_info_type() {}

					unordered_set_info_type(std::unordered_set<t,h,eq,a>& indata)
						: super(invalid_field::get_instance(), indata) {}

					unordered_set_info_type(const data_field& f, std::unordered_set<t,h,eq,a>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy()
					{
						return new unordered_set_info_type<t,h,eq,a>(*this);
					}

					virtual bool insert_default() { return false; }

					virtual bool insert_visit(visitor_base& visitor)
					{
						return run_insert_visit<t, typename super::innertype>::type::insert(*data, visitor);
					}
				};

				template<typename t, typename h, typename eq, typename a>
				struct selector< std::unordered_set<t,h,eq,a> >
				{
					typedef unordered_set_info_type<t,h,eq,a> type;
				};

				template<typename t, typename h, typename eq, typename a>
				struct select_member_cast< std::unordered_set<t,h,eq,a> >
				{
					static bool can_cast(unordered_set_info* info)
					{
						return run_member_cast<t>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(unordered_set_info* c = info_cast<unordered_set_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(UNORDERED_MULTISET)

				template<typename t, typename h, typename eq, typename a>
				struct unordered_multiset_info_type : single_container_info< std::unordered_multiset<t,h,eq,a>, unordered_multiset_info >
				{
					typedef single_container_info< std::unordered_multiset<t,h,eq,a>, unordered_multiset_info > super;

					using super::data;

					unordered_multiset_info_type() {}

					unordered_multiset_info_type(std::unordered_multiset<t,h,eq,a>& indata)
						: super(invalid_field::get_instance(), indata) {}

					unordered_multiset_info_type(const data_field& f, std::unordered_multiset<t,h,eq,a>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy()
					{
						return new unordered_multiset_info_type<t,h,eq,a>(*this);
					}

					virtual bool insert_default() { return false; }

					virtual bool insert_visit(visitor_base& visitor)
					{
						return run_insert_visit<t, typename super::innertype>::type::insert(*data, visitor);
					}
				};

				template<typename t, typename h, typename eq, typename a>
				struct selector< std::unordered_multiset<t,h,eq,a> >
				{
					typedef unordered_multiset_info_type<t,h,eq,a> type;
				};

				template<typename t, typename h, typename eq, typename a>
				struct select_member_cast< std::unordered_multiset<t,h,eq,a> >
				{
					static bool can_cast(unordered_multiset_info* info)
					{
						return run_member_cast<t>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(unordered_multiset_info* c = info_cast<unordered_multiset_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(UNORDERED_MAP)

				template<typename k, typename t, typename h, typename eq, typename a>
				struct unordered_map_info_type : pair_container_info< std::unordered_map<k,t,h,eq,a>, unordered_map_info >
				{
					typedef pair_container_info< std::unordered_map<k,t,h,eq,a>, unordered_map_info > super;

					unordered_map_info_type() {}

					unordered_map_info_type(std::unordered_map<k,t,h,eq,a>& indata)
						: super(invalid_field::get_instance(), indata) {}

					unordered_map_info_type(const data_field& f, std::unordered_map<k,t,h,eq,a>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy()
					{
						return new unordered_map_info_type<k,t,h,eq,a>(*this);
					}

					virtual bool insert_default() { return false; }
				};

				template<typename k, typename t, typename h, typename eq, typename a>
				struct selector< std::unordered_map<k,t,h,eq,a> >
				{
					typedef unordered_map_info_type<k,t,h,eq,a> type;
				};

				template<typename k, typename t, typename h, typename eq, typename a>
				struct select_member_cast< std::unordered_map<k,t,h,eq,a> >
				{
					static bool can_cast(unordered_map_info* info)
					{
						return run_member_cast<k>::can_cast(info->get_key())
							&& run_member_cast<t>::can_cast(info->get_value());
					}

					static bool can_cast(member_info* info)
					{
						if(unordered_map_info* c = info_cast<unordered_map_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(UNORDERED_MULTIMAP)

				template<typename k, typename t, typename h, typename eq, typename a>
				struct unordered_multimap_info_type : pair_container_info< std::unordered_multimap<k,t,h,eq,a>, unordered_multimap_info >
				{
					typedef pair_container_info< std::unordered_multimap<k,t,h,eq,a>, unordered_multimap_info > super;

					unordered_multimap_info_type() {}

					unordered_multimap_info_type(std::unordered_multimap<k,t,h,eq,a>& indata)
						: super(invalid_field::get_instance(), indata) {}

					unordered_multimap_info_type(const data_field& f, std::unordered_multimap<k,t,h,eq,a>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy()
					{
						return new unordered_multimap_info_type<k,t,h,eq,a>(*this);
					}

					virtual bool insert_default() { return false; }
				};

				template<typename k, typename t, typename h, typename eq, typename a>
				struct selector< std::unordered_multimap<k,t,h,eq,a> >
				{
					typedef unordered_multimap_info_type<k,t,h,eq,a> type;
				};

				template<typename k, typename t, typename h, typename eq, typename a>
				struct select_member_cast< std::unordered_multimap<k,t,h,eq,a> >
				{
					static bool can_cast(unordered_multimap_info* info)
					{
						return run_member_cast<k>::can_cast(info->get_key())
							&& run_member_cast<t>::can_cast(info->get_value());
					}

					static bool can_cast(member_info* info)
					{
						if(unordered_multimap_info* c = info_cast<unordered_multimap_info>(info))
							return can_cast(c);
						return false;
					}
				};

				expand guard_end

				expand guard_start(ARRAY)

				template<typename basetype, size_t inelements>
				struct std_array_info_type : std_array_info
				{
					typedef std::array<basetype, inelements> array_type;

					std_array_info_type()
						: std_array_info(invalid_field::get_instance(), inelements), data(NULL) {}

					std_array_info_type(array_type& indata)
						: std_array_info(invalid_field::get_instance(), inelements), data(&indata)
					{
						if(inelements > 0)
							this->call_set_data(inner, data->data());
					}

					std_array_info_type(const data_field& f, array_type& indata)
						: std_array_info(f, inelements), data(&indata)
					{
						if(inelements > 0)
							this->call_set_data(inner, data->data());
					}

					std_array_info_type(const data_field& f, const array_type& indata)
						: std_array_info(f, inelements), data(const_cast<array_type*>(&indata))
					{
						if(inelements > 0)
							this->call_set_data(inner, data->data());
					}

					virtual member_info* new_copy()
					{
						return new std_array_info_type<basetype, inelements>(*this);
					}

					virtual void* address() { return data; }

					virtual size_t type_size() { return sizeof(array_type); }

					virtual member_info* get_inner() { return &inner; }

					virtual bool set_current(size_t newcurrent)
					{
						current = newcurrent;
						if(data && current < size())
						{
							this->call_set_data(inner, &(*data)[current]);
							return true;
						}
						return false;
					}

					virtual bool is_serializable()
					{
						return opcpp::metadata::is_serializable<basetype>::value;
					}

				private:
					typedef typename remove_cv<basetype>::type basetype_noconst;

					void set_data(array_type* newdata)
					{
						data = newdata;
						if(data && inelements > 0)
							this->call_set_data(inner, data->data());
					}
					void set_data(const array_type* newdata)
					{
						data = const_cast<array_type*>(newdata);
						if(data && inelements > 0)
							this->call_set_data(inner, data->data());
					}

					friend struct member_info;

					array_type* data;
					inner_info< typename selector<basetype_noconst>::type, basetype_noconst > inner;
				};

				template<typename basetype, size_t n>
				struct selector< std::array<basetype, n> >
				{
					typedef std_array_info_type<basetype, n> type;
				};

				template<typename basetype, size_t n>
				struct select_member_cast< std::array<basetype, n> >
				{
					static bool can_cast(std_array_info* info)
					{
						return info->size() == n && run_member_cast<basetype>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(std_array_info* a = info_cast<std_array_info>(info))
							return can_cast(a);
						return false;
					}
				};

				expand guard_end

				expand guard_start(MEMORY)

				template<typename T, bool CanConstruct = std::is_default_constructible<T>::value && !std::is_abstract<T>::value>
				struct smart_ptr_allocator
				{
					static T* create() { return new T(); }
				};

				template<typename T>
				struct smart_ptr_allocator<T, false>
				{
					static T* create() { return NULL; }
				};

				template<typename T, typename D>
				struct unique_ptr_info_type : unique_ptr_info
				{
					typedef std::unique_ptr<T, D> ptr_type;
					typedef typename remove_cv<T>::type basetype_noconst;

					unique_ptr_info_type()
						: unique_ptr_info(invalid_field::get_instance()), data(NULL) {}

					unique_ptr_info_type(ptr_type& indata)
						: unique_ptr_info(invalid_field::get_instance()), data(&indata)
					{
						this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
					}

					unique_ptr_info_type(const data_field& f, ptr_type& indata)
						: unique_ptr_info(f), data(&indata)
					{
						this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
					}

					unique_ptr_info_type(const data_field& f, const ptr_type& indata)
						: unique_ptr_info(f), data(const_cast<ptr_type*>(&indata))
					{
						this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
					}

					virtual size_t type_size() { return sizeof(ptr_type); }
					virtual void* address() { return data; }
					virtual void* get_pointer() { return data ? const_cast<basetype_noconst*>(data->get()) : NULL; }

					virtual member_info* new_copy()
					{
						return new unique_ptr_info_type<T, D>(*this);
					}

					virtual void reset()
					{
						if(data)
						{
							data->reset();
							this->call_set_data(inner, (basetype_noconst*)NULL);
						}
					}

					virtual bool allocate_default()
					{
						if(!data)
							return false;
						basetype_noconst* obj = smart_ptr_allocator<basetype_noconst>::create();
						if(!obj)
							return false;
						data->reset(obj);
						this->call_set_data(inner, obj);
						return true;
					}

					virtual member_info* get_inner()
					{
						if(data)
							this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
						return &inner;
					}

				private:
					void set_data(ptr_type* newdata)
					{
						data = newdata;
						this->call_set_data(inner, data ? const_cast<basetype_noconst*>(data->get()) : (basetype_noconst*)NULL);
					}
					void set_data(const ptr_type* newdata)
					{
						data = const_cast<ptr_type*>(newdata);
						this->call_set_data(inner, data ? const_cast<basetype_noconst*>(data->get()) : (basetype_noconst*)NULL);
					}

					friend struct member_info;

					ptr_type* data;
					inner_info< typename selector<basetype_noconst>::type, basetype_noconst > inner;
				};

				template<typename T, typename D>
				struct selector< std::unique_ptr<T, D> >
				{
					typedef unique_ptr_info_type<T, D> type;
				};

				template<typename T, typename D>
				struct select_member_cast< std::unique_ptr<T, D> >
				{
					static bool can_cast(unique_ptr_info* info)
					{
						return run_member_cast<T>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(unique_ptr_info* p = info_cast<unique_ptr_info>(info))
							return can_cast(p);
						return false;
					}
				};

				template<typename T>
				struct shared_ptr_info_type : shared_ptr_info
				{
					typedef std::shared_ptr<T> ptr_type;
					typedef typename remove_cv<T>::type basetype_noconst;

					shared_ptr_info_type()
						: shared_ptr_info(invalid_field::get_instance()), data(NULL) {}

					shared_ptr_info_type(ptr_type& indata)
						: shared_ptr_info(invalid_field::get_instance()), data(&indata)
					{
						this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
					}

					shared_ptr_info_type(const data_field& f, ptr_type& indata)
						: shared_ptr_info(f), data(&indata)
					{
						this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
					}

					shared_ptr_info_type(const data_field& f, const ptr_type& indata)
						: shared_ptr_info(f), data(const_cast<ptr_type*>(&indata))
					{
						this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
					}

					virtual size_t type_size() { return sizeof(ptr_type); }
					virtual void* address() { return data; }
					virtual void* get_pointer() { return data ? const_cast<basetype_noconst*>(data->get()) : NULL; }
					virtual long use_count() { return data ? data->use_count() : 0; }
					pointer_info::snapshot read() override
					{
						return pointer_info::snapshot(data ? std::shared_ptr<const void>(*data) : std::shared_ptr<const void>());
					}
					std::weak_ptr<const void> owner() const override
					{
						return data ? std::weak_ptr<const void>(*data) : std::weak_ptr<const void>();
					}

					virtual member_info* new_copy()
					{
						return new shared_ptr_info_type<T>(*this);
					}

					virtual void reset()
					{
						if(data)
						{
							data->reset();
							this->call_set_data(inner, (basetype_noconst*)NULL);
						}
					}

					virtual bool allocate_default()
					{
						if(!data)
							return false;
						basetype_noconst* obj = smart_ptr_allocator<basetype_noconst>::create();
						if(!obj)
							return false;
						data->reset(obj);
						this->call_set_data(inner, obj);
						return true;
					}

					virtual member_info* get_inner()
					{
						if(data)
							this->call_set_data(inner, const_cast<basetype_noconst*>(data->get()));
						return &inner;
					}

				private:
					void set_data(ptr_type* newdata)
					{
						data = newdata;
						this->call_set_data(inner, data ? const_cast<basetype_noconst*>(data->get()) : (basetype_noconst*)NULL);
					}
					void set_data(const ptr_type* newdata)
					{
						data = const_cast<ptr_type*>(newdata);
						this->call_set_data(inner, data ? const_cast<basetype_noconst*>(data->get()) : (basetype_noconst*)NULL);
					}

					friend struct member_info;

					ptr_type* data;
					inner_info< typename selector<basetype_noconst>::type, basetype_noconst > inner;
				};

				template<typename T>
				struct selector< std::shared_ptr<T> >
				{
					typedef shared_ptr_info_type<T> type;
				};

				template<typename T>
				struct select_member_cast< std::shared_ptr<T> >
				{
					static bool can_cast(shared_ptr_info* info)
					{
						return run_member_cast<T>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(shared_ptr_info* p = info_cast<shared_ptr_info>(info))
							return can_cast(p);
						return false;
					}
				};

				// Snapshot accessors never store a strong owner in the reflection table.
				template<class Handle, class Info>
				struct snapshot_info_type : Info
				{
					typedef Handle ptr_type;
					snapshot_info_type() : Info(invalid_field::get_instance()), data(NULL) {}
					explicit snapshot_info_type(Handle& value) : Info(invalid_field::get_instance()), data(&value) {}
					snapshot_info_type(const data_field& f, const Handle& value)
						: Info(f), data(const_cast<Handle*>(&value)) {}

					size_t type_size() override { return sizeof(Handle); }
					void* address() override { return data; }
					const void* handle_type() const override { return snapshot_pointer_info::token<Handle>(); }
					member_info* new_copy() override { return new snapshot_info_type(*this); }
					bool is_atomic() const override { return ops<Handle>::atomic; }
					std::weak_ptr<const void> owner() const override
					{
						return data ? ops<Handle>::owner(*data) : std::weak_ptr<const void>();
					}
					std::shared_ptr<const void> lock() const override
					{
						return data ? ops<Handle>::lock(*data) : std::shared_ptr<const void>();
					}
					void reset() override { if (data) ops<Handle>::reset(*data); }

				private:
					template<class H> struct ops
					{
						enum { atomic = 0 };
						static std::weak_ptr<const void> owner(const H& h) { return h; }
						static std::shared_ptr<const void> lock(const H& h) { return h.lock(); }
						static void reset(H& h) { h.reset(); }
					};
				#ifdef OPCPP_CXX20
					template<class T> struct ops<std::atomic<std::shared_ptr<T>>>
					{
						enum { atomic = 1 };
						static std::weak_ptr<const void> owner(const Handle& h) { return h.load(); }
						static auto lock(const Handle& h) { return h.load(); }
						static void reset(Handle& h) { h.store({}); }
					};
					template<class T> struct ops<std::atomic<std::weak_ptr<T>>>
					{
						enum { atomic = 1 };
						static std::weak_ptr<const void> owner(const Handle& h) { return h.load(); }
						static auto lock(const Handle& h) { return h.load().lock(); }
						static void reset(Handle& h) { h.store({}); }
					};
				#endif
					void set_data(const Handle* value) { data = const_cast<Handle*>(value); }
					friend struct member_info;
					Handle* data;
				};

				template<class T> struct selector<std::weak_ptr<T>>
				{
					typedef snapshot_info_type<std::weak_ptr<T>, weak_ptr_info> type;
				};
			#ifdef OPCPP_CXX20
				template<class T> struct selector<std::atomic<std::shared_ptr<T>>>
				{
					typedef snapshot_info_type<std::atomic<std::shared_ptr<T>>, atomic_shared_ptr_info> type;
				};
				template<class T> struct selector<std::atomic<std::weak_ptr<T>>>
				{
					typedef snapshot_info_type<std::atomic<std::weak_ptr<T>>, weak_ptr_info> type;
				};
			#endif

				expand guard_end
#endif // OPCPP_CXX11

#ifdef OPCPP_CXX17
				expand guard_start(OPTIONAL)

				template<typename T>
				struct optional_info_type : optional_info
				{
					typedef std::optional<T> opt_type;
					typedef typename remove_cv<T>::type basetype_noconst;

					optional_info_type()
						: optional_info(invalid_field::get_instance()), data(NULL) {}

					optional_info_type(opt_type& indata)
						: optional_info(invalid_field::get_instance()), data(&indata)
					{
						sync_inner();
					}

					optional_info_type(const data_field& f, opt_type& indata)
						: optional_info(f), data(&indata)
					{
						sync_inner();
					}

					optional_info_type(const data_field& f, const opt_type& indata)
						: optional_info(f), data(const_cast<opt_type*>(&indata))
					{
						sync_inner();
					}

					virtual size_t type_size() { return sizeof(opt_type); }
					virtual void* address() { return data; }
					virtual bool has_value() { return data && data->has_value(); }

					virtual member_info* new_copy()
					{
						return new optional_info_type<T>(*this);
					}

					virtual void reset()
					{
						if(data)
						{
							data->reset();
							this->call_set_data(inner, (basetype_noconst*)NULL);
						}
					}

					virtual bool emplace_default()
					{
						if(!data)
							return false;
						if constexpr (std::is_default_constructible<basetype_noconst>::value)
						{
							data->emplace();
							sync_inner();
							return true;
						}
						else
						{
							return false;
						}
					}

					virtual member_info* get_inner()
					{
						sync_inner();
						return &inner;
					}

				private:
					void sync_inner()
					{
						if(data && data->has_value())
							this->call_set_data(inner, const_cast<basetype_noconst*>(&(*(*data))));
						else
							this->call_set_data(inner, (basetype_noconst*)NULL);
					}

					void set_data(opt_type* newdata)
					{
						data = newdata;
						sync_inner();
					}
					void set_data(const opt_type* newdata)
					{
						data = const_cast<opt_type*>(newdata);
						sync_inner();
					}

					friend struct member_info;

					opt_type* data;
					inner_info< typename selector<basetype_noconst>::type, basetype_noconst > inner;
				};

				template<typename T>
				struct selector< std::optional<T> >
				{
					typedef optional_info_type<T> type;
				};

				template<typename T>
				struct select_member_cast< std::optional<T> >
				{
					static bool can_cast(optional_info* info)
					{
						return run_member_cast<T>::can_cast(info->get_inner());
					}

					static bool can_cast(member_info* info)
					{
						if(optional_info* o = info_cast<optional_info>(info))
							return can_cast(o);
						return false;
					}
				};

				expand guard_end

				expand guard_start(STRING_VIEW)

				struct string_view_info_type : string_view_info
				{
					string_view_info_type()
						: string_view_info(invalid_field::get_instance()), data(NULL) {}

					string_view_info_type(std::string_view& indata)
						: string_view_info(invalid_field::get_instance()), data(&indata) {}

					string_view_info_type(const data_field& f, std::string_view& indata)
						: string_view_info(f), data(&indata) {}

					string_view_info_type(const data_field& f, const std::string_view& indata)
						: string_view_info(f), data(const_cast<std::string_view*>(&indata)) {}

					virtual size_t type_size() { return sizeof(std::string_view); }
					virtual size_t char_size() { return sizeof(std::string_view::value_type); }
					virtual const void* char_data() { return data ? data->data() : NULL; }
					virtual size_t length() { return data ? data->size() : 0; }
					virtual void* address() { return data; }

					virtual void set_string(const char* ptr, size_t len)
					{
						if(data)
							*data = std::string_view(ptr, len);
					}

					std::string_view& get_string_view() { return *data; }

					virtual member_info* new_copy()
					{
						return new string_view_info_type(*this);
					}

				private:
					void set_data(std::string_view* newdata) { data = newdata; }
					void set_data(const std::string_view* newdata) { data = const_cast<std::string_view*>(newdata); }

					friend struct member_info;

					std::string_view* data;
				};

				template<>
				struct selector< std::string_view >
				{
					typedef string_view_info_type type;
				};

				template<>
				struct select_member_cast< std::string_view >
				{
					static bool can_cast(string_view_info*) { return true; }

					static bool can_cast(member_info* info)
					{
						return info_cast<string_view_info>(info) != NULL;
					}
				};

				expand guard_end
#endif // OPCPP_CXX17

#ifdef OPCPP_CXX20
				expand guard_start(SPAN)

				template<typename basetype, size_t extent>
				struct span_info_type : span_info
				{
					typedef std::span<basetype, extent> span_type;
					typedef typename remove_cv<basetype>::type elem_noconst;

					span_info_type()
						: span_info(invalid_field::get_instance(), 0), data(NULL) {}

					span_info_type(span_type& indata)
						: span_info(invalid_field::get_instance(), indata.size()), data(&indata)
					{
						if(data->size() > 0)
							this->call_set_data(inner, const_cast<elem_noconst*>(data->data()));
					}

					span_info_type(const data_field& f, span_type& indata)
						: span_info(f, indata.size()), data(&indata)
					{
						if(data->size() > 0)
							this->call_set_data(inner, const_cast<elem_noconst*>(data->data()));
					}

					span_info_type(const data_field& f, const span_type& indata)
						: span_info(f, indata.size()), data(const_cast<span_type*>(&indata))
					{
						if(data->size() > 0)
							this->call_set_data(inner, const_cast<elem_noconst*>(data->data()));
					}

					virtual member_info* new_copy()
					{
						return new span_info_type<basetype, extent>(*this);
					}

					virtual void* address() { return data; }
					virtual size_t type_size() { return sizeof(span_type); }
					virtual size_t size() { return data ? data->size() : 0; }
					virtual member_info* get_inner() { return &inner; }
					virtual void* element_data() { return data ? const_cast<void*>(static_cast<const void*>(data->data())) : NULL; }
					virtual bool is_const_elements() const { return std::is_const<basetype>::value; }
					virtual bool is_dynamic_extent() const { return extent == std::dynamic_extent; }
					virtual size_t element_alignment() const { return alignof(elem_noconst); }

					virtual bool rebind_const_view(const void* ptr, size_t count)
					{
						if constexpr (std::is_const<basetype>::value && extent == std::dynamic_extent)
						{
							if(!data)
								return false;
							if(count == 0u)
							{
								*data = span_type();
								elements = 0u;
								return true;
							}
							if(!ptr || (reinterpret_cast<size_t>(ptr) % alignof(elem_noconst)) != 0u)
								return false;
							*data = span_type(reinterpret_cast<basetype*>(ptr), count);
							elements = count;
							this->call_set_data(inner, const_cast<elem_noconst*>(data->data()));
							return true;
						}
						else
						{
							(void)ptr;
							(void)count;
							return false;
						}
					}

					virtual bool shrink_dynamic_view(size_t count)
					{
						if constexpr (extent == std::dynamic_extent)
						{
							if(!data || count > data->size())
								return false;
							*data = data->first(count);
							elements = count;
							if(count > 0u)
								this->call_set_data(inner, const_cast<elem_noconst*>(data->data()));
							return true;
						}
						else
						{
							(void)count;
							return false;
						}
					}

					virtual bool set_current(size_t newcurrent)
					{
						current = newcurrent;
						if(data && current < data->size())
						{
							this->call_set_data(inner, const_cast<elem_noconst*>(data->data() + current));
							return true;
						}
						return false;
					}

					virtual bool is_serializable()
					{
						return opcpp::metadata::is_serializable<elem_noconst>::value;
					}

				private:
					void set_data(span_type* newdata)
					{
						data = newdata;
						if(data && data->size() > 0)
							this->call_set_data(inner, const_cast<elem_noconst*>(data->data()));
					}
					void set_data(const span_type* newdata) { set_data(const_cast<span_type*>(newdata)); }

					friend struct member_info;

					span_type* data;
					typename selector<elem_noconst>::type inner;
				};

				template<typename basetype, size_t extent>
				struct selector< std::span<basetype, extent> >
				{
					typedef span_info_type<basetype, extent> type;
				};

				template<typename basetype, size_t extent>
				struct select_member_cast< std::span<basetype, extent> >
				{
					static bool can_cast(span_info* info)
					{
						return run_member_cast<typename remove_cv<basetype>::type>::can_cast(info->get_inner());
					}
					static bool can_cast(member_info* info)
					{
						if(span_info* si = info_cast<span_info>(info))
							return can_cast(si);
						return false;
					}
				};

				expand guard_end
#endif // OPCPP_CXX20

#if defined(OPCPP_CXX23) && defined(__cpp_lib_flat_set)
				expand guard_start(FLAT_SET)

				template<typename k, typename cmp, typename cont>
				struct flat_set_info_type : single_container_info< std::flat_set<k, cmp, cont>, flat_set_info >
				{
					typedef single_container_info< std::flat_set<k, cmp, cont>, flat_set_info > super;

					flat_set_info_type() {}
					flat_set_info_type(std::flat_set<k, cmp, cont>& indata)
						: super(invalid_field::get_instance(), indata) {}
					flat_set_info_type(const data_field& f, std::flat_set<k, cmp, cont>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy() { return new flat_set_info_type<k, cmp, cont>(*this); }
					virtual bool insert_default() { return false; }

					virtual bool insert_visit(visitor_base& visitor)
					{
						typedef typename remove_cv<k>::type key_noconst;
						key_noconst val;
						typename selector<key_noconst>::type keyinfo(invalid_field::get_instance(), val);
						keyinfo.visit(visitor);
						this->data->insert(val);
						return true;
					}
				};

				template<typename k, typename cmp, typename cont>
				struct selector< std::flat_set<k, cmp, cont> >
				{
					typedef flat_set_info_type<k, cmp, cont> type;
				};

				template<typename k, typename cmp, typename cont>
				struct select_member_cast< std::flat_set<k, cmp, cont> >
				{
					static bool can_cast(flat_set_info* info)
					{
						return select_member_cast<k>::can_cast(info->get_inner());
					}
					static bool can_cast(member_info* info)
					{
						if(flat_set_info* fi = info_cast<flat_set_info>(info))
							return can_cast(fi);
						return false;
					}
				};

				expand guard_end
#endif

#if defined(OPCPP_CXX23) && defined(__cpp_lib_flat_map)
				expand guard_start(FLAT_MAP)

				template<typename k, typename v, typename cmp, typename kc, typename vc>
				struct flat_map_info_type : pair_container_info< std::flat_map<k, v, cmp, kc, vc>, flat_map_info >
				{
					typedef pair_container_info< std::flat_map<k, v, cmp, kc, vc>, flat_map_info > super;

					flat_map_info_type() {}
					flat_map_info_type(std::flat_map<k, v, cmp, kc, vc>& indata)
						: super(invalid_field::get_instance(), indata) {}
					flat_map_info_type(const data_field& f, std::flat_map<k, v, cmp, kc, vc>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy() { return new flat_map_info_type<k, v, cmp, kc, vc>(*this); }
					virtual bool insert_default() { return false; }
				};

				template<typename k, typename v, typename cmp, typename kc, typename vc>
				struct selector< std::flat_map<k, v, cmp, kc, vc> >
				{
					typedef flat_map_info_type<k, v, cmp, kc, vc> type;
				};

				template<typename k, typename v, typename cmp, typename kc, typename vc>
				struct select_member_cast< std::flat_map<k, v, cmp, kc, vc> >
				{
					static bool can_cast(flat_map_info* info)
					{
						return select_member_cast<k>::can_cast(info->get_key())
							&& select_member_cast<v>::can_cast(info->get_inner());
					}
					static bool can_cast(member_info* info)
					{
						if(flat_map_info* fi = info_cast<flat_map_info>(info))
							return can_cast(fi);
						return false;
					}
				};

				expand guard_end
#endif

#if defined(OPCPP_CXX26) && defined(__cpp_lib_inplace_vector)
				expand guard_start(INPLACE_VECTOR)

				template<typename t, size_t n>
				struct inplace_vector_info_type : single_container_info< std::inplace_vector<t, n>, inplace_vector_info >
				{
					typedef single_container_info< std::inplace_vector<t, n>, inplace_vector_info > super;

					inplace_vector_info_type() {}
					inplace_vector_info_type(std::inplace_vector<t, n>& indata)
						: super(invalid_field::get_instance(), indata) {}
					inplace_vector_info_type(const data_field& f, std::inplace_vector<t, n>& indata)
						: super(f, indata) {}

					virtual member_info* new_copy() { return new inplace_vector_info_type<t, n>(*this); }
					virtual size_t capacity() { return n; }
					virtual void reserve(size_t) {}
					virtual void resize(size_t sz) { this->data->resize(sz); }
				};

				template<typename t, size_t n>
				struct selector< std::inplace_vector<t, n> >
				{
					typedef inplace_vector_info_type<t, n> type;
				};

				template<typename t, size_t n>
				struct select_member_cast< std::inplace_vector<t, n> >
				{
					static bool can_cast(inplace_vector_info* info)
					{
						return select_member_cast<t>::can_cast(info->get_inner()) && info->capacity() == n;
					}
					static bool can_cast(member_info* info)
					{
						if(inplace_vector_info* iv = info_cast<inplace_vector_info>(info))
							return can_cast(iv);
						return false;
					}
				};

				expand guard_end
#endif

			}//end of detail
		}
	}

	namespace opcpp
	{
		namespace metadata
		{

		expand guard_meta_start(VECTOR)
			template<typename type, typename a>
			struct has_default_constructor< std::vector<type,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(LIST)
			template<typename type, typename a>
			struct has_default_constructor< std::list<type,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(DEQUE)
			template<typename type, typename a>
			struct has_default_constructor< std::deque<type,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(SET)
			template<typename type, typename p, typename a>
			struct has_default_constructor< std::set<type,p,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(MULTISET)
			template<typename type, typename p, typename a>
			struct has_default_constructor< std::multiset<type,p,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(MAP)
			template<typename key, typename type, typename p, typename a>
			struct has_default_constructor< std::map<key,type,p,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(MULTIMAP)
			template<typename key, typename type, typename p, typename a>
			struct has_default_constructor< std::multimap<key,type,p,a> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		expand guard_meta_start(PAIR)
			template<typename first, typename second>
			struct has_default_constructor< std::pair<first,second> >
			{
				enum { value = true };
			};
		expand guard_meta_end

		}//end of metadata
	}//end of opcpp
};




