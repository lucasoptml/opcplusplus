#include <cassert>
#include <cstring>
#include <iostream>
#include <sstream>
#include <string>

#include "Generated/Compact/Generated.oohindex"
#include "Generated/Compact/Generated.ocppindex"

int suite::compact::RefHolder::SharedCounter = 999;

using namespace opcpp::accessors;
using namespace opcpp::base;
using namespace opcpp::casting;
using namespace opcpp::fields;
using namespace opcpp::registration;

struct CountingVisitor : public visitor_base
{
	int intSum = 0;
	int bitTrueCount = 0;
	int structCount = 0;
	int enumVal = 0;
	int ptrCount = 0;
	int refVal = 0;
	int arrSum = 0;
	int transientSeen = 0;

	void visit(int_info& info) override
	{
		if (info.is_transient())
			++transientSeen;
		intSum += info.get_int();
	}

	void visit(bool_info& info) override
	{
		if (info.get_bool())
			++bitTrueCount;
	}

	void visit(struct_info& info) override
	{
		++structCount;
		info.visit_data_members(*this);
	}

	void visit(enum_info& info) override
	{
		int v = 0;
		assert(info.to_int(v));
		enumVal = v;
	}

	void visit(pointer_info& info) override
	{
		++ptrCount;
	}

	void visit(reference_info& info) override
	{
		int* p = info.get_inner()->cast<int>();
		assert(p != nullptr);
		refVal = *p;
		*p += 1;
	}

	void visit(array_info& info) override
	{
		for (bool ok = info.begin(); ok; ok = info.increment())
		{
			int* p = info.get_inner()->cast<int>();
			assert(p != nullptr);
			arrSum += *p;
		}
	}
};

struct BitMutator : public visitor_base
{
	void visit(bool_info& info) override
	{
		info.get_bool() = !info.get_bool();
	}
};

struct BinarySaveVisitor : public visitor_base
{
	std::ostream& out;
	explicit BinarySaveVisitor(std::ostream& os) : out(os) {}

	template<typename T>
	void write_pod(const T& v) { out.write(reinterpret_cast<const char*>(&v), sizeof(T)); }

	void visit(int_info& info) override { if (!info.is_transient()) write_pod(info.get_int()); }
	void visit(float_info& info) override { if (!info.is_transient()) write_pod(info.get_float()); }
	void visit(bool_info& info) override { if (!info.is_transient()) { unsigned char b = info.get_bool() ? 1 : 0; write_pod(b); } }
	void visit(bytes_info& info) override { if (!info.is_transient()) out.write(static_cast<const char*>(info.address()), info.type_size()); }
	void visit(string_info& info) override {
		if (info.is_transient()) return;
		const std::string& s = info.get_string();
		size_t len = s.size();
		write_pod(len);
		if (len) out.write(s.data(), len);
	}
	void visit(enum_info& info) override {
		if (info.is_transient()) return;
		int v = 0;
		assert(info.to_int(v));
		write_pod(v);
	}
	void visit(struct_info& info) override { if (!info.is_transient()) info.visit_data_members(*this); }
	void visit(array_info& info) override {
		if (info.is_transient()) return;
		for (bool ok = info.begin(); ok; ok = info.increment())
			info.get_inner()->visit(*this);
	}
	void visit(vector_info& info) override {
		if (info.is_transient()) return;
		size_t n = info.size();
		write_pod(n);
		for (bool ok = info.begin(); ok; ok = info.increment())
			info.get_inner()->visit(*this);
	}
};

struct BinaryLoadVisitor : public visitor_base
{
	std::istream& in;
	explicit BinaryLoadVisitor(std::istream& is) : in(is) {}

	template<typename T>
	void read_pod(T& v) { in.read(reinterpret_cast<char*>(&v), sizeof(T)); }

	void visit(int_info& info) override { if (!info.is_transient()) read_pod(info.get_int()); }
	void visit(float_info& info) override { if (!info.is_transient()) read_pod(info.get_float()); }
	void visit(bool_info& info) override { if (!info.is_transient()) { unsigned char b = 0; read_pod(b); info.get_bool() = (b != 0); } }
	void visit(bytes_info& info) override { if (!info.is_transient()) in.read(static_cast<char*>(info.address()), info.type_size()); }
	void visit(string_info& info) override {
		if (info.is_transient()) return;
		size_t len = 0;
		read_pod(len);
		info.get_string().resize(len);
		if (len) in.read(&info.get_string()[0], len);
	}
	void visit(enum_info& info) override {
		if (info.is_transient()) return;
		int v = 0;
		read_pod(v);
		assert(info.from_int(v));
	}
	void visit(struct_info& info) override { if (!info.is_transient()) info.visit_data_members(*this); }
	void visit(array_info& info) override {
		if (info.is_transient()) return;
		for (bool ok = info.begin(); ok; ok = info.increment())
			info.get_inner()->visit(*this);
	}
	void visit(vector_info& info) override {
		if (info.is_transient()) return;
		size_t n = 0;
		read_pod(n);
		info.clear();
		info.reserve(n);
		for (size_t i = 0; i < n; ++i)
		{
			assert(info.push_back_default());
			info.get_inner()->visit(*this);
		}
	}
};

