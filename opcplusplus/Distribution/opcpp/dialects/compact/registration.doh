//****************************************************************
// Compact registration dialect
//
// Data-driven type_base / class_type / struct_type that implement
// get_name, get_field_count, get_field(size_t), get_field(const char*),
// visit, new_instance, and is_serializable ONCE in the base classes.
// Provides O(1)-by-ID flat array lookup in class_tracker and
// FNV-1a hashed field/type lookup with zero heap allocations.
//****************************************************************

// extension for class_type
extension class_type_body;

// extension for struct_type
extension struct_type_body;

verbatim code heading
{
#ifndef OPCPP_NEW
#define OPCPP_NEW(typ) new typ()
#endif

};

namespace opcpp
{
	namespace direct
	{
		struct field_desc;
		struct type_desc;
	}

	namespace registration
	{
		using opcpp::metadata::has_default_constructor;
		using opcpp::metafunction::IF;

		namespace detail
		{
			//cannot create a default instance, returns NULL
			template<class type>
			struct no_instance
			{
				static type* create()
				{
					return NULL;
				}
			};

			//creates a new default instance using the default constructor
			template<class type>
			struct create_instance
			{
				static type* create()
				{
					return OPCPP_NEW(type);
				}
			};

			template<class t>
			struct new_instance
			{
				typedef typename
					IF<
					has_default_constructor<t>::value,
					create_instance<t>,
					no_instance<t>
					>::RET
					type;
			};

			// Thunk selector: avoids instantiating a thunk for non-constructible types
			template<class T, class BasePtr, bool CanCreate>
			struct select_create_thunk
			{
				static BasePtr (*get())()
				{
					return NULL;
				}
			};

			template<class T, class BasePtr>
			struct select_create_thunk<T, BasePtr, true>
			{
				static BasePtr thunk()
				{
					return new_instance<T>::type::create();
				}

				static BasePtr (*get())()
				{
					return &thunk;
				}
			};

			struct compact_type_tag {};
		}

		using detail::new_instance;

		class class_tracker;
		class struct_tracker;

		/// Base class for opC++ types (opclass, opstruct).
		class type_base
		{
		public:
			virtual const char* get_name()
			{
				return type_name;
			}

			virtual data_field* get_field(size_t index) = NULL;
			virtual data_field* get_field(const char* name) = NULL;

			virtual size_t get_field_count()
			{
				return total_fields;
			}

			unsigned int get_name_hash() const
			{
				return name_hash;
			}

			data_field* get_local_fields() const
			{
				return local_fields;
			}

			size_t get_local_field_count() const
			{
				return local_field_count;
			}

			size_t get_parent_field_count() const
			{
				return parent_field_count;
			}

			ptrdiff_t get_base_offset() const
			{
				return base_offset;
			}

			size_t get_size() const
			{
				return type_size;
			}

		#ifdef OPCPP_DIRECT_DIALECT
			const opcpp::direct::type_desc* get_direct_desc() const
			{
				return direct_desc;
			}
		#endif

			bool is_pod() const
			{
				return pod_flag;
			}

		protected:
			type_base()
				:
				type_name(""),
				local_fields(NULL),
			#ifdef OPCPP_DIRECT_DIALECT
				direct_desc(NULL),
			#endif
				local_field_count(0),
				parent_field_count(0),
				total_fields(0)
			{
				type_size = 0;
				base_offset = 0;
				name_hash = 0;
				serializable_flag = false;
				pod_flag = false;
			}

			type_base(
				const char* in_name,
				data_field* in_fields,
				size_t      in_local_count,
				size_t      in_parent_count,
				size_t      in_total_count,
				size_t      in_size,
				ptrdiff_t   in_base_offset,
				bool        in_serializable,
				bool        in_pod = false
			)
				:
				type_name(in_name),
				local_fields(in_fields),
			#ifdef OPCPP_DIRECT_DIALECT
				direct_desc(NULL),
			#endif
				local_field_count(static_cast<count_type>(in_local_count)),
				parent_field_count(static_cast<count_type>(in_parent_count)),
				total_fields(static_cast<count_type>(in_total_count))
			{
				type_size = static_cast<size_type>(in_size);
				base_offset = in_base_offset;
				name_hash = opcpp::fields::detail::fnv1a_hash(in_name);
				serializable_flag = in_serializable;
				pod_flag = in_pod;
			}

