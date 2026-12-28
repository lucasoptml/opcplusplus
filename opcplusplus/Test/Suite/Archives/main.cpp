#include <algorithm>
#include <limits>
#include <cstdint>
#include <stdexcept>
#include <iostream>
#include <sstream>
#include <cmath>
#include <cstring>
#include <chrono>
#include "Mesh.hpp"
#include "Generated.oohindex"
#include "Mesh.reflect.hpp"
#define OPCPP_TINYXML_SOURCE
#include "Generated.ocppindex"

#define CHECK(expr) do { if (!(expr)) { std::cerr << "Failed line " << __LINE__ << "  " << #expr << '\n'; return 1; } } while (0)

using namespace opcpp::json;
using namespace opcpp::visitors;
using namespace sample;

int main(int argc, char** argv)
{
#ifdef OPCPP_VERIFY_ARRAYS
    static_assert(OPCPP_FAST_JSON_ARRAYS == 1);
    CHECK(save_json(std::vector<bool>{true, false}) == "[true,false]");
    CHECK(save_json(std::vector<float>{}) == "[]");
    const auto min_int = (std::numeric_limits<std::int64_t>::min)();
    std::vector<std::int64_t> dense(2049, min_int);
    dense.back() = (std::numeric_limits<std::int64_t>::max)();
    std::vector<std::int64_t> back;
    CHECK(load_json(save_json(dense), back) && dense == back);
    const std::vector<double> special = {
        -0., (std::numeric_limits<double>::min)(), (std::numeric_limits<double>::max)(),
        std::numeric_limits<double>::infinity(), std::numeric_limits<double>::quiet_NaN()
    };
    std::string expected = "[";
    for (double v : special) {
        if (expected.size() > 1) expected += ',';
        expected += save_json(v);
    }
    CHECK(save_json(special) == expected + "]");
    // Ordinary decimals, integral floats, powers of two, fallback values and
    // both neighbors of each formatting boundary. Force multiple block flushes.
    {
        std::vector<float> values{0.f, -0.f, 123.f, -10.f, 1.25f, -0.125f, 99999.99f,
                                  (std::numeric_limits<float>::max)(), std::numeric_limits<float>::denorm_min()};
        for (float f : {.0001f, .001f, .01f, .1f, .5f, 1.f, 2.f, 10.f, 1000.f, 100000.f}) {
            for (float v : {std::nextafter(f, 0.f), f, std::nextafter(f, 2 * f)}) {
                values.push_back(v);
                values.push_back(-v);
            }
        }
        for (int i = 0; i < 4096; ++i) values.push_back((i - 2048) / 997.f);
        std::string text, json;
        for (float f : values) {
            if (!text.empty()) { text += ' '; json += ','; }
            char buf[64];
            auto r = std::to_chars(buf, buf + sizeof buf, f);
            CHECK(r.ec == std::errc{});
            text.append(buf, r.ptr);
            json.append(buf, r.ptr);
        }
        CHECK(save_json(values) == "[" + json + "]");
        std::vector<float> decoded;
        CHECK(load_json(save_json(values), decoded) && decoded == values);
#ifdef OPCPP_VERIFY_TAGS
        fixture::Document doc;
        auto& row = doc.row.emplace_back();
        row.values = values;
        row.count = static_cast<unsigned int>(values.size());
        std::string xml_out;
        opcpp::xml::save_xml(xml_out, "doc", doc);
        CHECK(xml_out.find(">" + text + "</row>") != std::string::npos);
        fixture::Document parsed;
        opcpp::xml::load_xml(xml_out, "doc", parsed);
        CHECK(parsed.row.size() == 1 && parsed.row[0].values == values);
        CHECK(std::signbit(parsed.row[0].values[1]));
        row.values[0] = std::numeric_limits<float>::infinity();
        bool rejected = false;
        try { opcpp::xml::save_xml(xml_out, "doc", doc); }
        catch (const std::runtime_error&) { rejected = true; }
        CHECK(rejected);
#endif
        CHECK(save_json(std::vector<float>{std::numeric_limits<float>::infinity(),
                                           std::numeric_limits<float>::quiet_NaN()}) == "[null,null]");
    }
    // Exercise every digit boundary, signed fallback, leading zero pairs, and buffer flushes.
    std::vector<int> keys{(std::numeric_limits<int>::min)(), -1, 0, 1, 9, 10, 99, 100,
                          999, 1000, 9999, 10000, 99999, 100000, 999999, 1000000, 9999999,
                          10000000, 99999999, 100000000, (std::numeric_limits<int>::max)()};
    for (int k = 0; k < 4096; ++k) keys.push_back(k * 17381);
    std::string xml_numbers, json_numbers;
    for (auto n : keys) {
        if (!xml_numbers.empty()) {
            xml_numbers += ' ';
            json_numbers += ',';
        }
        xml_numbers += std::to_string(n);
        json_numbers += std::to_string(n);
    }
    CHECK(save_json(keys) == "[" + json_numbers + "]");
    CHECK(save_json(std::vector<unsigned int>{0, 900001, 30000001, 4294967295u})
          == "[0,900001,30000001,4294967295]");
#ifdef OPCPP_VERIFY_TAGS
    {
        fixture::Document numbers;
        numbers.offsets = keys;
        std::string saved;
        opcpp::xml::save_xml(saved, "doc", numbers);
        CHECK(saved.find("<offsets>" + xml_numbers + "</offsets>") != std::string::npos);
    }
#endif
#endif
#ifdef OPCPP_VERIFY_FAST
    static_assert(OPCPP_DIRECT_FAST_JSON && OPCPP_DIRECT_FAST_XML);
    CHECK(opcpp::json::detail::object_json<Record>::eligible(get_json_type_desc<Record>()));
    CHECK(!opcpp::json::detail::object_json<NamedEntry>::eligible(get_json_type_desc<NamedEntry>()));
    Particle xml_particle;
    const auto& schema = *opcpp::direct::get_type_desc<Particle>();
    const auto set_id = [](unsigned, auto& value) {
        if constexpr (std::is_same_v<decltype(value), int&>) value = 73;
    };
    CHECK(opcpp::direct::visit_xml_attribute(schema, xml_particle, "id", set_id));
    CHECK(xml_particle.id == 73);
    CHECK(!opcpp::direct::visit_xml_attribute(schema, xml_particle, "absent", set_id));
#endif
    // A sidecar can reflect an unmodified, non-standard-layout C++ class.
    engine::Mesh mesh(41), copy_mesh(42);
    mesh.name = "wing";
    mesh.indices = {10, 7, 9};
    mesh.cache_slot = 8;
    copy_mesh.cache_slot = 33;
    CHECK(get_json_type_desc<engine::Mesh>()->field_count == 3);
    const auto mesh_json = save_json(mesh);
    CHECK(mesh_json == R"({"label":"wing","indices":[10,7,9]})");
    CHECK(load_json(mesh_json, copy_mesh) && copy_mesh.indices == mesh.indices);
    CHECK(copy_mesh.name == "wing" && copy_mesh.owner() == 42 && copy_mesh.cache_slot == 33);
    CHECK(load_json(R"({"indices":[12],"cache_slot":4,"label":"new"})", copy_mesh));
    CHECK(copy_mesh.indices.size() == 1 && copy_mesh.indices[0] == 12 && copy_mesh.name == "new");
    CHECK(copy_mesh.cache_slot == 33 && copy_mesh.owner() == 42);

    // A shortest decimal for the largest float is just above its exact
    // value as a double, but still rounds to the finite float.
    {
        constexpr float limit = (std::numeric_limits<float>::max)();
        const std::vector<float> extremes{limit, -limit, std::numeric_limits<float>::denorm_min()};
        std::vector<float> read;
        CHECK(load_json(save_json(extremes), read) && read == extremes);
        CHECK(!load_json(std::string("[3.4028236e38]"), read));
        CHECK(!load_json(std::string("[-3.4028236e38]"), read));
    }

    int scalar = 0;
    CHECK(load_json("42", scalar) && scalar == 42);
    CHECK(!load_json("42 2", scalar));
    std::string decoded;
    CHECK(load_json("\"test\"",decoded) && decoded == "test");
    CHECK(save_json(decoded, json_write_options{}) == "\"test\"");
    enum class Code : unsigned char { First = 1 };
    Code code{};
    CHECK(load_json("1", code) && code == Code::First && !load_json("256", code));
    std::optional<int> optional;
    CHECK(load_json("7", optional) && optional == 7);
    CHECK(load_json("null", optional) && !optional);
    Label label;
    CHECK(load_json("\"wrapper\"", label) && label.text == "wrapper");
    auto entry = std::make_unique<NamedEntry>();
    entry->base_id = 42;
    entry->label = "derived";
    std::unique_ptr<Entry> base = std::move(entry), restored_base;
    CHECK(load_json(save_json(base), restored_base) && restored_base && restored_base->base_id == 42);
    auto* named = opcpp::casting::class_cast<NamedEntry>(restored_base.get());
    CHECK(named && named->label == "derived");
    CHECK(!load_json(R"({"$type":"NamedEntry","base_id":"oops"})",restored_base));
    CHECK(restored_base.get() == named);
    CHECK(load_json("null",restored_base) && !restored_base);
    Record a;
    a.title.text = "custom";
    a.ids.values = {3, 6, 9};
    a.count = -871;
    a.name = "<hello> \"&'\n\r\t UTF-8 \xc3\xa9";
    a.labels = {"first", "", " ", "a&b"};
    a.numbers = {1, 2, -3};
    a.weight = 2.123456789123456;
    a.child.x = 1.25f;
    a.child.id = 51;
    a.child.live = true;
    a.original = 66;
    a.valid = true;
    a.scratch = 42;
    a.hidden = 43;
    a.color = State::Green;
    auto matches = [&](const Record& b) {
        return b.title.text == "custom" && b.ids.values == a.ids.values && b.count == a.count && b.numbers == a.numbers && b.labels == a.labels &&
            b.valid && b.child.x == a.child.x && b.child.id == 51 && b.child.live &&
            b.name == a.name && b.weight == a.weight && b.color == State::Green &&
            b.scratch == 7 && b.hidden == 8 && b.original == 66;
    };
    auto data = save_json(a);
    CHECK(data.find("\"wire\":66") != std::string::npos);
    CHECK(data.find("scratch") == std::string::npos && data.find("hidden") == std::string::npos);
    CHECK(data.find("\"Green\"") != std::string::npos);
    Record b;
    CHECK(load_json(data,b) && matches(b));
    json_write_options pretty;
    pretty.pretty = true;
    pretty.enum_as_string = false;
    std::string formatted = save_json(a, pretty);
    CHECK(formatted.find('\n') != std::string::npos && formatted.find("\"color\": 2") != std::string::npos);
    std::istringstream stream(formatted);
    json_load_archiver loader(stream);
    Record c;
    CHECK(loader.load(c) && matches(c));
    std::string reordered = R"({"wire":23,"extra":[{},[1,2]],"name":"copy","count":2,"scratch":1})";
    CHECK(load_json(reordered,b) && b.count == 2 && b.original == 23 && b.name == "copy" && b.scratch == 7);
    json_read_options strict;
    strict.allow_unknown_fields = false;
    CHECK(!load_json(reordered,b,strict));
    CHECK(!load_json(std::string("{\"count\":\"oops\"}"),b));
    CHECK(!load_json(std::string("{\"count\":2147483648}"),b));
    CHECK(!load_json(std::string("{\"count\":2"),b));
    CHECK(!load_json(std::string("{} {}"),b));
    std::map<std::string,int> dictionary = {{"<key>", 42}}, copy;
    CHECK(load_json(save_json(dictionary),copy) && copy == dictionary);
    Particle::SoA particles, restored;
    particles.push_back(a.child);
    a.child.id = 52;
    a.child.live = false;
    particles.push_back(a.child);
    auto columns = save_json(particles);
    auto rows = save_json_rows(particles);
    CHECK(columns.find("\"px\"") != std::string::npos && columns.find("cached") == std::string::npos);
    CHECK(columns[0] == '{' && rows[0] == '[');
    CHECK(load_json(columns,restored) && restored.size() == 2 && restored.id[1] == 52 && restored.live[0]);
    CHECK(load_json(rows,restored) && restored.size() == 2 && !restored.live[1]);
    CHECK(!load_json(std::string(R"({"px":[0,1],"id":[1]})"),restored));
    CHECK(restored.size() == 2 && restored.id[1] == 52);
    a.child.id = 51;
    a.child.live = true;
    std::stringstream xml;
    { xml_save_archiver save(xml, "Record"); save.save(a); }
    auto text = xml.str();
    CHECK(text.find("&lt;hello&gt;") != std::string::npos && text.find("scratch") == std::string::npos);
    Record d;
    xml_load_archiver reader(xml, "Record");
    CHECK(!reader.Error() && reader.load(d) && matches(d));
    const char* source = "<Record count=\"32\" valid=\"true\"><name/><weight> -4.3 </weight></Record>";
    xml_load_archiver attrs(source, std::strlen(source), "Record");
    d.name = "erase";
    CHECK(attrs.load(d) && d.count == 32 && d.valid && d.name.empty() && d.weight == -4.3);
    xml_load_archiver wrong(text.data(), text.size(), "Wrong");
    CHECK(wrong.Error() && !wrong.load(d));
    for (const std::string invalid : {"", "<Record>", "<Record></oops>", "<Record/><Record/>",
            "<Record><count>+-3</count></Record>",
            "<Record><count>2oops</count></Record>", "<Record count=\"1234567891234567\"/>"}) {
        xml_load_archiver broken(invalid.data(),invalid.size(),"Record");
        CHECK(!broken.load(d) && broken.Error() && *broken.ErrorDescription());
    }
#ifdef OPCPP_VERIFY_TAGS
    {
        using namespace opcpp::xml;
        const std::string input =
            "<doc version=\"a&amp;b\"><row count=\"3\"> +0.25 -0 1e-7 </row>"
            "<row count=\"0\"/><offsets>-2147483648 0 +7 2147483647</offsets>"
            "<caption lang=\"en\">Fish &amp; <![CDATA[chips]]></caption></doc>";
        fixture::Document doc;
        load_xml(input, "doc", doc);
        CHECK(doc.revision == "a&b" && doc.row.size() == 2 && doc.row[1].values.empty());
        CHECK(doc.row[0].values[0] == 0.25f && std::signbit(doc.row[0].values[1]));
        CHECK(doc.row[0].values[2] == 1e-7f && doc.offsets.size() == 4 && doc.offsets[2] == 7);
        CHECK(doc.caption && doc.caption->xml_text == "Fish & chips" && doc.caption->lang == "en");
        std::string saved;
        save_xml(saved, "doc", doc);
        CHECK(saved.find("scratch") == std::string::npos && saved.find("version=\"a&amp;b\"") != std::string::npos);
        load_xml(saved, "doc", doc);
        CHECK(doc.row.size() == 2 && doc.caption->xml_text == "Fish & chips");
        load_xml("<doc version=\"b\"><offsets/></doc>", "doc", doc);
        CHECK(doc.row.empty() && !doc.caption && doc.offsets.empty());
        for (const char* invalid : {
                "<doc version='1'><row count='2'>1</row><offsets/></doc>",
                "<doc version='1'><offsets>2147483648</offsets></doc>",
                "<doc version='1'><offsets>--2</offsets></doc>",
                "<doc version='1'><row count='1'>1e+</row><offsets/></doc>",
                "<doc version='1'><row count='1'>nan</row><offsets/></doc>",
                "<doc version='1'><offsets/><offsets/></doc>",
                "<doc version='1'><offsets/><other/></doc>",
                "<doc version='1' extra=''><offsets/></doc>",
                "<doc><offsets/></doc>", "<wrong/>"}) {
            bool rejected = false;
            try { load_xml(invalid, "doc", doc); }
            catch (const std::runtime_error&) { rejected = true; }
            CHECK(rejected);
        }

        fixture::Ordered mixed;
        const std::string content = "<item key=\"id\"><key>1</key><labels>a&amp;b c</labels><key>2</key></item>";
        load_xml(content, "item", mixed);
        CHECK(mixed.key == "id" && mixed.values.size() == 2 && mixed.labels.at(0) == "a&b");
        CHECK(mixed.sequence.size() == 3 && mixed.sequence[1] == "labels");
        save_xml(saved, "item", mixed);
        CHECK(saved.find(content) != std::string::npos);
        auto rejects_order = [&] {
            try { save_xml(saved, "item", mixed); }
            catch (const std::runtime_error&) { return true; }
            return false;
        };
        mixed.sequence.back() = "labels";
        CHECK(rejects_order());
        mixed.sequence.back() = "unknown";
        CHECK(rejects_order());
        mixed.sequence.pop_back();
        CHECK(rejects_order());
        mixed.sequence.clear();
        save_xml(saved, "item", mixed);
        CHECK(saved.find("<key>1</key><key>2</key>") != std::string::npos);
        mixed.labels[0] = "two words";
        CHECK(rejects_order());

        std::string numbers;
        for (int i = 0; i < 2000; ++i)
            numbers += std::to_string(i * 19 - 123) + "." + std::to_string(i * 71) + " ";
        const auto many = "<doc version='a'><row count='2000'>" + numbers + "</row><offsets/></doc>";
        fixture::Document reference;
        load_xml(many, "doc", reference, number_mode::standard);
        load_xml(many, "doc", doc);
        CHECK(!std::memcmp(reference.row[0].values.data(), doc.row[0].values.data(), 2000 * sizeof(float)));
    }

    static_assert(OPCPP_FAST_XML_TAGS == 1);
    for (const auto& key : {std::string("item"), std::string(300, 'x')}) {
        std::ostringstream out;
        int number = 17;
        { xml_save_archiver archive(out, "Root"); archive.save(number, key.c_str()); }
        CHECK(out.str() == "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\n<Root>\n\t<" +
              key + ">17</" + key + ">\n</Root>\n\n");
    }
#endif
    std::stringstream tagged;
    { xml_save_archiver save(tagged, "Tagged"); save.save(a.child, "particle"); }
    xml_load_archiver read_tagged(tagged, "Tagged");
    Particle particle;
    CHECK(read_tagged.load(particle, "particle") && particle.id == 51);
    std::cout << "Archive round trip OK\n";

    if (argc > 1 && std::strcmp(argv[1], "--benchmark") == 0)
    {
        using clock = std::chrono::steady_clock;
        constexpr int n = 10000;
        Particle::SoA items;
        std::vector<Particle> list;
        for (int i = 0; i < n; ++i) {
            Particle p;
            p.x = i * 0.25f;
            p.id = i;
            p.live = i % 2 == 0;
            items.push_back(p);
            list.push_back(p);
        }
        auto measure = [](const char* stage, auto operation) {
            constexpr int runs = 7;
            double ms[runs];
            size_t bytes = 0;
            for (int i = 0; i < runs; ++i) {
                const auto start = clock::now();
                bytes = operation();
                ms[i] = std::chrono::duration<double, std::milli>(clock::now() - start).count();
            }
            std::sort(ms, ms + runs);
            std::cout << stage << "  " << bytes << " bytes  " << ms[runs/2] << " ms  "
                      << bytes / (1000.0 * ms[runs/2]) << " MB/s\n";
        };
        auto json_benchmark = [&](auto& input, auto& output, const char* save, const char* load) {
            std::string data;
            measure(save, [&] { data.clear(); save_json(data, input); return data.size(); });
            simdjson::padded_string padded(data);
            simdjson::ondemand::parser parser;
            measure(load, [&] {
                if (!load_json(parser, padded, output)) throw std::runtime_error("JSON benchmark load failed");
                return data.size();
            });
        };
        std::vector<Particle> out;
        json_benchmark(list, out, "JSON rows save", "JSON rows load");
        CHECK(out.size() == n && out.back().id == n - 1);
        json_benchmark(items, restored, "JSON columns save", "JSON columns load");
        CHECK(restored.size() == n && restored.id[n-1] == n-1);
        std::string buffer;
        measure("XML rows save", [&] {
            std::ostringstream stream;
            { xml_save_archiver save(stream, "Particles"); save.save(list, "p"); }
            buffer = stream.str();
            return buffer.size();
        });
        measure("XML rows load", [&] {
            xml_load_archiver load(buffer.data(), buffer.size(), "Particles");
            if (!load.load(out, "p")) throw std::runtime_error(load.ErrorDescription());
            return buffer.size();
        });
        CHECK(out.size() == n && out.back().id == n - 1 && out.back().x == list.back().x);
    }
    return 0;
}
