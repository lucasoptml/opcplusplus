//****************************************************************
// opC++ Compact Reflection Dialect Entry Point
//
// Drop-in replacement for opc++dialect.doh with contiguous
// table-driven field metadata, collapsed accessor vtables,
// and minimal binary code size.
//
// Usage (either option):
//   1. Replace: opinclude "opc++dialect.doh"
//      With:    opinclude "opc++compactdialect.doh"
//      (or:     opinclude "compact/opc++dialect.doh")
//   2. Or keep opinclude "opc++dialect.doh" unchanged and prepend
//      -d <path-to-dialects>/compact/ before -d <path-to-dialects>/
//
// Optional compile-time switch:
//   #define OPCPP_COMPACT_INTERNAL_ONLY
//   Omits field/type/enum name string literals for shipping builds
//   that only need internal reflection (serialization, GC, visitors).
//****************************************************************

opinclude "compact/opc++dialect.doh"
