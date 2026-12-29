#include "opCPP.h"

// A config is local to the invocation directory. An explicit --config
// establishes that directory before relative inputs are resolved.
bool opParameters::ConfigureProject()
{
	namespace fs = std::filesystem;
	const bool catalog = AvailableFeatures || AvailableFeaturesJson;
	const bool inspect = ProjectJson || Integration.GetUsed();
	if(InitProject && Params.size() != 1)
	{
		Log("Run --init on its own in the project directory.");
		return false;
	}
	if(InitProject) return true;
	if((NoConfig && (ConfigFile.GetUsed() || ProjectName.GetUsed())) ||
	   (inspect && (catalog || CleanMode || GlobMode || (ProjectJson && Integration.GetUsed()))))
	{
		Log("Conflicting project options.");
		return false;
	}

	try
	{
		const path file(ConfigFile.GetString());
		HasConfig = !NoConfig && fs::exists(file);
		if(!HasConfig && (ConfigFile.GetUsed() || ProjectName.GetUsed()))
			throw std::runtime_error("Cannot find " + file.generic_string() + ".");

		if(HasConfig)
		{
			if(file.filename() != "opcplusplus.json" || !fs::is_regular_file(file))
				throw std::runtime_error("Expected a path to opcplusplus.json.");
			if(file.has_parent_path()) fs::current_path(file.parent_path());
			Project = opcpp::project::Read(ProjectName.GetString());
			Depend.AddValue("opcplusplus.json");
			if(!CppTarget.GetUsed()) CppTarget = Project.Standard;
			if(!GeneratedDirectory.GetUsed()) GeneratedDirectory = Project.Output;
			for(const auto& dir : Project.Includes) Directories.AddValue(dir);

			// Explicit file inputs keep single-file and session invocations intact.
			if(!Files.GetUsed() && !FileDirectories.GetUsed() && !catalog && !CleanMode && !inspect)
			{
				for(const auto& dir : Project.Headers)
				{
					if(!fs::is_directory(dir))
						throw std::runtime_error("Missing header directory " + dir + ".");
					FileDirectories.AddValue(dir);
				}
				GlobMode = true;
				PrintXml = true;
				SourceMap = true;
			}
		}
		if(!HasConfig && inspect && !Directories.GetUsed())
			Directories.AddValue(".");
		if(!Dialects.GetUsed() && (HasConfig || inspect || Files.GetUsed() || FileDirectories.GetUsed()))
		{
			Dialects.AddValue(Project.Dialect);
			for(const auto& feature : Project.Features) Dialects.AddValue(feature);
		}
		return true;
	}
	catch(const std::exception& error)
	{
		Log(opString("opcplusplus.json: ") + error.what());
		return false;
	}
}

namespace opcpp::project
{
	static void PrintNames(const std::vector<std::string>& names)
	{
		std::cout << '[';
		for(size_t i = 0; i < names.size(); ++i)
			std::cout << (i ? "," : "") << features::Quote(names[i]);
		std::cout << ']';
	}

	static void Describe(const opParameters& p)
	{
		using features::Quote;
		std::vector<std::string> dialects;
		for(const auto& file : p.Dialects) dialects.push_back(file.GetString());
		std::vector<std::string> inputs, includes;
		for(const auto& folder : p.FileDirectories) inputs.push_back(folder.GetString());
		for(const auto& folder : p.Directories) includes.push_back(folder.GetString());

		std::cout << "{\"hasConfig\":" << (p.HasConfig ? "true" : "false")
		          << ",\"root\":" << Quote(std::filesystem::current_path().generic_string())
		          << ",\"name\":" << Quote(p.Project.Name)
		          << ",\"cppStandard\":" << Quote(CppStandardName(p.CppTargetYear))
		          << ",\"generatedDirectory\":" << Quote(p.GeneratedDirectory.GetString())
		          << ",\"projects\":";
		PrintNames(p.Project.Projects);
		std::cout << ",\"dialects\":";
		PrintNames(dialects);
		std::cout << ",\"headerDirectories\":";
		PrintNames(inputs.empty() ? p.Project.Headers : inputs);
		std::cout << ",\"includeDirectories\":";
		PrintNames(includes);
		std::cout << "}\n";
	}

