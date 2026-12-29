//****************************************************************
// Compact openum dialect
//
// Table-driven non-polymorphic enum_type (zero vtables and zero
// per-enum switch functions). All to_string / from_string /
// to_int / from_int operations share a single table scanner.
//****************************************************************

description("Declares a reflected enumeration with conversions between names and integer values. Use openum or op enum.")
enumprefix(op) enumeration openum
{
	location heading
	{
		hidden note prototype
		{
			is not inner_type;
		}
	}

	location body
	{
		enummap definitions;
		note    constructors;
		note    storage;
		note    functions;
		enummap count;
	}

	location post
	{
		enummap globals;
	}
};

note openum::heading::prototype(enum_type,namespace_start,namespace_end)
{
	namespace_start

	struct enum_type;

	namespace_end
}

note openum::identifier()
{
	struct OPCPP_ANNOTATE("opcpp.enum.v1")
}

namespace opcpp
{
	namespace base
	{
		struct enum_base
		{
		};

		namespace detail
		{
			template<class type>
			struct enum_key
			{
				type        key;
				const char* text;
			};

			struct enum_entry
			{
				int         key;
				const char* text;
			};
		}
	}

	namespace registration
	{
		class enum_tracker;

		/// Compact table-driven non-polymorphic openum type descriptor.
		class enum_type
		{
		public:
			enum_type(
				const char*                            in_name,
				const opcpp::base::detail::enum_entry* in_entries,
				int                                    in_count,
				int                                    in_min,
				int                                    in_max,
				void*                                  in_meta_id,
				size_t                                 in_value_size
			)
				:
				type_name(in_name),
				entries(in_entries),
				entry_count(in_count),
				min_val(in_min),
				max_val(in_max),
				meta_id(in_meta_id),
				value_size(in_value_size),
				next_type(NULL)
			{
				register_class(this);
			}

			enum_type* get_next()
			{
				return next_type;
			}

			const char* get_name() const
			{
				return type_name;
			}

			int get_entry_count() const
			{
				return entry_count;
			}

			const char* get_entry_name(int index) const
			{
				return (index >= 0 && index < entry_count) ? entries[index].text : "";
			}

			int get_entry_value(int index) const
			{
				return (index >= 0 && index < entry_count) ? entries[index].key : 0;
			}

			void* get_meta_id() const
			{
				return meta_id;
			}

			size_t get_value_size() const
			{
				return value_size;
			}

			bool value_to_string(int value, std::string& s) const
			{
				for (int i = 0; i < entry_count; ++i)
				{
					if (entries[i].key == value)
					{
						s = entries[i].text ? entries[i].text : "";
						return true;
					}
				}
				return false;
			}

			bool value_from_string(const std::string& s, int& out_value) const
			{
				if (s.empty())
					return false;
				const char* cstr = s.c_str();
				for (int i = 0; i < entry_count; ++i)
				{
					if (entries[i].text && std::strcmp(entries[i].text, cstr) == 0)
					{
						out_value = entries[i].key;
						return true;
					}
				}
				return false;
			}

			bool value_to_int(int value, int& out_int) const
			{
				for (int i = 0; i < entry_count; ++i)
				{
					if (entries[i].key == value)
					{
						out_int = value;
						return true;
					}
				}
				return false;
			}

			bool value_from_int(int value, int& out_value) const
			{
				if (value < min_val || value > max_val)
					return false;
				for (int i = 0; i < entry_count; ++i)
				{
					if (entries[i].key == value)
					{
						out_value = value;
						return true;
					}
				}
				return false;
			}

			int read_raw_int(const void* ptr) const
			{
				if (!ptr)
					return 0;
				switch (value_size)
				{
					case 1: return static_cast<int>(*static_cast<const signed char*>(ptr));
					case 2: return static_cast<int>(*static_cast<const short*>(ptr));
					case 4: return *static_cast<const int*>(ptr);
					case 8: return static_cast<int>(*static_cast<const long long*>(ptr));
					default: return *static_cast<const int*>(ptr);
				}
			}

