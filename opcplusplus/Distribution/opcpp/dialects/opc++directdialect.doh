//****************************************************************
// opC++ Direct Reflection Dialect (Tier 3: Compact + Direct Tables)
//
// Drop-in replacement for opc++dialect.doh / opc++compactdialect.doh
// that layers constant-initialized .rdata type_desc / field_desc[]
// tables, typed STL codecs, and the opcpp::direct API on top of
// the compact reflection dialect.
//
// Also available as a zero-edit drop-in override via:
//   -d <dialects>/direct/ -d <dialects>/
//****************************************************************

opinclude "direct/opc++dialect.doh"
