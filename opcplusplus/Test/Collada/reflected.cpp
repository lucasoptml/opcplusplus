// Exercise the original nested reflected model with the public archive APIs.
// No DAE parsing or formatting lives in this test.
#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include "Generated.oohindex"
#define OPCPP_TINYXML2_SOURCE
#include "Generated.ocppindex"

namespace {
using Scene = ColladaFile1_4_1;
using Clock = std::chrono::steady_clock;
using namespace opcpp::visitors;
template<class F> double timed(F fn) {
    auto start = Clock::now();
    fn();
    return std::chrono::duration<double,std::milli>(Clock::now() - start).count();
}

void check(bool ok, const char* why) {
    if (!ok) throw std::runtime_error(why);
}

void totals(const Scene& scene) {
    check(scene.version == "1.4.1" && scene.xmlns == "http://www.collada.org/2005/11/COLLADASchema",
          "expected a COLLADA 1.4.1 document");
    size_t triangles = 0, groups = 0, floats = 0, indices = 0, nodes = 0;
    for (auto& geo : scene.library_geometries.geometry) {
        for (auto& s : geo.mesh.source)
            if (s.float_array) floats += s.float_array->data.size();
        for (auto& t : geo.mesh.triangles) {
            size_t width = 0;
            for (auto& i : t.input) width = std::max(width, size_t(i.offset) + 1);
            check(width && width <= SIZE_MAX / 3 && t.count <= SIZE_MAX / (3 * width)
                  && t.p.size() == 3 * width * t.count, "triangle index count mismatch");
            ++groups;
            triangles += t.count;
            indices += t.p.size();
        }
    }
    for (auto& s : scene.library_visual_scenes.visual_scene) nodes += s.node.size();
    std::cout << "geometries=" << scene.library_geometries.geometry.size() << " groups=" << groups
              << " triangles=" << triangles << " floats=" << floats << " indices=" << indices
              << " nodes=" << nodes << " cameras=" << (scene.library_cameras ? scene.library_cameras->camera.size() : 0)
              << '\n';
}

void check_copy(const Scene& copy, const std::string& reference) {
    std::string xml;
    xml.reserve(reference.size());
    opcpp::xml::save_xml(xml, "COLLADA", copy);
    check(xml == reference, "the reflected document changed on round trip");
}

void run(const std::string& input, int iteration, const char* export_path) {
    Scene scene;
    double parse = 0, bind = 0, reference_in = 0;
    Scene reference;
    auto standard = [&] {
        reference_in = timed([&] {
            opcpp::xml::load_xml(input, "COLLADA", reference, opcpp::xml::number_mode::standard);
        });
    };
    if (iteration % 2) standard();
    double load_xml = timed([&] {
        tinyxml2::XMLDocument doc(true, tinyxml2::PEDANTIC_WHITESPACE);
        parse = timed([&] { opcpp::xml::parse_xml(doc, input); });
        bind = timed([&] { opcpp::xml::bind_xml(doc, "COLLADA", scene); });
    });
    if (!(iteration % 2)) standard();
    if (!iteration) totals(scene);
    std::string xml;
    double save_xml = timed([&] {
        xml.reserve(input.size());
        opcpp::xml::save_xml(xml, "COLLADA", scene);
    });
    check_copy(reference, xml);
    if (!iteration && export_path) {
        check(!std::filesystem::exists(export_path), "export path already exists");
        std::ofstream file(export_path, std::ios::binary);
        file.write(xml.data(), xml.size());
        file.close();
        check(bool(file), "export failed");
    }
    double reload, js_save, js_load, bin_save, bin_load;
    size_t js_bytes, bin_bytes;
    {
        Scene copy;
        reload = timed([&] { opcpp::xml::load_xml(xml, "COLLADA", copy); });
        check_copy(copy, xml);
    }
    {
        std::string json;
        js_save = timed([&] { json.reserve(input.size()); opcpp::json::save_json(json, scene); });
        js_bytes = json.size();
        Scene copy;
        js_load = timed([&] { check(opcpp::json::load_json(json, copy), "JSON load failed"); });
        check_copy(copy, xml);
    }
    {
        binary_buffer_writer buf;
        binary_save_archiver<binary_buffer_writer> writer(buf);
        bin_save = timed([&] { writer.save(scene); });
        bin_bytes = buf.size();
        Scene copy;
        binary_buffer_reader reader(buf.data(), buf.size());
        binary_load_archiver<binary_buffer_reader> loader(reader);
        bin_load = timed([&] {
            check(loader.load(copy) && loader.ok() && reader.ok() && !reader.remaining(), "binary load failed");
        });
        check_copy(copy, xml);
    }
    std::cout << "run=" << iteration << " reference_in_ms=" << reference_in << " xml_in_ms=" << load_xml << " parse_ms=" << parse
              << " bind_ms=" << bind << " xml_out_ms=" << save_xml << " xml_reload_ms=" << reload
              << " json_out_ms=" << js_save << " json_in_ms=" << js_load
              << " binary_out_ms=" << bin_save << " binary_in_ms=" << bin_load
              << " xml_bytes=" << xml.size() << " json_bytes=" << js_bytes
              << " binary_bytes=" << bin_bytes << " verified=yes" << std::endl;
}
}

int main(int argc, char** argv) try {
    check(argc == 4, "usage: reflected ASSET.dae RUNS NEW_OUTPUT.dae");
    const int runs = std::stoi(argv[2]);
    check(runs > 0 && runs <= 100, "invalid run count");
    std::ifstream in(argv[1], std::ios::binary | std::ios::ate);
    check(in && in.tellg() > 0, "missing or empty DAE");
    std::string input(static_cast<size_t>(in.tellg()), '\0');
    in.seekg(0);
    check(bool(in.read(input.data(), input.size())), "incomplete read");
    std::cout << std::fixed << std::setprecision(4) << "input_bytes=" << input.size() << '\n';
    for (int i = 0; i <= runs; ++i) run(input, i, i ? nullptr : argv[3]);
} catch (const std::exception& e) {
    std::cerr << e.what() << std::endl;
    return 1;
}
