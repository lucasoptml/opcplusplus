//****************************************************************
// Copyright © 2008 opGames LLC - All Rights Reserved
//
// Authors: Kevin Depue & Lucas Ellis
//
// File: xml_archiver.doh
// Date: 10/30/2007
//
// Description:
//
// Xml Load/Save Visitors for opC++
//****************************************************************

//Requires: opC++ Standard, Compact or Direct dialect
//			opinclude "opc++dialect.doh" first!
//			
//			Before the source index is included:
//			#define OPCPP_TINYXML2_SOURCE  // OPCPP_TINYXML_SOURCE still works
//
//Usage:
//		Dialect:
//			opinclude "visitors/xml_archiver.doh"
//		Saving:
//			opcpp::visitors::xml_save_archiver visitor(output text stream, root tag name );
//			visitor.save(data,tag);
//			visitor.save(data);
//		Loading:
//			opcpp::visitors::xml_load_archiver visitor(input text stream, root tag name );
//			visitor.load(data,tag);
//			visitor.load(data);

code heading
{
	#ifndef OPCPP_XML_SERIALIZE_DOH
	#define OPCPP_XML_SERIALIZE_DOH

	#include <iostream>
	#include <map>
	#include <string>
	#include <sstream>
	#include <limits>
	#include <iterator>
	#include <cstring>
	#include <locale>
	#include <iomanip>
	#include <vector>
	#ifdef OPCPP_CXX17
		#include <charconv>
	#endif
}

// By default the generated files are self-contained, as in the original
// visitor. Define OPCPP_TINYXML2_EXTERNAL to use a separately linked library.
verbatim code heading
{
	#ifdef OPCPP_TINYXML2_EXTERNAL
		#include <tinyxml2.h>
	#else
		opinclude "../../headers/tinyxml2/tinyxml2.h"
	#endif
};

verbatim code source
{
	#if (defined(OPCPP_TINYXML_SOURCE) || defined(OPCPP_TINYXML2_SOURCE)) && !defined(OPCPP_TINYXML2_EXTERNAL)
		opinclude "../../headers/tinyxml2/tinyxml2.cpp"
	#endif
};

//=========================================================================================
// XML notes:
// Save - here we need to pass around an indention value (or store actually) and an ostream
//        should create tags and values using objects
// Load - use TinyXML-2 to look for tags within nodes
//
// All  - theres no such thing as an unnamed type here,
//        we need to restructure it in a way that applies
//        the names as tags, and the container tags
//		  externally.
//=========================================================================================

namespace opcpp
{
	namespace visitors
	{
		// Consists of these visitor states:
		//	Visitor   - base visitor
		//	Fields    - named fields - handles transient, derives from Data
		//	Container - container visitor, derives from Data
		//	Pointer   - pointer visitor - handles pointers
		//	Data      - unnamed fields

		//Xml Save Visitor - the class you should use.
		class xml_save_archiver;

		using std::string;
		using std::ostream;
		using std::istream;
		using namespace opcpp::accessors;
		using opcpp::base::visitor_base;
		using std::map;

		using TiXmlElement = ::tinyxml2::XMLElement;
		using TiXmlDocument = ::tinyxml2::XMLDocument;
		using opcpp::base::class_base;
		using opcpp::base::struct_base;
		using opcpp::registration::class_type;

		class xml_load_archiver;
		namespace detail
		{
			inline void xml_invalid(xml_load_archiver& root, TiXmlElement* element);

			template<class T>
			inline void xml_write_number(ostream& out, T value)
			{
			#ifdef OPCPP_CXX17
				char buffer[96];
				const auto result = std::to_chars(buffer, buffer + sizeof(buffer), value);
				if (result.ec == std::errc()) out.write(buffer, result.ptr - buffer);
				else out.setstate(std::ios::failbit);
			#else
				std::ostringstream formatted;
				formatted.imbue(std::locale::classic());
				formatted << std::setprecision(std::numeric_limits<T>::max_digits10) << value;
				out << formatted.str();
			#endif
			}

			inline void xml_write_text(ostream& out, const string& text)
			{
				size_t start = 0;
				for (size_t i = 0; i < text.size(); ++i)
				{
					const char* entity = nullptr;
					switch (text[i])
					{
					case '&': entity = "&amp;"; break;
					case '<': entity = "&lt;"; break;
					case '>': entity = "&gt;"; break;
					case '"': entity = "&quot;"; break;
					case '\'': entity = "&apos;"; break;
					case '\r': entity = "&#13;"; break;
					default:
						if (static_cast<unsigned char>(text[i]) < 32 && text[i] != '\n' && text[i] != '\t')
						{
							out.setstate(std::ios::failbit);
							return;
						}
						continue;
					}
					out.write(text.data() + start, i - start);
					out << entity;
					start = i + 1;
				}
				out.write(text.data() + start, text.size() - start);
			}

			inline bool xml_read(const char* text, string& out)
			{
				out = text ? text : "";
				return true;
			}

			template<class T>
			inline bool xml_read(const char* text, T& out)
			{
				if (!text) return false;
				T value{};
			#ifdef OPCPP_CXX17
				const char* end = text + std::strlen(text);
				while (text < end && std::strchr(" \n\r\t", *text)) ++text;
				while (text < end && std::strchr(" \n\r\t", end[-1])) --end;
				if (text < end && *text == '+')
				{
					++text;
					if (text == end || *text == '-') return false;
				}
				auto r = std::from_chars(text, end, value);
				if (r.ec != std::errc() || r.ptr != end) return false;
			#else
				std::istringstream input(text);
				input.imbue(std::locale::classic());
				if (!(input >> value) || !(input >> std::ws).eof()) return false;
			#endif
				out = value;
				return true;
			}

			inline bool xml_read(const char* text, bool& out)
			{
				if (!text) return false;
				if (std::strcmp(text, "true") == 0) { out = true; return true; }
				if (std::strcmp(text, "false") == 0) { out = false; return true; }
				int value{};
				if (!xml_read(text, value) || (value != 0 && value != 1)) return false;
				out = value != 0;
				return true;
			}

