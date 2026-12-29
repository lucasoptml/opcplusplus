// Use instead of visitors/json_archiver.doh after one reflection dialect.
requires(reflection);
compatibility(c++17);
description("Generate field and array handling for the JSON archive visitor.")
implements(fast_json);

opinclude "visitors/json_archiver.doh"
opinclude "detail/json_arrays.doh"
opinclude "detail/json_fields.doh"