			void visit_local_fields(void* object, visitor_base& visitor) const
			{
				if (!local_field_count)
					return;

				char* owner = static_cast<char*>(object) - base_offset;
				const data_field* end = local_fields + local_field_count;
				for (const data_field* field = local_fields; field != end; ++field)
					field->visit_direct(owner, visitor);
			}

			data_field* find_local_field(const char* name, unsigned int hash) const
			{
				for (size_t i = 0; i < local_field_count; ++i)
				{
					data_field& f = local_fields[i];
					if (f.get_name_hash() == hash)
					{
						const char* fn = f.member_name();
						if (fn && std::strcmp(fn, name) == 0)
							return &f;
					}
				}
				return NULL;
			}

			const char*  type_name;
			data_field*  local_fields;
		#ifdef OPCPP_DIRECT_DIALECT
			const opcpp::direct::type_desc* direct_desc;
		#endif
		#ifdef OPCPP_SMALL_METADATA
			// The generated registration checks the limits before narrowing.
			// Three counts and both flags share eight bytes.
			typedef std::uint16_t count_type;
			typedef std::uint32_t size_type;
			count_type   local_field_count;
			count_type   parent_field_count;
			count_type   total_fields;
			bool         serializable_flag;
			bool         pod_flag;
			unsigned int name_hash;
			size_type    type_size;
			ptrdiff_t    base_offset;
		#else
			typedef size_t count_type;
			typedef size_t size_type;
			size_t       local_field_count;
			size_t       parent_field_count;
			size_t       total_fields;
			size_t       type_size;
			ptrdiff_t    base_offset;
			unsigned int name_hash;
			bool         serializable_flag;
			bool         pod_flag;
		#endif
		};

		/// Base class for opC++ opclass types.
		class class_type : public type_base
		{
		public:
			typedef class_base* (*create_fn_type)();

			class_type* get_next()
			{
				return next_type;
			}

			class_type* get_child()
			{
				return child_type;
			}

			class_type* get_parent()
			{
				return parent_type;
			}

			virtual data_field* get_field(size_t index)
			{
				class_type* cur = this;
				while (cur)
				{
					if (index >= cur->parent_field_count)
					{
						if (index < cur->total_fields)
							return &cur->local_fields[index - cur->parent_field_count];
						return NULL;
					}
					cur = cur->parent_type;
				}
				return NULL;
			}

			virtual data_field* get_field(const char* name)
			{
				if (!name)
					return NULL;
				unsigned int hash = opcpp::fields::detail::fnv1a_hash(name);
				class_type* cur = this;
				while (cur)
				{
					if (data_field* f = cur->find_local_field(name, hash))
						return f;
					cur = cur->parent_type;
				}
				return NULL;
			}

			virtual class_base* new_instance()
			{
				return create_fn ? (*create_fn)() : NULL;
			}

			virtual bool is_serializable()
			{
				return serializable_flag;
			}

			size_t get_size()
			{
				return type_size;
			}

			void visit_hierarchy(class_base* object, visitor_base& visitor) const
			{
				if (parent_type)
					parent_type->visit_hierarchy(object, visitor);

				visit_local_fields(object, visitor);
			}

			virtual bool visit(class_base* object, visitor_base& visitor)
			{
				if (!object)
					return false;
				if (!contains_id(opcpp::casting::detail::cast_accessor::get_id(object)))
					return false;
				visit_hierarchy(object, visitor);
				return true;
			}

		protected:
			// Legacy default constructor (used by custom categories such as opcomponent)
			class_type()
				:
				type_base(),
				create_fn(NULL)
			{
				start_id = -1;
				id_range = 0;
			}