			inline void xml_read_bytes(xml_load_archiver& root, TiXmlElement* node,
				const string& text, unsigned char* bytes, size_t size)
			{
				std::istringstream input(text);
				input.imbue(std::locale::classic());
				std::vector<unsigned char> tmp(size);
				for (size_t i = 0; i < size; ++i)
				{
					unsigned int n;
					if (!(input >> n) || n > 255) { xml_invalid(root, node); return; }
					tmp[i] = static_cast<unsigned char>(n);
				}
				if (!(input >> std::ws).eof()) { xml_invalid(root, node); return; }
				if (size) std::memcpy(bytes, tmp.data(), size);
			}

			//we have multiple values in this tag
			struct xml_save_tag
			{
				xml_save_tag(xml_save_archiver& v, member_info& i);
				xml_save_tag(xml_save_archiver& v, const char* t);
				~xml_save_tag();
				
			private:
				xml_save_archiver& visitor;
				const char*	    tag;
			};

			//we have a single value in this tag
			struct xml_save_value
			{
				xml_save_value(xml_save_archiver& v, member_info& i);
				xml_save_value(xml_save_archiver& v, const char* t);
				~xml_save_value();

			private:
				xml_save_archiver&	visitor;
				const char*		tag;
			};

			//Xml Save Data Visitor - assumes the fields have names!
			class xml_save_data_visitor : public visitor_base
			{
			public:
				xml_save_data_visitor(ostream& o, xml_save_archiver& r) : file(o), root(&r) {}
				xml_save_data_visitor(ostream& o) : file(o) {}

				template<class T>
				void serialize_value(const T& value)
				{
					xml_write_number(file, value);
				}

				void serialize_string(const string& value)
				{
					xml_write_text(file, value);
				}

				void visit(bool_info& info)
				{
					serialize_value( (int) info.get_bool() ? 1 : 0 );
				}

				//int
				void visit(int_info& info)
				{
					serialize_value(info.get_int());
				}

				//string
				void visit(string_info& info)
				{
					serialize_string(info.get_string());
				}

				//float
				void visit(float_info& info)
				{
					serialize_value(info.get_float());
				}

				//double
				void visit(double_info& info)
				{
					serialize_value(info.get_double());
				}

				//bytes
				void visit(bytes_info& info)
				{
					size_t num = info.type_size();
					
					unsigned char* current = (unsigned char*)info.address();

					for (size_t i = 0; i < num; ++i)
					{
						xml_write_number(file, static_cast<unsigned int>(current[i]));
						file.put(' ');
					}
				}

				//enum
				void visit(enum_info& info)
				{
					int value{};
					info.to_int(value);

					serialize_value(value);
				}

				//struct
				void visit(struct_info& info);

				//class
				void visit(class_info& info);

				//container
				void visit(value_container_info& info);

				//map
				void visit(key_container_info& info);

				//pair
				void visit(pair_info& info);

				//pointer
				void visit(raw_pointer_info& info);

				//array
				void visit(array_info& info)
				{
					if(!info.is_serializable())
						return;

					member_info* inner = info.get_inner();

					size_t num = info.size();
					for(size_t i = 0; i < num; i++)
					{
						info.set_current(i);
						
						xml_save_tag xmltag(*root,info);

						inner->visit(*this);
					}
				}

			protected:
				friend class opcpp::visitors::xml_save_archiver;

				xml_save_archiver* root;
				ostream&		   file;
			};

			//NOTE: could easily be a template class.
			//Xml Save Field Visitor - applied to serialize named fields
			class xml_save_field_visitor : public xml_save_data_visitor
			{
			public:
				xml_save_field_visitor(ostream& o, xml_save_archiver& root) 
					: 
					xml_save_data_visitor(o,root)
				{}

				xml_save_field_visitor(ostream& o)
					:
					xml_save_data_visitor(o)
				{}

				typedef xml_save_data_visitor super;

