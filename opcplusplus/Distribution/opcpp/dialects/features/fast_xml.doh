// Use instead of visitors/xml_archiver.doh after one reflection dialect.
requires(reflection);
compatibility(c++17);
description("Generate field and tag lookup for the XML archive visitor.")
implements(fast_xml);

code heading
{
    #define OPCPP_FAST_XML_TAGS 1
}
opinclude "visitors/xml_archiver.doh"
opinclude "detail/xml_fields.doh"
opinclude "detail/xml_schema.doh"
