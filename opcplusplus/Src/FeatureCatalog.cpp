// Read the same top-level declarations as the compiler. Discovery never
// expands macros, registers notes, compiles scripts or writes generated files.
#include "opCPP.h"
#include <map>
#include <set>

namespace opcpp::features
{
	using Names = std::set<std::string>;

	struct Declaration
	{
		bool Provides;
		std::string Name;
		std::string Description;
	};

	struct Feature
	{
		std::vector<Declaration> Declarations;
		std::set<path> Includes;
		std::string Description;
		std::string Error;
		int MinimumCpp = 0;
		bool Experimental = false;
		bool Reading = false;
	};

	struct Result
	{
		Names Provides, Needs, Missing, Conflicts;
		int MinimumCpp = 0;
		bool Selected = false;
		bool Available = false;

		void PrintJson(const path& file, const std::string& name, const Feature& feature) const;
		void PrintText(const std::string& name, const Feature& feature) const;

		bool Compatible(int target) const
		{
			return Missing.empty() && Conflicts.empty() && (!target || MinimumCpp <= target);
		}

		void Apply(const Feature& feature, const Names& selected)
		{
			MinimumCpp = (std::max)(MinimumCpp, feature.MinimumCpp);
			for(const auto& declaration : feature.Declarations)
			{
				const auto& name = declaration.Name;
				if(declaration.Provides)
				{
					if(!Provides.insert(name).second || selected.count(name))
						Conflicts.insert(name);
				}
				else if(!Provides.count(name))
				{
					Needs.insert(name);
					if(!selected.count(name))
						Missing.insert(name);
				}
			}
		}
	};

	static std::string Quote(const std::string& text)
	{
		return "\"" + EscapeJsonString(text) + "\"";
	}

	static std::string JsonStandard(int year)
	{
		return year ? Quote(CppStandardName(year)) : "null";
	}

	static std::string List(const Names& names, bool json)
	{
		std::string out;
		for(const auto& name : names)
		{
			if(!out.empty()) out += ", ";
			out += json ? Quote(name) : name;
		}
		return json ? "[" + out + "]" : out;
	}

	static path FullPath(const path& file)
	{
		return normalize_path(std::filesystem::absolute(file));
	}

	class Catalog
	{
	public:
		bool Print(const opParameters& params, const std::vector<path>& roots);

	private:
		const Feature& Read(const path& file);
		void Scan(const path& directory);
		std::map<path, Feature> Files;
		std::map<path, std::string> Candidates;
	};

	const Feature& Catalog::Read(const path& file)
	{
		auto [it, added] = Files.try_emplace(file);
		Feature& feature = it->second;
		if(!added)
		{
			if(feature.Reading)
				feature.Error = "Circular dialect include at " + file.generic_string();
			return feature;
		}

		std::error_code ec;
		if(!std::filesystem::is_regular_file(file, ec) || !std::ifstream(file, std::ios::binary))
		{
			feature.Error = "Cannot read dialect " + file.generic_string();
			return feature;
		}

		// Included files stop after PreParse. Copy just the metadata before
		// visiting other files, without keeping a forest of syntax trees.
		opError::Clear();
		std::unique_ptr<DialectFileNode> root(FileNode::Load<DialectFileNode>(
			file.generic_string(), opScanner::SM_DialectMode, true));
		if(opError::HasErrors())
		{
			opError::Print();
			opError::Clear();
			feature.Error = "Invalid dialect declarations in " + file.generic_string();
			return feature;
		}

		feature.Experimental = file.parent_path().filename() == "experimental";
		feature.Reading = true;
		for(auto child = root->GetBegin(); child != root->GetEnd(); ++child)
		{
			if(auto* declaration = node_cast<DialectCapabilityNode>(*child))
			{
				feature.MinimumCpp = (std::max)(feature.MinimumCpp, declaration->MinimumCpp);
				std::string description = declaration->Description.GetString();
				for(const auto& name : declaration->Names)
					feature.Declarations.push_back({declaration->Provides, name.GetString(), description});
				if(declaration->Provides && !description.empty())
					feature.Description = description;
			}
			else if(auto* include = node_cast<OPIncludeNode>(*child))
			{
				const auto dependency = FullPath(include->GetFullFileString().GetString());
				const auto& included = Read(dependency);
				if(!included.Error.empty())
				{
					feature.Error = included.Error;
					break;
				}
				feature.Experimental |= included.Experimental;
				feature.MinimumCpp = (std::max)(feature.MinimumCpp, included.MinimumCpp);
				feature.Includes.insert(dependency);
				feature.Includes.insert(included.Includes.begin(), included.Includes.end());
				feature.Declarations.insert(feature.Declarations.end(),
					included.Declarations.begin(), included.Declarations.end());
				if(feature.Description.empty()) feature.Description = included.Description;
			}
		}
		feature.Reading = false;
		return feature;
	}

	void Catalog::Scan(const path& directory)
	{
		namespace fs = std::filesystem;
		std::error_code ec;
		const auto root = FullPath(directory);
		fs::recursive_directory_iterator it(root, fs::directory_options::skip_permission_denied, ec), end;
		while(!ec && it != end)
		{
			const auto& file = it->path();
			if(it->is_regular_file(ec) && file.extension() == ".doh")
				Candidates.try_emplace(file, file.lexically_relative(root).generic_string());
			it.increment(ec);
		}
	}

