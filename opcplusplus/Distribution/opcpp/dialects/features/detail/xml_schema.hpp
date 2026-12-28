// Included in the generated header by features/fast_xml.doh.
// A document binds to a schema, independently of the legacy archive's wire format.
#include <charconv>
#include <cstdint>
#include <cmath>
#include <cstring>
#include <optional>
#include <stdexcept>
#include <string_view>
#include <type_traits>
#include <unordered_map>
#include <vector>

namespace opcpp { namespace xml {
enum class number_mode { fast, standard };
namespace detail {
using Element = ::tinyxml2::XMLElement;
using Text = std::string_view;
enum class role { attr, child, body, list, order };
template<class T> struct schema;
template<class Tag> struct binding { static constexpr role kind = role::child; };
template<class Tag> struct alias { static constexpr const char* name = nullptr; };
template<class Tag> struct length {
    template<class T> static size_t get(const T&) { return Text::npos; }
};
template<class Tag> constexpr role kind(Text name) {
    return name == "xml_text" && binding<Tag>::kind == role::child ? role::body : binding<Tag>::kind;
}
template<class T> struct is_vector : std::false_type {};
template<class T, class A> struct is_vector<std::vector<T,A>> : std::true_type {};
template<class T> struct is_optional : std::false_type {};
template<class T> struct is_optional<std::optional<T>> : std::true_type {};
template<class T> constexpr bool scalar = std::is_arithmetic_v<T> || std::is_same_v<T, std::string>;

[[noreturn]] inline void invalid(const char* name, const char* why) {
    throw std::runtime_error(std::string("XML field '") + name + "' " + why);
}
inline bool space(char c) { return c == ' ' || c == '\n' || c == '\r' || c == '\t'; }
inline void check_size(size_t expected, size_t actual, const char* name) {
    if (expected != Text::npos && expected != actual) invalid(name, "has an inconsistent count");
}

// A single text node (the common path for large arrays) needs no scratch copy.
// Concatenate text split by comments or CDATA. Nested tags are invalid here.
inline Text text(const Element& e, std::string& scratch) {
    Text result;
    for (auto* n = e.FirstChild(); n; n = n->NextSibling()) {
        if (n->ToElement()) invalid(e.Name(), "contains unexpected elements");
        if (!n->ToText()) continue;
        if (result.empty()) result = n->Value();
        else {
            if (scratch.empty()) scratch.assign(result);
            scratch += n->Value();
            result = scratch;
        }
    }
    return result;
}

template<class T> inline T number(const char*& p, const char* end, const char* name) {
    if (p != end && *p == '+') {
        ++p;
        if (p == end || *p == '-') invalid(name, "has a malformed sign");
    }
    T x{};
    const auto r = std::from_chars(p, end, x);
    if (r.ec != std::errc{} || (r.ptr != end && !space(*r.ptr)))
        invalid(name, "has an invalid or out-of-range number");
    if constexpr (std::is_floating_point_v<T>)
        if (!std::isfinite(x)) invalid(name, "has a non-finite number");
    p = r.ptr;
    return x;
}

// A short decimal with <= 9 digits fits a signed 32-bit accumulator.
// Divide only when both operands are exactly representable in binary32.
// Exponents, longer tokens, overflow and unusual syntax use from_chars.
template<class N> inline N list_number(const char*& p, const char* end, const char* name) {
    if constexpr (std::is_same_v<N, float> || std::is_same_v<N, int> || std::is_same_v<N, unsigned int>) {
        const char* s = p;
        const bool negative = *s == '-';
        if (negative && !std::is_signed_v<N>) return number<N>(p, end, name);
        if (negative || *s == '+') ++s;
        unsigned int magnitude = 0;
        const char* first = s;
        while (s != end && static_cast<unsigned>(*s - '0') <= 9u) {
            magnitude = magnitude * 10u + unsigned(*s++ - '0');
        }
        const auto whole = s - first;
        if constexpr (std::is_same_v<N, float>) {
            const char* fraction = s;
            if (s != end && *s == '.') {
                fraction = ++s;
                while (s != end && static_cast<unsigned>(*s - '0') <= 9u)
                    magnitude = magnitude * 10u + unsigned(*s++ - '0');
            }
            const auto places = s - fraction;
            if (whole + places > 0 && whole + places <= 9 && magnitude <= 16777216u &&
                (s == end || space(*s))) {
                static constexpr float powers[] = {1,10,100,1000,10000,100000,1000000,10000000,100000000,1000000000};
                p = s;
                const float v = static_cast<float>(magnitude) / powers[places];
                return negative ? -v : v;
            }
        } else if (whole > 0 && whole <= 9 && (s == end || space(*s))) {
            p = s;
            return negative ? -static_cast<int>(magnitude) : static_cast<N>(magnitude);
        }
    }
    return number<N>(p, end, name);
}

template<class T> void parse_text(Text src, T& out, size_t count, const char* name, number_mode mode) {
    if constexpr (std::is_same_v<T, std::string>) {
        out.assign(src);
    } else if constexpr (is_vector<T>::value) {
        using N = typename T::value_type;
        static_assert(scalar<N> && !std::is_same_v<N, bool>, "XML lists need numbers or string tokens");
        out.clear();
        if (count != Text::npos && count > src.size()) invalid(name, "has an impossible count");
        // Reserve known sizes directly. Estimate uncounted lists from their first
        // tokens to avoid repeated reallocation, bounded by the input length.
        if (!src.empty()) {
            const char* p = src.data();
            const char* end = p + src.size();
            if (count != Text::npos) out.reserve(count);
            else if (src.size() >= 4096) {
                const size_t n = 1024;
                size_t starts = 0;
                for (size_t i = 0; i < n; ++i)
                    if (!space(p[i]) && (!i || space(p[i-1]))) ++starts;
                out.reserve((src.size() / n + 1) * (starts + starts / 8));
            }
            auto parse = [&](auto fast) {
                while (p != end) {
                    if (space(*p)) { ++p; continue; }
                    if constexpr (std::is_same_v<N, std::string>) {
                        const char* token = p;
                        while (p != end && !space(*p)) ++p;
                        out.emplace_back(token, size_t(p - token));
                    } else if constexpr (decltype(fast)::value) out.push_back(list_number<N>(p, end, name));
                    else out.push_back(number<N>(p, end, name));
                }
            };
            if (mode == number_mode::fast) parse(std::true_type{});
            else parse(std::false_type{});
        }
        check_size(count, out.size(), name);
    } else if constexpr (std::is_same_v<T, bool>) {
        if (src == "true" || src == "1") out = true;
        else if (src == "false" || src == "0") out = false;
        else invalid(name, "has an invalid boolean");
    } else {
        while (!src.empty() && space(src.front())) src.remove_prefix(1);
        while (!src.empty() && space(src.back())) src.remove_suffix(1);
        if (src.empty()) invalid(name, "needs a number");
        const char* p = src.data();
        const char* end = p + src.size();
        out = number<T>(p, end, name);
        if (p != end) invalid(name, "has trailing data");
    }
}

template<class T> void decode(const Element& node, T& out, number_mode mode);

struct reader {
    const Element& node;
    number_mode mode;
    size_t attrs = 0, children = 0;
    bool body = false, ordered = false;
    bool attributes = true;

