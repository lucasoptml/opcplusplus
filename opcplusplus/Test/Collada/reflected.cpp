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
#ifdef OPCPP_READONLY_DOH
#include <opcpp/readonly_file.hpp>
#endif
#ifdef OPCPP_PACKAGE_ADAPTERS
#include <opcpp/package_file.hpp>
#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
#include <opcpp/package_sha256.hpp>
#endif
#endif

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

#ifdef OPCPP_READONLY_DOH
// Walk the generated view without constructing a second scene. Compare every
// serialized value, including the full contents of all numeric arrays.
template<class T, class View>
void compare_readonly(const T& src, const View& view) {
    namespace ro = opcpp::ro_detail;
    if constexpr (ro::scalar<T> || std::is_same_v<T, std::string>) {
        check(src == view, "read-only value mismatch");
    } else if constexpr (ro::maybe<T>) {
        check(bool(src) == bool(view), "read-only optional mismatch");
        if (src) compare_readonly(*src, *view);
    } else if constexpr (ro::sequence<T>) {
        using E = typename T::value_type;
        check(src.size() == view.size(), "read-only count mismatch");
        if constexpr (ro::bulk<E>) {
            if (!src.empty()) check(!std::memcmp(src.data(), view.data(), view.size_bytes()), "numeric mismatch");
        } else {
            for (size_t i = 0; i < src.size(); ++i) compare_readonly<E>(src[i], view[i]);
        }
    } else {
        ro::fields<T>([&](auto i, auto item) { compare_readonly(src.*item.first, view.opcpp_get(i)); });
    }
}
#endif

