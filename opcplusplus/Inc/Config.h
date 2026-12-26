///****************************************************************
/// Copyright © 2008 opGames LLC - All Rights Reserved
///
/// Authors: Kevin Depue & Lucas Ellis
///
/// File: Config.h
/// Date: 03/13/2007
///
/// Description:
///
/// Configuration-related code. 
///****************************************************************

//platform detection
#if defined(WIN32) || defined(_WIN32) || defined(WIN64) || defined(_WIN64)
	#define PLATFORM_WINDOWS
#else
	#define PLATFORM_LINUX
#endif

//check for stuff
#ifdef _INC_WINDOWS
	#error dont use windows.h!
#endif

//special library settings
#ifdef PLATFORM_WINDOWS
//	#define BOOST_FILESYSTEM_NO_LIB
#endif


