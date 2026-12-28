// COLLADA adapter shared by the archive and mapping benchmarks.
// Adapted from the opcplusplusFTL COLLADA example.
bool space(char c) { return c == ' ' || c == '\n' || c == '\t' || c == '\r'; }

template<class T>
T number(const char*& start, const char* end) {
    if (start != end && *start == '+') {
        ++start;
        if (start == end || *start == '-') throw std::runtime_error("invalid sign");
    }
    T value{};
    auto r = std::from_chars(start, end, value);
    if constexpr (std::is_floating_point_v<T>)
        if (!std::isfinite(value)) throw std::runtime_error("non-finite float");
    if (r.ec != std::errc{} || (r.ptr != end && !space(*r.ptr)))
        throw std::runtime_error("malformed numeric value");
    start = r.ptr;
    return value;
}

template<class T>
void values(std::string_view text, std::vector<T>& out, size_t expected) {
    if (expected && expected <= text.size()) out.reserve(expected);
    const char* p = text.data();
    const char* end = p + text.size();
    while (p != end) {
        if (space(*p)) { ++p; continue; }
        out.push_back(number<T>(p, end));
    }
}

struct Loader {
    const type_desc* schema = get_type_desc<dae::Attributes>();

    void attribute(Element& e, const char* name, const char* value) {
#ifdef OPCPP_DIRECT_FAST_XML
        if (visit_xml_attribute(*schema, e.attributes, name, [&](unsigned i, auto& member) {
                using T = std::remove_reference_t<decltype(member)>;
                if constexpr (std::is_same_v<T, std::string>) member = value;
                else {
                    const char* end = value + std::strlen(value);
                    member = number<T>(value, end);
                    if (value != end) throw std::runtime_error("invalid unsigned attribute");
                }
                e.present |= 1u << i;
            })) return;
#else
        const field_desc* field = schema->find_local_field(name);
        if (field && field->get_kind() == FK_StdString) {
            auto* dest = field->as<std::string>(&e.attributes);
            if (!dest) throw std::runtime_error("missing Direct string offset");
            *dest = value;
        } else if (field && field->get_kind() == FK_RawPod) {
            auto* dest = field->as<unsigned>(&e.attributes);
            if (!dest) throw std::runtime_error("missing Direct integer offset");
            const char* end = value + std::strlen(value);
            *dest = number<unsigned>(value, end);
            if (value != end) throw std::runtime_error("invalid unsigned attribute");
        } else field = nullptr;
        if (field) {
            e.present |= 1u << (field - schema->fields);
            return;
        }
#endif
        auto& item = e.extra.emplace_back();
        item.key = name;
        item.value = value;
    }

    void load(const tinyxml2::XMLElement& node, Element& e, size_t expected = 0) {
        e.tag = node.Name();
        for (auto* a = node.FirstAttribute(); a; a = a->Next()) attribute(e, a->Name(), a->Value());
        const bool triangles = e.tag == "triangles";
        const bool array = e.tag == "float_array" || e.tag == "int_array";
        const bool ints = e.tag == "p" || e.tag == "v" || e.tag == "vcount" || e.tag == "int_array";
        if (array) expected = e.attributes.Count;
        size_t width = 0, count = 0;
        const bool children = node.FirstChildElement() != nullptr;
        for (auto* n = node.FirstChild(); n; n = n->NextSibling()) {
            if (auto* child = n->ToElement()) {
                if (array || ints) throw std::runtime_error("nested numeric content");
                const bool p = triangles && std::strcmp(child->Name(), "p") == 0;
                if (p && width && e.attributes.Count > SIZE_MAX / width / 3)
                    throw std::runtime_error("triangle count overflow");
                auto& c = e.children.emplace_back();
                load(*child, c, p ? 3ull * width * e.attributes.Count : 0);
                if (c.tag == "input") width = std::max(width, size_t(c.attributes.Offset) + 1);
                if (c.tag == "p") count += c.indices.size();
            } else if (auto* text = n->ToText()) {
                std::string_view s(text->Value());
                if (children) {
                    if (!std::all_of(s.begin(), s.end(), space)) throw std::runtime_error("mixed content");
                } else if (e.tag == "float_array") values(s, e.floats, expected);
                else if (ints) values(s, e.indices, expected);
                else e.text += s;
            }
        }
        if (array && e.floats.size() + e.indices.size() != expected)
            throw std::runtime_error("array count mismatch for " + e.attributes.Id);
        if (triangles && (!width || e.attributes.Count > SIZE_MAX / width / 3 ||
                          count != 3ull * width * e.attributes.Count))
            throw std::runtime_error("triangle count mismatch");
    }
};

