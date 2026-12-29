
#pragma once

namespace nodes
{

	class ModifierSupportBase
	{
	public:
		void InitModifierSupport()
		{
			modifiers = NULL;
			automodifiers = NULL;
		}

		void SetModifiers(ModifiersNode* innode)
		{
			modifiers = innode;
		}

		ModifiersNode* GetModifiers()
		{
			return modifiers;
		}

		void SetAutoModifiers(AutoModifiersNode* node)
		{
			automodifiers = node;
		}

		AutoModifiersNode* GetAutoModifiers()
		{
			return automodifiers;
		}

		TerminalNode* AddBasicModifier(const opString& modifiername, Token token);
		ValuedModifierNode* AddValueModifier(const opString& modifiername);

		virtual bool			    HasModifier(const opString& modifiername) = 0;
		virtual bool			    HasModifier(Token modifiertoken) = 0;
		virtual ValuedModifierNode* GetValuedModifier(const opString& modifiername) = 0;

	protected:
		virtual void CreateModifiersNode() = 0;

		ModifiersNode* modifiers;
		AutoModifiersNode* automodifiers;

	public:
		// you must fetch modifier values using this, it runs through a cached map structure
		opNode* FetchModifier(const opString& modifiername)
		{
			ModifierMap::iterator end = ModifierGenerators.end();

			ModifierMap::iterator found = ModifierGenerators.Find(modifiername);

			if (found != end)
			{
				if ((*found).second.CachedModifier != NULL)
					return (*found).second.CachedModifier;

				//get the result from the generate modifier delegate
				opNode* result = (*found).second.GenerateModifier(modifiername);

				(*found).second.CachedModifier = result;

				return result;
			}

			return NULL;
		}

		// A presence-only criterion can check availability without computing the value.
		bool HasDeferredModifier(const opString& name)
		{
			ModifierMap::iterator found = ModifierGenerators.Find(name);
			return found != ModifierGenerators.end() && (*found).second.Deferred;
		}

		// XML and notation output request the ordinary automatic modifiers.
		void FetchAllModifiers()
		{
			ModifierMap::iterator it = ModifierGenerators.begin();
			ModifierMap::iterator end = ModifierGenerators.end();

			while (it != end)
			{
				if ((*it).second.Deferred || (*it).second.CachedModifier != NULL)
				{
					++it;
					continue;
				}

				const opString& modifiername = (*it).first;

				//get the result from the generate modifier delegate
				opNode* result = (*it).second.GenerateModifier(modifiername);

				(*it).second.CachedModifier = result;

				++it;
			}
		}

		ValuedModifierNode* FetchValueModifier(const opString& modifiername)
		{
			opNode* node = FetchModifier(modifiername);

			return node_cast<ValuedModifierNode>(node);
		}

		TerminalNode* FetchBasicModifier(const opString& modifiername)
		{
			opNode* node = FetchModifier(modifiername);

			return node_cast<TerminalNode>(node);
		}

	protected:
		// you must register each modifier we want to generate with this
		void RegisterModifier(const opString& modifiername, const ModifierDelegate& generator, bool deferred = false)
		{
			assert(!generator.empty());

			ModifierGenerators.Insert(modifiername, ModifierCache(generator, deferred));
		}

		void RegisterBasicModifier(const opString& modifiername)
		{
			ModifierDelegate modifier(this, &ModifierSupportBase::ModifierBasic);
			RegisterModifier(modifiername, modifier);
		}

		opNode* ModifierBasic(const opString& name)
		{
			return AddBasicModifier(name, T_MODIFIER);
		}

	protected:
		struct ModifierCache
		{
			ModifierCache()
			{
				CachedModifier = NULL;
			}

			ModifierCache(const ModifierDelegate& delegate, bool deferred) : Deferred(deferred)
			{
				GenerateModifier = delegate;
				CachedModifier = NULL;
			}

			ModifierDelegate GenerateModifier;
			opNode* CachedModifier;
			bool Deferred = false;
		};

		typedef opMap< opString, ModifierCache > ModifierMap;
		ModifierMap								 ModifierGenerators;

	};

}

namespace interfaces
{

	template<NodeType Parent>
	class ModifierSupport : public Parent, public ModifierSupportBase
	{
	public:
		IMPLEMENTS_INTERFACE(ModifierSupport);

		void Init()
		{
			InitModifierSupport();
		}

		// looks at auto and specified modifiers
		virtual bool HasModifier(const opString& modifiername);

		// only looks at special modifiers
		virtual bool HasModifier(Token modifiertoken);

		virtual opNode* GetVisibility(const opString& name)
		{
			return NULL;
		}

		// calls to GetValuedModifier will look at current modifiers, but also
		// attempt to fetch automatically generated modifiers
		virtual ValuedModifierNode* GetValuedModifier(const opString& modifiername);

		opNode* FetchModifier(const opString& name)
		{
			return ModifierSupportBase::FetchModifier(name);
		}

		void FetchAllModifiers()
		{
			return ModifierSupportBase::FetchAllModifiers();
		}

	protected:
		void CreateModifiersNode();
	};





}//end of namespace interfaces
