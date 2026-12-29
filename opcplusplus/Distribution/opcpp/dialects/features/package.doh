// Include after opc++directdialect.doh. Empty extension points leave ordinary
// Direct archive sessions unchanged when this feature is absent.
extendpoint compact_registration_includes
{
    #include <memory>
};
extendpoint direct_archive_includes
{
    #include <opcpp/package.hpp>
};
extendpoint direct_write_members
{
    std::vector<unsigned char>* package_output = nullptr;
    ::opcpp::package_detail::graph_writer* package_graph = nullptr;
};
extendpoint direct_read_members
{
    ::opcpp::package_detail::reader* package_input = nullptr;
    ::opcpp::package_detail::graph_reader* package_graph = nullptr;
};

// Construct the control block with the concrete type, even when the
// first incoming edge is a raw base pointer.
extendpoint class_type_body
{
    virtual std::shared_ptr< ::opcpp::base::class_base > package_new_shared() { return {}; }
};
extendpoint class_type_instance_body
{
    std::shared_ptr< ::opcpp::base::class_base > package_new_shared() override
    {
        return std::shared_ptr<Type>(static_cast<Type*>(this->new_instance()));
    }
};

// Registration has one reflected base. A trailing enable_shared_from_this
// mixin has no serialized fields and must stay out of the Super typedef.
override note opclass::body::super(parent_name)
{
public:
    typedef typename ::opcpp::package_detail::reflected_base<parent_name>::type Super;
}

note opstruct::membertype(data_type, native, transient) { ::opcpp::package_t<data_type, native || transient> }
note opclass::membertype(data_type, native, transient) { ::opcpp::package_t<data_type, native || transient> }

code footer
{
    #ifndef OPCPP_PACKAGE_ADAPTERS
    #define OPCPP_PACKAGE_ADAPTERS
    #include <opcpp/package_archive.hpp>
    namespace opcpp {
        namespace accessors { namespace detail {
            template<class T> struct selector< ::opcpp::package_vector<T> > {
                typedef vector_info_type<T, ::opcpp::package_detail::allocator, ::opcpp::package_vector<T>> type;
            };
        } }
        #ifdef OPCPP_DIRECT_CODECS_DOH
        namespace direct { namespace detail {
            template<class T> struct direct_traits< ::opcpp::package_vector<T>, void>
                : direct_traits<std::vector<T>, void> {
                template<bool Active>
                static OPCPP_CONSTEXPR const field_codec* get_codec() {
                    return select_codec< ::opcpp::package_vector<T>, Active>::get();
                }
            };
        } }
        #endif
        #ifdef OPCPP_JSON_ARCHIVER_DOH
        namespace json { namespace detail {
            template<class T> struct json_codec_ops< ::opcpp::package_vector<T>, void>
                : json_codec_ops<std::vector<T>, void> {};
        } }
        #endif
        namespace xml { namespace detail {
            template<class T> struct is_vector;
            template<class T> struct is_vector< ::opcpp::package_vector<T> > : std::true_type {};
        } }
    }
    #endif
}