			// Compact constructor: preserves child_type in case a derived class
			// static-initialized and registered under this parent before this ctor ran.
			class_type(
				detail::compact_type_tag,
				const char*    in_name,
				data_field*    in_fields,
				size_t         in_local_count,
				size_t         in_parent_count,
				size_t         in_total_count,
				size_t         in_size,
				ptrdiff_t      in_base_offset,
				bool           in_serializable,
				create_fn_type in_create_fn,
				bool           in_pod = false
			)
				:
				type_base(in_name, in_fields, in_local_count, in_parent_count, in_total_count, in_size, in_base_offset, in_serializable, in_pod),
				create_fn(in_create_fn),
				start_id(-1),
				id_range(0)
			{}

			void initialize()
			{
				start_id = -1;
				id_range = 0;
			}

			void register_next(class_type* entry)
			{
				if (next_type)
					entry->next_type = next_type;
				next_type = entry;
			}

			void register_child(class_type* entry)
			{
				if (!child_type)
					child_type = entry;
				else
				{
					// insertion sort by name
					class_type* prev = 0;
					class_type* current = child_type;
					const char* entry_name = entry->get_name();

					while (current && current->get_name() && entry_name && std::strcmp(current->get_name(), entry_name) < 0)
					{
						prev = current;
						current = current->next_type;
					}

					if (!prev)
					{
						entry->register_next(child_type);
						child_type = entry;
					}
					else
						prev->register_next(entry);
				}
			}

			void register_parent(class_type* parent, class_type* entry)
			{
				parent->register_child(entry);
			}

			inline void register_class(class_type* entry);

			OPCPP_COLD void register_with_parent(class_type* in_parent)
			{
				parent_type = in_parent;
				if (parent_type)
					register_parent(parent_type, this);
				class_type::register_class(this);
			}

			class_type*    next_type;
			class_type*    child_type;
			class_type*    parent_type;
			create_fn_type create_fn;

			friend class class_tracker;

		public:
			int get_id() const
			{
				return start_id;
			}

			int get_id_range() const
			{
				return id_range;
			}

			bool contains_id(int id) const
			{
				return (unsigned int)(id - start_id) <= (unsigned int)(id_range);
			}

			bool is_child_of(const class_type& type) const
			{
				return type.contains_id(get_id());
			}

		private:
			void set_id(int id)
			{
				start_id = id;
			}

			void set_id_range(int id)
			{
				id_range = id;
			}

			int start_id;
			int id_range;

		public:
			extensionpoint class_type_body;
		};

		/// Base class for opC++ opstruct types.
		class struct_type : public type_base
		{
		public:
			typedef struct_base* (*create_fn_type)();

			struct_type* get_next()
			{
				return next_type;
			}

			struct_type* get_child()
			{
				return child_type;
			}

			struct_type* get_parent()
			{
				return parent_type;
			}

			virtual data_field* get_field(size_t index)
			{
				struct_type* cur = this;
				while (cur)
				{
					if (index >= cur->parent_field_count)
					{
						if (index < cur->total_fields)
							return &cur->local_fields[index - cur->parent_field_count];
						return NULL;
					}
					cur = cur->parent_type;
				}
				return NULL;
			}

			virtual data_field* get_field(const char* name)
			{
				if (!name)
					return NULL;
				unsigned int hash = opcpp::fields::detail::fnv1a_hash(name);
				struct_type* cur = this;
				while (cur)
				{
					if (data_field* f = cur->find_local_field(name, hash))
						return f;
					cur = cur->parent_type;
				}
				return NULL;
			}

			virtual struct_base* new_instance()
			{
				return create_fn ? (*create_fn)() : NULL;
			}

			virtual bool is_serializable()
			{
				return serializable_flag;
			}

			void* get_meta_id() const
			{
				return meta_id;
			}

			void visit_instance(struct_base* object, visitor_base& visitor) const
			{
				if (parent_type)
					parent_type->visit_instance(object, visitor);

				visit_local_fields(object, visitor);
			}

		protected:
			struct_type()
				:
				type_base(),
				create_fn(NULL),
				meta_id(NULL),
				start_id(-1),
				id_range(0)
			{}