			void write_raw_int(void* ptr, int value) const
			{
				if (!ptr)
					return;
				switch (value_size)
				{
					case 1: *static_cast<signed char*>(ptr) = static_cast<signed char>(value); break;
					case 2: *static_cast<short*>(ptr)       = static_cast<short>(value);       break;
					case 4: *static_cast<int*>(ptr)         = value;                           break;
					case 8: *static_cast<long long*>(ptr)   = static_cast<long long>(value);   break;
					default: *static_cast<int*>(ptr)        = value;                           break;
				}
			}

		protected:
			void register_next(enum_type* entry)
			{
				next_type = entry;
			}

			inline void register_class(enum_type* entry);

			const char*                            type_name;
			const opcpp::base::detail::enum_entry* entries;
			int                                    entry_count;
			int                                    min_val;
			int                                    max_val;
			void*                                  meta_id;
			size_t                                 value_size;
			enum_type*                             next_type;

			friend class enum_tracker;
		};

		class OPCPP_API enum_tracker
		{
		public:
			static enum_type* get_type(const std::string& name)
			{
				if (enum_type* first_type = get_instance()->first_type)
					return get_type_utility(first_type, name);
				return NULL;
			}

			static enum_type* get_first_type()
			{
				return get_instance()->first_type;
			}

		private:
			static enum_tracker* get_instance()
			{
				static enum_tracker instance;
				return &instance;
			}

			static enum_type* get_type_utility(enum_type* current, const std::string& name)
			{
				const char* cstr = name.c_str();
				while (current)
				{
					if (current->get_name() && std::strcmp(current->get_name(), cstr) == 0)
						return current;

					current = current->get_next();
				}
				return NULL;
			}

			enum_tracker()
				:
				first_type(NULL)
			{}

			void register_class(enum_type* type)
			{
				if (!first_type)
				{
					first_type = type;
				}
				else
				{
					type->register_next(first_type);
					first_type = type;
				}
			}

			enum_type* first_type;

			friend class enum_type;
		};

		inline void enum_type::register_class(enum_type* entry)
		{
			enum_tracker::get_instance()->register_class(entry);
		}

		template<class type>
		struct get_enum_type
		{
			static enum@_type* get() { return NULL; }
		};
	}
}

note openum::parent()
{
	: public opcpp::base::enum_base
}

note openum::body::definitions::start()
{
public:
	enum type
		+{}
}
note openum::body::definitions::name(enum_name)
{
	enum_name,
}
note openum::body::definitions::value(enum_name,enum_value)
{
	enum_name = enum_value,
}
note openum::body::definitions::end()
{
	-{};
}

// count
note openum::body::count::name() {}
note openum::body::count::value() {}
note openum::body::count::end(map_count)
{
	enum { count = map_count };
}

note openum::body::constructors(enum_type)
{
public:
	enum_type() : data((type)min) {}
	enum_type(const type& e) : data(e) {}
	enum_type(const enum_type& e) : data(e.data) {}
}

note openum::body::functions(enum_type)
{
public:
	int to_int() const
	{
		return (int)data;
	}

	bool to_string(std::string& s) const
	{
		return const_cast<enum_type*>(this)->get_type().value_to_string((int)data, s);
	}

	std::string get_string() const
	{
		std::string s;
		to_string(s);
		return s;
	}

	int get_int() const
	{
		int i = 0;
		to_int(i);
		return i;
	}

	bool from_string(const std::string& s)
	{
		int v = 0;
		if (get_type().value_from_string(s, v))
		{
			data = (type)v;
			return true;
		}
		return false;
	}

	bool to_int(int& i) const
	{
		return const_cast<enum_type*>(this)->get_type().value_to_int((int)data, i);
	}

	bool from_int(const int& i)
	{
		int v = 0;
		if (get_type().value_from_int(i, v))
		{
			data = (type)v;
			return true;
		}
		return false;
	}

	bool operator==(const enum_type& other) const { return data == other.data; }
	bool operator!=(const enum_type& other) const { return data != other.data; }
	bool operator < (const enum_type& other) const { return data < other.data; }
	bool operator > (const enum_type& other) const { return data > other.data; }
	bool operator <= (const enum_type& other) const { return data <= other.data; }
	bool operator >= (const enum_type& other) const { return data >= other.data; }

	int key_count() const
	{
		return total_key_count;
	}

	const char* key_string(int index) const
	{
		return const_cast<enum_type*>(this)->get_type().get_entry_name(index);
	}

	type key_value(int index) const
	{
		return (type)const_cast<enum_type*>(this)->get_type().get_entry_value(index);
	}
}

