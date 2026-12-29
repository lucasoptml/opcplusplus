// Include after opc++directdialect.doh. Empty extension points leave ordinary
// Direct archive sessions unchanged when this feature is absent.
requires(direct);
compatibility(c++20);
description("Save and instantiate editable binary packages with attached array storage.")
implements(package);

extendpoint direct_archive_includes
{
    #if defined(OPCPP_DIRECT_DIALECT) && defined(OPCPP_DIRECT_NO_BINARY)
    #error "The editable package feature requires binary support. Remove OPCPP_DIRECT_NO_BINARY."
    #endif
    #include <opcpp/package.hpp>
};
extendpoint direct_write_members { std::vector<unsigned char>* package_output = nullptr; };
extendpoint direct_read_members { ::opcpp::package_detail::reader* package_input = nullptr; };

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
