// Keep the JSON implementation out of the compiler's unity translation unit.
#include "../Inc/ProjectConfig.h"
#include "../Distribution/opcpp/headers/simdjson/simdjson.h"
#include "../Distribution/opcpp/headers/simdjson/simdjson.cpp"

#include <cstdio>
#include <filesystem>
#include <set>
#include <stdexcept>

namespace opcpp::project
{
	using namespace simdjson::dom;
	using std::runtime_error;
	using std::string;

	void Init()
	{
		const char* starter = R"({
  "projects": {
    "default": {
      "dialect": "opc++directdialect.doh",
      "features": [],
      "cppStandard": "c++latest",
      "headerDirectories": ["Oh"],
      "includeDirectories": ["."],
      "generatedDirectory": "Generated"
    }
  }
}
)";
		FILE* file = std::fopen("opcplusplus.json", "wbx");
		if(!file)
			throw runtime_error("Cannot create opcplusplus.json. Choose a writable directory without an existing config.");
		const bool written = std::fputs(starter, file) >= 0;
		if(std::fclose(file) || !written)
			throw runtime_error("Failed to write opcplusplus.json.");
	}

	static string Text(element value, const string& key)
	{
		std::string_view text;
		if(value.get_string().get(text) || text.empty() || text.find_first_of(",\r\n") != text.npos ||
		   text.find('\0') != text.npos || text.find_first_not_of(" \t") == text.npos)
			throw runtime_error(key + " needs a non-empty string without commas or line breaks.");
		return string(text);
	}

	static std::vector<string> List(element value, const string& key)
	{
		array items;
		if(value.get_array().get(items))
			throw runtime_error(key + " needs an array of strings.");
		std::vector<string> result;
		for(element item : items)
			result.push_back(Text(item, key));
		return result;
	}

	static object Object(element value, const string& key)
	{
		object fields;
		if(value.get_object().get(fields))
			throw runtime_error(key + " must be a JSON object.");
		std::set<std::string_view> keys;
		for(auto field : fields)
			if(!keys.insert(field.key).second)
				throw runtime_error("Duplicate key " + string(field.key) + " in " + key + ".");
		return fields;
	}

	static void ReadFields(Config& config, element project)
	{
		for(auto field : Object(project, config.Name))
		{
			const string key(field.key);
			if(key == "dialect") config.Dialect = Text(field.value, key);
			else if(key == "features") config.Features = List(field.value, key);
			else if(key == "cppStandard") config.Standard = Text(field.value, key);
			else if(key == "headerDirectories") config.Headers = List(field.value, key);
			else if(key == "includeDirectories") config.Includes = List(field.value, key);
			else if(key == "generatedDirectory") config.Output = Text(field.value, key);
			else throw runtime_error("Unknown project field " + key + ".");
		}

		if(config.Headers.empty())
			throw runtime_error("At least one headerDirectories entry is required.");
		if(!config.Dialect.ends_with(".doh"))
			throw runtime_error("dialect must name a .doh file.");
		for(const auto& feature : config.Features)
			if(!feature.ends_with(".doh"))
				throw runtime_error("features must name .doh files in dependency order.");
	}

	Config Read(const string& name)
	{
		namespace fs = std::filesystem;
		parser json;
		element document;
		if(auto error = json.load("opcplusplus.json").get(document))
			throw runtime_error(simdjson::error_message(error));

		object root = Object(document, "opcplusplus.json");
		for(auto field : root)
			if(field.key != "projects" && field.key != "$schema")
				throw runtime_error("Unknown top-level field " + string(field.key) + ".");
		element projects;
		if(root["projects"].get(projects))
			throw runtime_error("Missing projects object.");

		Config selected;
		bool found = false;
		std::set<fs::path> outputs;
		const object entries = Object(projects, "projects");
		for(auto entry : entries)
		{
			Config config;
			config.Name = string(entry.key);
			if(config.Name.empty() || config.Name[0] == '-' ||
			   config.Name.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-") != string::npos)
				throw runtime_error("Use letters, digits, underscores and internal hyphens in project names.");
			if(config.Name != "default")
				config.Output += "-" + config.Name;
			ReadFields(config, entry.value);

			// Generation and clean must stay in a dedicated local directory.
			const fs::path output(config.Output);
			const auto relative = fs::weakly_canonical(fs::absolute(output)).lexically_relative(fs::canonical("."));
			if(output.has_root_path() || relative.empty() || relative == "." || *relative.begin() == "..")
				throw runtime_error("generatedDirectory must be a subdirectory of the project.");
			if(!outputs.insert(relative).second)
				throw runtime_error("Projects must have separate generatedDirectory values.");

			if(config.Name == name)
			{
				selected = config;
				found = true;
			}
		}
		if(!found)
			throw runtime_error("Project '" + name + "' was not found.");
		for(auto entry : entries)
			selected.Projects.emplace_back(entry.key);
		return selected;
	}
}