			struct_type(
				detail::compact_type_tag,
				const char*    in_name,
				data_field*    in_fields,
				size_t         in_local_count,
				size_t         in_parent_count,
				size_t         in_total_count,
				size_t         in_size,
				ptrdiff_t      in_base_offset,
				bool           in_serializable,
				create_fn_type in_create_fn,
				void*          in_meta_id,
				bool           in_pod = false
			)
				:
				type_base(in_name, in_fields, in_local_count, in_parent_count, in_total_count, in_size, in_base_offset, in_serializable, in_pod),
				create_fn(in_create_fn),
				meta_id(in_meta_id),
				start_id(-1),
				id_range(0)
			{}

			void initialize()
			{
				start_id = -1;
				id_range = 0;
			}

			void register_next(struct_type* entry)
			{
				if (next_type)
					entry->next_type = next_type;
				next_type = entry;
			}

			void register_child(struct_type* entry)
			{
				if (!child_type)
					child_type = entry;
				else
				{
					entry->register_next(child_type);
					child_type = entry;
				}
			}

			void register_parent(struct_type* parent, struct_type* entry)
			{
				parent->register_child(entry);
			}

			inline void register_class(struct_type* entry);

			OPCPP_COLD void register_with_parent(struct_type* in_parent)
			{
				parent_type = in_parent;
				if (parent_type)
					register_parent(parent_type, this);
				struct_type::register_class(this);
			}

			struct_type*   next_type;
			struct_type*   child_type;
			struct_type*   parent_type;
			create_fn_type create_fn;
			void*          meta_id;

			friend class struct_tracker;

		public:
			int get_id() const
			{
				return start_id;
			}

			int get_id_range() const
			{
				return id_range;
			}

			bool contains_id(int id) const
			{
				return (unsigned int)(id - start_id) <= (unsigned int)(id_range);
			}

			bool is_child_of(const struct_type& type) const
			{
				return type.contains_id(get_id());
			}

		private:
			void set_id(int id)
			{
				start_id = id;
			}

			void set_id_range(int id)
			{
				id_range = id;
			}

			int start_id;
			int id_range;

		public:
			extensionpoint struct_type_body;
		};

		/// Singleton for external opclass type access with O(1)-by-ID flat array.
		class OPCPP_API class_tracker
		{
		public:
			static void initialize()
			{
				class_tracker* tracker = get_instance();
				tracker->generate_ids();
			}

			static class_type* get_type(const std::string& name)
			{
				class_tracker* tracker = get_instance();
				if (!tracker->types_by_id.empty())
				{
					const char* cstr = name.c_str();
					unsigned int hash = opcpp::fields::detail::fnv1a_hash(cstr);
					const size_t count = tracker->types_by_id.size();
					class_type* const* items = &tracker->types_by_id[0];
					for (size_t i = 0; i < count; ++i)
					{
						class_type* t = items[i];
						if (t->get_name_hash() == hash)
						{
							const char* tn = t->get_name();
							if (tn && std::strcmp(tn, cstr) == 0)
								return t;
						}
					}
					return NULL;
				}
				if (class_type* first_type = tracker->first_type)
					return get_type_utility(first_type, name);
				return NULL;
			}

			static class_type* get_type(int id)
			{
				class_tracker* tracker = get_instance();
				if (!tracker->types_by_id.empty())
				{
					if (id >= 0 && static_cast<size_t>(id) < tracker->types_by_id.size())
						return tracker->types_by_id[static_cast<size_t>(id)];
					return NULL;
				}
				if (class_type* first_type = tracker->first_type)
					return get_type_utility(first_type, id);
				return NULL;
			}

			static class_type* get_first_type()
			{
				return get_instance()->first_type;
			}

		private:
			static class_tracker* get_instance()
			{
				static class_tracker instance;
				return &instance;
			}

			static class_type* get_type_utility(class_type* current, const std::string& name)
			{
				while (current)
				{
					if (current->get_name() == name)
						return current;

					class_type* result = get_type_utility(current->get_child(), name);
					if (result)
						return result;

					current = current->get_next();
				}
				return NULL;
			}

			static class_type* get_type_utility(class_type* current, int id)
			{
				while (current)
				{
					if (current->contains_id(id))
					{
						if (current->get_id() == id)
							return current;

						class_type* result = get_type_utility(current->get_child(), id);
						if (result)
							return result;
					}

					current = current->get_next();
				}
				return NULL;
			}

