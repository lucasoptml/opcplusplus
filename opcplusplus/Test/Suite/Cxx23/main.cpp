#include <vector>
#include <array>
#include <span>
#include <string>
#include <string_view>
#include <optional>
#include <variant>
#include <unordered_map>
#include <unordered_set>
#include <memory>
#include <compare>
#include <concepts>
#include <cassert>
#include <cstring>
#include <iostream>
#include <type_traits>

#include "Generated/Cxx23/Generated.oohindex"
#include "Generated/Cxx23/Generated.ocppindex"

using namespace opcpp::accessors;
using namespace opcpp::base;

class ModernReflectionVisitor : public visitor_base
{
public:
	int vecCount = 0;
	int stdArrCount = 0;
	int spanCount = 0;
	int spanSum = 0;
	int arrSum = 0;
	int uSetCount = 0;
	int uMSetCount = 0;
	int uMapCount = 0;
	int uMapSum = 0;
	int uMMapCount = 0;
	int uniquePtrCount = 0;
	int sharedPtrCount = 0;
	int optCount = 0;
	int svCount = 0;
	int byteTagCount = 0;
	bool spanCastOk = false;
	bool svCastOk = false;

	void visit(vector_info& info) override
	{
		++vecCount;
		assert(info.size() == 2);
	}

	void visit(std_array_info& info) override
	{
		++stdArrCount;
		assert(info.size() == 3);
		for (bool ok = info.begin(); ok; ok = info.increment())
		{
			int* v = info.get_inner()->cast<int>();
			assert(v != nullptr);
			arrSum += *v;
		}
	}

	void visit(span_info& info) override
	{
		++spanCount;
		assert(info.size() == 3);
		spanCastOk = (info.cast<std::span<int>>() != nullptr);
		for (bool ok = info.begin(); ok; ok = info.increment())
		{
			int* v = info.get_inner()->cast<int>();
			assert(v != nullptr);
			spanSum += *v;
		}
	}

	void visit(unordered_set_info& info) override
	{
		++uSetCount;
		assert(info.size() == 2);
		assert(info.last());
	}

	void visit(unordered_multiset_info& info) override
	{
		++uMSetCount;
		assert(info.size() == 2);
	}

	void visit(unordered_map_info& info) override
	{
		++uMapCount;
		assert(info.size() == 2);
		for (bool ok = info.begin(); ok; ok = info.increment())
		{
			int* v = info.get_value()->cast<int>();
			assert(v != nullptr);
			uMapSum += *v;
		}
		assert(info.last());
	}

	void visit(unordered_multimap_info& info) override
	{
		++uMMapCount;
		assert(info.size() == 2);
	}

	void visit(unique_ptr_info& info) override
	{
		++uniquePtrCount;
		assert(info.is_null());
		assert(info.allocate_default());
		assert(!info.is_null());
		suite::cxx23::BaseItem* item = info.get_inner()->cast<suite::cxx23::BaseItem>();
		assert(item != nullptr && item->Label == "default");
		item->Id = 77;
	}

	void visit(shared_ptr_info& info) override
	{
		++sharedPtrCount;
		assert(info.is_null());
		assert(info.use_count() == 0);
		assert(info.allocate_default());
		assert(!info.is_null());
		assert(info.use_count() == 1);
	}

	void visit(optional_info& info) override
	{
		++optCount;
		if (std::strcmp(info.member_name(), "OptScore") == 0)
		{
			assert(info.has_value());
			int* v = info.get_inner()->cast<int>();
			assert(v != nullptr && *v == 99);
		}
		else if (std::strcmp(info.member_name(), "OptEmpty") == 0)
		{
			assert(!info.has_value());
			assert(info.emplace_default());
			assert(info.has_value());
			int* v = info.get_inner()->cast<int>();
			assert(v != nullptr && *v == 0);
			*v = 123;
		}
	}

	void visit(string_view_info& info) override
	{
		++svCount;
		svCastOk = (info.cast<std::string_view>() != nullptr);
		assert(info.length() == 8);
		assert(std::memcmp(info.char_data(), "hello_sv", 8) == 0);
		info.set_string("updated", 7);
	}

	void visit(bytes_info& info) override
	{
		if (std::strcmp(info.member_name(), "ByteTag") == 0)
		{
			++byteTagCount;
			assert(info.type_size() == sizeof(std::byte));
			std::byte b{0};
			std::memcpy(&b, info.address(), 1);
			assert(b == std::byte{0xAB});
		}
	}
};