void import_dae(std::string_view bytes, Element& root) {
    tinyxml2::XMLDocument doc(true, tinyxml2::PEDANTIC_WHITESPACE);
    if (bytes.find('\0') != bytes.npos || doc.Parse(bytes.data(), bytes.size()) != tinyxml2::XML_SUCCESS)
        throw std::runtime_error(doc.Error() ? doc.ErrorStr() : "embedded NUL");
    auto* node = doc.RootElement();
    if (!node || std::strcmp(node->Name(), "COLLADA") || node->NextSiblingElement() ||
        !((node->Attribute("version", "1.4.1") && node->Attribute("xmlns", "http://www.collada.org/2005/11/COLLADASchema")) ||
          (node->Attribute("version", "1.5.0") && node->Attribute("xmlns", "http://www.collada.org/2008/03/COLLADASchema"))))
        throw std::runtime_error("invalid or unsupported COLLADA root");
    Loader loader;
    if (!loader.schema || loader.schema->field_count > 32) throw std::runtime_error("invalid attribute schema");
#ifdef OPCPP_DIRECT_FAST_XML
    if (loader.schema->field_count != fast_fields<dae::Attributes>::count)
        throw std::runtime_error("unsupported DAE attribute layout");
#endif
    loader.load(*node, root);
}

// DAE stores arrays as whitespace-separated text. Batch stream writes.
template<class T>
void write_numbers(std::ostream& out, const std::vector<T>& values) {
    if (values.empty()) return;
    char buf[8192];
    char* p = buf;
    bool first = true;
    for (T v : values) {
        if (p > buf + sizeof(buf) - 64) {
            out.write(buf, p - buf);
            p = buf;
        }
        if (!first) *p++ = ' ';
        first = false;
        auto result = std::to_chars(p, buf + sizeof(buf), v);
        if (result.ec != std::errc{}) throw std::runtime_error("cannot format array value");
        p = result.ptr;
    }
    out.write(buf, p - buf);
}

void write_element(std::ostream& out, const Element& e) {
    using opcpp::visitors::detail::xml_write_text;
    using opcpp::visitors::detail::xml_write_number;
    out << '<' << e.tag;
    const auto* d = get_type_desc<dae::Attributes>();
#ifdef OPCPP_DIRECT_FAST_XML
    fast_fields<dae::Attributes>::each(e.attributes, [&](unsigned i, const auto& member) {
        if (!(e.present & (1u << i))) return true;
        out << ' ' << d->field_name(i) << "=\"";
        if constexpr (std::is_same_v<std::decay_t<decltype(member)>, std::string>) xml_write_text(out, member);
        else xml_write_number(out, member);
        out << '"';
        return true;
    });
#else
    for (unsigned i = 0; i < d->field_count; ++i) {
        if (!(e.present & (1u << i))) continue;
        out << ' ' << d->field_name(i) << "=\"";
        const auto& f = d->fields[i];
        if (f.get_kind() == FK_StdString) xml_write_text(out, *f.as<std::string>(&e.attributes));
        else xml_write_number(out, *f.as<unsigned>(&e.attributes));
        out << '"';
    }
#endif
    for (const auto& attr : e.extra) {
        out << ' ' << attr.key << "=\"";
        xml_write_text(out, attr.value);
        out << '"';
    }
    out << '>';
    xml_write_text(out, e.text);
    write_numbers(out, e.floats);
    write_numbers(out, e.indices);
    for (const auto& c : e.children) write_element(out, c);
    out << "</" << e.tag << '>';
}

std::string export_dae(const Element& root) {
    std::ostringstream out;
    out << "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n";
    write_element(out, root);
    if (!out) throw std::runtime_error("DAE export failed");
    return std::move(out).str();
}

struct Totals {
    size_t elements = 0, geometries = 0, triangles = 0, polygons = 0, floats = 0, indices = 0;
    double float_sum = 0;
    long long index_sum = 0;
    void visit(const Element& e) {
        ++elements;
        if (e.tag == "geometry") ++geometries;
        if (e.tag == "triangles") triangles += e.attributes.Count;
        if (e.tag == "polylist" || e.tag == "polygons") polygons += e.attributes.Count;
        floats += e.floats.size();
        indices += e.indices.size();
        for (float n : e.floats) float_sum += n;
        for (int n : e.indices) index_sum += n;
        for (const auto& c : e.children) visit(c);
    }
};

double ms(Clock::time_point a, Clock::time_point b) {
    return std::chrono::duration<double, std::milli>(b - a).count();
}

bool same_tree(const Element& a, const Element& b) {
    const auto& x = a.attributes;
    const auto& y = b.attributes;
    if (a.present != b.present || a.tag != b.tag || a.text != b.text || a.extra.size() != b.extra.size()
        || a.children.size() != b.children.size() || a.indices != b.indices
        || a.floats.size() != b.floats.size()
        || (!a.floats.empty() && std::memcmp(a.floats.data(), b.floats.data(), a.floats.size() * sizeof(float)))
        || x.Id != y.Id || x.Name != y.Name || x.Source != y.Source || x.Semantic != y.Semantic
        || x.Material != y.Material || x.Url != y.Url || x.Count != y.Count
        || x.Offset != y.Offset || x.Stride != y.Stride) return false;
    for (size_t i = 0; i < a.extra.size(); ++i)
        if (a.extra[i].key != b.extra[i].key || a.extra[i].value != b.extra[i].value) return false;
    for (size_t i = 0; i < a.children.size(); ++i)
        if (!same_tree(a.children[i], b.children[i])) return false;
    return true;
}