    template<role R, class T> void field(const char* name, T& v, size_t expected) {
        if constexpr (R == role::order) {
            static_assert(std::is_same_v<T, std::vector<std::string>>, "xml_order needs a vector of strings");
            if (ordered) invalid(name, "duplicates the order binding");
            ordered = true;
            v.clear();
            for (auto* c = node.FirstChildElement(); c; c = c->NextSiblingElement())
                v.emplace_back(c->Name());
        } else if constexpr (is_optional<T>::value) {
            static_assert(R != role::body, "XML body uses its containing element for presence");
            const bool present = R == role::attr ? node.Attribute(name) != nullptr :
                                                   node.FirstChildElement(name) != nullptr;
            if (present) field<R>(name, v.emplace(), expected);
            else v.reset();
        } else if constexpr (R == role::attr) {
            static_assert(scalar<T>, "XML attributes must be scalar");
            auto* value = node.Attribute(name);
            if (!value) invalid(name, "is missing an attribute");
            parse_text(value, v, expected, name, mode);
            ++attrs;
        } else if constexpr (R == role::body) {
            if (body) invalid(name, "duplicates the text binding");
            body = true;
            std::string scratch;
            parse_text(text(node, scratch), v, expected, name, mode);
        } else if constexpr (R == role::child && is_vector<T>::value) {
            v.clear();
            for (auto* c = node.FirstChildElement(name); c; c = c->NextSiblingElement(name)) {
                decode(*c, v.emplace_back(), mode);
                ++children;
            }
        } else {
            auto* c = node.FirstChildElement(name);
            if (!c || c->NextSiblingElement(name)) invalid(name, "requires exactly one child");
            ++children;
            if constexpr (R == role::list) {
                static_assert(is_vector<T>::value, "xml_list requires a vector");
                if (c->FirstAttribute()) invalid(name, "has unexpected attributes");
                std::string scratch;
                parse_text(text(*c, scratch), v, expected, name, mode);
            } else decode(*c, v, mode);
        }
    }