	// These are printable recipes. Never execute a shell or modify a build file.
	static void Integration(const opParameters& p)
	{
		const std::string& tool = p.Integration.GetString();
		const std::string& name = p.Project.Name;
		const std::string command = "opcplusplus --project " + name;
		const std::string target = "opcpp_" + name;
		const std::string output = path(p.GeneratedDirectory.GetString()).generic_string();

		if(tool == "cmake")
		{
			std::cout << "find_program(OPCPP_EXECUTABLE NAMES opcplusplus REQUIRED)\n"
			          << "add_custom_target(" << target << "\n"
			          << "  COMMAND \"${OPCPP_EXECUTABLE}\" --project " << name << "\n"
			          << "  WORKING_DIRECTORY \"${CMAKE_CURRENT_SOURCE_DIR}\"\n"
			          << "  VERBATIM)\n"
			          << "# After defining your C++ target, add the dependency below.\n"
			          << "# add_dependencies(my_app " << target << ")\n";
			return;
		}
		if(tool == "make" || tool == "makefile")
		{
			std::cout << "OPCPP ?= opcplusplus\n.PHONY: " << target << "\n"
			          << target << ":\n\t\"$(OPCPP)\" --project " << name << "\n"
			          << "# Add this prerequisite to objects that include the generated index.\n"
			          << "# main.o: " << target << "\n";
			return;
		}
		if(tool == "ninja")
		{
			std::cout << "rule " << target << "_generate\n  command = " << command << "\n"
			          << "build " << target << ": " << target << "_generate\n"
			          << "# Append | " << target << " to each consuming compile edge.\n";
			return;
		}
		if(tool == "msbuild")
		{
			std::cout << "<Project>\n  <Target Name=\"" << target << "\" BeforeTargets=\"ClCompile\">\n"
			          << "    <Exec WorkingDirectory=\"$(MSBuildThisFileDirectory)\" Command=\"" << command << "\" />\n"
			          << "  </Target>\n</Project>\n";
			return;
		}
		if(output.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./ -") != std::string::npos)
			throw std::runtime_error("Use a simple generated directory name for a shell recipe.");

		const int year = p.CppTargetYear;
		std::string standard = CppStandardName(year);
		if(tool == "msvc")
		{
			if(year < 2014)
				throw std::runtime_error("MSVC has no selectable mode before C++14.");
			if(year > 2020) standard = "c++latest";
			std::cout << "@echo off\n" << command << " || exit /b 1\n"
			          << "if not defined OPCPP_HEADERS set \"OPCPP_HEADERS=.\"\n"
			          << "cl /nologo /EHsc /bigobj /std:" << standard << " /I\"" << output
			          << "\" /I\"%OPCPP_HEADERS%\" main.cpp /Fe:app.exe\n";
			return;
		}
		if(tool != "gcc" && tool != "clang")
			throw std::runtime_error("Choose msvc, gcc, clang, cmake, make, ninja or msbuild.");

		std::cout << "#!/bin/sh\nset -eu\n" << command << "\n"
		          << "CXX=" << (tool == "gcc" ? "g++" : "clang++") << "\n";
		if(year == LatestCpp)
		{
			std::cout << "for std in c++26 c++2c c++23 c++2b c++20; do\n"
			          << "  if \"$CXX\" -std=$std -x c++ -fsyntax-only /dev/null 2>/dev/null; then break; fi\n"
			          << "done\n";
		}
		else
			std::cout << "std=" << standard << "\n";
		std::cout << "\"$CXX\" -std=$std -I\"" << output << "\" -I\"${OPCPP_HEADERS:-.}\" main.cpp -o app\n";
	}
}

bool opParameters::RunProjectCommand() const
{
	try
	{
		if(InitProject)
		{
			opcpp::project::Init();
			Log("Created opcplusplus.json. Put .oh files in Oh and run opcplusplus.");
		}
		else if(ProjectJson)
			opcpp::project::Describe(*this);
		else if(!HasConfig)
			throw std::runtime_error("Run opcplusplus --init before requesting an integration.");
		else
			opcpp::project::Integration(*this);
		return true;
	}
	catch(const std::exception& error)
	{
		Log(opString("Project error: ") + error.what());
		return false;
	}
}
