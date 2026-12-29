//****************************************************************
// opC++ Direct Reflection Dialect (Tier 3)
//
// Layers constant-initialized .rdata schema tables (type_desc /
// field_desc[]), typed STL codecs, and the structured opcpp::direct
// entry points onto compact/opc++dialect.doh with zero code
// duplication and zero additional dynamic initializers.
//
// Use either:
//   - opinclude "opc++directdialect.doh"
//   - or zero-edit drop-in: -d <dialects>/direct/ -d <dialects>/
//****************************************************************

code heading
{
	#ifndef OPCPP_DIRECT_DIALECT
	#define OPCPP_DIRECT_DIALECT 1
	#endif
}

opinclude "compact/opc++dialect.doh"
compatibility(c++11);
description("Add typed Direct reflection tables and codecs on top of Compact.")
implements(direct);

opinclude "direct/direct.doh"

expand add_direct_reflection(opclass, 1u);
expand add_direct_reflection(opstruct, 0u);
