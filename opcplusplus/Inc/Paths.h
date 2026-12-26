///****************************************************************
/// Copyright © 2008 opGames LLC - All Rights Reserved
///
/// Authors: Kevin Depue & Lucas Ellis
///
/// File: Paths.h
/// Date: 12/11/2006
///
/// Description:
///
/// Path Utility Function Header
/// 
/// 
/// 
///****************************************************************

#pragma once

//using namespace boost::filesystem;
using namespace filesystem;

inline path strip_trailing_slash(path p)
{
	while(!p.empty() && p.filename().empty() && p != p.root_path())
	{
		p = p.parent_path();
	}

	return p;
}

inline path normalize_path(path p)
{
	if(p.empty())
		return p;

	return strip_trailing_slash(p.lexically_normal());
}

inline string to_generic_string(const path& p)
{
	return strip_trailing_slash(p).generic_string();
}

inline bool paths_match(const path& a, const path& b)
{
	if(a == b)
		return true;

#if defined(WIN32) || defined(_WIN32)
	//case insensitive comparison for windows
	opString astring = opString(a.generic_string()).ToLower();
	opString bstring = opString(b.generic_string()).ToLower();

	if(astring == bstring)
		return true;
#endif

	return false;
}


inline path to_relative_path(path p, path basepath)
{
	if(p.is_absolute())
	{
		//we need to convert this path, since its complete
		p = normalize_path(p);
		path workingpath = normalize_path(basepath);

		//special case for windows (case insensitive)


		//first make sure the begin are equal, or else return p (absolute)
		//TODO: well...I need to handle the following cases:
		//A - c:\blah.oh B - d:\blah.doh
		//	well...generation is really machine dependent if you switch paths ever.
		//I'd say correct this, then make doh generation non-path based

		path::iterator wend = workingpath.end();
		path::iterator pend = p.end();

		path::iterator pit = p.begin();
		path::iterator wit = workingpath.begin();

		if(pit == pend || wit == wend || !paths_match(*pit,*wit))
			return p;

		while(wit != wend && pit != pend && paths_match(*pit,*wit))
		{
			//go until one is exhausted or a mismatch occurs.

			++pit;
			++wit;
		}

		path newpath;

		//first add the remainder of wit (../'s)
		while(wit != wend)
		{
			newpath /= "..";
			++wit;
		}

		//then add the remainder of the targetted
		while(pit != pend)
		{
			newpath /= *pit;
			++pit;
		}

		if(newpath.empty())
			return path(".");

		return newpath;
	}

	return strip_trailing_slash(p);
}

inline path to_relative_path(path p)
{
	return to_relative_path(p,std::filesystem::current_path());

}