enumeration openum
{
	location body
	{
		enummap keycount;
	}
};

note openum::body::keycount::name() {}
note openum::body::keycount::value() {}
note openum::body::keycount::end(map_count)
{
public:
	enum { total_key_count = map_count };
}

note openum::body::storage()
{
public:
	const type& get_data() const
	{
		return data;
	}

private:
	type data;
}

note openum::post::globals::start() {}
note openum::post::globals::name(enum_type,enum_name)
{
	const static enum_type::type enum_name = enum_type::enum_name;
}
note openum::post::globals::value(enum_type,enum_name)
{
	const static enum_type::type enum_name = enum_type::enum_name;
}
note openum::post::globals::end() {}

//
// openum metadata
//

namespace opcpp
{
	namespace metadata
	{
		template<class type>
		struct is_openum
		{
			enum { value = false };
		};
	}
}

enumeration openum
{
	location footer
	{
		note metadata;
	}
}

note openum::footer::metadata(enum_type,scope)
{
	namespace opcpp
	{
		namespace metadata
		{
			template<>
			struct is_openum< scope::enum_type >
			{
				enum { value = true };
			};

			template<>
			struct is_openum< scope::enum_type::type >
			{
				enum { value = true };
			};
		}
	}
}

enumeration openum
{
	location body
	{
		enummap min;
		enummap minend;
		enummap max;
		enummap maxend;
	}
}

namespace opcpp
{
	namespace metafunction
	{
		template<int A, int B, bool bUseA = false>
		struct min
		{
			enum { RET = A < B ? A : B };
		};

		template<int A, int B>
		struct min<A,B,true>
		{
			enum { RET = A };
		};

		template<int A, int B, bool bUseA = false>
		struct max
		{
			enum { RET = A > B ? A : B };
		};

		template<int A, int B>
		struct max<A,B,true>
		{
			enum { RET = A };
		};
	}
}

note openum::body::min::start()
{
public:
	enum min_type
	+{}
		min = (type)
}
note openum::body::min::name(enum_name)
{
	opcpp::metafunction::min<(int)enum_name,
}
note openum::body::min::value(enum_name)
{
	opcpp::metafunction::min<(int)enum_name,
}
note openum::body::min::end()
{
	0,false
}

note openum::body::minend::start() {}
note openum::body::minend::name() { >::RET }
note openum::body::minend::value() { >::RET }
note openum::body::minend::end(enum_type)
{
	-{};

	enum_type(const min_type& m) : data((type)m) {}
}

note openum::body::max::start()
{
public:
	enum max_type
	+{}
		max =
}
note openum::body::max::name(enum_name)
{
	opcpp::metafunction::max<(int)enum_name,
}
note openum::body::max::value(enum_name)
{
	opcpp::metafunction::max<(int)enum_name,
}
note openum::body::max::end()
{
	0,false
}

note openum::body::maxend::start() {}
note openum::body::maxend::name() { >::RET }
note openum::body::maxend::value() { >::RET }
note openum::body::maxend::end(enum_type)
{
	-{};

	enum_type(const max_type& m) : data((type)m) {}
}

//==========================================
// Generate an openum id
//==========================================

namespace opcpp
{
	namespace metadata
	{
		template<class type>
		struct id
		{
			static void* get_id()
			{
				return NULL;
			}
		};
	}
}