int main()
{
	// Type-erased container insertion must match the exact element type.
	std::vector<unsigned short> words;
	auto wordInfo = build_accessor(words);
	assert(wordInfo.push_back(static_cast<unsigned short>(42)));
	assert(!wordInfo.push_back(static_cast<short>(42)));
	assert(!wordInfo.push_back(static_cast<unsigned char>(42)));
	assert(!wordInfo.insert_bytes(std::string("wrong type")));
	assert(words.size() == 1 && words[0] == 42);

	std::vector<signed char> signs;
	auto signInfo = build_accessor(signs);
	assert(signInfo.push_back(static_cast<signed char>(-7)));
	assert(!signInfo.push_back(static_cast<char>(-7)));
	assert(signs.size() == 1 && signs[0] == -7);

	// Verify modernized metafunctions & metadata traits
	static_assert(std::is_same_v<opcpp::metafunction::IF<true, int, double>::RET, int>);
	static_assert(std::is_same_v<opcpp::metafunction::IF<false, int, double>::RET, double>);
	static_assert(opcpp::metafunction::is_pointer<int*>::value);
	static_assert(!opcpp::metafunction::is_pointer<int>::value);
	static_assert(std::is_same_v<opcpp::metafunction::remove_pointer<int* const>::type, int>);
	static_assert(std::is_same_v<opcpp::metafunction::remove_cv<const volatile int>::type, int>);
	static_assert(opcpp::metadata::has_default_constructor<std::unordered_map<std::string, int>>::value);
	static_assert(opcpp::metadata::has_default_constructor<std::optional<int>>::value);

	using namespace suite::cxx23;
	static_assert(!std::is_copy_constructible_v<ModernWidget>);
	static_assert(std::is_move_constructible_v<ModernWidget>);
	static_assert(ModernWidget::CountArgs(1, 2.0, "three") == 3);
	static_assert(ModernWidget::AddNumeric(10, 20) == 30);
	static_assert(ModernWidget::TrailingConstrained(7) == 21);

	ModernWidget w(10);
	assert(w.AlignedVal == 10);
	assert(w.BraceVal == 20);
	assert(w.ExprVal == 12);
	assert(w.LogicVal == true);
	assert(w.MaskVal == 0x0F00);
	assert(w.NestedVec.size() == 2 && w.NestedVec[1][1] == 4);
	assert(w.MaxItems == 32);
	assert(w.Compute() == 21);
	assert(w.Seal() == 99);
	w.Touch(123);
	assert(w.CacheCount == 1);
	assert(w.GetLVal() == 20);
	assert(ModernWidget(5).GetRVal() == 20);
	std::string tmp = "abc";
	w.AcceptRValue(std::move(tmp));
	assert(w.DoubleVal() == 40);
	assert(w.ScaleWith(3) == 60);
	assert(w.DeducedSum(1, 2) == 23);
	assert(w.ConstAdd(3, 4) == 7);
	assert(w.PeekBrace() == 20);
	assert(std::string(w.RawText) == "hello \"world\" (raw)");

	ComparablePoint p1(3, 4);
	ComparablePoint p2(3, 4);
	ComparablePoint p3(3, 5);
	assert(p1 == p2);
	assert((p1 <=> p3) < 0);

	// Exercise extended STL reflection via visitor_base
	ModernReflectionVisitor visitor;
	w.visit_data_members(visitor);

	assert(visitor.vecCount == 1);
	assert(visitor.stdArrCount == 1 && visitor.arrSum == 6);
	assert(visitor.spanCount == 1 && visitor.spanSum == 6);
	assert(visitor.uSetCount == 1);
	assert(visitor.uMSetCount == 1);
	assert(visitor.uMapCount == 1 && visitor.uMapSum == 3);
	assert(visitor.uMMapCount == 1);
	assert(visitor.uniquePtrCount == 1 && w.UniqueItem && w.UniqueItem->Id == 77);
	assert(visitor.sharedPtrCount == 1 && w.SharedItem && w.SharedItem.use_count() == 1);
	assert(visitor.optCount == 2 && w.OptEmpty.has_value() && *w.OptEmpty == 123);
	assert(visitor.svCount == 1 && w.TagView == "updated");
	assert(visitor.byteTagCount == 1 && visitor.spanCastOk && visitor.svCastOk);

	// Verify lvalue and rvalue reference_info in Tier 1 Standard Dialect
	{
		int lv = 11;
		int rv = 22;
		RefBox rb(lv, std::move(rv));
		struct RefCheckVisitor : public visitor_base
		{
			int lcount = 0;
			int rcount = 0;
			void visit(reference_info& info) override
			{
				int* p = info.get_inner()->cast<int>();
				assert(p != nullptr);
				if (info.is_rvalue())
				{
					++rcount;
					assert(*p == 22);
					*p = 220;
				}
				else
				{
					++lcount;
					assert(*p == 11);
					*p = 110;
				}
			}
		} rcv;
		rb.visit_data_members(rcv);
		assert(rcv.lcount == 1 && rcv.rcount == 1 && lv == 110 && rv == 220);
	}

	std::cout << "opC++ C++23 and STL reflection test passed" << std::endl;
	return 0;
}