struct PointerBindVisitor : public visitor_base
{
	class_base* targetClass;
	struct_base* targetStruct;
	int classSetCount = 0;
	int structSetCount = 0;

	PointerBindVisitor(class_base* c, struct_base* s) : targetClass(c), targetStruct(s) {}

	void visit(pointer_info& info) override
	{
		if (info.get_inner()->to<class_info>())
		{
			assert(info.set_pointer_class(targetClass));
			assert(!info.set_pointer_struct(targetStruct));
			++classSetCount;
		}
		else if (info.get_inner()->to<struct_info>())
		{
			assert(info.set_pointer_struct(targetStruct));
			assert(!info.set_pointer_class(targetClass));
			++structSetCount;
		}
	}
};

int main()
{
	using namespace suite::compact;

	// Verify cache-friendly compact data_field footprint
	static_assert(sizeof(data_field) <= (sizeof(void*) == 8 ? 32 : 24), "data_field must stay compact");

	// Verify openum table-driven conversions & tracker
	EColor c(EColor::Color_Green);
	assert(c.to_int() == 2);
	int iv = 0;
	assert(c.to_int(iv) && iv == 2);
	assert(c.from_int(5) && c == EColor::Color_Blue);
	assert(!c.from_int(99));
	assert(c.key_count() == 3);
	assert(c.key_value(2) == EColor::Color_Blue);

#ifndef OPCPP_COMPACT_INTERNAL_ONLY
	std::string es;
	assert(c.to_string(es) && es == "Color_Blue");
	assert(c.from_string("Color_Red") && c == EColor::Color_Red);
	assert(!c.from_string("Color_Invalid"));
	assert(std::strcmp(c.key_string(0), "Color_Red") == 0);
	assert(enum_tracker::get_type("EColor") == &c.get_type());
#endif

	// Verify Hero reflection, bitfields, opreflect, transient, private fields, pointers
	Hero h;
	h.Hp = 250;
	h.Cache = 17;
	h.Name = "Arthas";
	h.Color = EColor::Color_Blue;
	h.Pos = Point3D(10, 20, 30);
	h.Speed = 8.25f;
	h.Flags = 0xDEADBEEFu;
	h.IsAlive = true;
	h.IsHidden = false;
	h.Target = &h;
	Point2D wp(4, 5);
	h.Waypoint = &wp;
	h.SetSecret(321);

	CountingVisitor cv;
	h.visit_data_members(cv);
	// intSum = Hp(250) + Cache(17) + Pos.X(10) + Pos.Y(20) + Pos.Z(30) + Secret(321) = 648
	assert(cv.intSum == 648);
	assert(cv.bitTrueCount == 1);
	assert(cv.structCount == 1);
	assert(cv.enumVal == 5);
	assert(cv.ptrCount == 2);
	assert(cv.arrSum == 60);
	assert(cv.transientSeen == 1);

	// Verify bitfield mutation via reflection writes back to bitfield
	BitMutator bm;
	h.visit_data_members(bm);
	assert(!h.IsAlive && h.IsHidden);
	h.visit_data_members(bm);
	assert(h.IsAlive && !h.IsHidden);

	// Verify contiguous indexed field access & class_tracker O(1)-by-ID lookup
	class_type& heroType = h.get_type();
	assert(heroType.get_field_count() == 16);
	assert(heroType.get_field(100) == nullptr);
	assert(class_tracker::get_type(heroType.get_id()) == &heroType);
	assert(heroType.is_child_of(*get_class_type<ActorBase>::get()));
	assert(class_cast<Hero>(static_cast<class_base*>(&h)) == &h);
	assert(class_cast<ActorBase>(static_cast<class_base*>(&h)) == static_cast<ActorBase*>(&h));

	// Verify field->visit(class_base*) and field->get_value<T>
	data_field* f0 = heroType.get_field((size_t)0);
	assert(f0 != nullptr && f0->is_valid() && !f0->is_transient());
	int* hpPtr = f0->get_value<int>(&h);
	assert(hpPtr != nullptr && *hpPtr == 250);

	// Verify boxed_struct field->visit(boxed_struct) on derived opstruct
	Point3D p3(11, 22, 33);
	boxed_struct boxed(&p3);
	struct_type& p3Type = p3.get_type();
	assert(p3Type.get_field_count() == 3);
	CountingVisitor scv;
	assert(p3Type.get_field((size_t)0)->visit(boxed, scv));
	assert(p3Type.get_field((size_t)2)->visit(boxed, scv));
	assert(scv.intSum == 44);

#ifndef OPCPP_COMPACT_INTERNAL_ONLY
	assert(std::strcmp(heroType.get_name(), "Hero") == 0);
	assert(class_tracker::get_type("Hero") == &heroType);
	assert(struct_tracker::get_type("Point3D") == &p3Type);

	// opreflect("actor_hp") renamed field lookup + transient lookup
	data_field* hpByName = heroType.get_field("actor_hp");
	assert(hpByName != nullptr && hpByName == f0);
	assert(heroType.get_field("Hp") == nullptr);
	data_field* cacheField = heroType.get_field("Cache");
	assert(cacheField != nullptr && cacheField->is_transient());
	data_field* secretField = heroType.get_field("Secret");
	assert(secretField != nullptr && *secretField->get_value<int>(&h) == 321);
	assert(p3Type.get_field("Z") != nullptr);
#endif

	// Verify multiple-inheritance non-zero base_offset (MixedHero : PlainMixin, ActorBase)
	MixedHero mh;
	mh.Hp = 42;
	mh.Extra = 88;
	CountingVisitor mcv;
	assert(mh.get_type().visit(&mh, mcv));
	assert(mcv.intSum == 130);
	data_field* extraField = mh.get_type().get_field((size_t)4);
	assert(extraField != nullptr);
	int* extraPtr = extraField->get_value<int>(&mh);
	assert(extraPtr != nullptr && *extraPtr == 88);

	// Verify reference member & reflected static member
	int ext = 500;
	RefHolder rh(ext);
	assert(rh.get_type().new_instance() == nullptr); // no default constructor
	CountingVisitor rcv;
	rh.visit_data_members(rcv);
	assert(rcv.refVal == 500 && ext == 501);
	assert(rcv.intSum == 999);

	// Verify full serialization/deserialization round-trip + pointer_info mutation via visitor_base
	{
		Hero src;
		src.Hp = 900;
		src.Cache = 12345; // transient: must NOT overwrite dst
		src.Name = "SavedHero";
		src.Color = EColor::Color_Green;
		src.Pos = Point3D(7, 8, 9);
		src.Speed = 3.5f;
		src.Flags = 0x1234u;
		src.IsAlive = false;
		src.IsHidden = true;
		src.Scores[0] = 100; src.Scores[1] = 200; src.Scores[2] = 300;
		src.Inventory = {42, 43};
		src.SetSecret(808);

		std::stringstream binStream(std::ios::in | std::ios::out | std::ios::binary);
		BinarySaveVisitor saver(binStream);
		src.visit_data_members(saver);

		Hero* cloned = class_cast<Hero>(src.get_type().new_instance());
		assert(cloned != nullptr);
		BinaryLoadVisitor loader(binStream);
		cloned->visit_data_members(loader);

		assert(cloned->Hp == 900);
		assert(cloned->Cache == 0); // transient preserved default
		assert(cloned->Name == "SavedHero");
		assert(cloned->Color == EColor::Color_Green);
		assert(cloned->Pos.X == 7 && cloned->Pos.Y == 8 && cloned->Pos.Z == 9);
		assert(cloned->Speed == 3.5f);
		assert(cloned->Flags == 0x1234u);
		assert(!cloned->IsAlive && cloned->IsHidden);
		assert(cloned->Scores[0] == 100 && cloned->Scores[1] == 200 && cloned->Scores[2] == 300);
		assert(cloned->Inventory.size() == 2 && cloned->Inventory[0] == 42 && cloned->Inventory[1] == 43);
		assert(cloned->GetSecret() == 808);

		// Verify collapsed class_pointer_info_impl & struct_pointer_info_impl set_pointer_*
		Point2D boundWp(99, 100);
		PointerBindVisitor pbv(&src, &boundWp);
		cloned->visit_data_members(pbv);
		assert(pbv.classSetCount == 1 && cloned->Target == &src);
		assert(pbv.structSetCount == 1 && cloned->Waypoint == &boundWp);

		delete cloned;
	}

	std::cout << "opC++ compact dialect test passed" << std::endl;
	return 0;
}
