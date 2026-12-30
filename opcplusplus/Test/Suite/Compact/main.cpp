#include <cassert>
#include <cstring>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#ifndef OPCPP_TEST_OOH_INDEX
#define OPCPP_TEST_OOH_INDEX "Generated/Compact/Generated.oohindex"
#endif
#ifndef OPCPP_TEST_OCPP_INDEX
#define OPCPP_TEST_OCPP_INDEX "Generated/Compact/Generated.ocppindex"
#endif

#include OPCPP_TEST_OOH_INDEX
#include OPCPP_TEST_OCPP_INDEX

int suite::compact::RefHolder::SharedCounter = 999;

using namespace opcpp::accessors;
using namespace opcpp::base;
using namespace opcpp::casting;
#ifdef OPCPP_DIRECT_DIALECT
using namespace opcpp::direct;
#endif
using namespace opcpp::fields;
using namespace opcpp::registration;
using namespace opcpp::visitors;

struct CountingVisitor : public visitor_base
{
	int intSum = 0;
	int bitTrueCount = 0;
	int structCount = 0;
	int enumVal = 0;
	int ptrCount = 0;
	int refVal = 0;
	int rrefVal = 0;
	int lrefCount = 0;
	int rrefCount = 0;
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
		if (info.is_rvalue())
		{
			++rrefCount;
			rrefVal = *p;
			*p += 10;
		}
		else
		{
			++lrefCount;
			refVal = *p;
			*p += 1;
		}
	}

	void visit(array_info& info) override
	{
		for (bool ok = info.begin(); ok; ok = info.increment())
		{
			if (int* p = info.get_inner()->cast<int>())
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

// Mock Beakiez opstream_buffer / ofstream_encrypted / opEngineLoadStream contracts
struct MockOpStreamBuffer
{
	std::vector<char> data;
	size_t pos = 0;

	bool sputn(const char* src, std::streamsize s)
	{
		if (s > 0)
		{
			const size_t old = data.size();
			data.resize(old + static_cast<size_t>(s));
			std::memcpy(data.data() + old, src, static_cast<size_t>(s));
		}
		return true;
	}

	bool read(void* dst, std::streamsize s)
	{
		if (pos + static_cast<size_t>(s) > data.size())
			return false;
		if (s > 0)
			std::memcpy(dst, data.data() + pos, static_cast<size_t>(s));
		pos += static_cast<size_t>(s);
		return true;
	}
};

struct MockEncryptedOut
{
	MockOpStreamBuffer buf;
	MockOpStreamBuffer* rdbuf() { return &buf; }
};

struct MockEngineLoadStream
{
	const std::vector<char>& data;
	size_t pos = 0;
	explicit MockEngineLoadStream(const std::vector<char>& d) : data(d) {}

	void read(void* dst, size_t n)
	{
		assert(pos + n <= data.size());
		if (n > 0)
			std::memcpy(dst, data.data() + pos, n);
		pos += n;
	}
};

static suite::compact::Hero make_rich_hero()
{
	using namespace suite::compact;
	Hero src;
	src.Hp = 900;
	src.Cache = 12345; // transient: must NOT overwrite dst
	src.Name = "SavedHero";
	src.Color = EColor::Color_Green;
	src.Pos = Point3D(7, 8, 9);
	src.Speed = 3.5f;
	src.Flags = 0x12345678u;
	src.IsAlive = false;
	src.IsHidden = true;
	src.Scores[0] = 100; src.Scores[1] = 200; src.Scores[2] = 300;
	src.Scale = {4.25f, 5.5f, 6.75f};
	src.Inventory = {42, 43, 44};
	src.Trail = {Point3D(1, 2, 3), Point3D(4, 5, 6), Point3D(7, 8, 9)};
	src.Normals = {{0.0f, 1.0f, 0.0f}, {1.0f, 0.0f, 0.0f}};
	src.Mask = {true, false, true, true, false};
	src.PathPoints = {Point2D(10, 20), Point2D(30, 40)};
	src.UniqueIds = {3, 1, 9};
	src.TagPair = {77, "boss"};
	src.Stats = {{"str", 25}, {"int", 18}, {"vit", 30}};
	src.Bonus = 999;
	src.WideTitle = L"Champion";
	src.SetSecret(808);
	return src;
}

static void assert_hero_matches(const suite::compact::Hero& got, const suite::compact::Hero& exp)
{
	assert(got.Hp == exp.Hp);
	assert(got.Cache == 0); // transient preserved default
	assert(got.Name == exp.Name);
	assert(got.Color == exp.Color);
	assert(got.Pos.X == exp.Pos.X && got.Pos.Y == exp.Pos.Y && got.Pos.Z == exp.Pos.Z);
	assert(got.Speed == exp.Speed);
	assert(got.Flags == exp.Flags);
	assert(got.IsAlive == exp.IsAlive && got.IsHidden == exp.IsHidden);
	assert(got.Scores[0] == exp.Scores[0] && got.Scores[1] == exp.Scores[1] && got.Scores[2] == exp.Scores[2]);
	assert(got.Scale == exp.Scale);
	assert(got.Inventory == exp.Inventory);
	assert(got.Trail.size() == exp.Trail.size());
	for (size_t i = 0; i < exp.Trail.size(); ++i)
		assert(got.Trail[i].X == exp.Trail[i].X && got.Trail[i].Y == exp.Trail[i].Y && got.Trail[i].Z == exp.Trail[i].Z);
#ifdef OPCPP_DIRECT_DIALECT
	assert(got.Normals.size() == exp.Normals.size());
	for (size_t i = 0; i < exp.Normals.size(); ++i)
		assert(got.Normals[i].x == exp.Normals[i].x && got.Normals[i].y == exp.Normals[i].y && got.Normals[i].z == exp.Normals[i].z);
	assert(got.Mask == exp.Mask);
#endif
	assert(got.PathPoints.size() == exp.PathPoints.size());
	{
		auto it1 = got.PathPoints.begin();
		auto it2 = exp.PathPoints.begin();
		for (; it1 != got.PathPoints.end(); ++it1, ++it2)
			assert(it1->X == it2->X && it1->Y == it2->Y);
	}
	assert(got.UniqueIds == exp.UniqueIds);
	assert(got.TagPair == exp.TagPair);
	assert(got.Stats == exp.Stats);
	assert(got.Bonus == exp.Bonus);
	assert(got.WideTitle == exp.WideTitle);
	assert(got.GetSecret() == exp.GetSecret());
}

int main()
{
	using namespace suite::compact;

	// 1. Verify cache-friendly compact data_field & direct field_desc footprints
	static_assert(sizeof(data_field) <= (sizeof(void*) == 8 ? 32 : 24), "data_field must stay compact");
#ifdef OPCPP_DIRECT_DIALECT
	static_assert(sizeof(field_desc) == (sizeof(void*) == 8 ? 16 : 12), "field_desc must stay 16 bytes on x64 / 12 bytes on x86");
#endif

	// 2. Verify compile-time POD auto-detection, std::byte, C++20 concepts, and safety exclusions
	static_assert(opcpp::metadata::is_pod_serializable<int>::value == 1, "int must be POD");
	static_assert(opcpp::metadata::is_pod_serializable<std::byte>::value == 1, "std::byte must be POD");
	static_assert(opcpp::metadata::is_pod_serializable<Point2D>::value == 1, "Point2D must be auto-detected POD");
	static_assert(opcpp::metadata::is_pod_serializable<Point3D>::value == 1, "Point3D must be auto-detected POD");
	static_assert(opcpp::metadata::is_pod_serializable<CustomMathVec>::value == 1, "CustomMathVec declared POD");
	static_assert(opcpp::metadata::is_pod_serializable<std::array<float, 3>>::value == 1, "std::array<float,3> must be POD");
	static_assert(opcpp::metadata::is_pod_serializable<PaddedStruct>::value == 0, "PaddedStruct must NOT leak padding as POD");
	static_assert(opcpp::metadata::is_pod_serializable<TransientStruct>::value == 0, "TransientStruct must NOT be POD");
	static_assert(opcpp::metadata::is_pod_serializable<NativeFieldStruct>::value == 0, "NativeFieldStruct must NOT be POD");
	static_assert(opcpp::metadata::is_pod_serializable<Hero>::value == 0, "Hero class must NOT be POD");
	static_assert(opcpp::metadata::is_pod_serializable<std::string>::value == 0, "std::string must NOT be POD");
	static_assert(opcpp::concepts::pod_serializable<Point3D>, "concept pod_serializable<Point3D>");
	static_assert(opcpp::concepts::pod_serializable<std::byte>, "concept pod_serializable<std::byte>");
	static_assert(!opcpp::concepts::pod_serializable<PaddedStruct>, "!pod_serializable<PaddedStruct>");
	static_assert(opcpp::concepts::opclass_type<Hero>, "concept opclass_type<Hero>");
	static_assert(opcpp::concepts::opstruct_type<Point3D>, "concept opstruct_type<Point3D>");
	static_assert(opcpp::concepts::openum_type<EColor>, "concept openum_type<EColor>");
	static_assert(opcpp::concepts::binary_write_stream<binary_buffer_writer>, "binary_write_stream<binary_buffer_writer>");
	static_assert(opcpp::concepts::binary_write_stream<std::ostream>, "binary_write_stream<std::ostream>");
	static_assert(opcpp::concepts::binary_write_stream<MockEncryptedOut>, "binary_write_stream<MockEncryptedOut>");
	static_assert(!opcpp::concepts::binary_write_stream<int>, "!binary_write_stream<int>");
	static_assert(opcpp::concepts::binary_read_stream<binary_buffer_reader>, "binary_read_stream<binary_buffer_reader>");
	static_assert(opcpp::concepts::binary_read_stream<std::istream>, "binary_read_stream<std::istream>");
	static_assert(opcpp::concepts::binary_read_stream<MockEngineLoadStream>, "binary_read_stream<MockEngineLoadStream>");
	static_assert(!opcpp::concepts::binary_read_stream<int>, "!binary_read_stream<int>");

	// 3. Verify openum table-driven conversions & tracker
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

	// 4. Verify Hero reflection, bitfields, opreflect, transient, private fields, pointers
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
	assert(heroType.get_field_count() == 24);
	assert(heroType.get_local_field_count() == 20);
	assert(heroType.get_parent_field_count() == 4);
	assert(heroType.get_size() == sizeof(Hero));
	assert(heroType.get_field(100) == nullptr);
	assert(class_tracker::get_type(heroType.get_id()) == &heroType);
	assert(heroType.is_child_of(*get_class_type<ActorBase>::get()));
	assert(class_cast<Hero>(static_cast<class_base*>(&h)) == &h);
	assert(class_cast<ActorBase>(static_cast<class_base*>(&h)) == static_cast<ActorBase*>(&h));

	// Verify runtime type_base::is_pod (available in both Tier 2 Compact and Tier 3 Direct)
	assert(Point3D().get_type().is_pod());
	assert(!PaddedStruct().get_type().is_pod());
	assert(!heroType.is_pod());

#ifdef OPCPP_DIRECT_DIALECT
	// Verify structured opcpp::direct entry points & runtime type_base::get_direct_desc (Tier 3 Direct)
	const type_desc* heroDesc = get_type_desc<Hero>();
	const type_desc* p3Desc = get_type_desc<Point3D>();
	const type_desc* padDesc = get_type_desc<PaddedStruct>();
	assert(heroDesc != nullptr && heroDesc == heroType.get_direct_desc());
	assert(heroDesc->is_class() && !heroDesc->is_pod() && heroDesc->is_serializable());
	assert(p3Desc != nullptr && p3Desc == Point3D().get_type().get_direct_desc());
	assert(p3Desc->is_struct() && p3Desc->is_pod() && Point3D().get_type().is_pod());
	assert(padDesc != nullptr && !padDesc->is_pod() && !PaddedStruct().get_type().is_pod());

	size_t directFieldCount = 0;
	size_t directPodFieldCount = 0;
	for_each_field(h, [&](const field_desc& fd, void*) {
		++directFieldCount;
		if (fd.is_pod())
			++directPodFieldCount;
	});
	assert(directFieldCount == heroType.get_field_count());
	assert(directPodFieldCount >= 5); // Hp, Cache, Pos, Speed, Flags, Scores, Scale, Secret
#endif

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
	assert(p3Type.get_local_field_count() == 1);
	assert(p3Type.get_parent_field_count() == 2);
	assert(p3Type.get_size() == sizeof(Point3D));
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

#ifdef OPCPP_DIRECT_DIALECT
	// Direct zero-virtual field lookup via opcpp::direct::find_field_ptr
	int* directHp = find_field_ptr<int>(h, "actor_hp");
	assert(directHp == &h.Hp && *directHp == 250);
	*directHp = 260;
	assert(h.Hp == 260);
	assert(find_field_ptr<double>(h, "actor_hp") == nullptr); // mismatched size safely rejected
	int* directSecret = find_field_ptr<int>(h, "Secret");
	assert(directSecret != nullptr && *directSecret == 321);
#endif
#endif

	// 5. Verify multiple-inheritance non-zero base_offset (MixedHero : PlainMixin, ActorBase)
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

#if !defined(OPCPP_COMPACT_INTERNAL_ONLY) && defined(OPCPP_DIRECT_DIALECT)
	// Direct field lookup across multiple-inheritance base_offset
	int* mhHp = find_field_ptr<int>(mh, "actor_hp");
	int* mhExtra = find_field_ptr<int>(mh, "Extra");
	assert(mhHp == &mh.Hp && *mhHp == 42);
	assert(mhExtra == &mh.Extra && *mhExtra == 88);
#endif

	// 6. Verify lvalue/rvalue reference members & reflected static member
	{
		int ext = 500;
		int rval = 70;
		RefHolder rh(ext, std::move(rval));
		assert(rh.get_type().new_instance() == nullptr); // no default constructor
		CountingVisitor rcv;
		rh.visit_data_members(rcv);
		assert(rcv.lrefCount == 1 && rcv.refVal == 500 && ext == 501);
		assert(rcv.rrefCount == 1 && rcv.rrefVal == 70 && rval == 80);
		assert(rcv.intSum == 999);

		// Binary round-trip of class containing both T& and T&&
		binary_buffer_writer rw;
		binary_save_archiver rsaver(rw); // CTAD!
		rsaver << rh;

		int dstExt = 0;
		int dstRval = 0;
		RefHolder dstRh(dstExt, std::move(dstRval));
		binary_buffer_reader rr(rw.as_bytes());
		binary_load_archiver rloader(rr); // CTAD!
		rloader >> dstRh;
		assert(rloader.ok() && rr.remaining_bytes().empty());
		assert(dstExt == 501 && dstRval == 80);
	}

#ifdef OPCPP_DIRECT_DIALECT
	// 7. Verify opcpp::direct::save_binary / load_binary + native/padded/transient struct safety
	{
		Hero src = make_rich_hero();
		std::vector<unsigned char> buf;
		save_binary(buf, src);
		assert(!buf.empty());

		Hero dst;
		assert(load_binary(buf, dst));
		assert_hero_matches(dst, src);

		// Empty std::optional round-trip
		src.Bonus.reset();
		buf.clear();
		save_binary(buf, src);
		dst.Bonus = 123;
		assert(load_binary(buf, dst));
		assert(!dst.Bonus.has_value());

		// NativeFieldStruct: unreflected native field MUST NOT be overwritten
		NativeFieldStruct nsSrc;
		nsSrc.Reflected = 456;
		nsSrc.Hidden = 777;
		buf.clear();
		save_binary(buf, nsSrc);
		NativeFieldStruct nsDst;
		nsDst.Hidden = 99;
		assert(load_binary(buf, nsDst));
		assert(nsDst.Reflected == 456 && nsDst.Hidden == 99);

		// PaddedStruct: exact 5 bytes (1 + 4), zero padding leaked
		PaddedStruct psSrc(0x7Au, 0x11223344);
		buf.clear();
		save_binary(buf, psSrc);
		assert(buf.size() == sizeof(unsigned char) + sizeof(int));
		PaddedStruct psDst;
		assert(load_binary(buf, psDst));
		assert(psDst.Tag == 0x7Au && psDst.Value == 0x11223344);

		// Truncated buffer safely fails bounds check
		Hero badDst;
		assert(!load_binary(buf.data(), 2, badDst));
	}
#endif

	// 8. Verify opcpp::visitors::binary_save_archiver & binary_load_archiver across ALL stream contracts
	{
		const Hero src = make_rich_hero();

		// 8a. Flat binary_buffer_writer / binary_buffer_reader (fastest path)
		{
			binary_buffer_writer writer;
			binary_save_archiver<binary_buffer_writer> saver(writer);
			saver << src; // const T& overload!
			assert(!writer.empty());

			binary_buffer_reader reader(writer);
			binary_load_archiver<binary_buffer_reader> loader(reader);
			Hero dst;
			loader >> dst;
			assert(loader.ok() && reader.ok() && reader.remaining() == 0);
			assert_hero_matches(dst, src);
		}

		// 8b. std::streambuf via std::stringstream (Beakiez binary_save_archiver<std::streambuf>(ofstream) contract)
		{
			std::stringstream ss(std::ios::in | std::ios::out | std::ios::binary);
			binary_save_archiver<std::streambuf> saver(ss);
			saver << src;

			binary_load_archiver<std::stringstream> loader(ss);
			Hero dst;
			loader >> dst;
			assert(loader.ok());
			assert_hero_matches(dst, src);
		}

		// 8c. Direct std::ostream + std::streambuf reader
		{
			std::stringstream ss(std::ios::in | std::ios::out | std::ios::binary);
			binary_save_archiver<std::ostream> saver(ss);
			saver << src;

			binary_load_archiver<std::streambuf> loader(*ss.rdbuf());
			Hero dst;
			loader >> dst;
			assert(loader.ok());
			assert_hero_matches(dst, src);
		}

		// 8d. Beakiez custom streams: MockEncryptedOut::rdbuf() -> MockOpStreamBuffer & MockEngineLoadStream (void read)
		{
			MockEncryptedOut encOut;
			binary_save_archiver<MockOpStreamBuffer> saver(encOut);
			saver << src;
			assert(!encOut.buf.data.empty());

			MockEngineLoadStream loadStream(encOut.buf.data);
			binary_load_archiver<MockEngineLoadStream> loader(loadStream);
			Hero dst;
			loader >> dst;
			assert(loader.ok() && loadStream.pos == encOut.buf.data.size());
			assert_hero_matches(dst, src);

			// Also test direct MockOpStreamBuffer read (bool read)
			binary_load_archiver<MockOpStreamBuffer> bufLoader(encOut.buf);
			Hero dst2;
			bufLoader >> dst2;
			assert(bufLoader.ok());
			assert_hero_matches(dst2, src);
		}
	}

#ifndef OPCPP_COMPACT_INTERNAL_ONLY
	// 9. Verify polymorphic pointer graph round-trip (shared aliasing, self-cycle, NULL, multiple inheritance)
	//    and opcpp::functions::clone_object
	{
		Hero graphHero = make_rich_hero();
		MixedHero graphMixed;
		graphMixed.Hp = 555;
		graphMixed.Name = "MixedDerived";
		graphMixed.Extra = 777;
		Point2D sharedWp(88, 99);

		graphHero.Target = &graphHero; // self-cycle!
		graphHero.Waypoint = &sharedWp;

		ActorBase* p1 = &graphHero;
		ActorBase* p2 = &graphHero; // aliased!
		ActorBase* p3 = &graphMixed; // multiple-inheritance derived via base pointer!
		ActorBase* pNull = nullptr;
		Point2D* wp1 = &sharedWp;
		Point2D* wp2 = &sharedWp; // aliased struct pointer!
		Point2D* wpNull = nullptr;

		binary_buffer_writer writer;
		binary_save_archiver<binary_buffer_writer> saver(writer);
		saver << p1 << p2 << p3 << pNull << wp1 << wp2 << wpNull;

		ActorBase* l1 = nullptr;
		ActorBase* l2 = nullptr;
		ActorBase* l3 = nullptr;
		ActorBase* lNull = &graphHero;
		Point2D* lwp1 = nullptr;
		Point2D* lwp2 = nullptr;
		Point2D* lwpNull = &sharedWp;

		binary_buffer_reader reader(writer);
		binary_load_archiver<binary_buffer_reader> loader(reader);
		loader >> l1 >> l2 >> l3 >> lNull >> lwp1 >> lwp2 >> lwpNull;
		assert(loader.ok() && reader.remaining() == 0);

		assert(l1 != nullptr && l1 == l2); // aliasing preserved!
		assert(lNull == nullptr);
		Hero* lHero = class_cast<Hero>(l1);
		assert(lHero != nullptr);
		assert_hero_matches(*lHero, graphHero);
		assert(lHero->Target == lHero); // self-cycle preserved!
		assert(lHero->Waypoint != nullptr && lHero->Waypoint == lwp1 && lwp1 == lwp2); // struct pointer aliasing preserved!
		assert(lwp1->X == 88 && lwp1->Y == 99);
		assert(lwpNull == nullptr);

		MixedHero* lMixed = class_cast<MixedHero>(l3);
		assert(lMixed != nullptr);
		assert(lMixed->Hp == 555 && lMixed->Name == "MixedDerived" && lMixed->Extra == 777);

		// Verify clone_object through base pointer
		ActorBase* clonedBase = opcpp::functions::clone_object(static_cast<ActorBase*>(&graphHero));
		assert(clonedBase != nullptr);
		Hero* clonedHero = class_cast<Hero>(clonedBase);
		assert(clonedHero != nullptr && clonedHero != &graphHero);
		assert_hero_matches(*clonedHero, graphHero);
		assert(clonedHero->Target != nullptr && clonedHero->Target != &graphHero);
		assert(clonedHero->Waypoint != nullptr && clonedHero->Waypoint->X == 88 && clonedHero->Waypoint->Y == 99);

		// Cleanup heap objects created during pointer deserialization & clone
		delete lHero->Target; // deletes lHero (since lHero->Target == lHero)
		delete lMixed;
		delete lwp1;
		delete clonedHero->Target;
		delete clonedHero->Waypoint;
		delete clonedHero;
	}
#endif

	// 10. Verify collapsed class_pointer_info_impl & struct_pointer_info_impl set_pointer_*
	{
		Hero dst;
		Point2D boundWp(99, 100);
		PointerBindVisitor pbv(&h, &boundWp);
		dst.visit_data_members(pbv);
		assert(pbv.classSetCount == 1 && dst.Target == &h);
		assert(pbv.structSetCount == 1 && dst.Waypoint == &boundWp);
	}

	// 11. Verify std::span, std::string_view, std::byte, CTAD, zero-copy flat-buffer loads,
	//     wire interop (vector <-> span, string <-> string_view), and info_cast fixes
	{
		const unsigned char rawBytes[5] = { 0x10, 0x20, 0x30, 0x40, 0x50 };
		int srcInts[3] = { 111, 222, 333 };

		ViewHolder srcV;
		srcV.RawByte = std::byte{0xC3};
		srcV.BytePayload = { std::byte{0x01}, std::byte{0x02}, std::byte{0xFE}, std::byte{0xFF} };
		srcV.NameView = "zero_copy_view";
		srcV.ConstBytesSpan = std::span<const unsigned char>(rawBytes, 5);
		srcV.MutableIntsSpan = std::span<int>(srcInts, 3);

		// Verify info_cast / member_info::cast works for std::string_view and std::span
		struct ViewCastCheck : public visitor_base
		{
			bool castSvOk = false;
			bool castSpanOk = false;
			bool castWrongFailed = false;
			void visit(string_view_info& info) override
			{
				auto* p = info.cast<std::string_view>();
				castSvOk = (p != nullptr && *p == "zero_copy_view");
				castWrongFailed = (info.cast<std::string>() == nullptr);
			}
			void visit(span_info& info) override
			{
				if (!info.is_const_elements())
				{
					auto* p = info.cast<std::span<int>>();
					castSpanOk = (p != nullptr && p->size() == 3 && (*p)[2] == 333);
				}
			}
		} vcc;
		srcV.visit_data_members(vcc);
		assert(vcc.castSvOk && vcc.castSpanOk && vcc.castWrongFailed);

		// 11a. Archiver CTAD + binary_buffer_writer::as_bytes()/as_span()/as_string_view()
		{
			binary_buffer_writer writer;
			binary_save_archiver saver(writer);
			saver << srcV;
			assert(writer.as_bytes().size() == writer.size());
			assert(writer.as_span().size() == writer.size());
			assert(writer.as_string_view().size() == writer.size());

			int dstBacking[5] = { -1, -1, -1, -1, -1 };
			ViewHolder dstV;
			dstV.RawByte = std::byte{0};
			dstV.MutableIntsSpan = std::span<int>(dstBacking, 5);

			binary_buffer_reader reader(writer.as_bytes());
			binary_load_archiver loader(reader);
			loader >> dstV;
			assert(loader.ok() && reader.ok() && reader.remaining_span().empty());
			assert(dstV.RawByte == std::byte{0xC3});
			assert(dstV.BytePayload == srcV.BytePayload);
			assert(dstV.NameView == "zero_copy_view");
			// Zero-copy guarantee: NameView and ConstBytesSpan point directly inside writer's buffer!
			const char* bufBegin = reinterpret_cast<const char*>(writer.data());
			const char* bufEnd = bufBegin + writer.size();
			assert(dstV.NameView.data() >= bufBegin && dstV.NameView.data() + dstV.NameView.size() <= bufEnd);
			assert(dstV.ConstBytesSpan.size() == 5);
			assert(dstV.ConstBytesSpan.data() >= writer.data() && dstV.ConstBytesSpan.data() + 5 <= writer.data() + writer.size());
			for (size_t i = 0; i < 5; ++i)
				assert(dstV.ConstBytesSpan[i] == rawBytes[i]);
			// Mutable dynamic span shrank to loaded count and populated dstBacking in-place
			assert(dstV.MutableIntsSpan.size() == 3 && dstV.MutableIntsSpan.data() == dstBacking);
			assert(dstBacking[0] == 111 && dstBacking[1] == 222 && dstBacking[2] == 333 && dstBacking[3] == -1);

			// Also verify binary_buffer_reader from std::string_view
			int dstBacking2[3] = { 0, 0, 0 };
			ViewHolder dstV2;
			dstV2.MutableIntsSpan = std::span<int>(dstBacking2, 3);
			binary_buffer_reader svReader(writer.as_string_view());
			binary_load_archiver svLoader(svReader);
			svLoader >> dstV2;
			assert(svLoader.ok() && dstV2.NameView == "zero_copy_view" && dstBacking2[1] == 222);

			// Safety: loading zero-copy views from non-flat std::stringstream must fail cleanly
			std::stringstream ss(std::ios::in | std::ios::out | std::ios::binary);
			ss.write(reinterpret_cast<const char*>(writer.data()), static_cast<std::streamsize>(writer.size()));
			int dstBacking3[4] = { 0, 0, 0, 0 };
			ViewHolder badStreamDst;
			badStreamDst.MutableIntsSpan = std::span<int>(dstBacking3, 4);
			binary_load_archiver streamLoader(ss);
			streamLoader >> badStreamDst;
			assert(!streamLoader.ok());

			// Safety: undersized mutable span must fail cleanly
			int smallBacking[2] = { 0, 0 };
			ViewHolder badSizeDst;
			badSizeDst.MutableIntsSpan = std::span<int>(smallBacking, 2);
			binary_buffer_reader smallReader(writer.as_span());
			binary_load_archiver smallLoader(smallReader);
			smallLoader >> badSizeDst;
			assert(!smallLoader.ok());
		}

		// 11b. Wire interop: std::string -> std::string_view, std::vector<T> -> std::span<const/mut T>
		{
			std::string ownedStr = "wire_interop_text";
			std::vector<unsigned char> ownedBytes = { 9, 8, 7, 6 };
			std::vector<int> ownedInts = { 10, 20, 30 };

			binary_buffer_writer w;
			binary_save_archiver saver(w);
			saver << ownedStr << ownedBytes << ownedInts;

			std::string_view loadedSv;
			std::span<const unsigned char> loadedConstSpan;
			int fixedBuf[3] = { 0, 0, 0 };
			std::span<int, 3> loadedFixedSpan(fixedBuf);

			binary_buffer_reader r(w.as_span());
			binary_load_archiver loader(r);
			loader >> loadedSv >> loadedConstSpan >> loadedFixedSpan;
			assert(loader.ok() && r.remaining() == 0);
			assert(loadedSv == ownedStr);
			assert(loadedConstSpan.size() == 4 && loadedConstSpan[0] == 9 && loadedConstSpan[3] == 6);
			assert(fixedBuf[0] == 10 && fixedBuf[1] == 20 && fixedBuf[2] == 30);

			// Mismatched fixed-extent span must fail cleanly
			std::vector<int> twoInts = { 1, 2 };
			binary_buffer_writer w2;
			binary_save_archiver s2(w2);
			s2 << twoInts;
			binary_buffer_reader r2(w2.as_bytes());
			binary_load_archiver l2(r2);
			l2 >> loadedFixedSpan;
			assert(!l2.ok());
		}

#ifdef OPCPP_DIRECT_DIALECT
		// 11c. Direct API with std::vector<std::byte> and std::span<const std::byte>,
		//      plus aligned vs unaligned zero-copy std::span<const Point3D>
		{
			std::vector<std::byte> byteBuf;
			save_binary(byteBuf, srcV);
			assert(!byteBuf.empty());

			int dstBacking[3] = { 0, 0, 0 };
			ViewHolder dstV;
			dstV.MutableIntsSpan = std::span<int>(dstBacking, 3);
			assert(load_binary(std::span<const std::byte>(byteBuf), dstV));
			assert(dstV.RawByte == std::byte{0xC3});
			assert(dstV.BytePayload == srcV.BytePayload);
			assert(dstV.NameView == "zero_copy_view");
			assert(dstBacking[0] == 111 && dstBacking[2] == 333);

			// Aligned zero-copy std::span<const Point3D> from std::vector<Point3D>
			std::vector<Point3D> pts = { Point3D(1, 2, 3), Point3D(4, 5, 6) };
			std::vector<std::byte> ptsBuf;
			save_binary(ptsBuf, pts);
			std::span<const Point3D> ptsView;
			// size_t header is 8 bytes on x64 / 4 bytes on x86, so payload is naturally 4-byte aligned for Point3D!
			assert(load_binary(ptsBuf, ptsView));
			assert(ptsView.size() == 2 && ptsView[0].X == 1 && ptsView[1].Z == 6);
			assert(reinterpret_cast<const std::byte*>(ptsView.data()) >= ptsBuf.data()
				&& reinterpret_cast<const std::byte*>(ptsView.data()) < ptsBuf.data() + ptsBuf.size());

			// Unaligned offset (shift by 1 byte) MUST safely reject zero-copy Point3D span
			std::vector<std::byte> shifted(ptsBuf.size() + 1u);
			std::memcpy(shifted.data() + 1u, ptsBuf.data(), ptsBuf.size());
			std::span<const Point3D> badAlignedView;
			assert(!load_binary(std::span<const std::byte>(shifted).subspan(1u), badAlignedView));
		}
#endif
	}

#ifdef OPCPP_DIRECT_DIALECT
	std::cout << "opC++ direct dialect test passed" << std::endl;
#else
	std::cout << "opC++ compact dialect test passed" << std::endl;
#endif
	return 0;
}
