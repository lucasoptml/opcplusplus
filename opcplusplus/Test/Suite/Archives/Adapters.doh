// Deliberately store the reflected payload behind another field.
code heading
{
    namespace sample
    {
        struct Label { int scratch = 10; std::string text; };
        struct IDs { int scratch = 11; std::vector<int> values; };
    }
}
code footer
{
    namespace opcpp { namespace accessors { namespace detail {
        struct label_info : string_info {
            label_info() = default;
            label_info(const data_field& f, sample::Label& value) : string_info(f, value.text) {}
            void set_data(sample::Label* value) { data = &value->text; }
        };
        template<> struct selector<sample::Label> { using type = label_info; };

        struct ids_info : vector_info_type<int,std::allocator<int>> {
            using base = vector_info_type<int,std::allocator<int>>;
            ids_info() = default;
            ids_info(const data_field& f, sample::IDs& value) : base(f,value.values) {}
            void set_data(sample::IDs* value) { data = &value->values; }
        };
        template<> struct selector<sample::IDs> { using type = ids_info; };
    } } }
}
