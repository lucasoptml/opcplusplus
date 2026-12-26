// Verifies that opC++-generated index, header, and source files compile and run cleanly.
#include "Generated/Suite/Generated.oohindex"

#include <cstdio>
#include <cstring>

int main()
{
	using opcpp::registration::class_tracker;
	using opcpp::registration::class_type;

	class_tracker::initialize();

	Entity entity;
	entity.id = 42;
	entity.pos.x = 1.5f;
	entity.pos.y = 2.5f;

	class_type& entityType = entity.get_type();
	if (std::strcmp(entityType.get_name(), "Entity") != 0)
	{
		std::fprintf(stderr, "Unexpected class name: %s\n", entityType.get_name());
		return 1;
	}

	if (entityType.get_field_count() != 2)
	{
		std::fprintf(stderr, "Unexpected field count: %zu\n", entityType.get_field_count());
		return 1;
	}

	class_type* foundType = class_tracker::get_type("Entity");
	if (foundType == nullptr || foundType != &entityType)
	{
		std::fprintf(stderr, "class_tracker::get_type(\"Entity\") failed\n");
		return 1;
	}

	if (foundType->get_field("id") == nullptr ||
		foundType->get_field("pos") == nullptr)
	{
		std::fprintf(stderr, "Expected reflected fields missing\n");
		return 1;
	}

	std::printf("opC++ generated reflection test passed (%s, %zu fields)\n",
		entityType.get_name(), entityType.get_field_count());
	return 0;
}

#include "Generated/Suite/Generated.ocppindex"
