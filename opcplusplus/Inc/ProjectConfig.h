#pragma once

#include <string>
#include <vector>

namespace opcpp::project
{
	struct Config
	{
		std::string Name = "default";
		std::string Dialect = "opc++directdialect.doh";
		std::string Standard = "c++latest";
		std::string Output = "Generated";
		std::vector<std::string> Features;
		std::vector<std::string> Headers = {"Oh"};
		std::vector<std::string> Includes = {"."};
		std::vector<std::string> Projects;
	};

	void Init();
	Config Read(const std::string& name);
}
