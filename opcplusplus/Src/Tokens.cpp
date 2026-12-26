///****************************************************************
/// Copyright © 2008 opGames LLC - All Rights Reserved
///
/// Authors: Kevin Depue & Lucas Ellis
///
/// File: Tokens.cpp
/// Date: 11/26/2006
///
/// Description:
///
/// Contains code initializing the data structures that keep track of all tokens,
/// grammars, etc.
///****************************************************************

#include "opCPP.h"

///
/// opTokenMap
///

opString                     opTokenMap::TokenToString[Tokens_MAX];
opHashTable<opString, Token> opTokenMap::StringToToken;
opHashTable<Token, opString> opTokenMap::TokenToDialectModifier;
opString                     opTokenNames::TokenNames[Tokens_MAX];

namespace metaprogramming
{

//initialize token strings meta-program
template<Token current>
struct InitializeTokenStrings
{
	static void MapToken()
	{
		//lets yell if we aren't mapped but should be
		//lets set up the string array...
		//lets set up all the mapping hashes
		//should this token be mapped?
		//TODO: more of this can be made compile time I think.
		if(!TokenFunctions::IsStartEndToken(current))
		{
			//should be mapped
			if(!tokenmapping::IsMapped<current>::value)
			{
				//log an error! point to the token list maybe?
				Log(opString("error: found unmapped token (") + (int)current + ')');

				return;
			}

			// if we have a dialect modifier grammar, register it
			if (tokenmapping::IsDialectModifier<current>::value)
			{
				tokenmapping::RegisterDialectModifier<current>();
			}

			//map the token id string value
			//this says nothing about the friendly name
			opTokenNames::SetTokenName(current,tokenmapping::TokenIdString<current>());

			tokenmapping::RegisterMapping<current>();
		}
	}
};

// binary divide-and-conquer to keep template recursion depth O(log N)
template<int First, int Last>
struct InitializeTokenRange
{
	static void Exec()
	{
		static const int Mid = First + (Last - First) / 2;
		InitializeTokenRange<First, Mid>::Exec();
		InitializeTokenRange<Mid + 1, Last>::Exec();
	}
};

template<int Single>
struct InitializeTokenRange<Single, Single>
{
	static void Exec()
	{
		InitializeTokenStrings<(Token)Single>::MapToken();
	}
};

}

using namespace metaprogramming;

// initialize tokens
void InitTokens()
{
	//iterate over all keywords....
	//throw some string errors if they
	//aren't mapped but should be.
	//I may have made this too complicated
	//possibly...but I don't think so
	InitializeTokenRange<(int)Tokens_MIN, (int)Tokens_MAX - 1>::Exec();
}

