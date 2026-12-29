#include <cassert>
#include <iostream>

#include "Generated.oohindex"
#include "Generated.ocppindex"

int suite::compact::RefHolder::SharedCounter = 999;

using namespace opcpp::direct;
using namespace suite::compact;

struct Counter : opcpp::base::visitor_base
{
	int count = 0;

	void visit(opcpp::accessors::int_info&) override
	{
		++count;
	}
};

int main()
{
	Hero hero;
	const auto* desc = get_type_desc<Hero>();
	assert(desc == hero.get_type().get_direct_desc());
	assert(find_field_ptr<int>(hero, "actor_hp") == &hero.Hp);
	assert(find_field_ptr<std::vector<int>>(hero, "Inventory") == &hero.Inventory);

	unsigned containers = 0;
	for_each_field(hero, [&](const field_desc& field, void*)
	{
		if (field.get_kind() == FK_Codec)
		{
			++containers;
			assert(field.get_codec() == nullptr);
		}
	});
	assert(containers > 0);

	Counter visitor;
	hero.visit_data_members(visitor);
	assert(visitor.count > 0);
	std::cout << "Direct metadata test passed\n";
}
