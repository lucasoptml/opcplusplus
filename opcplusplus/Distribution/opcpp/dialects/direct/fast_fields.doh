// Legacy opt-in for projects already including individual visitors.
code heading
{
    #ifndef OPCPP_DIRECT_DIALECT
        #error "direct/fast_fields.doh requires opc++directdialect.doh first"
    #endif
}
opinclude "features/detail/json_fields.doh"
opinclude "features/detail/xml_fields.doh"
