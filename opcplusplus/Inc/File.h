///****************************************************************
/// Copyright © 2008 opGames LLC - All Rights Reserved
///
/// Authors: Kevin Depue & Lucas Ellis
///
/// File: File.h
/// Date: 11/05/2007
///
/// Description:
///
/// File
///****************************************************************

#ifndef OPCPP_FILE
#define OPCPP_FILE

#include <stdio.h>

#include <filesystem>
#include "IncludePaths.h"


class FileReadStream
{
public:
	FileReadStream(const opString& filename) : name(filename)
	{
		file = fopen(filename.GetCString(),"rb");
	}
	
	~FileReadStream()
	{
		if (file) fclose(file);
	}
	
	bool IsOpen()
	{
		return file != NULL;
	}

	template<class type>
	void ReadToContainer(type& c)
	{
		int size = (int)std::filesystem::file_size(name.GetString());
		
		c.Resize(size);
		
		if(size > 0 && fread(&c[0],sizeof(char),size,file) != static_cast<size_t>(size))
			throw std::runtime_error("Could not read complete opC++ input");
		opIncludePaths::Record(name.GetString(), size ? &c[0] : "", size);
	}
	
private:
	opString name;
	FILE* file;
};


class FileWriteStream
{
public:
	FileWriteStream() : file(NULL)
	{
	}

	FileWriteStream(const opString& filename) : name(filename)
	{
		file = fopen(filename.GetCString(),"wb");
	}

	~FileWriteStream()
	{
		if(file)
			fclose(file);
	}

	bool IsOpen()
	{
		return file != NULL;
	}

	bool is_open()
	{
		return IsOpen();
	}

	template<class type>
	friend FileWriteStream& operator << (FileWriteStream& stream, const type& data)
	{
		stream.Write(data);

		return stream;
	}

	void Write(const opString& s)
	{
		fwrite(&s[0],1,s.Length(),file);
	}

	void Write(const char& s)
	{
		fwrite(&s,sizeof(char),1,file);
	}

private:
	opString name;
	FILE*    file;
};

#endif//OPCPP_FILE