				//bool
				void visit(bool_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

				//int
				void visit(int_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

				//string
				void visit(string_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

				//float
				void visit(float_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}
				
				//double
				void visit(double_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

				//bytes
				void visit(bytes_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

				//enum
				void visit(enum_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

				//struct
				void visit(struct_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_tag xmltag(*root,info);
						super::visit(info);
					}
				}

				//class
				void visit(class_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_tag xmltag(*root,info);
						super::visit(info);
					}
				}

				//container
				void visit(value_container_info& info)
				{
					if(!info.is_transient())
					{
						//xml_save_tag xmltag(*root,info);
						super::visit(info);
					}
				}
				
				//map
				void visit(key_container_info& info)
				{
					if(!info.is_transient())
					{
						//xml_save_tag xmltag(*root,info);
						super::visit(info);
					}
				}

				//pointer
				void visit(raw_pointer_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_tag xmltag(*root,info);
						super::visit(info);
					}
				}
				
				//pointer
				void visit(pair_info& info)
				{
					if(!info.is_transient())
					{
						xml_save_tag xmltag(*root,info);
						super::visit(info);
					}
				}

				//arrays
				void visit(array_info& info)
				{
					if(!info.is_transient())
					{
						//xml_save_value xmltag(*root,info);
						super::visit(info);
					}
				}

			};

			//Xml Save Pointer Visitor - applied to serialize pointer types
			class xml_save_pointer_visitor : public visitor_base
			{
			public:
				xml_save_pointer_visitor(ostream& f, xml_save_archiver& r, raw_pointer_info& p)
					: 
					pointer(p), 
					file(f), 
					root(r) 
				{}

				//pointer to struct
				void visit(struct_info& info);

				//pointer to class
				void visit(class_info& info);

			protected:
				xml_save_archiver&  root;
				ostream&		 file;
				raw_pointer_info&	 pointer;
			};

			//Xml Save Container Visitor - applied to serialize container contents
			class xml_save_container_visitor : public xml_save_data_visitor
			{
			public:
				xml_save_container_visitor(ostream& f, xml_save_archiver& root, value_container_info& c) 
					: 
					xml_save_data_visitor(f,root),
					container(c)
				{}

				typedef xml_save_data_visitor super;

				void visit(bool_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}

				void visit(int_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}

				void visit(string_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}

				void visit(float_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}
				
				void visit(double_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}

				void visit(bytes_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}

				void visit(enum_info& info)
				{
					for(bool i = container.begin(); i; i = container.increment())
					{
						xml_save_value xmlvalue(*root,container);
						super::visit(info);
					}
				}

				void visit(struct_info& info);

				void visit(class_info& info);

				//a container of containers
				void visit(value_container_info& info);

				//a container of maps
				void visit(key_container_info& info);

				//pointers
				void visit(raw_pointer_info& info);

				//pairs
				void visit(pair_info& info);

			protected:
				value_container_info& container;
			};		

		}

		using detail::xml_save_container_visitor;
		using detail::xml_save_data_visitor;
		using detail::xml_save_field_visitor;
		using detail::xml_save_pointer_visitor;
		using detail::xml_save_tag;
		using detail::xml_save_value;

		/// \brief Archiver for saving data to xml.

		/// This archiver is able to save most any reflectable data type directly,
		/// including built-ins, stl, opclass, opstructs, and openums.
		/// 
		/// Use with xml_load_archiver to load and save data using xml.
		/// 
		/// This archiver writes directly to the stream and should have very good performance.
		///
		class xml_save_archiver
		{
		public:
			
			///
			/// \brief The constructor, pass in an output stream and the root xml tag.
			/// 
			xml_save_archiver(ostream& stream, const char* root_tag)
				: 
				pointercount(0), 
				datavisitor(stream), 
				fieldvisitor(stream),
				file(stream),
				indention(0),
				root(root_tag)
			{
				datavisitor.root  = this;
				fieldvisitor.root = this;

				{
					//write the xml header
					stream << "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" << '\n' << '\n';
				}
				
				stream << '<' << root << '>' << '\n';
				indent();
			}
			
			/// 
			/// \brief Destructor
			/// 
			~xml_save_archiver()
			{
				deindent();
				file << "</" << root << '>' << '\n' << '\n';
			}
			
			///
			/// \brief Save a class object, it will output all its members directly within the root tag.
			///
			/// Since it outputs directly nested within the root tag, you should only save a single object
			/// using this method.
			/// 
			void save(opcpp::base::class_base& object)
			{
				save(&object);
			}

			/// 
			/// \brief Save a class object, it will output all its members directly within the root tag.
			///
			/// The un-tagged load function in xml_load_archiver should be used opposite this.
			/// 
			void save(opcpp::base::class_base* object)
			{
				object->visit_data_members(fieldvisitor);
			}
			
			/// 
			/// \brief Save a value to xml - this may be anything except references.
			///
			/// This function takes a tag - which should be unique if you intend to save multiple pieces of data.
			/// 
			template<class T>
			void save(T& value, const char* tag)
			{
				opcpp::fields::temp_field field(tag);
				opcpp::accessors::build_accessor(value,field).visit(fieldvisitor);
				
			}
			
		private:
			bool HasPointer(void* pointer, int& index)
			{
				pointermaptype::iterator it	 = pointermap.find(pointer);
				pointermaptype::iterator end = pointermap.end();

				if(it != end)
				{
					index = (*it).second;
					return true;
				}

				index = pointercount;
				pointermap.insert( pointermaptype::value_type(pointer,pointercount) );
				++pointercount;

				return false;
			}

			void indent()
			{
				++indention;
			}

			void deindent()
			{
				--indention;
			}

			// Value tags keep their text on the same line. Container tags
			// terminate the line and indent the next level.
			void write_tag(const char* name, bool closing, bool value)
			{
				const int tabs = closing && value ? 0 : indention;
				const bool newline = closing || !value;
			#ifdef OPCPP_FAST_XML_TAGS
				char buf[256];
				const size_t len = std::strlen(name);
				if (tabs >= 0 && size_t(tabs) <= sizeof(buf) - 4 &&
				    len <= sizeof(buf) - 4 - size_t(tabs))
				{
					std::memset(buf, '\t', size_t(tabs));
					char* p = buf + tabs;
					*p++ = '<';
					if (closing) *p++ = '/';
					std::memcpy(p, name, len);
					p += len;
					*p++ = '>';
					if (newline) *p++ = '\n';
					file.write(buf, p - buf);
					return;
				}
			#endif
				for (int i = 0; i < tabs; ++i) file << "\t";
				if (closing) file << "</";
				else file << '<';
				file << name << '>';
				if (newline) file << '\n';
			}

			friend struct detail::xml_save_tag;
			friend struct detail::xml_save_value;
			
			friend class detail::xml_save_data_visitor;
			friend class detail::xml_save_field_visitor;
			friend class detail::xml_save_container_visitor;
			friend class detail::xml_save_pointer_visitor;
			
			xml_save_data_visitor	datavisitor;
			xml_save_field_visitor	fieldvisitor;
			ostream&				file;
			
			//indention
			int indention;

			const char* root;

			//pointer to index map.
			typedef map<void*,int>	pointermaptype;
			pointermaptype			pointermap;
			int						pointercount;
		};

		inline xml_save_value::xml_save_value(xml_save_archiver& v, member_info& info)
			:
			visitor(v)
		{
			tag = info.member_name();
			tag = tag ? tag : "Value";

			visitor.write_tag(tag, false, true);
		}

		inline xml_save_value::xml_save_value(xml_save_archiver& v, const char* t)
			:
			tag(t),
			visitor(v)
		{
			visitor.write_tag(tag, false, true);
		}

		inline xml_save_value::~xml_save_value()
		{
			visitor.write_tag(tag, true, true);
		}

		inline xml_save_tag::xml_save_tag(xml_save_archiver& v, member_info& info) : visitor(v)
		{
			tag = info.member_name();
			tag = tag ? tag : "Value";

			visitor.write_tag(tag, false, false);
			visitor.indent();
		}

		inline xml_save_tag::xml_save_tag(xml_save_archiver& v, const char* t) : tag(t), visitor(v)
		{
			visitor.write_tag(tag, false, false);
			visitor.indent();

		}

		inline xml_save_tag::~xml_save_tag()
		{
			visitor.deindent();
			visitor.write_tag(tag, true, false);
		}

		//struct
		inline void xml_save_data_visitor::visit(struct_info& info)
		{
			xml_save_field_visitor visitor(file,*root);
			info.visit_data_members(visitor);
		}

		//class
		inline void xml_save_data_visitor::visit(class_info& info)
		{
			xml_save_field_visitor visitor(file,*root);
			info.visit_data_members(visitor);
		}

		inline void xml_save_data_visitor::visit(pair_info& info)
		{
			xml_save_field_visitor visitor(file,*root);
			
			{
				//First
				xml_save_tag firsttag(*root,"First");
				info.get_first()->visit(visitor);
			}

			{
				//Second
				xml_save_tag secondtag(*root,"Second");
				info.get_second()->visit(visitor);
			}
		}

		inline void xml_save_container_visitor::visit(struct_info& info)
		{
			xml_save_field_visitor& visitor = root->fieldvisitor;

			for(bool i = container.begin(); i; i = container.increment())
			{
				xml_save_tag xmltag(*root,container);

				info.visit_data_members(visitor);
			}
		}

		inline void xml_save_container_visitor::visit(class_info& info)
		{
			xml_save_field_visitor& visitor = root->fieldvisitor;

			for(bool i = container.begin(); i; i = container.increment())
			{
				xml_save_tag xmltag(*root,container);

				info.visit_data_members(visitor);
			}
		}

		//a container of containers
		inline void xml_save_container_visitor::visit(value_container_info& info)
		{
			xml_save_data_visitor& visitor = root->datavisitor;

			for(bool i = container.begin(); i; i = container.increment())
			{
				xml_save_tag xmltag(*root,container);

				info.visit(visitor);
			}
		}

		//a container of containers
		inline void xml_save_container_visitor::visit(pair_info& info)
		{
			xml_save_data_visitor& visitor = root->datavisitor;

			for(bool i = container.begin(); i; i = container.increment())
			{
				xml_save_tag xmltag(*root,container);

				info.visit(visitor);
			}
		}

		//a container of maps
		inline void xml_save_container_visitor::visit(key_container_info& info)
		{
			xml_save_data_visitor& visitor = root->datavisitor;

			for(bool i = container.begin(); i; i = container.increment())
			{
				xml_save_tag xmltag(*root,container);

				info.visit(visitor);
			}
		}

		//pointers
		inline void xml_save_container_visitor::visit(raw_pointer_info& info)
		{
			xml_save_pointer_visitor visitor(file,*root,info);

			for(bool i = container.begin(); i; i = container.increment())
			{
				xml_save_tag xmltag(*root,container);

				info.get_inner()->visit(visitor);
			}
		}

		inline void xml_save_data_visitor::visit(value_container_info& info)
		{
			if(!info.is_serializable())
				return;
			
			//pass this to a new container visitor...
			xml_save_container_visitor visitor(file,*root,info);

			//save the elements (efficiently)
			info.get_inner()->visit(visitor);
		}


		inline void xml_save_data_visitor::visit(key_container_info& info)
		{
			if(!info.is_serializable())
				return;

			xml_save_field_visitor visitor(file,*root);
			
			//NOTE: not the fastest.
			for(bool i = info.begin(); i; i = info.increment())
			{
				//<Name> <Key> blah <Value> blah
				xml_save_tag xmltag(*root,info);
				
				//<Key>
				{
					xml_save_tag keytag(*root,"Key");
					info.get_key()->visit(visitor);
				}

				//<Value>
				{
					//xml_save_tag valuetag(*root,"Value");
					//note: will automatically get <Value> due to un-named field
					info.get_inner()->visit(visitor);
				}

			}
 		}

		inline void xml_save_data_visitor::visit(raw_pointer_info& info)
		{
			xml_save_pointer_visitor visitor(file,*root,info);

			info.get_inner()->visit(visitor);
		}

		inline void xml_save_pointer_visitor::visit(struct_info& info)
		{
			//make sure this type is serializable
			if(!info.get_type().is_serializable())
				return;

			void* ptr = pointer.get_pointer();

			if(ptr == NULL)
			{
				xml_save_value xmltag(root,"Id");
				detail::xml_write_number(file, -1);
			}
			else
			{
				//pointer to a struct

				//if(inside pointer map)
				//	serialize the index
				//else
				//	serialize the index
				//	must serialize the class type
				//	and serialize the data
				int index;
				bool bIndexed = root.HasPointer(ptr,index);
				
				{
					xml_save_value xmltag(root,"Id");
					detail::xml_write_number(file, index);
				}
				
				if(!bIndexed)
				{
					xml_save_field_visitor visitor(file,root);
					
					xml_save_tag xmltag(root,"Data");
					
					info.visit_data_members(visitor);
				}
			}
		}

		inline void xml_save_pointer_visitor::visit(class_info& info)
		{
			if(!info.get_type().is_serializable())
				return;
			
			void* ptr = pointer.get_pointer();
			
			if(ptr == NULL)
			{
				xml_save_value xmltag(root,"Id");
				detail::xml_write_number(file, -1);
			}
			else
			{
				//make sure the class instance is serializable
				if(!info.get_class()->get_type().is_serializable())
				{
					xml_save_value xmltag(root,"Id");
					
					detail::xml_write_number(file, -1);
					return;
				}
				
				//pointer to a class

				//if(inside pointer map)
				//	serialize the index
				//else
				//	serialize the index
				//	must serialize the class type
				//	and serialize the data
				int index;
				bool bIndexed = root.HasPointer(ptr,index);

				{
					xml_save_value xmltag(root,"Id");
					detail::xml_write_number(file, index);
				}
	
				if(!bIndexed)
				{
					xml_save_field_visitor visitor(file,root);
					
					{
						xml_save_value xmltag(root,"Class");

						const char* classname = info.get_class()->get_type().get_name();
						detail::xml_write_text(file, classname);
					}

					xml_save_tag xmltag(root,"Data");

					info.visit_data_members(visitor);
				}
			}
		}


		//
		// xml_load_archiver
		//

		//Xml Save Visitor - the class you should use.
		class xml_load_archiver;

		namespace detail
		{

			//Xml Save Data Visitor - applied to un-named data fields, shared by Container and the main Visitor
			class xml_load_data_visitor : public visitor_base
			{
			public:
				xml_load_data_visitor(TiXmlElement* n, xml_load_archiver& r) : node(n), root(&r) {}

				TiXmlElement* get_element(member_info& info)
				{
					if(const char* name = info.member_name())
					{
						return get_element(name);
					}
					else
					{
						return get_element("Value");
					}
				}

				TiXmlElement* get_element(TiXmlElement* parent, const char* name)
				{
					if(TiXmlElement* element = parent->FirstChildElement(name))
						return element;

					return NULL;
				}


				TiXmlElement* get_element(const char* name)
				{
					return get_element(node,name);
				}

				template<class T>
				void deserialize(TiXmlElement* element, T& value)
				{
					if (!xml_read(element->GetText(), value)) xml_invalid(*root, element);
				}

				//deserialize a basic type.
				template<class T>
				void deserialize(member_info& info, T& value)
				{
					if(const char* name = info.member_name())
					{
						deserialize_value(name,value);
					}
					else
					{
						deserialize_value("Value",value);
					}
				}


				//used to grab basic tagged values (looks at attributes and elements)
				template<class T>
				void deserialize_value(const char* tag, T& value)
				{
					if (auto* element = node->FirstChildElement(tag)) deserialize(element, value);
					else if (const char* text = node->Attribute(tag))
					{
						if (!xml_read(text, value)) xml_invalid(*root, node);
					}
				}

				TiXmlElement* get_first(member_info& info)
				{
					if(const char* name = info.member_name())
					{
						return get_first(name);
					}
					else
					{
						return get_first("Value");
					}
				}

				//this will be used to grab the first basic container element
				TiXmlElement* get_first(const char* tag)
				{
					//attempt to grab the value as text from a child element
					if(TiXmlElement* element = node->FirstChildElement(tag))
					{
						return element;
					}

					return NULL;
				}

				TiXmlElement* get_next(TiXmlElement* lastvalue, member_info& info)
				{
					if(const char* name = info.member_name())
					{
						return get_next(lastvalue,name);
					}
					else
					{
						return get_next(lastvalue,"Value");
					}
				}

				TiXmlElement* get_next(TiXmlElement* lastvalue, const char* tag)
				{
					if(TiXmlElement* element = lastvalue->NextSiblingElement(tag))
						return element;

					return NULL;
				}

				//bool
				void visit(bool_info& info)
				{
					deserialize(info,info.get_bool());
				}

				//int
				void visit(int_info& info)
				{
					deserialize(info,info.get_int());
				}

				//float
				void visit(float_info& info)
				{
					deserialize(info,info.get_float());
				}
				
				//double
				void visit(double_info& info)
				{
					deserialize(info,info.get_double());
				}

				//bytes
				void visit(bytes_info& info)
				{
					unsigned char* current = (unsigned char*)info.address();
					size_t size = info.type_size();
					
					if (!get_element(info)) return;
					string bytestring;
					deserialize(info,bytestring);

					xml_read_bytes(*root, node, bytestring, current, size);
				}

				//string
				void visit(string_info& info)
				{
					deserialize(info,info.get_string());
				}

				//NOTE: reverify this!
				//enum
				void visit(enum_info& info)
				{
					int value{};
					info.to_int(value);
					deserialize(info,value);
					info.from_int(value);
				}

				//struct
				void visit(struct_info& info);

				//class
				void visit(class_info& info);

				//container
				void visit(value_container_info& info);

				//vector
				void visit(vector_info& info);

				//pointer
				void visit(raw_pointer_info& info);

				//maps
				void visit(key_container_info& info);

				//pairs
				void visit(pair_info& info);

				//array
				void visit(array_info& info)
				{
					if(!info.is_serializable())
						return;

					if(TiXmlElement* found = get_element(info))
					{
						
						member_info* inner = info.get_inner();
						
						size_t i = 0;
						size_t num = info.size();
						
						TiXmlElement* current = get_first(info);
						
						while(current && i < num)
						{
							xml_load_data_visitor visitor(current,*root);

							info.set_current(i);
							inner->visit(visitor);

							current = get_next(current,info);
							++i;	
						}
					}

				}

				void visit(set_info& info);
	
				void visit(multiset_info& info);

			protected:
				friend class opcpp::visitors::xml_load_archiver;
				
				xml_load_archiver*	root;
				TiXmlElement*	node;
			};


			//visit tags
			class xml_load_basic_visitor : public xml_load_data_visitor
			{
			public:
				xml_load_basic_visitor(TiXmlElement* n, xml_load_archiver& r) 
					:
					xml_load_data_visitor(n,r)
				{}
				
				//used to grab basic tagged values (looks at attributes and elements)
				template<class T>
				void deserialize(T& value)
				{
					xml_load_data_visitor::deserialize(node, value);
				}

				//bool
				void visit(bool_info& info)
				{
					deserialize(info.get_bool());
				}

				//int
				void visit(int_info& info)
				{
					deserialize(info.get_int());
				}

				//float
				void visit(float_info& info)
				{
					deserialize(info.get_float());
				}

				//double
				void visit(double_info& info)
				{
					deserialize(info.get_double());
				}

				//bytes
				void visit(bytes_info& info)
				{
					size_t size = info.type_size();

					unsigned char* valptr = (unsigned char*)info.address();

					string bytestring;
					deserialize(bytestring);

					xml_read_bytes(*root, node, bytestring, valptr, size);
				}

				//string
				void visit(string_info& info)
				{
					deserialize(info.get_string());
				}

				//enum
				void visit(enum_info& info)
				{
					int value{};
					deserialize(value);
					info.from_int(value);
				}

				//struct
				void visit(struct_info& info);

				//class
				void visit(class_info& info);

				//pointer
				void visit(raw_pointer_info& info);

				//pairs
				void visit(pair_info& info);

				//??? containers?
			};


			//Xml Save Field Visitor - applied to serialize named fields
			class xml_load_field_visitor : public xml_load_data_visitor
			{
			public:
				xml_load_field_visitor(TiXmlElement* n, xml_load_archiver& root) : xml_load_data_visitor(n,root) {}
				
				typedef xml_load_data_visitor super;

				//bool
				void visit(bool_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//int
				void visit(int_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//string
				void visit(string_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//float
				void visit(float_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}
				
				//double
				void visit(double_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//bytes
				void visit(bytes_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//enum
				void visit(enum_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//struct
				void visit(struct_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//class
				void visit(class_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//container
				void visit(value_container_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//vector
				void visit(vector_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				void visit(key_container_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}
				
				//set
				void visit(set_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//multiset
				void visit(multiset_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//pointer
				void visit(raw_pointer_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//arrays
				void visit(array_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}

				//pairs
				void visit(pair_info& info)
				{
					if(!info.is_transient())
						super::visit(info);
				}
			};

			//Xml Save Pointer Visitor - applied to serialize pointer types
			class xml_load_pointer_visitor : public visitor_base
			{
			public:
				xml_load_pointer_visitor(TiXmlElement* n, xml_load_archiver& r, raw_pointer_info& p) : pointer(p), node(n), root(r) {}

				TiXmlElement* get_element(member_info& info)
				{
					if(const char* name = info.member_name())
					{
						return get_element(name);
					}
					else
					{
						return get_element("Value");
					}
				}

				TiXmlElement* get_element(const char* name)
				{
					if(TiXmlElement* element = node->FirstChildElement(name))
						return element;

					return NULL;
				}

				//deserialize a given element
				template<class T>
				void deserialize(TiXmlElement* element, T& value)
				{
					if (!xml_read(element->GetText(), value)) xml_invalid(root, element);
				}

				//pointer to struct
				void visit(struct_info& info);

				//pointer to class
				void visit(class_info& info);

			protected:
				xml_load_archiver& root;
				TiXmlElement*	node;
				raw_pointer_info&	pointer;
			};


			//Xml Save Container Visitor - applied to serialize container contents
			class xml_load_container_visitor : public xml_load_data_visitor
			{
			public:
				xml_load_container_visitor(TiXmlElement* n, xml_load_archiver& root, value_container_info& c) 
					: 
					xml_load_data_visitor(n,root),
					container(c)
				{}

				typedef xml_load_data_visitor super;

				//bool
				void visit(bool_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						bool value{};
						deserialize(current,value);
						container.push_back(value);	
										
						current = get_next(current,container);
					}
				}

				//int
				void visit(int_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						int value{};
						deserialize(current,value);
						container.push_back(value);	

						current = get_next(current,container);
					}
				}

				//string
				void visit(string_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						string value;
						deserialize(current,value);
						container.push_back(value);	

						current = get_next(current,container);
					}
				}

				//float
				void visit(float_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						float value{};
						deserialize(current,value);
						container.push_back(value);	

						current = get_next(current,container);
					}
				}
				
				//double
				void visit(double_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						double value{};
						deserialize(current,value);
						container.push_back(value);	

						current = get_next(current,container);
					}
				}

				//bytes
				void visit(bytes_info& info)
				{
					size_t size = info.type_size();		

					TiXmlElement* current = get_first(container);

					while(current)
					{
						container.push_back_default();
						
						unsigned char* valptr = (unsigned char*)info.address();
						
						string bytestring;
						deserialize(current,bytestring);
						
						xml_read_bytes(*root, node, bytestring, valptr, size);
						
						current = get_next(current,container);
					}
				}

				//enum
				void visit(enum_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						container.push_back_default();	

						int value{};
						deserialize(current,value);
						info.from_int(value);

						current = get_next(current,container);
					}

				}

				//struct
				void visit(struct_info& info);

				//class
				void visit(class_info& info);

				//pair
				void visit(pair_info& info);

				//a container of containers
				void visit(value_container_info& info);

				//pointers
				void visit(raw_pointer_info& info)
				{
					TiXmlElement* current = get_first(container);

					while(current)
					{
						xml_load_pointer_visitor visitor(current,*root,info);

						container.push_back_default();

						info.get_inner()->visit(visitor);

						current = get_next(current,container);
					}
				}

				void visit(vector_info& info);

				void visit(key_container_info& info);

				void visit(multiset_info& info);

				void visit(set_info& info);

			protected:
				value_container_info& container;

			};
		}

		using detail::xml_load_container_visitor;
		using detail::xml_load_data_visitor;
		using detail::xml_load_field_visitor;
		using detail::xml_load_pointer_visitor;
		using detail::xml_load_basic_visitor;


		/// \brief Archiver for loading xml data.

		/// This archiver is able to load most any reflectable data type directly,
		/// including built-ins, stl, opclass, opstructs, and openums.
		/// 
		/// Use with xml_save_archiver to save and load data using xml. 
		/// 
		/// You may also use this class to load other xml formats,
		/// It will read in attributes as well as tags, as long
		/// as the names match.
		/// 
		/// This archiver uses TinyXML-2 internally. All load() overloads return true on success.
		/// 
		class xml_load_archiver
		{
		public:

			/// 
			/// \brief The constructor, pass in an input stream and a root tag name.
			///
			/// This tag name should coorespond to the root tag in the loaded xml file.
			/// 
			xml_load_archiver(istream& stream, const char* root_tag)
				: rootelement(nullptr), doc(true, ::tinyxml2::PEDANTIC_WHITESPACE)
			{
				const string source((std::istreambuf_iterator<char>(stream)), std::istreambuf_iterator<char>());
				if (stream.bad()) { problem = "Cannot read XML stream"; return; }
				parse(source.data(), source.size(), root_tag);
			}

			xml_load_archiver(const char* data, size_t size, const char* root_tag)
				: rootelement(nullptr), doc(true, ::tinyxml2::PEDANTIC_WHITESPACE)
			{
				parse(data, size, root_tag);
			}

			bool Error() const { return problem != nullptr || doc.Error(); }
			int ErrorRow() const { return doc.Error() ? doc.ErrorLineNum() : line; }
			// TinyXML-2 reports a line number only. Zero means unknown.
			int ErrorCol() const { return 0; }
			const char* ErrorDescription() const
			{
				if (doc.Error()) return doc.ErrorStr();
				return problem ? problem : "";
			}

			/// \brief Load an object's contents, from directly within the root node.
			/// 
			bool load(opcpp::base::class_base& object)
			{
				return load(&object);
			}

			/// 
			/// \brief Load an object's contents, from directly within the root node.
			///
			/// Takes a pointer - but you must give it a valid object for it to load.
			/// 
			bool load(opcpp::base::class_base* object)
			{
				if(Error() || !rootelement || !object)
					return false;

				xml_load_field_visitor visitor(rootelement,*this);
				object->visit_data_members(visitor);

				return !Error();
			}
			
			/// 
			/// \brief Load xml into almost any data type, given a value to fill and a tag name.
			///
			/// This cooresponds with the tagged save function in xml_save_archiver.
			/// 
			/// This load is able to read almost any type, except references.
			/// It is also able to load pointers to opclass or opstructs,
			/// where it will instantiate a new object and set the pointer to the new instance.
			/// 
			/// Usage: archiver.load(data,"tag");
			/// 
			template<class T>
			bool load(T& value, const char* tag)
			{
				if(Error() || !rootelement)
					return false;
				
				xml_load_field_visitor visitor(rootelement,*this);
				
				//temporarily fakes a field
				opcpp::fields::temp_field field(tag);
				opcpp::accessors::build_accessor(value,field).visit(visitor);

				return !Error();
			}

		private:
			TiXmlElement* rootelement;
			const char* problem = nullptr;
			int line = 0;
			friend void detail::xml_invalid(xml_load_archiver&, TiXmlElement*);

			void parse(const char* data, size_t size, const char* root_tag)
			{
				if (!data || size == 0 || std::memchr(data, 0, size))
				{
					problem = "Empty XML or embedded NUL";
					return;
				}
				if (doc.Parse(data, size) != ::tinyxml2::XML_SUCCESS) return;
				rootelement = doc.RootElement();
				if (!rootelement || !root_tag || std::strcmp(rootelement->Name(), root_tag) != 0
					|| rootelement->NextSiblingElement())
				{
					problem = "Missing, unexpected or multiple XML roots";
					if (rootelement) line = rootelement->GetLineNum();
				}
			}

			typedef map<int,void*>	indexmaptype;

			bool HasIndex(int index, indexmaptype::iterator& iterator)
			{
				indexmaptype::iterator it  = indexmap.find(index);
				indexmaptype::iterator end = indexmap.end();

				if(it != end)
				{
					iterator = it;
					return true;
				}

				iterator = indexmap.insert(indexmaptype::value_type(index, nullptr)).first;

				return false;
			}

			friend class detail::xml_load_pointer_visitor;

			//pointer to index map.
			indexmaptype			indexmap;
		
			TiXmlDocument doc;
		};

		inline void detail::xml_invalid(xml_load_archiver& root, TiXmlElement* element)
		{
			if (root.Error()) return;
			root.problem = "Invalid XML field value";
			root.line = element->GetLineNum();
		}
		
		//struct
		inline void xml_load_data_visitor::visit(struct_info& info)
		{
			if(TiXmlElement* found = get_element(info))
			{
				xml_load_field_visitor visitor(found,*root);

				info.visit_data_members(visitor);
			}
		}

		inline void xml_load_basic_visitor::visit(struct_info& info)
		{
			xml_load_field_visitor visitor(node,*root);

			info.visit_data_members(visitor);
		}
	
		//class
		inline void xml_load_data_visitor::visit(class_info& info)
		{
			if(TiXmlElement* found = get_element(info))
			{
				xml_load_field_visitor visitor(found,*root);

				info.visit_data_members(visitor);
			}
		}

		inline void xml_load_basic_visitor::visit(class_info& info)
		{
			xml_load_field_visitor visitor(node,*root);

			info.visit_data_members(visitor);
		}

		inline void xml_load_data_visitor::visit(pair_info& info)
		{
			if(TiXmlElement* found = get_element(info))
			{
				//First
				if(TiXmlElement* first = get_element(found,"First"))
				{
					xml_load_field_visitor visitor(first,*root);
					info.get_first()->visit(visitor);
				}

				//Second
				if(TiXmlElement* second = get_element(found,"Second"))
				{
					xml_load_field_visitor visitor(second,*root);
					info.get_second()->visit(visitor);
				}

			}
		}

		inline void xml_load_basic_visitor::visit(pair_info& info)
		{
			//First
			if(TiXmlElement* first = get_element("First"))
			{
				xml_load_field_visitor visitor(first,*root);
				info.get_first()->visit(visitor);
			}

			//Second
			if(TiXmlElement* second = get_element("Second"))
			{
				xml_load_field_visitor visitor(second,*root);
				info.get_second()->visit(visitor);
			}
		}
		inline void xml_load_data_visitor::visit(value_container_info& info)
		{
			if(!info.is_serializable())
				return;
			
			//pass this to a new container visitor...
			xml_load_container_visitor visitor(node,*root,info);

			info.clear();

			//save the elements (efficiently)
			info.get_inner()->visit(visitor);
		}
		
		//???basic

		inline void xml_load_data_visitor::visit(vector_info& info)
		{
			if(!info.is_serializable())
				return;
			
			//TODO: load # of elements and reserve (requires an optional count attribute...)
			info.resize(0);
			
			//pass this to a new container visitor...
			xml_load_container_visitor visitor(node,*root,info);
			
			//save the elements (efficiently)
			info.get_inner()->visit(visitor);
		}
		
		//??? basic

		inline void xml_load_data_visitor::visit(key_container_info& info)
		{
			if(!info.is_serializable())
				return;
			
			info.clear();

			TiXmlElement* current = get_first(info);
			
			while(current)
			{
				//Key
				if(TiXmlElement* key = get_element(current,"Key"))
				{
					//Value
					//note: value uses autogenerated <Value> from un-named field
					{
						xml_load_data_visitor keyvisitor	(key,	 *root);
						xml_load_data_visitor valuevisitor	(current,*root);
						
						info.insert_visit(keyvisitor,valuevisitor);						
					}
				}
				
				current = get_next(current,info);
			}
		}


		inline void xml_load_data_visitor::visit(set_info& info)
		{
			if(!info.is_serializable())
				return;
			
			info.clear();

			TiXmlElement* current = get_first(info);
			
			while(current)
			{
				xml_load_basic_visitor visitor(current,*root);
				
				info.insert_visit(visitor);
				
				current = get_next(current,info);
			}
		}

		inline void xml_load_data_visitor::visit(multiset_info& info)
		{
			if(!info.is_serializable())
				return;
			
			info.clear();

			TiXmlElement* current = get_first(info);
			
			while(current)
			{
				xml_load_basic_visitor visitor(current,*root);
				
				info.insert_visit(visitor);
				
				current = get_next(current,info);
			}
		}

		inline void xml_load_data_visitor::visit(raw_pointer_info& info)
		{
			if(TiXmlElement* element = get_element(info))
			{
				xml_load_pointer_visitor visitor(element,*root,info);
				
				info.get_inner()->visit(visitor);
			}
		}
		
		inline void xml_load_basic_visitor::visit(raw_pointer_info& info)
		{
			xml_load_pointer_visitor visitor(node,*root,info);

			info.get_inner()->visit(visitor);
		}
		
		inline void xml_load_pointer_visitor::visit(struct_info& info)
		{
			//pointer to a struct
			if(!info.get_type().is_serializable())
				return;

			//Load the id index
			int id = -1;
			if(TiXmlElement* xmlid = get_element("Id"))
			{
				deserialize(xmlid,id);
			}

			if(id == -1)
			{
				pointer.set_pointer_unsafe(NULL);
				return;
			}

			xml_load_archiver::indexmaptype::iterator it;

			bool bIndexed = root.HasIndex(id,it);

			if(bIndexed)
			{
				struct_base* ptr = (struct_base*)(*it).second;

				//already indexed, set the pointer
				pointer.set_pointer_struct(ptr);
			}
			else
			{
				if(TiXmlElement* xmldata = get_element("Data"))
				{
					xml_load_field_visitor visitor(xmldata,root);
					
					struct_base* newstruct = info.get_type().new_instance();
						
					(*it).second = newstruct;

					pointer.set_pointer_struct(newstruct);

					info.visit_data_members(visitor);
				}
			}
		}

		inline void xml_load_pointer_visitor::visit(class_info& info)
		{
			if(!info.get_type().is_serializable())
				return;

			int id = -1;
			if(TiXmlElement* xmlid = get_element("Id"))
			{
				deserialize(xmlid,id);
			}

			if(id == -1)
			{
				pointer.set_pointer_unsafe(NULL);
				return;
			}

			xml_load_archiver::indexmaptype::iterator it;

			bool bIndexed = root.HasIndex(id,it);

			if(bIndexed)
			{
				class_base* ptr = (class_base*)(*it).second;

				//already indexed, set the pointer
				pointer.set_pointer_class(ptr);
			}
			else
			{
				//load the class (create a new instance!)		
				if(TiXmlElement* xmldata = get_element("Data"))
				{
					//load the classname
					string classname;
					if(TiXmlElement* xmlclass = get_element("Class"))
					{
						deserialize(xmlclass,classname);
					}
					else
						return;

					//get the type from the name...
					class_type* type = opcpp::registration::class_tracker::get_type(classname);

					//shouldn't happen (error)
					if(!type)
						return;
		
					xml_load_field_visitor visitor(xmldata,root);

					class_base* newclass = type->new_instance();

					(*it).second = newclass;

					pointer.set_pointer_class(newclass);

					info.visit_data_members(visitor);
				}
			}
		}

		inline void xml_load_container_visitor::visit(struct_info& info)
		{
			TiXmlElement* current = get_first(container);

			while(current)
			{
				xml_load_field_visitor visitor(current,*root);

				container.push_back_default();
		
				//now we need to visit the inserted one...
				info.visit_data_members(visitor);

				current = get_next(current,container);
			}
		}

		inline void xml_load_container_visitor::visit(class_info& info)
		{
			TiXmlElement* current = get_first(container);

			while(current)
			{
				xml_load_field_visitor visitor(current,*root);

				container.push_back_default();

				//now we need to visit the inserted one...
				info.visit_data_members(visitor);

				current = get_next(current,container);
			}
		}

		inline void xml_load_container_visitor::visit(value_container_info& info)
		{
			TiXmlElement* current = get_first(container);

			while(current)
			{
				xml_load_data_visitor visitor(current,*root);

				container.push_back_default();
				
				//now we need to visit the inserted one...
				info.visit(visitor);

				current = get_next(current,container);
			}
		}
		
		inline void xml_load_container_visitor::visit(vector_info& info)
		{
			visit((value_container_info&)info);
		}

		inline void xml_load_container_visitor::visit(set_info& info)
		{
			visit((value_container_info&)info);
		}

		inline void xml_load_container_visitor::visit(multiset_info& info)
		{
			visit((value_container_info&)info);
		}


		inline void xml_load_container_visitor::visit(key_container_info& info)
		{
			TiXmlElement* current = get_first(container);

			while(current)
			{
				xml_load_data_visitor visitor(current,*root);

				container.push_back_default();

				//now we need to visit the inserted one...
				info.visit(visitor);

				current = get_next(current,container);
			}
		}

		inline void xml_load_container_visitor::visit(pair_info& info)
		{
			TiXmlElement* current = get_first(container);

			while(current)
			{
				xml_load_basic_visitor visitor(current,*root);

				container.push_back_default();

				//now we need to visit the inserted one...
				info.visit(visitor);

				current = get_next(current,container);
			}
		}
	}
}

verbatim code heading
{
	#endif //OPCPP_XML_SERIALIZE_DOH
}