			class_tracker()
				:
				first_type(NULL),
				binitialized(false)
			{}

			OPCPP_COLD void register_class(class_type* entry)
			{
				if (entry->get_parent())
					return;

				if (!first_type)
				{
					first_type = entry;
				}
				else
				{
					class_type* prev = 0;
					class_type* current = first_type;
					const char* entry_name = entry->get_name();

					while (current && current->get_name() && entry_name && std::strcmp(current->get_name(), entry_name) < 0)
					{
						prev = current;
						current = current->next_type;
					}

					if (!prev)
					{
						entry->register_next(current);
						first_type = entry;
					}
					else
						prev->register_next(entry);
				}
			}

			OPCPP_COLD void generate_ids()
			{
				types_by_id.clear();
				int id = 0;
				generate_ids(first_type, id);
				binitialized = true;
			}

			OPCPP_COLD void generate_ids(class_type* type, int& id)
			{
				class_type* current = type;

				while (current)
				{
					int start_id = id;
					current->set_id(start_id);
					types_by_id.push_back(current);
					id++;

					if (class_type* child = current->get_child())
						generate_ids(child, id);

					current->set_id_range(id - 1 - start_id);

					current = current->get_next();
				}
			}

			class_type*              first_type;
			bool                     binitialized;
			std::vector<class_type*> types_by_id;

			friend class class_type;
		};

		inline void class_type::register_class(class_type* entry)
		{
			class_tracker::get_instance()->register_class(entry);
		}

		/// Singleton for external opstruct type access with flat contiguous lookup.
		class OPCPP_API struct_tracker
		{
		public:
			static void initialize()
			{
				struct_tracker* tracker = get_instance();
				tracker->generate_ids();
			}

			static struct_type* get_type(const std::string& name)
			{
				struct_tracker* tracker = get_instance();
				if (!tracker->types_by_id.empty())
				{
					const char* cstr = name.c_str();
					unsigned int hash = opcpp::fields::detail::fnv1a_hash(cstr);
					const size_t count = tracker->types_by_id.size();
					struct_type* const* items = &tracker->types_by_id[0];
					for (size_t i = 0; i < count; ++i)
					{
						struct_type* t = items[i];
						if (t->get_name_hash() == hash)
						{
							const char* tn = t->get_name();
							if (tn && std::strcmp(tn, cstr) == 0)
								return t;
						}
					}
					return NULL;
				}
				if (struct_type* first_type = tracker->first_type)
					return get_type_utility(first_type, name);
				return NULL;
			}

			static struct_type* get_first_type()
			{
				return get_instance()->first_type;
			}

		private:
			OPCPP_COLD void generate_ids()
			{
				types_by_id.clear();
				int id = 0;
				generate_ids(first_type, id);
				binitialized = true;
			}

			OPCPP_COLD void generate_ids(struct_type* type, int& id)
			{
				struct_type* current = type;

				while (current)
				{
					int start_id = id;
					current->set_id(start_id);
					types_by_id.push_back(current);
					id++;

					if (struct_type* child = current->get_child())
						generate_ids(child, id);

					current->set_id_range(id - 1 - start_id);

					current = current->get_next();
				}
			}

			static struct_tracker* get_instance()
			{
				static struct_tracker instance;
				return &instance;
			}

			static struct_type* get_type_utility(struct_type* current, const std::string& name)
			{
				while (current)
				{
					if (current->get_name() == name)
						return current;

					struct_type* result = get_type_utility(current->get_child(), name);
					if (result)
						return result;

					current = current->get_next();
				}
				return NULL;
			}

			struct_tracker()
				:
				first_type(NULL),
				binitialized(false)
			{}

			OPCPP_COLD void register_class(struct_type* entry)
			{
				if (entry->get_parent())
					return;

				if (!first_type)
				{
					first_type = entry;
				}
				else
				{
					entry->register_next(first_type);
					first_type = entry;
				}
			}

			struct_type*              first_type;
			bool                      binitialized;
			std::vector<struct_type*> types_by_id;

			friend class struct_type;
		};