enumeration openum
{
	location footer
	{
		note staticid
		{
			is not inner_type;
		}
	}

	location source
	{
		note staticid
		{
			is not inner_type;
		}
	}
};

note openum::footer::staticid(scope,enum_type)
{
	namespace opcpp
	{
		namespace metadata
		{
			template<>
			struct OPCPP_API id< scope::enum_type >
			{
				static void* get_id()
				{
					return &static_id;
				}

			private:
				static bool static_id;
			};

			template<>
			struct id< scope::enum_type::type >
			{
				static void* get_id()
				{
					return id< scope::enum_type >::get_id();
				}
			};
		}
	}
}

note openum::source::staticid(scope,enum_type)
{
	bool opcpp::metadata::id< scope::enum_type >::static_id = true;
}

enumeration openum
{
	location footer
	{
		note has_default_constructor;
	}
};

note openum::footer::has_default_constructor(scope,enum_type)
{
	namespace opcpp
	{
		namespace metadata
		{
			template<>
			struct has_default_constructor< scope::enum_type >
			{
				enum { value = true };
			};
		}
	}
}

//
// Compact Registration Implementation (table in .rdata + non-polymorphic enum_type)
//

enumeration openum
{
	location footer
	{
		note get_type;
	}

	location body
	{
		note get_type;
	}

	location source
	{
		note get_type;
	}

	location sourceheading
	{
		enummap entries;
		note registration;
	}
};

note openum::footer::get_type(scope,enum_type)
{
	namespace opcpp
	{
		namespace registration
		{
			template<>
			struct OPCPP_API get_enum_type< scope::enum_type >
			{
				static enum@_type* get();
			};

			template<>
			struct get_enum_type< scope::enum_type::type >
			{
				static enum@_type* get()
				{
					return get_enum_type< scope::enum_type >::get();
				}
			};
		}
	}
}

note openum::body::get_type()
{
public:
	[[opcpp::generated]] opcpp::registration::enum_type& get_type();
}

note openum::source::get_type(alt_scope,scope,enum_type)
{
	opcpp::registration::enum@_type& scope::enum_type::get_type()
	{
		return *opcpp::registration::get_enum_type<enum_type>::get();
	}
}

note openum::sourceheading::entries::start(alt_namespace_start,enum_type)
{
	namespace opcpp
	+{}
	namespace registration
	+{}
	alt_namespace_start
	namespace _@enum_type
	+{}
	static const ::opcpp::base::detail::enum_entry entries[] =
	+{}
}

note openum::sourceheading::entries::name(scope,enum_type,enum_name)
{
		{ (int)scope::enum_type::enum_name, OPCPP_COMPACT_ENUM_NAME(``enum_name``) },
}

note openum::sourceheading::entries::value(scope,enum_type,enum_name)
{
		{ (int)scope::enum_type::enum_name, OPCPP_COMPACT_ENUM_NAME(``enum_name``) },
}

note openum::sourceheading::entries::end(alt_namespace_end)
{
	-{};
	-{}
	alt_namespace_end
	-{}
	-{}
}

note openum::sourceheading::registration(alt_scope,scope,enum_type,alt_namespace_start,alt_namespace_end)
{
	namespace opcpp
	{
		namespace registration
		{
			alt_namespace_start

			namespace _@enum_type
			{
				[[opcpp::generated, opcpp::reflection_for(scope::enum_type)]] static ::opcpp::registration::enum@_type instance(
					OPCPP_COMPACT_TYPE_NAME(``enum_type``),
					entries,
					scope::enum_type::total_key_count,
					(int)scope::enum_type::min,
					(int)scope::enum_type::max,
					::opcpp::metadata::id< scope::enum_type >::get_id(),
					sizeof(scope::enum_type)
				);
			}

			alt_namespace_end

			enum@_type* get_enum_type< scope::enum_type >::get()
			{
				return &opcpp::registration alt_scope::_@enum_type::instance;
			}
		}
	}
}