	void Result::PrintJson(const path& file, const std::string& name, const Feature& feature) const
	{
		std::cout << "\n{\"name\":" << Quote(name) << ",\"path\":" << Quote(file.generic_string())
		          << ",\"minimumCpp\":" << JsonStandard(feature.MinimumCpp)
		          << ",\"experimental\":" << (feature.Experimental ? "true" : "false")
		          << ",\"description\":" << Quote(feature.Description)
		          << ",\"implements\":" << List(Provides,true)
		          << ",\"requires\":" << List(Needs,true)
		          << ",\"missing\":" << List(Missing,true)
		          << ",\"conflicts\":" << List(Conflicts,true)
		          << ",\"selected\":" << (Selected ? "true" : "false")
		          << ",\"compatible\":" << (Available ? "true" : "false")
		          << ",\"error\":" << Quote(feature.Error) << ",\"descriptions\":{";
		bool firstDescription = true;
		Names documented;
		for(const auto& declaration : feature.Declarations)
		{
			if(!declaration.Provides || declaration.Description.empty() ||
			   !documented.insert(declaration.Name).second) continue;
			if(!firstDescription) std::cout << ',';
			firstDescription = false;
			std::cout << Quote(declaration.Name) << ':' << Quote(declaration.Description);
		}
		std::cout << "}}";
	}

	void Result::PrintText(const std::string& name, const Feature& feature) const
	{
		const char* status = Selected ? "selected" : Available ? "available" : "unavailable";
		std::cout << '[' << status << "] " << name;
		if(feature.Experimental) std::cout << " [experimental]";
		if(feature.MinimumCpp) std::cout << " [" << CppStandardName(feature.MinimumCpp) << "+]";
		std::cout << "  " << feature.Description << '\n';
		if(!Provides.empty()) std::cout << "  implements " << List(Provides,false) << '\n';
		if(!Needs.empty()) std::cout << "  requires " << List(Needs,false) << '\n';
		if(!Missing.empty()) std::cout << "  missing " << List(Missing,false) << '\n';
		if(!Conflicts.empty()) std::cout << "  conflicts " << List(Conflicts,false) << '\n';
		if(!feature.Error.empty()) std::cout << "  " << feature.Error << '\n';
	}

	bool Catalog::Print(const opParameters& params, const std::vector<path>& roots)
	{
		bool json = params.AvailableFeaturesJson;
		const int target = params.CppTargetYear;
		for(const auto& dir : params.Directories.GetValues())
			Scan(dir.GetString());

		Result selection;
		std::set<path> selected;
		for(const auto& root : roots)
		{
			auto file = FullPath(root);
			if(!Candidates.count(file)) Scan(file.parent_path());
			selected.insert(file);
			const auto& feature = Read(file);
			if(!feature.Error.empty())
			{
				Log(feature.Error);
				return false;
			}
			selected.insert(feature.Includes.begin(), feature.Includes.end());
			selection.Apply(feature, {});
		}
		if(Candidates.empty() && roots.empty() && !params.Directories.GetUsed())
			Scan(".");

		const bool targetExceeded = target && selection.MinimumCpp > target;
		if(json)
		{
			std::cout << "{\"schemaVersion\":1,\"roots\":[";
			for(size_t i = 0; i < roots.size(); ++i)
				std::cout << (i ? "," : "") << Quote(FullPath(roots[i]).generic_string());
			std::cout << "],\"capabilities\":" << List(selection.Provides,true)
			          << ",\"missing\":" << List(selection.Missing,true)
			          << ",\"conflicts\":" << List(selection.Conflicts,true)
			          << ",\"minimumCpp\":" << JsonStandard(selection.MinimumCpp)
			          << ",\"targetCpp\":" << JsonStandard(target)
			          << ",\"targetExceeded\":" << (targetExceeded ? "true" : "false")
			          << ",\"features\":[";
		}
		else
		{
			if(!roots.empty()) std::cout << "Selected capabilities: " << List(selection.Provides,false) << '\n';
			if(selection.MinimumCpp) std::cout << "Minimum: " << CppStandardName(selection.MinimumCpp) << '\n';
			if(target) std::cout << "Target: " << CppStandardName(target) << '\n';
			if(targetExceeded) std::cout << "Selected dialects require a newer C++ standard.\n";
			if(!selection.Missing.empty()) std::cout << "Missing: " << List(selection.Missing,false) << '\n';
			if(!selection.Conflicts.empty()) std::cout << "Duplicate providers: " << List(selection.Conflicts,false) << '\n';
		}

		const Names empty;
		bool first = true;
		for(const auto& [file, name] : Candidates)
		{
			const auto& feature = Read(file);
			if(feature.Declarations.empty() && !feature.MinimumCpp && feature.Error.empty()) continue;

			// Hide a compatibility wrapper when it forwards to the same
			// filename in the experimental directory.
			if(feature.Includes.count(file.parent_path() / "experimental" / file.filename())) continue;

			Result result;
			result.Selected = selected.count(file) != 0;
			result.Apply(feature, result.Selected ? empty : selection.Provides);
			if(result.Selected)
			{
				for(const auto& capability : selection.Provides)
					if(!selection.Missing.count(capability)) result.Missing.erase(capability);
			}
			result.Available = !result.Selected && selection.Compatible(target) &&
				result.Compatible(target) && feature.Error.empty();
			if(json)
			{
				if(!first) std::cout << ',';
				first = false;
				result.PrintJson(file, name, feature);
			}
			else
				result.PrintText(name, feature);
		}
		if(json) std::cout << "\n]}\n";
		return selection.Compatible(target);
	}
}

bool opDriver::ListFeatures(const opParameters& p)
{
	opMemoryTracker memorytracker;
	opIncludePaths::Reset();
	if(!ValidateDialectFiles(p)) return false;
	opcpp::features::Catalog catalog;
	return catalog.Print(p, GetDialectFiles());
}
