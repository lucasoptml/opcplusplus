// Time the same owned COLLADA tree through each format. Input must be a trusted local asset.
#include <algorithm>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>
#include "Generated.oohindex"
#define OPCPP_TINYXML2_SOURCE
#include "Generated.ocppindex"
#include "mapped_checks.hpp"

#ifdef OPCPP_EXPECT_PATHS
// Fail the experiment if an out-of-order root silently disabled a feature.
constexpr int active_paths = 0
#ifdef OPCPP_DIRECT_FAST_JSON
    | 1
#endif
#ifdef OPCPP_DIRECT_FAST_XML
    | 2
#endif
#ifdef OPCPP_FAST_JSON_ARRAYS
    | 4
#endif
    ;
static_assert(active_paths == OPCPP_EXPECT_PATHS);
#ifdef OPCPP_DIRECT_FAST_JSON
static_assert(opcpp::direct::fast_fields<dae::Element>::count == 8);
static_assert(opcpp::direct::fast_fields<dae::Attributes>::count == 9);
#endif
#endif

namespace {
using Clock = std::chrono::steady_clock;
using dae::Element;
using namespace opcpp::direct;

#include "dae.hpp"

std::string read_file(const std::filesystem::path& filename) {
    std::ifstream in(filename, std::ios::binary | std::ios::ate);
    if (!in || in.tellg() <= 0) throw std::runtime_error("cannot open or empty input");
    std::string data(static_cast<size_t>(in.tellg()), '\0');
    in.seekg(0);
    if (!in.read(data.data(), data.size())) throw std::runtime_error("short read");
    return data;
}

template<class F>
double timed(F fn) {
    const auto start = Clock::now();
    fn();
    return ms(start, Clock::now());
}

void verify(const Element& expected, const Element& other, const char* stage) {
    if (!same_tree(expected, other)) throw std::runtime_error(std::string(stage) + " changed the data");
}

void benchmark(const std::filesystem::path& path, int runs) {
    std::string input;
    double read = timed([&]{ input = read_file(path); });
    std::cout << std::fixed << std::setprecision(4)
              << "input_bytes=" << input.size() << " input_read_ms=" << read << '\n';
    for (int i = 0; i < runs; ++i) {
        Element root;
        const double xml_in = timed([&]{ import_dae(input, root); });
        if (!i) {
            Totals t;
            t.visit(root);
            std::cout << "elements=" << t.elements << " triangles=" << t.triangles << " polygons=" << t.polygons
                      << " floats=" << t.floats << " indices=" << t.indices << " float_sum=" << std::setprecision(10)
                      << t.float_sum << std::setprecision(4) << " index_sum=" << t.index_sum << '\n';
        }
        std::cout << "run=" << i + 1 << " xml_in_ms=" << xml_in;
        {
            std::string xml;
            const double save = timed([&]{ xml = export_dae(root); });
            Element copy;
            const double reload = timed([&]{ import_dae(xml, copy); });
            verify(root, copy, "DAE");
            std::cout << " xml_bytes=" << xml.size() << " xml_out_ms=" << save << " xml_reload_ms=" << reload;
        }
        {
            std::string json;
            const double save = timed([&]{
                json.reserve(input.size());
                opcpp::json::save_json(json, root);
            });
            Element copy;
            const double load = timed([&]{
                if (!opcpp::json::load_json(json, copy)) throw std::runtime_error("JSON decode failed");
            });
            verify(root, copy, "JSON");
            std::cout << " json_bytes=" << json.size() << " json_out_ms=" << save << " json_in_ms=" << load;
        }
        {
            using namespace opcpp::visitors;
            const auto start = Clock::now();
            binary_buffer_writer buffer(input.size());
            binary_save_archiver<binary_buffer_writer> save(buffer);
            save.save(root);
            const double encode = ms(start, Clock::now());
            Element copy;
            const double decode = timed([&]{
                binary_buffer_reader reader(buffer.data(), buffer.size());
                binary_load_archiver<binary_buffer_reader> load(reader);
                if (!load.load(copy) || !load.ok() || !reader.ok() || reader.remaining())
                    throw std::runtime_error("invalid Direct archive");
            });
            verify(root, copy, "binary");
            std::cout << " binary_bytes=" << buffer.size() << " binary_out_ms=" << encode << " binary_in_ms=" << decode;
        }
        std::cout << " verified=yes" << std::endl;
    }
}

// Time opening a warm mapping separately from faulting in the bulk payload.
// Full byte-for-byte verification follows both timers.
void mapped_benchmark(const std::filesystem::path& path, int runs, std::filesystem::path cache) {
    namespace dc = dae_cache;
    using namespace opcpp::visitors;
    dc::check_failures();
    Element root;
    import_dae(read_file(path), root);
    auto direct_path = cache;
    direct_path += ".direct";
    uint64_t expected = 0;
    uint64_t sample_node = 0;
    size_t max_count = 0;
    std::vector<const Element*> order{&root};
    for (size_t i = 0; i < order.size(); ++i) {
        const auto& e = *order[i];
        for (const auto& child : e.children) order.push_back(&child);
        for (auto f : e.floats) expected += std::bit_cast<uint32_t>(f);
        for (auto n : e.indices) expected += uint32_t(n);
        if (e.indices.size() > max_count) {
            sample_node = i;
            max_count = e.indices.size();
        }
    }
    {
        binary_buffer_writer buffer;
        binary_save_archiver<binary_buffer_writer> saver(buffer);
        saver.save(root);
        dc::write_new(direct_path, std::as_bytes(buffer.as_span()));
    }
    for (int run = 0; run < runs; ++run) {
        size_t bytes;
        double encode;
        {
            const auto start = Clock::now();
            auto image = dc::encode(root);
            encode = ms(start, Clock::now());
            bytes = image.size;
            if (!run) {
                const double write = timed([&]{ dc::write_new(cache, image.bytes()); });
                std::cout << "initial_write_ms=" << write << " nodes=" << order.size()
                          << " sample_node=" << sample_node << " sample_indices=" << max_count << '\n';
            }
        }
        auto decode = [](auto& copy, auto blob) {
            binary_buffer_reader buffer(blob.data(), blob.size());
            binary_load_archiver<binary_buffer_reader> loader(buffer);
            if (!loader.load(copy) || !loader.ok() || !buffer.ok() || buffer.remaining())
                throw std::runtime_error("Direct file decode failed");
        };
        double direct, direct_mapped;
        {
            Element copy;
            direct = timed([&]{
                auto blob = read_file(direct_path);
                decode(copy, std::string_view(blob));
            });
            verify(root, copy, "Direct file");
        }
        {
            Element copy;
            direct_mapped = timed([&]{
                dc::Mapping file(direct_path);
                decode(copy, file.bytes());
            });
            verify(root, copy, "Direct mapped input");
        }
        const auto begin = Clock::now();
        dc::Archive archive(cache);
        const auto& view = archive.get();
        const auto opened = Clock::now();
        if (max_count) {
            const auto indices = view.indices(view.node(sample_node).indices);
            dc::require(indices.size() == max_count && indices[max_count - 1] == order[sample_node]->indices.back());
        }
        const auto sampled = Clock::now();
        uint64_t sum = 0;
        const double scan = timed([&]{
            for (size_t k = 0; k < view.size(); ++k) {
                auto n = view.node(k);
                auto floats = view.floats(n.floats);
                auto indices = view.indices(n.indices);
                floats.for_each([&](float f){ sum += std::bit_cast<uint32_t>(f); });
                indices.for_each([&](int i){ sum += uint32_t(i); });
            }
        });
        dc::require(sum == expected);
        dc::compare(view, 0, root);
        // Exercise a sparse edit outside the read and scan timers.
        if (!run && max_count) {
            const auto source = view.indices(view.node(sample_node).indices);
            auto owned = source.to_vector();
            dc::require(owned == order[sample_node]->indices);
            owned.back() ^= 1;
            owned.push_back(0);
            dc::require(source.size() == max_count && source[max_count - 1] == order[sample_node]->indices.back());
        }
        std::cout << std::fixed << std::setprecision(4) << "run=" << run + 1 << " mapped_bytes=" << bytes
                  << " mapped_out_ms=" << encode << " direct_file_ms=" << direct
                  << " direct_mapped_ms=" << direct_mapped << " open_ms=" << ms(begin, opened) << " open_sample_ms=" << ms(begin, sampled)
                  << " scan_ms=" << scan << " open_scan_ms=" << ms(begin, sampled) + scan << " verified=yes" << std::endl;
    }
}
}

int main(int argc, char** argv) {
    try {
        if (argc < 2 || argc > 4) throw std::runtime_error("usage: archives ASSET.dae [runs [NEW.opdae]]");
        int runs = argc >= 3 ? std::stoi(argv[2]) : 5;
        // The Python runner requests one extra tree sample for warm-up.
        if (runs < 1 || runs > 101) throw std::runtime_error("runs must be 1 through 101");
        if (argc == 4) mapped_benchmark(argv[1], runs, argv[3]);
        else benchmark(argv[1], runs);
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