    template<class Tag, role R, class O, class T>
    void member(O& obj, const char* name, T& v) {
        if (attributes == (R == role::attr))
            field<R>(alias<Tag>::name ? alias<Tag>::name : name, v, length<Tag>::get(obj));
    }

    void finish() const {
        size_t a = 0, c = 0;
        for (auto* p = node.FirstAttribute(); p; p = p->Next()) ++a;
        if (!body) {
            for (auto* p = node.FirstChild(); p; p = p->NextSibling()) {
                if (p->ToElement()) ++c;
                if (p->ToText()) for (char ch : Text(p->Value()))
                    if (!space(ch)) invalid(node.Name(), "contains unbound text");
            }
        }
        if (a != attrs || c != children) invalid(node.Name(), "has unbound attributes or children");
    }
};

template<class T> void decode(const Element& node, T& out, number_mode mode) {
    if constexpr (scalar<T>) {
        if (node.FirstAttribute()) invalid(node.Name(), "has unexpected attributes");
        std::string scratch;
        parse_text(text(node, scratch), out, Text::npos, node.Name(), mode);
    } else {
        reader r{node, mode};
        // All attributes are available to xml_count, independent of declaration order.
        schema<T>::visit(out, r);
        r.attributes = false;
        schema<T>::visit(out, r);
        r.finish();
    }
}

inline void escape(std::string& out, Text src) {
    size_t start = 0;
    for (size_t i = 0; i < src.size(); ++i) {
        const char* s;
        switch (src[i]) {
        case '&': s = "&amp;"; break;
        case '<': s = "&lt;"; break;
        case '>': s = "&gt;"; break;
        case '"': s = "&quot;"; break;
        case '\r': s = "&#13;"; break;
        case '\n': s = "&#10;"; break;
        case '\t': s = "&#9;"; break;
        default:
            if (static_cast<unsigned char>(src[i]) < 32) invalid("text", "has an invalid control character");
            continue;
        }
        out.append(src.substr(start, i - start));
        out += s;
        start = i + 1;
    }
    out.append(src.substr(start));
}

template<class T> inline char* digits(char* p, char* end, T value) {
    if constexpr (std::is_floating_point_v<T>)
        if (!std::isfinite(value)) invalid("number", "is non-finite");
    auto r = std::to_chars(p, end, +value);
    if (r.ec != std::errc{}) invalid("number", "cannot be formatted");
    return r.ptr;
}
template<class T> void emit_text(std::string& out, const T& v, size_t count = Text::npos) {
    if constexpr (std::is_same_v<T,std::string>) escape(out, v);
    else if constexpr (std::is_same_v<T,bool>) out += v ? "true" : "false";
    else if constexpr (is_vector<T>::value) {
        check_size(count, v.size(), "list");
        if constexpr (std::is_same_v<typename T::value_type, std::string>) {
            bool first = true;
            for (const auto& token : v) {
                if (token.empty() || token.find_first_of(" \t\r\n") != std::string::npos)
                    invalid("list", "needs nonempty tokens without whitespace");
                if (!first) out += ' ';
                first = false;
                escape(out, token);
            }
        } else {
            char buf[8192];
            char* p = buf;
            bool first = true;
            for (auto x : v) {
                if (p > buf + sizeof(buf) - 64) {
                    out.append(buf, size_t(p - buf));
                    p = buf;
                }
                if (!first) *p++ = ' ';
                first = false;
                if constexpr (::opcpp::archive_detail::integer32<decltype(x)>)
                    p = ::opcpp::archive_detail::write_integer32(p, x);
                else if constexpr (std::is_same_v<decltype(x), float>) {
                    auto* end = ::opcpp::archive_detail::try_write_float32(p, x);
                    p = end ? end : digits(p, buf + sizeof(buf), x);
                } else p = digits(p, buf + sizeof(buf), x);
            }
            out.append(buf, size_t(p - buf));
        }
    } else {
        char buf[64];
        out.append(buf, size_t(digits(buf, buf + sizeof(buf), v) - buf));
    }
}

template<class T> void encode(std::string& out, const char* name, const T& v);

template<bool Attributes> struct writer {
    std::string& out;
    const std::vector<std::string>* order = nullptr;
    size_t children = 0;
    Text selected;
    size_t occurrence = 0;
    bool emitted = false;

    template<role R, class T> void field(const char* name, const T& v, size_t expected) {
        if constexpr (is_optional<T>::value) {
            if (v) field<R>(name, *v, expected);
        } else if constexpr (R == role::attr) {
            out += ' '; out += name; out += "=\"";
            emit_text(out, v);
            out += '"';
        } else if constexpr (R == role::body) {
            emit_text(out, v, expected);
        } else if constexpr (R == role::child && is_vector<T>::value) {
            if (selected.empty()) {
                for (const auto& item : v) encode(out, name, item);
            } else {
                if (occurrence >= v.size()) invalid(name, "order exceeds child count");
                encode(out, name, v[occurrence]);
            }
        } else if (occurrence) {
            invalid(name, "order repeats a singleton");
        } else if constexpr (R == role::list) {
            out += '<'; out += name; out += '>';
            emit_text(out, v, expected);
            out += "</"; out += name; out += '>';
        } else encode(out, name, v);
    }
    template<class Tag, role R, class O, class T>
    void member(const O& obj, const char* name, const T& v) {
        const char* key = alias<Tag>::name ? alias<Tag>::name : name;
        if constexpr (R == role::order) {
            if constexpr (Attributes) {
                if (order) invalid(name, "duplicates the order binding");
                order = &v;
            }
        } else if constexpr (Attributes) {
            if constexpr (R == role::attr) field<R>(key, v, length<Tag>::get(obj));
            else if constexpr (R == role::child && is_vector<T>::value) children += v.size();
            else if constexpr (is_optional<T>::value) {
                if constexpr (R == role::child && is_vector<typename T::value_type>::value)
                    children += v ? v->size() : 0;
                else children += v.has_value();
            }
            else if constexpr (R != role::body) ++children;
        } else if constexpr (R != role::attr) {
            if (!selected.empty()) {
                if (selected != key) return;
                if (emitted) invalid(key, "has ambiguous ordered bindings");
                if constexpr (is_optional<T>::value)
                    if (!v) invalid(key, "is absent from the ordered document");
                emitted = true;
            }
            field<R>(key, v, length<Tag>::get(obj));
        }
    }
};

template<class T> void encode(std::string& out, const char* name, const T& v) {
    out += '<'; out += name;
    if constexpr (scalar<T>) {
        out += '>';
        emit_text(out, v);
    } else {
        writer<true> attributes{out};
        schema<T>::visit(v, attributes);
        out += '>';
        writer<false> elements{out};
        if (attributes.order && !attributes.order->empty()) {
            check_size(attributes.children, attributes.order->size(), name);
            std::unordered_map<Text, size_t> next;
            for (const auto& key : *attributes.order) {
                if (key.empty()) invalid(name, "has an empty ordered child name");
                elements.selected = key;
                elements.occurrence = next[key]++;
                elements.emitted = false;
                schema<T>::visit(v, elements);
                if (!elements.emitted) invalid(name, "has an unknown ordered child name");
            }
        } else schema<T>::visit(v, elements);
    }
    out += "</"; out += name; out += '>';
}
} // namespace detail

// Throw on malformed input or schema mismatch. Load into a fresh object
// when the previous value must survive a failed import.
inline void parse_xml(::tinyxml2::XMLDocument& doc, std::string_view input) {
    if (input.empty() || input.find('\0') != input.npos ||
        doc.Parse(input.data(), input.size()) != ::tinyxml2::XML_SUCCESS)
        throw std::runtime_error(doc.Error() ? doc.ErrorStr() : "empty XML or embedded NUL");
}

template<class T> void bind_xml(const ::tinyxml2::XMLDocument& doc, const char* root, T& value, number_mode mode = number_mode::fast) {
    const auto* node = doc.RootElement();
    if (!node || !root || std::strcmp(node->Name(), root) != 0 || node->NextSiblingElement())
        throw std::runtime_error("unexpected XML root");
    detail::decode(*node, value, mode);
}

template<class T> void load_xml(std::string_view input, const char* root, T& value, number_mode mode = number_mode::fast) {
    ::tinyxml2::XMLDocument doc(true, ::tinyxml2::PEDANTIC_WHITESPACE);
    parse_xml(doc, input);
    bind_xml(doc, root, value, mode);
}

template<class T> void save_xml(std::string& out, const char* root, const T& value) {
    if (!root || !*root) throw std::runtime_error("missing XML root name");
    out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n";
    detail::encode(out, root, value);
}
} } // namespace opcpp::xml
