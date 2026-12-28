// Test suite dialect extending the standard opC++ dialect
opinclude "opc++dialect.doh"

category opclass
{
	description("Identifies a tagged field.")
	datamodifier tag("[a-zA-Z_][a-zA-Z0-9_]*");
};
