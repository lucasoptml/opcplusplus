///****************************************************************
/// Copyright © 2008 opGames LLC - All Rights Reserved
///
/// Authors: Kevin Depue & Lucas Ellis
///
/// File: main.cpp
/// Date: 11/26/2006
///
/// Description:
///
/// Entry point for the opcpp compiler.
///****************************************************************

//enable benchmark mode (runs x 3000)
// #define BENCHMARK
//enable memory leak checking...
// #define MALLOC_DEBUGGING

#ifdef MALLOC_DEBUGGING
	#define _CRTDBG_MAP_ALLOC
	#include <crtdbg.h>
#endif

#include "opCPP.h"
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

// main function - entry point to app
int main(int argc, char** argv)
{
#ifdef MALLOC_DEBUGGING
	//create a memory checkpoint - because we don't want string literals or static initializations to show up
	//we only want to check things allocated after this checkpoint
	_CrtMemState memorystate;
	_CrtMemCheckpoint(&memorystate);

	//_CrtSetBreakAlloc(337);

	//NOTE: memory tracking
	//can set breakpoints on particular allocations
	//use _CrtSetBreakAlloc(number listed in report);

#endif

	/*=== initialize boost ===*/

	// speed up iostream a bit
	std::ios::sync_with_stdio(false);

	/*=== parse the executable location ===*/

	if (!opPlatform::ParseExeLocation(argv[0]))
		return -1;

	/*=== parse cmd params ===*/

	opParameters&    p = opParameters::GetWritable();
	vector<opString> params;

	// -session is a stdio front end for repeated checks against a fixed
	// dialect. Keep startup messages on stderr.
	const bool session = argc > 1 && parameters::OptionName(argv[1]) == "session";
	if (session)
	{
		opLog::SetStream(std::cerr);
#ifdef _WIN32
		if (_setmode(_fileno(stdout), _O_BINARY) == -1) return 1;
#endif
	}
	for (int i = session ? 2 : 1; i < argc; i++)
	{
		const auto name = parameters::OptionName(argv[i]);
		if(name == "available-features-json" || name == "project-json" || name == "integration")
			opLog::SetStream(std::cerr);
		params.push_back(opString(argv[i]));
	}
	p.Init(params);

	if (!p.Parse())
		return -1;

	if(p.Help)
	{
		opParameters::Destroy();
		return 0;
	}

	/*=== handle beta builds ===*/

	// If this is an expired beta build, terminate.
	if ( opBetaSupport::IsBetaBuild() && opBetaSupport::BetaExpired() )
	{
		opBetaSupport::PrintBetaExpiredString();

		return -1;
	}

	/*=== if we're to print compiler version, do it and quit ===*/

	if (p.Version)
	{
		opVersion::PrintVersion();

		return 0;
	}

	if(p.InitProject || p.ProjectJson || p.Integration.GetUsed())
	{
		if(session) { Log("Project commands cannot run in a compiler session."); return 1; }
		const bool ok = p.RunProjectCommand();
		opParameters::Destroy();
		return ok ? 0 : 1;
	}

	/*=== initialize the driver and compile the code ===*/

	opDriver driver;

	driver.Initialize();
	if(p.AvailableFeatures || p.AvailableFeaturesJson)
	{
		if(session) { Log("Feature discovery cannot be combined with --session."); return 1; }
		const bool ok = driver.ListFeatures(p);
		opParameters::Destroy();
		return ok ? 0 : 1;
	}
	std::ostringstream reports;
	if (session)
	{
		if (!p.NormalMode || !p.Force || !p.Silent || p.CleanMode || p.GlobMode || p.PrintTree)
		{
			Log("Use --session --silent --force with --oh or --ohd and a fixed dialect.");
			return 1;
		}
		opLog::SetStream(reports);
	}
		
#ifdef BENCHMARK
	for(int loop = 0; loop < 3000; loop++)
#endif
	{
		// try to convert the input source
		const bool ok = driver.Convert(p, session ? &reports : nullptr);
		if (session) opLog::SetStream(std::cerr);
		if (!ok)
		{
			if (session) opDriver::Reply(reports, "error", 1);
			return 1;
		}
	}

	//TODO: memory freeing fixes:
	//		has issues with...
	//1. ParseErrors Array
	//2. opParameters (need to create and delete)

#ifdef MALLOC_DEBUGGING
	_CrtMemDumpAllObjectsSince(&memorystate);
#endif

	opParameters::Destroy();

	return 0;
}