		inline void struct_type::register_class(struct_type* entry)
		{
			struct_tracker::get_instance()->register_class(entry);
		}

		namespace detail
		{
			struct initialize_ids
			{
				OPCPP_COLD initialize_ids()
				{
					class_tracker::initialize();
					struct_tracker::initialize();
				}
			};
		}
	}

	namespace fields
	{
		inline bool data_field::visit(class_base* object, visitor_base& visitor)
		{
			if (!is_compact)
				return (*visit_object_function)(object, visitor);

			if (!is_class_owner || !object || !owner_type)
				return false;

			const opcpp::registration::class_type* owner = static_cast<const opcpp::registration::class_type*>(owner_type);
			if (!owner->contains_id(opcpp::casting::detail::cast_accessor::get_id(object)))
				return false;

			char* subobj = reinterpret_cast<char*>(object) - owner->get_base_offset();
			visit_direct(subobj, visitor);
			return true;
		}

		inline bool data_field::visit(const boxed_struct& boxed, visitor_base& visitor)
		{
			if (!is_compact)
				return (*visit_struct_function)(boxed, visitor);

			if (is_class_owner || !boxed.get_type() || !boxed.get_object() || !owner_type)
				return false;

			const opcpp::registration::struct_type* owner = static_cast<const opcpp::registration::struct_type*>(owner_type);
			if (!boxed.get_type()->is_child_of(*owner))
				return false;

			char* subobj = reinterpret_cast<char*>(boxed.get_object()) - owner->get_base_offset();
			visit_direct(subobj, visitor);
			return true;
		}
	}
}

//initialize the id's for this glob
code sourcefooter
{
	namespace opcpp
	{
		namespace registration
		{
			namespace detail
			{
				initialize_ids initids;
			}
		}
	}
};

opmacro add_registration(category_name,registration_type,type_base,get_registration_type)
{
	category category_name
	{
		location body
		{
			note getclass;
		}

		location source
		{
			note getclass;
			note register;
		}
	};

	note category_name::body::getclass(scope,class_name)
	{
	public:
		[[opcpp::generated]] opcpp::registration::registration_type& get_type();
	}

	note category_name::source::getclass(alt_scope,scope,alt_class_name,class_name)
	{
		opcpp::registration::registration_type& scope::class_name::get_type()
		{
			return *opcpp::registration alt_scope::alt_class_name::type::get_instance();
		}
	}

	// Single static instance definition (all virtual methods are shared in class_type/struct_type)
	note category_name::source::register(alt_namespace_start,alt_namespace_end,scope,class_name,alt_class_name)
	{
		namespace opcpp
		{
			namespace registration
			{
				alt_namespace_start

				namespace alt_class_name
				{
					type type::instance;
				}

				alt_namespace_end
			}
		}
	}

	//registration prototype - needed for inner types
	category category_name
	{
		location heading
		{
			note registrationtype
			{
				is inner_type;
			}
		}
	}

	note category_name::heading::registrationtype(alt_namespace_start,alt_namespace_end,alt_class_name)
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
			}
		}
	}

	// Empty datamap/note slots preserved so custom categories (e.g. opcomponent)
	// can override them cleanly without dialect errors.
	category category_name
	{
		location source
		{
			datamap static_get_field
			{
				is not native;
			}

			datamap static_visit
			{
				is not native;
			}

			note get_field_name;
		}
	};

	note category_name::source::static_get_field::start() {}
	note category_name::source::static_get_field::mapping() {}
	note category_name::source::static_get_field::end() {}

	note category_name::source::static_visit::start() {}
	note category_name::source::static_visit::mapping() {}
	note category_name::source::static_visit::end() {}

	note category_name::source::get_field_name() {}

	//does the type have default construction available
	category category_name
	{
		location footer
		{
			note has_default_constructor
			{
				is category_has_simple_constructor
				or not category_has_constructor;
			}
		}
	};

	note category_name::footer::has_default_constructor(scope,class_name)
	{
		namespace opcpp
		{
			namespace metadata
			{
				template<>
				struct has_default_constructor< scope::class_name >
				{
					enum { value = true };
				};
			}
		}
	}
};
