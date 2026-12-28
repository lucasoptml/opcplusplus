//****************************************************************
// Copyright (C) 2007 OP Games LLC - All Rights Reserved
//
// Authors: Kevin Depue & Lucas Ellis
//
// File: clone_object.doh
//
// Description:
//
// Fast binary deep-cloning helper for opC++ opclass objects.
//****************************************************************

//Requires: opC++ Standard or Compact Dialect
//          opinclude "opc++dialect.doh" (or "opc++compactdialect.doh") first!
//
//Usage:
//      Dialect:
//          opinclude "visitors/clone_object.doh"
//      Usage:
//          opcpp::functions::clone_object(opclass_ptr)

opinclude "visitors/binary_archiver.doh"

code heading
{
	#ifndef OPCPP_CLONE_OBJECT_DOH
	#define OPCPP_CLONE_OBJECT_DOH

	namespace opcpp
	{
		namespace functions
		{
			template<class type>
			[[nodiscard]] inline type* clone_object(type* object)
			{
				if (!object) OPCPP_UNLIKELY
					return NULL;

				// can only clone objects that are serializable
				if (!object->get_type().is_serializable()) OPCPP_UNLIKELY
					return NULL;

				// serialize into a flat memory buffer (zero std::stringstream overhead)
				opcpp::visitors::binary_buffer_writer writer;
				opcpp::visitors::binary_save_archiver<opcpp::visitors::binary_buffer_writer> saver(writer);
				saver << *object;

				// instantiate the runtime derived type
				type* newobject = opcpp::casting::class_cast<type>(object->get_type().new_instance());
				if (!newobject) OPCPP_UNLIKELY
					return NULL;

				opcpp::visitors::binary_buffer_reader reader(writer);
				opcpp::visitors::binary_load_archiver<opcpp::visitors::binary_buffer_reader> loader(reader);
				loader >> *newobject;

				return newobject;
			}
		}
	}

	#endif //OPCPP_CLONE_OBJECT_DOH
}
