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
}

int main(int argc, char** argv) {
    try {
        if (argc < 2 || argc > 3) throw std::runtime_error("usage: archives ASSET.dae [runs]");
        int runs = argc == 3 ? std::stoi(argv[2]) : 5;
        if (runs < 1 || runs > 100) throw std::runtime_error("runs must be 1 through 100");
        benchmark(argv[1], runs);
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