void totals(const Scene& scene) {
    check(scene.version == "1.4.1" && scene.xmlns == "http://www.collada.org/2005/11/COLLADASchema",
          "expected a COLLADA 1.4.1 document");
    size_t triangles = 0, groups = 0, floats = 0, indices = 0, nodes = 0;
    size_t channels = 0, skins = 0, influences = 0, polygons = 0;
    auto count_tuples = [](const auto& inputs, const auto& sizes, const auto& indices) {
        size_t width = 0, tuples = 0;
        for (const auto& i : inputs) width = std::max(width, size_t(i.offset) + 1);
        check(width > 0, "missing tuple inputs");
        for (auto n : sizes) {
            check(n >= 0 && size_t(n) <= indices.size() / width - tuples, "invalid tuple count");
            tuples += size_t(n);
        }
        check(tuples * width == indices.size(), "tuple data length mismatch");
        return tuples;
    };
    if (scene.library_geometries) for (auto& geo : scene.library_geometries->geometry) {
        for (auto& p : geo.mesh.polylist) {
            count_tuples(p.input, p.vcount, p.p);
            polygons += p.count;
            indices += p.p.size();
        }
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
    if (scene.library_controllers) for (const auto& c : scene.library_controllers->controller) {
        const auto& skin = c.skin;
        check(!skin.bind_shape_matrix || skin.bind_shape_matrix->size() == 16, "invalid bind matrix");
        const auto& weights = skin.vertex_weights;
        influences += count_tuples(weights.input, weights.vcount, weights.v);
        ++skins;
    }
    auto animation = [&](auto&& self, const auto& a) -> void {
        channels += a.channel.size();
        for (const auto& nested : a.animation) self(self, nested);
    };
    if (scene.library_animations)
        for (const auto& a : scene.library_animations->animation) animation(animation, a);
    if (scene.library_visual_scenes)
        for (const auto& s : scene.library_visual_scenes->visual_scene) nodes += s.node.size();
    std::cout << "geometries=" << (scene.library_geometries ? scene.library_geometries->geometry.size() : 0)
              << " groups=" << groups << " polygons=" << polygons
              << " channels=" << channels << " skins=" << skins << " influences=" << influences
              << " clips=" << (scene.library_animation_clips ? scene.library_animation_clips->animation_clip.size() : 0)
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
        // Use the same reserve hint and include allocation in both harnesses.
        const auto start = Clock::now();
        binary_buffer_writer buf(input.size());
        binary_save_archiver<binary_buffer_writer> writer(buf);
        writer.save(scene);
        bin_save = std::chrono::duration<double,std::milli>(Clock::now() - start).count();
        bin_bytes = buf.size();
        Scene copy;
        binary_buffer_reader reader(buf.data(), buf.size());
        binary_load_archiver<binary_buffer_reader> loader(reader);
        bin_load = timed([&] {
            check(loader.load(copy) && loader.ok() && reader.ok() && !reader.remaining(), "binary load failed");
        });
        check_copy(copy, xml);
    }
#ifdef OPCPP_PACKAGE_ADAPTERS
    double package_save, package_load, direct_save, direct_load;
    double readonly_load, mapped_load, instantiate, crc_time;
#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
    double sha_time;
#endif
    size_t package_bytes;
    {
        std::vector<unsigned char> buffer;
        direct_save = timed([&] { buffer.reserve(input.size()); opcpp::direct::save_binary(buffer, scene); });
        Scene copy;
        direct_load = timed([&] { check(opcpp::direct::load_binary(buffer, copy), "Direct load failed"); });
        check_copy(copy, xml);
    }
    {
        std::vector<unsigned char> buffer;
        package_save = timed([&] { buffer.reserve(input.size()); opcpp::save_package(buffer, scene); });
        package_bytes = buffer.size();
        const auto file = std::filesystem::path(export_path).concat(".opk");
        if (!iteration) {
            check(!std::filesystem::exists(file), "package output exists");
            std::ofstream out(file, std::ios::binary);
            out.write(reinterpret_cast<const char*>(buffer.data()), buffer.size());
            out.close();
            check(bool(out), "package file write failed");
        }
        Scene copy;
        package_load = timed([&] { check(opcpp::load_package(buffer, copy), "package load failed"); });
        check_copy(copy, xml);
        if (copy.library_geometries) for (const auto& geo : copy.library_geometries->geometry) {
            for (const auto& s : geo.mesh.source)
                if (s.float_array && !s.float_array->data.empty())
                    check(s.float_array->data.attached(), "detached float data");
            for (const auto& t : geo.mesh.triangles)
                if (!t.p.empty()) check(t.p.attached(), "detached indices");
        }
        auto image = std::make_shared<const std::vector<unsigned char>>(std::move(buffer));
        opcpp::readonly_package<Scene> view, mapped;
        readonly_load = timed([&] { view = opcpp::load_package_readonly<Scene>(image); });
        check(bool(view), "read-only load failed");
        check_copy(*view, xml);
        mapped_load = timed([&] { mapped = opcpp::map_package_readonly<Scene>(file); });
        check(bool(mapped), "file mapping failed");
        check_copy(*mapped, xml);
        Scene instance;
        instantiate = timed([&] { check(mapped.instantiate(instance), "instantiation failed"); });
        check_copy(instance, xml);
        // Measure only the additional full-image pass on resident input.
        const auto crc = opcpp::require_crc32c(opcpp::package_crc32c(*image));
        crc_time = timed([&] { check(crc(*image), "CRC32C mismatch"); });
#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
        const auto sha = opcpp::require_sha256(opcpp::package_sha256(*image));
        sha_time = timed([&] { check(sha(*image), "SHA-256 mismatch"); });
#endif
    }
#endif
#ifdef OPCPP_READONLY_DOH
    double image_save, image_open, image_sample, image_walk;
    size_t image_bytes;
    {
        const auto file = std::filesystem::path(export_path).concat(".opr");
        std::vector<unsigned char> bytes;
        image_save = timed([&] { bytes.reserve(input.size()); opcpp::save_readonly(bytes, scene); });
        image_bytes = bytes.size();
        if (!iteration) {
            check(!std::filesystem::exists(file), "image output exists");
            std::ofstream out(file, std::ios::binary);
            out.write(reinterpret_cast<const char*>(bytes.data()), bytes.size());
            out.close();
            check(bool(out), "image file write failed");
        }
        const auto start = Clock::now();
        auto mapped = opcpp::map_readonly<Scene>(file);
        image_open = std::chrono::duration<double,std::milli>(Clock::now() - start).count();
        image_sample = timed([&] {
            check(mapped->version() == scene.version, "read-only root mismatch");
            auto lib = mapped->library_geometries();
            if (!lib || lib->geometry().empty()) return;
            const auto mesh = lib->geometry()[0].mesh();
            if (mesh.source().empty()) return;
            const auto floats = mesh.source()[0].float_array();
            if (floats && !floats->data().empty()) {
                const auto& ref = scene.library_geometries->geometry[0].mesh.source[0].float_array->data;
                check(floats->data()[0] == ref[0], "read-only first vertex mismatch");
            }
        });
        image_walk = timed([&] { compare_readonly(scene, *mapped); });
    }
#endif
    std::cout << "run=" << iteration << " reference_in_ms=" << reference_in << " xml_in_ms=" << load_xml << " parse_ms=" << parse
              << " bind_ms=" << bind << " xml_out_ms=" << save_xml << " xml_reload_ms=" << reload
              << " json_out_ms=" << js_save << " json_in_ms=" << js_load
              << " binary_out_ms=" << bin_save << " binary_in_ms=" << bin_load
              << " xml_bytes=" << xml.size() << " json_bytes=" << js_bytes
#ifdef OPCPP_PACKAGE_ADAPTERS
              << " direct_out_ms=" << direct_save << " direct_in_ms=" << direct_load
              << " package_out_ms=" << package_save << " package_in_ms=" << package_load
              << " readonly_ms=" << readonly_load << " mapped_open_ms=" << mapped_load
              << " instantiate_ms=" << instantiate << " crc32c_ms=" << crc_time
#if defined(_WIN32) || defined(__APPLE__) || defined(OPCPP_TEST_OPENSSL)
              << " sha256_ms=" << sha_time
#endif
              << " package_bytes=" << package_bytes
#endif
#ifdef OPCPP_READONLY_DOH
              << " image_bytes=" << image_bytes << " image_save_ms=" << image_save
              << " image_open_ms=" << image_open << " image_sample_ms=" << image_sample
              << " image_compare_ms=" << image_walk
#endif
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
    std::cout << std::fixed << std::setprecision(6) << "input_bytes=" << input.size() << '\n';
    for (int i = 0; i <= runs; ++i) run(input, i, argv[3]);
} catch (const std::exception& e) {
    std::cerr << e.what() << std::endl;
    return 1;
}
