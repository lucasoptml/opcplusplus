// Optional declaration metadata for AST consumers. Standard, Compact and
// Direct include this file. Standalone dialects can also use it directly.
code heading
{
	#ifndef OPCPP_ANNOTATIONS_DOH
	#define OPCPP_ANNOTATIONS_DOH

	// A backend can supply a function-like macro taking one string literal.
	// -noattributes takes precedence over both forms of opt-in.
	#if defined(OPCPP_NO_ATTRIBUTES)
		#define OPCPP_ANNOTATE(tag)
	#elif defined(OPCPP_BACKEND_ANNOTATE)
		#define OPCPP_ANNOTATE(tag) OPCPP_BACKEND_ANNOTATE(tag)
	#elif defined(OPCPP_ENABLE_ANNOTATIONS) && defined(__clang__)
		#define OPCPP_ANNOTATE(tag) [[clang::annotate(tag)]]
	#else
		#define OPCPP_ANNOTATE(tag)
	#endif

	#define OPCPP_STAGE OPCPP_ANNOTATE("opcpp.stage.v1")
	#define OPCPP_PIPELINE OPCPP_ANNOTATE("opcpp.pipeline.v1")
	#endif
}
