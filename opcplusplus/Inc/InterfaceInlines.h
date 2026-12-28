
#pragma once

#include "Interfaces.h"
#include "StatementInterfaces.h"
#include "StatementNodes.h"

///****************************************************************
/// Copyright © 2008 opGames LLC - All Rights Reserved
///
/// Authors: Kevin Depue & Lucas Ellis
///
/// File: InterfaceInlines.h
/// Date: 03/13/2007
///
/// Description:
///
/// Interface Inlines
///****************************************************************

///
/// DataStatements
///

template<NodeType Parent>
inline bool interfaces::DataStatements<Parent>::Parse()
{
	PARSE_START;
	{
		FindDataStatements();
	}
	PARSE_END;
}

template<NodeType Parent>
inline bool interfaces::DataStatements<Parent>::FindDataStatements()
{
	INSPECT_START(G_DATA_STATEMENT);
	{
		FindDataStatementOnly();
	}
	INSPECT_END;
}

template<NodeType Parent>
inline bool DataStatements<Parent>::FindDataStatementOnly()
{
	bool bIsFuncArg = (node_cast<FunctionArgumentDefinitionNode>(this) != NULL);
	if (bIsFuncArg)
	{
		if (this->IsEmpty())
			return false;
	}
	else if (!this->HasNumChildren(2))
	{
		return false;
	}

	stackedcontext<DataStatementNode> newNode = NEWNODE(DataStatementNode());
	newNode->CopyBasics(this->FirstChild());
	
	stacked<DataDeclarationNode> declaration = opNode::PushUntil<DataDeclarationNode>(T_ASSIGN,false);

	if(this->IsCurrent(T_ASSIGN))
	{
		newNode->SetDeclaration(*declaration);
		newNode->AppendNode(declaration);

		this->Erase(T_ASSIGN);
		stacked<DataInitializationNode> initialization = opNode::PushUntilEnd<DataInitializationNode>();
		
		newNode->SetInitialization(*initialization);
		newNode->AppendNode(initialization);
	}
	else if (!bIsFuncArg && declaration->HasNumChildren(3) && declaration->LastChild()->GetId() == G_BRACE_BLOCK)
	{
		// C++11 brace member initializer: Type name{...};
		stacked<opNode> brace = declaration->PopNode(declaration->LastChild());
		stacked<DataInitializationNode> initialization = NEWNODE(DataInitializationNode());
		initialization->CopyBasics(*brace);
		initialization->SetBraceInit(true);
		initialization->AppendNode(brace);

		newNode->SetDeclaration(*declaration);
		newNode->AppendNode(declaration);
		newNode->SetInitialization(*initialization);
		newNode->AppendNode(initialization);
	}
	else
	{
		newNode->SetDeclaration(*declaration);
		newNode->AppendNode(declaration);
	}
	
	this->SetInnerStatement(*newNode);
	this->AppendNode(newNode);
	
	return true;
}

//
// Trim
//


template<NodeType Parent>
bool Trim<Parent>::PreParse()
{
	PREPARSE_START;
	{
		this->DoTrim();
	}
	PREPARSE_END;
}

template<NodeType Parent>
bool Trim<Parent>::Parse()
{
	PARSE_START;
	{
		this->DoTrim();
	}
	PARSE_END;
}

template<NodeType Parent>
void Trim<Parent>::DoTrim()
{
	iterator i = this->GetBegin();
	iterator end = this->GetEnd();

	// Trim the front.
	while (i != end
		&& i->IsWhitespace())
	{
		iterator old = i;
		++i;
		this->DeleteNode(old);
	}

	if (this->IsEmpty())
		return;

	// Trim the end.
	i = this->GetBegin();
	end = --this->GetEnd();

	while (end != i
		&& end->IsWhitespace())
	{
		iterator old = end;
		--end;
		this->DeleteNode(old);
	}
}

//
// Namespaces
//

template<class Parent>
inline bool interfaces::Namespaces<Parent>::Parse()
{
	PARSE_START;
	{
		this->FindNamespaces();
	}
	PARSE_END;
}

template<class Parent>
inline void interfaces::Namespaces<Parent>::FindNamespaces()
{
	
	LOOP_START(G_NAMESPACE);
	{
		HIT(T_NAMESPACE)
		{
			// Check for preceding inline keyword (C++11 inline namespace)
			bool bFirstInline = false;
			if (this->GetPosition() != this->GetBegin())
			{
				iterator prev = this->GetPosition();
				--prev;
				while (prev != this->GetBegin() && (prev->IsWhitespace() || prev->IsComment()))
					--prev;
				if (prev->GetId() == T_INLINE)
				{
					bFirstInline = true;
					this->DeleteNode(prev);
				}
			}

			// Look ahead past whitespace/comments for anonymous namespace `namespace { ... }`
			{
				iterator look = this->GetPosition();
				++look;
				while (look != this->GetEnd() && (look->IsWhitespace() || look->IsComment()))
					++look;
				if (look != this->GetEnd() && look->GetId() == G_BRACE_BLOCK)
				{
					this->IncrementPosition();
					continue;
				}
			}

			stackedcontext<nodes::NamespaceNode> newNode = opNode::Make<nodes::NamespaceNode>(T_NAMESPACE);
			newNode->SetInline(bFirstInline);

			this->Erase(T_NAMESPACE);

			this->EatWhitespaceAndComments();

			stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);

			this->EatWhitespaceAndComments();

			if (this->IsCurrent(T_ASSIGN))
			{
				//create an alias instead (transform and set...)
				stackedcontext<NamespaceAliasNode> alias = opNode::Transform<NamespaceAliasNode>(newNode);

				alias->SetName(*name);
				alias->AppendNode(name);

				this->Erase(T_ASSIGN);

				this->EatWhitespaceAndComments();

				while (this->IsCurrent(T_ID))
				{
					stacked<TerminalNode> scope = opNode::Expect<TerminalNode>(T_ID);

					alias->AddScope(*scope);
					alias->AppendNode(scope);

					if (this->IsCurrent(T_SCOPE_RESOLUTION))
						this->Erase(T_SCOPE_RESOLUTION);
				}

				this->EatWhitespaceAndComments();

				this->Erase(T_SEMICOLON);

				this->InsertNodeAtCurrent(alias);
			}
			else if (this->IsCurrent(T_SCOPE_RESOLUTION))
			{
				// C++17 nested namespace (namespace a::b::c) and C++20 (namespace a::inline b)
				// Desugar into nested NamespaceNode / NamespaceBlockNode so scopes & modifiers work identically.
				vector< stacked<TerminalNode> > extraNames;
				vector<bool> extraInlines;

				while (this->IsCurrent(T_SCOPE_RESOLUTION))
				{
					this->Erase(T_SCOPE_RESOLUTION);
					this->EatWhitespaceAndComments();

					bool segInline = false;
					if (this->IsCurrent(T_INLINE))
					{
						this->Erase(T_INLINE);
						this->EatWhitespaceAndComments();
						segInline = true;
					}

					stacked<TerminalNode> segName = opNode::Expect<TerminalNode>(T_ID);
					extraNames.push_back(segName);
					extraInlines.push_back(segInline);

					this->EatWhitespaceAndComments();
				}

				stacked<BraceBlockNode>     bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
				stacked<NamespaceBlockNode> innerBody = opNode::Transform<NamespaceBlockNode>(bbn);

				// Build from innermost segment outward
				NamespaceNode* curNsRaw = NULL;
				stacked<NamespaceNode> curNs;
				for (int idx = (int)extraNames.size() - 1; idx >= 0; --idx)
				{
					stacked<NamespaceNode> segNode = NEWNODE(nodes::NamespaceNode());
					segNode->CopyBasics(*extraNames[idx]);
					segNode->SetInline(extraInlines[idx]);
					segNode->SetName(*extraNames[idx]);
					segNode->AppendNode(extraNames[idx]);

					if (!curNsRaw)
					{
						segNode->SetBody(*innerBody);
						segNode->AppendNode(innerBody);
					}
					else
					{
						stacked<NamespaceBlockNode> wrapBlock = NEWNODE(NamespaceBlockNode());
						wrapBlock->CopyBasics(*curNs);
						wrapBlock->AppendNode(curNs);
						segNode->SetBody(*wrapBlock);
						segNode->AppendNode(wrapBlock);
					}

					curNs = segNode;
					curNsRaw = *curNs;
				}

				newNode->SetName(*name);
				newNode->AppendNode(name);
				stacked<NamespaceBlockNode> outerBlock = NEWNODE(NamespaceBlockNode());
				outerBlock->CopyBasics(*curNs);
				outerBlock->AppendNode(curNs);
				newNode->SetBody(*outerBlock);
				newNode->AppendNode(outerBlock);

				this->InsertNodeAtCurrent(newNode);
			}
			else
			{
				newNode->SetName(*name);
				newNode->AppendNode(name);

				this->EatWhitespaceAndComments();

				stacked<BraceBlockNode>     bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
				stacked<NamespaceBlockNode> nbn = opNode::Transform<NamespaceBlockNode>(bbn);
				newNode->SetBody(*nbn);
				newNode->AppendNode(nbn);

				this->InsertNodeAtCurrent(newNode);
			}
		}
	}
	LOOP_END;
	
}

//
// UsingNamespace
//

template<class Parent>
inline bool interfaces::UsingNamespaceKeywords<Parent>::Parse()
{
	PARSE_START;
	{
		FindUsingNamespaceKeywords();
	}
	PARSE_END;
}

template<class Parent>
inline void UsingNamespaceKeywords<Parent>::FindUsingNamespaceKeywords()
{
	LOOP_START(G_USING_NAMESPACE_KEYWORD)
	{
		HIT(T_USING)
		{
			if (this->PeekUncleaned(T_NAMESPACE))
			{
				stackedcontext<UsingNamespaceKeywordNode> newNode = opNode::Make<UsingNamespaceKeywordNode>(T_USING);

				this->Erase(T_USING);

				this->EatWhitespaceAndComments();

				this->Erase(T_NAMESPACE);

				this->InsertNodeAtCurrent(newNode);
			}
			else
				this->IncrementPosition();
		}
	}
	LOOP_END
}

//
// Usings
//


template<class Parent>
inline bool interfaces::Usings<Parent>::Parse()
{
	PARSE_START;
	{
		FindUsings();
	}
	PARSE_END;
}

template<class Parent>
inline void Usings<Parent>::FindUsings()
{
	LOOP_START(G_USING)
	{
		HIT(T_USING)
		{
			stackedcontext<UsingNode> newNode = opNode::Make<UsingNode>(T_USING);

			this->Erase(T_USING);

			// C++11 type alias: using Name = Type;
			if (this->IsCurrent(T_ID))
			{
				iterator next = this->GetPosition();
				++next;
				if (next != this->GetEnd() && next->GetId() == T_ASSIGN)
				{
					stacked<TerminalNode> aliasname = opNode::Expect<TerminalNode>(T_ID);
					this->Erase(T_ASSIGN);
					stacked<CXXFragmentNode> aliastype = opNode::PushUntil<CXXFragmentNode>(T_SEMICOLON, false);

					newNode->SetAlias(*aliasname, *aliastype);
					newNode->AppendNode(aliasname);
					newNode->AppendNode(aliastype);

					this->InsertNodeAtCurrent(newNode);
					continue;
				}
			}

			stacked<ScopeNode> scope = opNode::Expect<ScopeNode>(G_SCOPE);

			newNode->SetScope(*scope);
			newNode->AppendNode(scope);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END
}

//
// CXXAttributes ([[...]], alignas(...), decltype(...), static_assert(...))
//

template<class Parent>
inline void CXXAttributes<Parent>::FindCXXAttributes()
{
	// 1. C++11 [[attribute]] (BracketBlockNode whose sole non-ws child is a BracketBlockNode)
	{
		LOOP_START(G_CXX_ATTRIBUTE);
		{
			HIT(G_BRACKET_BLOCK)
			{
				BracketBlockNode* outer = node_cast<BracketBlockNode>(this->CurrentNode());
				BracketBlockNode* inner = NULL;
				int nonWsCount = 0;
				for (iterator it = outer->GetBegin(); it != outer->GetEnd(); ++it)
				{
					if (it->IsWhitespace() || it->IsComment())
						continue;
					++nonWsCount;
					if (nonWsCount == 1)
						inner = node_cast<BracketBlockNode>(*it);
					else
						break;
				}

				if (nonWsCount == 1 && inner != NULL)
				{
					stackedcontext<CXXAttributeNode> attr = opNode::Make<CXXAttributeNode>(G_BRACKET_BLOCK);
					stacked<BracketBlockNode> outerNode = opNode::Expect<BracketBlockNode>(G_BRACKET_BLOCK);
					stacked<BracketBlockNode> innerNode = outerNode->PopNode<BracketBlockNode>(inner);
					outerNode.Delete();
					attr->SetInner(*innerNode);
					attr->AppendNode(innerNode);
					this->InsertNodeAtCurrent(attr);
				}
				else
				{
					// Check for C++26 P2996 reflection splicer [: expr :]
					opNode* firstNonWs = NULL;
					opNode* lastNonWs  = NULL;
					int totalNonWs     = 0;
					for (iterator it = outer->GetBegin(); it != outer->GetEnd(); ++it)
					{
						if (it->IsWhitespace() || it->IsComment())
							continue;
						if (!firstNonWs) firstNonWs = *it;
						lastNonWs = *it;
						++totalNonWs;
					}
					if (totalNonWs >= 3 && firstNonWs && lastNonWs
					&&  firstNonWs->GetId() == T_COLON && lastNonWs->GetId() == T_COLON)
					{
						stackedcontext<CXXSplicerNode> splicer = opNode::Make<CXXSplicerNode>(G_BRACKET_BLOCK);
						stacked<BracketBlockNode> blk = opNode::Expect<BracketBlockNode>(G_BRACKET_BLOCK);
						splicer->SetBlock(*blk);
						splicer->AppendNode(blk);
						this->InsertNodeAtCurrent(splicer);
					}
					else
					{
						this->IncrementPosition();
					}
				}
			}
		}
		LOOP_END;
	}

	// 2. C++11 alignas(...)
	{
		LOOP_START(G_ALIGNAS);
		{
			HIT(T_ALIGNAS)
			{
				stackedcontext<AlignasNode> newNode = opNode::Make<AlignasNode>(T_ALIGNAS);
				this->Erase(T_ALIGNAS);
				stacked<ParenBlockNode> args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				newNode->SetArgs(*args);
				newNode->AppendNode(args);
				this->InsertNodeAtCurrent(newNode);
			}
		}
		LOOP_END;
	}

	// 3. C++11 decltype(...)
	{
		LOOP_START(G_DECLTYPE);
		{
			HIT(T_DECLTYPE)
			{
				stackedcontext<DecltypeNode> newNode = opNode::Make<DecltypeNode>(T_DECLTYPE);
				this->Erase(T_DECLTYPE);
				stacked<ParenBlockNode> args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				newNode->SetArgs(*args);
				newNode->AppendNode(args);
				this->InsertNodeAtCurrent(newNode);
			}
		}
		LOOP_END;
	}

	// 4. C++11 static_assert(...)
	{
		LOOP_START(G_STATIC_ASSERT);
		{
			HIT(T_STATIC_ASSERT)
			{
				stackedcontext<StaticAssertNode> newNode = opNode::Make<StaticAssertNode>(T_STATIC_ASSERT);
				this->Erase(T_STATIC_ASSERT);
				stacked<ParenBlockNode> args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				newNode->SetArgs(*args);
				newNode->AppendNode(args);
				this->InsertNodeAtCurrent(newNode);
			}
		}
		LOOP_END;
	}
}

//
// Blocks
// 


//TODO:
//FIXME: this is unsafe
template<class Parent>
template<Token Grammar, Token Left, Token Right, class T>
inline void Blocks<Parent>::FindMatching()
{
	//change the throw mode
	setexceptionmode mode(opException::ParseException);

	iterator end = this->GetEnd();

	LOOP_START(Grammar);
	{
		HIT(Left)
		{
			// we want to create a new node
			stackedcontext<T> newNode = opNode::Make<T>(Left);
			int        numLeft = 1;

			// we must delete the current node (Left), our position has moved forward by one
			//DeleteCurrentNode();
			stacked<opNode> leftnode = opNode::PopCurrentNode();

			Token last = Left;

			while (numLeft && this->GetPosition() != end)
			{
				// now we need to peek at the current position node
				// if the nodes type is Left
				Token currentToken = this->CurrentNode()->GetId();

				last = currentToken;

				if (currentToken == Left)
					numLeft++;
				else if (currentToken == Right)
					numLeft--;

				// if there are numLeft still, just push this node in
				if (numLeft)
				{
					stacked<opNode> tempstacked = this->PopCurrentNode();
					newNode->AppendNode(tempstacked);
				}
			}

			//this is used by angled brackets since they're context sensitive
			if (numLeft)
			{
				opError::PrematureError(Right, *leftnode, last == T_EOF);
			}

			leftnode.Delete();

			// we must delete the current node (Right)
			this->DeleteCurrentNode();

			// add the new node
			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;

}


// stuff we actually care about
template<class Parent>
inline void Blocks<Parent>::FindBraces()
{
	FindMatching<G_BRACE_BLOCK, T_LEFT_BRACE, T_RIGHT_BRACE, BraceBlockNode>();
}

template<class Parent>
inline void Blocks<Parent>::FindParentheses()
{
	FindMatching<G_PAREN_BLOCK, T_LEFT_PAREN, T_RIGHT_PAREN, ParenBlockNode>();
}

template<class Parent>
inline void Blocks<Parent>::FindBrackets()
{
	FindMatching<G_BRACKET_BLOCK, T_LEFT_BRACKET, T_RIGHT_BRACKET, BracketBlockNode>();
}

template<class Parent>
inline void Blocks<Parent>::FindAngles()
{
	// C++11-aware angle bracket matching that splits `>>` (T_RIGHT_SHIFT) into two `>` tokens.
	setexceptionmode mode(opException::ParseException);

	iterator end = this->GetEnd();

	LOOP_START(G_ANGLED_BLOCK);
	{
		HIT(T_LESS_THAN)
		{
			stackedcontext<AngledBlockNode> newNode = opNode::Make<AngledBlockNode>(T_LESS_THAN);
			int numLeft = 1;

			stacked<opNode> leftnode = opNode::PopCurrentNode();
			Token last = T_LESS_THAN;

			while (numLeft && this->GetPosition() != end)
			{
				Token currentToken = this->CurrentNode()->GetId();
				last = currentToken;

				if (currentToken == T_LESS_THAN)
				{
					numLeft++;
				}
				else if (currentToken == T_GREATER_THAN)
				{
					numLeft--;
				}
				else if (currentToken == T_RIGHT_SHIFT)
				{
					// Split `>>` into two `>` tokens so nested templates like vector<vector<int>> parse cleanly.
					opNode* shiftNode = this->CurrentNode();
					int line = shiftNode->GetLine();
					FileNode* file = shiftNode->GetFile();

					this->DeleteCurrentNode();

					stacked<TerminalNode> gt2 = NEWNODE(TerminalNode(opToken(T_GREATER_THAN, ">", line), file));
					stacked<TerminalNode> gt1 = NEWNODE(TerminalNode(opToken(T_GREATER_THAN, ">", line), file));
					iterator pos = this->GetPosition();
					this->InsertNode(gt2, pos);
					pos = this->GetPosition();
					--pos;
					this->InsertNode(gt1, pos);
					--pos;
					this->SetPosition(pos);

					last = T_GREATER_THAN;
					numLeft--;
				}

				if (numLeft)
				{
					stacked<opNode> tempstacked = this->PopCurrentNode();
					newNode->AppendNode(tempstacked);
				}
			}

			if (numLeft)
			{
				opError::PrematureError(T_GREATER_THAN, *leftnode, last == T_EOF);
			}

			leftnode.Delete();
			this->DeleteCurrentNode();
			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Pointers
//


template<class Parent>
inline bool interfaces::Pointers<Parent>::Parse()
{
	PARSE_START;
	{
		FindPointers();
	}
	PARSE_END;
}

template<class Parent>
inline void Pointers<Parent>::FindPointers()
{
	LOOP_START(G_POINTER);
	{
		HIT(T_STAR)
		{
			// Skip `*` inside value initializers (e.g., `int x = 3 * 4;`) or requires clauses
			{
				bool bValidPrev =
					this->IsPrevious(G_TEMPLATE_TYPE) ||
					this->IsPrevious(G_SCOPE) ||
					this->IsPrevious(T_ID) ||
					this->IsPrevious(T_BASIC_TYPE) ||
					this->IsPrevious(G_FUNDAMENTAL_TYPE) ||
					this->IsPrevious(G_DECLTYPE) ||
					this->IsPrevious(G_CXX_SPLICER) ||
					this->IsPrevious(T_AUTO);

				if (!bValidPrev)
				{
					this->IncrementPosition();
					continue;
				}

				bool bInInitExpr = false;
				bool bSawAssign = false;
				bool bSawUsing = false;
				iterator back = this->GetPosition();
				while (back != this->GetBegin())
				{
					--back;
					Token bt = back->GetId();
					if (bt == T_SEMICOLON || bt == T_COMMA || bt == G_BRACE_BLOCK || bt == G_VISIBILITY_LABEL ||
						bt == G_FUNCTION_DEFINITION || bt == G_CONSTRUCTOR_DEFINITION || bt == G_DESTRUCTOR_DEFINITION ||
						bt == G_PREPROCESSOR_STATEMENT)
						break;
					if (bt == T_REQUIRES) { bInInitExpr = true; break; }
					if (bt == T_ASSIGN) bSawAssign = true;
					if (bt == T_USING) bSawUsing = true;
				}
				if (bInInitExpr || (bSawAssign && !bSawUsing))
				{
					this->IncrementPosition();
					continue;
				}
			}

			stackedcontext<PointerNode> newNode = opNode::Make<PointerNode>(T_STAR);
			stacked<TerminalNode>       firststar;

			//grab all the stars and c/v specifiers
			while (this->IsCurrent(T_STAR))
			{
				// Save off the first star (for error messages).
				if (firststar.IsValid())
					this->Erase(T_STAR);
				else
					firststar = opNode::Expect<TerminalNode>(T_STAR);

				PointerNode::StarType type = PointerNode::Plain;

				// const
				if (this->IsCurrent(T_CONST))
				{
					this->Erase(T_CONST);
					type = PointerNode::Const;
				}
				// volatile
				else if (this->IsCurrent(T_VOLATILE))
				{
					this->Erase(T_VOLATILE);
					type = PointerNode::Volatile;
				}

				// const volatile
				if (type == PointerNode::Volatile
					&& this->IsCurrent(T_CONST))
				{
					this->Erase(T_CONST);
					type = PointerNode::ConstVolatile;
				}
				// volatile const
				else if (type == PointerNode::Const
					&& this->IsCurrent(T_VOLATILE))
				{
					this->Erase(T_VOLATILE);
					type = PointerNode::ConstVolatile;
				}

				newNode->AddStar(type);
			}

			stacked<opNode> type = this->ReverseExpectOr(G_TEMPLATE_TYPE,
				G_SCOPE,
				T_ID,
				T_BASIC_TYPE,
				G_FUNDAMENTAL_TYPE,
				G_DECLTYPE,
				G_CXX_SPLICER,
				T_AUTO,
				*firststar);

			newNode->SetType(*type);
			newNode->AppendNode(type);

			firststar.Delete();

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// MemberPointers
//

template<class Parent>
inline bool interfaces::MemberPointers<Parent>::Parse()
{
	PARSE_START;
	{
		FindMemberPointers();
	}
	PARSE_END;
}

template<class Parent>
inline void MemberPointers<Parent>::FindMemberPointers()
{
	LOOP_START(G_POINTER_MEMBER);
	{
		HIT(G_SCOPE)
		{
			//looking for
			//::ID::ID::*
			//how do we find this?
			//what order? before pointer? scope? or after?
			//what about G_SCOPE_POINTER? should we do it that way?
			//scope::*
			ScopeNode* scope = node_cast<ScopeNode>(this->CurrentNode());

			//if (scope->Is)
			//TODO: seems to be unimplemented.
		}
	}
	LOOP_END;
}

//
// Operators
//


template<class Parent>
inline bool interfaces::Operators<Parent>::Parse()
{
	PARSE_START;
	{
		FindOperators();
	}
	PARSE_END;
}

template<class Parent>
inline void Operators<Parent>::FindOperators()
{
	LOOP_START(G_OPERATOR);
	{
		HIT(T_OPERATOR)
		{
			stackedcontext<OperatorNode> newNode = opNode::Make<OperatorNode>(T_OPERATOR);

			this->Erase(T_OPERATOR);

			//operator ()() special case
			if (this->IsCurrent(G_PAREN_BLOCK))
			{
				//NOTE: we dont support templated operator()() : P
				stacked<ParenBlockNode> paren = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				newNode->AppendNode(paren);

				//better have a paren block after...
				//Check(G_PAREN_BLOCK);
			}
			else
			{
				this->PushUntilAdd(*newNode, G_PAREN_BLOCK);
				//just to be safe?
				//Check(G_PAREN_BLOCK);
			}

			//opNode* oper = ExpectOverloadableOperator();

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Modifiers
//


template<class Parent>
inline bool interfaces::Modifiers<Parent>::Parse()
{
	PARSE_START;
	{
		FindModifiers();
	}
	PARSE_END;
}

template<class Parent>
inline void Modifiers<Parent>::FindModifiers()
{
	OPObjectNode* parent = opNode::FindParent<OPObjectNode>();
	DialectCategory* category = parent->GetCategorySettings();

	iterator i   = this->GetBegin();
	iterator end = this->GetEnd();

	while (i != end)
	{
		if (i->GetId() == T_ID)
		{
			TerminalNode* node = node_cast<TerminalNode>(*i);

			if (category->HasBasicModifier(node->GetValue()))
				node->SetId(T_MODIFIER);
		}

		++i;
	}
}

//
// ValuedModifiers
//


template<class Parent>
inline bool interfaces::ValuedModifiers<Parent>::Parse()
{
	PARSE_START;
	{
		FindValuedModifiers();
	}
	PARSE_END;
}

template<class Parent>
inline void ValuedModifiers<Parent>::FindValuedModifiers()
{
	OPObjectNode* parent = opNode::FindParent<OPObjectNode>();
	DialectCategory* category = parent->GetCategorySettings();

	LOOP_START(G_VALUED_MODIFIER);
	{
		HIT(T_ID)
		{
			TerminalNode* id = node_cast<TerminalNode>(this->CurrentNode());

			if (this->Peek(G_PAREN_BLOCK)
				&& category->HasValueModifier(id->GetValue()))
			{
				stackedcontext<ValuedModifierNode> newNode = opNode::Make<ValuedModifierNode>(T_ID);

				stacked<TerminalNode> modifier = opNode::Expect<TerminalNode>(T_ID);

				newNode->SetModifier(*modifier);
				newNode->AppendNode(modifier);

				stacked<ParenBlockNode>             paren = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				stacked<ValuedModifierArgumentNode> arguments = opNode::Transform<ValuedModifierArgumentNode>(paren);

				newNode->SetArguments(*arguments);
				newNode->AppendNode(arguments);

				this->InsertNodeAtCurrent(newNode);
			}
			else
				this->IncrementPosition();
		}
	}
	LOOP_END;
}

//
// Functions
//


template<class Parent>
inline bool interfaces::Functions<Parent>::Parse()
{
	PARSE_START;
	{
		FindFunctions();
	}
	PARSE_END;
}

template<class Parent>
inline void Functions<Parent>::FindFunctions()
{
	LOOP_START(G_FUNCTION);
	{
		HIT(G_PAREN_BLOCK)
		{
			// Skip parenthesized expressions inside member initializers (`int x = (1 + 2);` / `int y = foo(1);`)
			// or trailing requires-clauses (`requires (sizeof(T) >= 4)`).
			{
				bool bSkipParen = false;
				bool bSawAssign = false;
				bool bSawUsing = false;
				iterator back = this->GetPosition();
				while (back != this->GetBegin())
				{
					--back;
					Token bt = back->GetId();
					if (bt == T_SEMICOLON || bt == T_COMMA || bt == G_BRACE_BLOCK || bt == G_VISIBILITY_LABEL ||
						bt == G_FUNCTION_DEFINITION || bt == G_CONSTRUCTOR_DEFINITION || bt == G_DESTRUCTOR_DEFINITION ||
						bt == G_PREPROCESSOR_STATEMENT || bt == T_COLON)
						break;
					if (bt == T_REQUIRES) { bSkipParen = true; break; }
					if (bt == T_ASSIGN) bSawAssign = true;
					if (bt == T_USING) bSawUsing = true;
				}
				if (bSkipParen || (bSawAssign && !bSawUsing))
				{
					this->IncrementPosition();
					continue;
				}
			}

			stackedcontext<FunctionNode> newNode = opNode::Make<FunctionNode>(G_PAREN_BLOCK);

			stacked<ParenBlockNode>           Paren = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
			stacked<FunctionArgumentListNode> Arguments = opNode::Transform<FunctionArgumentListNode>(Paren);

			newNode->SetArguments(*Arguments);

			// now look backwards
			stacked<opNode> Name = this->ReverseExpectOr(G_OPERATOR,
				G_TEMPLATE_TYPE,
				T_ID,
				*Arguments);

			newNode->SetName(*Name);
			newNode->AppendNode(Name);

			newNode->AppendNode(Arguments);

			// check for cv-qualifiers (const / volatile in either order)
			while (this->IsCurrent(T_CONST) || this->IsCurrent(T_VOLATILE))
			{
				if (this->IsCurrent(T_CONST))
				{
					this->Erase(T_CONST);
					newNode->SetConst(true);
				}
				else if (this->IsCurrent(T_VOLATILE))
				{
					this->Erase(T_VOLATILE);
					newNode->SetVolatile(true);
				}
			}

			// check for C++11 ref-qualifiers (& / &&)
			if (this->IsCurrent(T_AMPERSAND))
			{
				this->Erase(T_AMPERSAND);
				newNode->SetRefQualifier(1);
			}
			else if (this->IsCurrent(T_AND))
			{
				this->Erase(T_AND);
				newNode->SetRefQualifier(2);
			}

			// check for C++11 noexcept / noexcept(expr)
			if (this->IsCurrent(T_NOEXCEPT))
			{
				this->Erase(T_NOEXCEPT);
				newNode->SetNoexcept(true);
				if (this->IsCurrent(G_PAREN_BLOCK))
				{
					stacked<ParenBlockNode> noexExpr = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
					newNode->SetNoexceptExpr(*noexExpr);
					newNode->AppendNode(noexExpr);
				}
			}

			// check for C++11 trailing return type: -> Type
			if (this->IsCurrent(T_ARROW))
			{
				this->Erase(T_ARROW);
				stacked<CXXFragmentNode> trailingRet = NEWNODE(CXXFragmentNode());
				trailingRet->CopyBasics(*newNode);
				while (this->GetPosition() != this->GetEnd())
				{
					Token tok = this->CurrentNode()->GetId();
					if (tok == T_SEMICOLON || tok == G_BRACE_BLOCK || tok == T_ASSIGN ||
						tok == T_REQUIRES || tok == T_COLON)
						break;
					if (tok == T_ID)
					{
						TerminalNode* tid = node_cast<TerminalNode>(this->CurrentNode());
						if (tid && (tid->GetValue() == "override" || tid->GetValue() == "final"))
							break;
					}
					stacked<opNode> part = this->PopCurrentNode();
					trailingRet->AppendNode(part);
				}
				newNode->SetTrailingReturn(*trailingRet);
				newNode->AppendNode(trailingRet);
			}

			// check for contextual override / final (in either order)
			while (this->IsCurrent(T_ID))
			{
				TerminalNode* tid = node_cast<TerminalNode>(this->CurrentNode());
				if (tid && tid->GetValue() == "override")
				{
					this->DeleteCurrentNode();
					newNode->SetOverride(true);
				}
				else if (tid && tid->GetValue() == "final")
				{
					this->DeleteCurrentNode();
					newNode->SetFinal(true);
				}
				else
					break;
			}

			// check for C++20 trailing requires clause
			if (this->IsCurrent(T_REQUIRES))
			{
				this->Erase(T_REQUIRES);
				stacked<CXXFragmentNode> reqClause = NEWNODE(CXXFragmentNode());
				reqClause->CopyBasics(*newNode);
				while (this->GetPosition() != this->GetEnd())
				{
					Token tok = this->CurrentNode()->GetId();
					if (tok == T_SEMICOLON || tok == G_BRACE_BLOCK || tok == T_ASSIGN)
						break;
					stacked<opNode> part = this->PopCurrentNode();
					reqClause->AppendNode(part);
				}
				newNode->SetRequiresClause(*reqClause);
				newNode->AppendNode(reqClause);
			}

			// check for C++26 contract assertions: pre(...) / post(...)
			while (this->IsCurrent(T_ID))
			{
				TerminalNode* tid = node_cast<TerminalNode>(this->CurrentNode());
				if (tid && (tid->GetValue() == "pre" || tid->GetValue() == "post"))
				{
					iterator next = this->GetPosition();
					++next;
					if (next != this->GetEnd() && next->GetId() == G_PAREN_BLOCK)
					{
						if (!newNode->GetContractSpecs())
						{
							stacked<CXXFragmentNode> contracts = NEWNODE(CXXFragmentNode());
							contracts->CopyBasics(*newNode);
							newNode->SetContractSpecs(*contracts);
							newNode->AppendNode(contracts);
						}
						stacked<opNode> kw = this->PopCurrentNode();
						stacked<opNode> cond = this->PopCurrentNode();
						newNode->GetContractSpecs()->AppendNode(kw);
						newNode->GetContractSpecs()->AppendNode(cond);
						continue;
					}
				}
				break;
			}

			// check for pure / defaulted / deleted methods (= 0, = default, = delete, = delete("reason"), = ID)
			if (this->IsCurrent(T_ASSIGN))
			{
				this->Erase(T_ASSIGN);

				stacked<TerminalNode> assignment = opNode::ExpectOr<TerminalNode>(T_NUMBER, T_ID, T_DEFAULT, T_DELETE);
				Token assignTok = assignment->GetId();

				newNode->SetAssignment(*assignment);
				newNode->AppendNode(assignment);

				// C++26 P2573R2: = delete("reason")
				if (assignTok == T_DELETE && this->IsCurrent(G_PAREN_BLOCK))
				{
					stacked<ParenBlockNode> reason = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
					newNode->SetDeleteReason(*reason);
					newNode->AppendNode(reason);
				}
			}

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// FunctionDefinitions
//

template<class Parent>
inline bool interfaces::FunctionDefinitions<Parent>::Parse()
{
	PARSE_START;
	{
		FindFunctionDefinitions();
	}
	PARSE_END;
}

template<class Parent>
inline void FunctionDefinitions<Parent>::FindFunctionDefinitions()
{
	LOOP_START(G_FUNCTION_PROTOTYPE);
	{
		HIT(G_FUNCTION)
		{
			stacked<FunctionNode> Function = opNode::Expect<FunctionNode>(G_FUNCTION);

			//NOTE: this function should be ok, test a while.
			//TODO: fix this, this function still sucks - might be ok now..

			bool bFunctionDefinition = !this->IsCurrent(T_SEMICOLON);

			//is it a function declaration?
			if (bFunctionDefinition)
			{
				//create a new node from the block
				stackedcontext<FunctionDefinitionNode> newNode = NEWNODE(FunctionDefinitionNode());
				newNode->CopyBasics(*Function);

				newNode->SetFunction(*Function);

				stacked<opNode> Return = GetReturnType(*Function);
				newNode->SetReturn(*Return);

				stacked<BraceBlockNode> Body = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
				newNode->SetBody(*Body);

				newNode->AppendNode(Return);
				newNode->AppendNode(Function);
				newNode->AppendNode(Body);

				this->InsertNodeAtCurrent(newNode);
			}
			//must be a function prototype
			else
			{
				//create a new node from the block
				stackedcontext<FunctionPrototypeNode> newNode = NEWNODE(FunctionPrototypeNode());
				newNode->CopyBasics(*Function);

				newNode->SetFunction(*Function);

				stacked<opNode> Return = GetReturnType(*Function);
				newNode->SetReturn(*Return);

				newNode->AppendNode(Return);
				newNode->AppendNode(Function);

				this->InsertNodeAtCurrent(newNode);
			}
		}
	}
	LOOP_END;
}

template<class Parent>
inline stacked<opNode> interfaces::FunctionDefinitions<Parent>::GetReturnType(opNode* after)
{
	//find the return type
	return this->ReverseExpectOr(G_TEMPLATE_TYPE,
		G_SCOPE,
		G_POINTER,
		G_POINTER_MEMBER,
		G_REFERENCE,
		T_ID,
		T_BASIC_TYPE,
		G_FUNDAMENTAL_TYPE,
		G_TYPE_ARRAY,
		T_AUTO,
		G_DECLTYPE,
		G_CXX_SPLICER,
		after);
}

//
// Constructors
//


template<class Parent>
inline bool interfaces::ConstructorDefinitions<Parent>::Parse()
{
	PARSE_START;
	{
		FindConstructorDefinitions();
	}
	PARSE_END;
}

template<class Parent>
inline void ConstructorDefinitions<Parent>::FindConstructorDefinitions()
{
	LOOP_START(G_CONSTRUCTOR_DEFINITION);
	{
		HIT(G_CONSTRUCTOR)
		{
			//find the constructor
			stacked<ConstructorNode> Constructor = opNode::Expect<ConstructorNode>(G_CONSTRUCTOR);

			//cases:
			//ctor() : ... {}
			//ctor() {}
			//ctor()

			bool bdefinition = this->IsCurrent(T_COLON) || this->IsCurrent(G_BRACE_BLOCK);

			if (bdefinition)
			{
				//create a new node from the block
				stackedcontext<ConstructorDefinitionNode> newNode = NEWNODE(ConstructorDefinitionNode());
				newNode->CopyBasics(*Constructor);

				//optional initializer list (supports both C++98 `x(1)` and C++11 brace init `x{1}`)
				if (this->IsCurrent(T_COLON))
				{
					stacked<ConstructorInitializerListNode> initializers = NEWNODE(ConstructorInitializerListNode());
					initializers->CopyBasics(this->CurrentNode());
					Token lastPushed = T_UNKNOWN;

					while (this->GetPosition() != this->GetEnd())
					{
						if (this->IsCurrent(G_BRACE_BLOCK))
						{
							bool isMemberBraceInit = false;
							if (lastPushed == T_ID || lastPushed == G_SCOPE || lastPushed == G_TEMPLATE_TYPE)
							{
								iterator next = this->GetPosition();
								++next;
								if (next != this->GetEnd() && (next->GetId() == T_COMMA || next->GetId() == G_BRACE_BLOCK))
									isMemberBraceInit = true;
							}
							if (!isMemberBraceInit)
								break;
						}
						lastPushed = this->CurrentNode()->GetId();
						stacked<opNode> item = this->PopCurrentNode();
						initializers->AppendNode(item);
					}

					newNode->SetInitializers(*initializers);
					newNode->AppendNode(initializers);
				}

				stacked<BraceBlockNode> Body = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);

				newNode->SetConstructor(*Constructor);
				newNode->SetBody(*Body);
				newNode->AppendNode(Constructor);
				newNode->AppendNode(Body);

				this->InsertNodeAtCurrent(newNode);
			}
			//must be a function prototype
			else
			{
				//create a new node from the block
				stackedcontext<ConstructorPrototypeNode> newNode = NEWNODE(ConstructorPrototypeNode());
				newNode->CopyBasics(*Constructor);

				newNode->SetConstructor(*Constructor);
				newNode->AppendNode(Constructor);
				this->InsertNodeAtCurrent(newNode);
			}
		}
	}
	LOOP_END;
}

//
// Destructors
//



template<class Parent>
inline bool interfaces::DestructorDefinitions<Parent>::Parse()
{
	PARSE_START;
	{
		FindDestructorDefinitions();
	}
	PARSE_END;
}

template<class Parent>
inline void DestructorDefinitions<Parent>::FindDestructorDefinitions()
{
	LOOP_START(G_DESTRUCTOR_DEFINITION);
	{
		HIT(G_DESTRUCTOR)
		{
			//find the constructor
			stacked<DestructorNode> Destructor = opNode::Expect<DestructorNode>(G_DESTRUCTOR);

			//cases:
			//~dtor() {}
			//~dtor()

			bool bdefinition = this->IsCurrent(G_BRACE_BLOCK);

			if (bdefinition)
			{
				//create a new node from the block
				stackedcontext<DestructorDefinitionNode> newNode = NEWNODE(DestructorDefinitionNode());
				newNode->CopyBasics(*Destructor);

				stacked<BraceBlockNode> Body = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);

				newNode->SetDestructor(*Destructor);
				newNode->AppendNode(Destructor);
				newNode->SetBody(*Body);
				newNode->AppendNode(Body);

				this->InsertNodeAtCurrent(newNode);
			}
			//must be a function prototype
			else
			{
				//create a new node from the block
				stackedcontext<DestructorPrototypeNode> newNode = NEWNODE(DestructorPrototypeNode());
				newNode->CopyBasics(*Destructor);

				newNode->SetDestructor(*Destructor);
				newNode->AppendNode(Destructor);

				this->InsertNodeAtCurrent(newNode);
			}
		}
	}
	LOOP_END;
}

//
// opEnums
//



template<class Parent>
inline bool interfaces::OPEnums<Parent>::Parse()
{
	PARSE_START;
	{
		FindOPEnums();
	}
	PARSE_END;
}

template<class Parent>
inline void OPEnums<Parent>::FindOPEnums()
{
	LOOP_START(G_OPENUM);
	{
		HIT(T_OPENUM)
		{
			stackedcontext<OPEnumNode> newNode = opNode::Make<OPEnumNode>(T_OPENUM);

			stacked<TerminalNode> identifier = opNode::Expect<TerminalNode>(T_OPENUM);
			newNode->SetIdentifier(*identifier);
			newNode->AppendNode(identifier);

			this->EatWhitespaceAndComments();

			stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);
			newNode->SetName(*name);
			newNode->AppendNode(name);

			this->EatWhitespaceAndComments();

			stacked<BraceBlockNode> bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
			stacked<OPEnumBodyNode> eobn = opNode::Transform<OPEnumBodyNode>(bbn);
			newNode->SetBody(*eobn);
			newNode->AppendNode(eobn);

			this->EatWhitespaceAndComments();
			this->Erase(T_SEMICOLON);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// opObjects
//


template<class Parent>
inline bool interfaces::OPObjects<Parent>::Parse()
{
	PARSE_START;
	{
		FindOPObjects();
	}
	PARSE_END;
}

template<class Parent>
inline void OPObjects<Parent>::FindOPObjects()
{
	LOOP_START(G_OPOBJECT);
	{
		HIT(T_OPOBJECT)
		{
			TerminalNode* catToken = node_cast<TerminalNode>(this->CurrentNode());
			DialectCategory* catSettings = catToken ? DialectTracker::GetCategory(catToken->GetValue()) : NULL;

			// Collect prefix category modifiers and [[opcpp::...]] attributes immediately before T_OPOBJECT
			// (e.g. `SoA opstruct Foo` or `[[opcpp::SoA]] opstruct Foo` or `[[opcpp::info]] opstruct Foo`).
			stacked<ModifiersNode> catMods = NEWNODE(ModifiersNode);
			stacked<CXXFragmentNode> prefixAttrs = NEWNODE(CXXFragmentNode());
			if (catSettings)
			{
				iterator cur = this->GetPosition();
				while (cur != this->GetBegin())
				{
					iterator prev = cur;
					--prev;
					if (prev->IsWhitespace() || prev->IsComment())
					{
						cur = prev;
						continue;
					}
					if (TerminalNode* modTok = node_cast<TerminalNode>(*prev))
					{
						if (modTok->GetId() == T_ID && catSettings->FindCategoryModifier(modTok->GetValue()))
						{
							stacked<opNode> popped = this->PopNode(prev);
							catMods->AddModifier(*popped);
							catMods->PrependNode(popped);
							continue;
						}
					}
					else if (CXXAttributeNode* attrNode = node_cast<CXXAttributeNode>(*prev))
					{
						if (attrNode->IsOpCppAttribute())
						{
							stacked<opNode> popped = this->PopNode(prev);
							CXXAttributeNode* a = node_cast<CXXAttributeNode>(*popped);
							if (ModifiersNode::ExtractOpCppCategoryAttribute(a, catSettings, *catMods))
								popped.Delete();
							else
								prefixAttrs->PrependNode(popped);
							continue;
						}
					}
					else if (BracketBlockNode* outer = node_cast<BracketBlockNode>(*prev))
					{
						BracketBlockNode* inner = CXXAttributeNode::ExtractSoleInnerBracket(outer);
						if (inner && CXXAttributeNode::IsOpCppInnerBlock(inner))
						{
							stacked<CXXAttributeNode> attr = NEWNODE(CXXAttributeNode());
							attr->CopyBasics(outer);
							stacked<opNode> poppedOuter = this->PopNode(prev);
							BracketBlockNode* outerPtr = node_cast<BracketBlockNode>(*poppedOuter);
							stacked<BracketBlockNode> innerNode = outerPtr->PopNode<BracketBlockNode>(inner);
							poppedOuter.Delete();
							attr->SetInner(*innerNode);
							attr->AppendNode(innerNode);
							if (ModifiersNode::ExtractOpCppCategoryAttribute(*attr, catSettings, *catMods))
								attr.Delete();
							else
								prefixAttrs->PrependNode(attr);
							continue;
						}
					}
					break;
				}
			}

			stackedcontext<OPObjectNode> newNode = opNode::Make<OPObjectNode>(T_OPOBJECT);

			stacked<opNode> category = opNode::Expect(T_OPOBJECT);

			newNode->SetCategory(*category);

			//I don't want to save this, because untransformed one is disallowed
			category.Delete();

			this->EatWhitespaceAndComments();

			// Collect category modifiers placed between category keyword and attributes/name (e.g. `opstruct soa Foo`).
			while (catSettings && this->IsCurrent(T_ID))
			{
				TerminalNode* modTok = node_cast<TerminalNode>(this->CurrentNode());
				if (!modTok || !catSettings->FindCategoryModifier(modTok->GetValue()))
					break;
				iterator next = this->GetPosition();
				++next;
				while (next != this->GetEnd() && (next->IsWhitespace() || next->IsComment()))
					++next;
				if (next == this->GetEnd())
					break;
				Token nextId = next->GetId();
				if (nextId != T_ID && nextId != G_CPLUSPLUS && nextId != G_BRACKET_BLOCK
				&&  nextId != T_ALIGNAS && nextId != G_CXX_ATTRIBUTE && nextId != G_ALIGNAS)
					break;
				stacked<opNode> popped = this->PopCurrentNode();
				catMods->AddModifier(*popped);
				catMods->AppendNode(popped);
				this->EatWhitespaceAndComments();
			}

			// optional C++11 [[attributes]] or alignas(...) between category and class name
			prefixAttrs->CopyBasics(*newNode);
			if (this->IsCurrent(G_BRACKET_BLOCK) || this->IsCurrent(T_ALIGNAS) || this->IsCurrent(G_CXX_ATTRIBUTE) || this->IsCurrent(G_ALIGNAS))
			{
				while (true)
				{
					if (this->IsCurrent(G_CXX_ATTRIBUTE))
					{
						stacked<opNode> a = this->PopCurrentNode();
						CXXAttributeNode* attrNode = node_cast<CXXAttributeNode>(*a);
						if (catSettings && attrNode && ModifiersNode::ExtractOpCppCategoryAttribute(attrNode, catSettings, *catMods))
							a.Delete();
						else
							prefixAttrs->AppendNode(a);
					}
					else if (this->IsCurrent(G_ALIGNAS))
					{
						stacked<opNode> a = this->PopCurrentNode();
						prefixAttrs->AppendNode(a);
					}
					else if (this->IsCurrent(T_ALIGNAS))
					{
						stacked<AlignasNode> al = NEWNODE(AlignasNode());
						al->CopyBasics(this->CurrentNode());
						this->Erase(T_ALIGNAS);
						this->EatWhitespaceAndComments();
						stacked<ParenBlockNode> args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
						al->SetArgs(*args);
						al->AppendNode(args);
						prefixAttrs->AppendNode(al);
					}
					else if (this->IsCurrent(G_BRACKET_BLOCK))
					{
						BracketBlockNode* outer = node_cast<BracketBlockNode>(this->CurrentNode());
						BracketBlockNode* inner = CXXAttributeNode::ExtractSoleInnerBracket(outer);
						if (inner != NULL)
						{
							stacked<CXXAttributeNode> attr = NEWNODE(CXXAttributeNode());
							attr->CopyBasics(outer);
							stacked<BracketBlockNode> outerNode = opNode::Expect<BracketBlockNode>(G_BRACKET_BLOCK);
							stacked<BracketBlockNode> innerNode = outerNode->PopNode<BracketBlockNode>(inner);
							outerNode.Delete();
							attr->SetInner(*innerNode);
							attr->AppendNode(innerNode);
							if (catSettings && ModifiersNode::ExtractOpCppCategoryAttribute(*attr, catSettings, *catMods))
								attr.Delete();
							else
								prefixAttrs->AppendNode(attr);
						}
						else
							break;
					}
					else
						break;
					this->EatWhitespaceAndComments();
				}
			}
			if (!prefixAttrs->IsEmpty())
			{
				newNode->SetClassAttributes(*prefixAttrs);
				newNode->AppendNode(prefixAttrs);
			}
			else
				prefixAttrs.Delete();

			// is there middle modifiers?
			if (this->IsCurrent(G_CPLUSPLUS))
			{
				stacked<CPlusPlusNode> middleModifiers = opNode::Expect<CPlusPlusNode>(G_CPLUSPLUS);

				newNode->SetMiddleModifiers(*middleModifiers);
				newNode->AppendNode(middleModifiers);
			}

			this->EatWhitespaceAndComments();

			// Also allow category modifiers after attributes/middle modifiers (e.g. `opstruct [[align]] soa Foo`).
			while (catSettings && this->IsCurrent(T_ID))
			{
				TerminalNode* modTok = node_cast<TerminalNode>(this->CurrentNode());
				if (!modTok || !catSettings->FindCategoryModifier(modTok->GetValue()))
					break;
				iterator next = this->GetPosition();
				++next;
				while (next != this->GetEnd() && (next->IsWhitespace() || next->IsComment()))
					++next;
				if (next == this->GetEnd() || next->GetId() != T_ID)
					break;
				stacked<opNode> popped = this->PopCurrentNode();
				catMods->AddModifier(*popped);
				catMods->AppendNode(popped);
				this->EatWhitespaceAndComments();
			}

			if (!catMods->IsEmpty())
			{
				catMods->CopyBasics(*newNode);
				newNode->SetModifiers(*catMods);
				newNode->AppendNode(catMods);
			}
			else
			{
				catMods.Delete();
			}

			// add name
			stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);
			newNode->SetName(*name);
			newNode->AppendNode(name);

			this->EatWhitespaceAndComments();

			// optional contextual class property specifiers: final (C++11), trivially_relocatable_if_eligible / replaceable_if_eligible (C++26)
			while (this->IsCurrent(T_ID))
			{
				TerminalNode* prop = node_cast<TerminalNode>(this->CurrentNode());
				if (prop && prop->GetValue() == "final")
				{
					this->DeleteCurrentNode();
					newNode->SetFinal(true);
					this->EatWhitespaceAndComments();
				}
				else if (prop && prop->GetValue() == "trivially_relocatable_if_eligible")
				{
					this->DeleteCurrentNode();
					newNode->SetTriviallyRelocatable(true);
					this->EatWhitespaceAndComments();
				}
				else if (prop && prop->GetValue() == "replaceable_if_eligible")
				{
					this->DeleteCurrentNode();
					newNode->SetReplaceable(true);
					this->EatWhitespaceAndComments();
				}
				else
					break;
			}

			// add inheritance
			stacked<OPObjectInheritanceNode> i = opNode::PushUntil<OPObjectInheritanceNode>(G_BRACE_BLOCK);
			i->SetObject(*newNode);

			if (!i->IsEmpty())
			{
				newNode->SetInheritance(*i);
				newNode->AppendNode(i);
			}
			else
				i.Delete();

			// add opclass block
			stacked<BraceBlockNode>	  bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
			stacked<OPObjectBodyNode> ocbn = opNode::Transform<OPObjectBodyNode>(bbn);

			//set a backwards pointer
			ocbn->SetObject(*newNode);

			newNode->SetBody(*ocbn);
			newNode->AppendNode(ocbn);

			//get rid of trailing semicolon (required now!)
			this->EatWhitespaceAndComments();

			this->Erase(T_SEMICOLON);

			// 				if(IsCurrent(T_SEMICOLON))
			// 					Erase(T_SEMICOLON);

			this->InsertNodeAtCurrent(newNode);
		}
	}

	LOOP_END;
}

//
// States
//


template<class Parent>
inline bool interfaces::States<Parent>::Parse()
{
	PARSE_START;

	//NOTE: states are unimplemented.

	FindStates();

	PARSE_END;
}

template<class Parent>
inline void States<Parent>::FindStates()
{
	LOOP_START(G_STATE);

	HIT(T_STATE)
	{
		stackedcontext<StateNode> newNode = opNode::Make<StateNode>(T_STATE);

		this->Erase(T_STATE);

		// add name
		stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);
		newNode->SetName(*name);
		newNode->AppendNode(name);

		// add state block
		stacked<BraceBlockNode> bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
		stacked<StateBlockNode> sbn = opNode::Transform<StateBlockNode>(bbn);
		newNode->SetBody(*sbn);
		newNode->AppendNode(sbn);

		//get rid of trailing semicolons (which are optional)
		this->EatWhitespaceAndComments();
		if (this->IsCurrent(T_SEMICOLON))
			this->Erase(T_SEMICOLON);

		this->InsertNodeAtCurrent(newNode);
	}

	LOOP_END;
}

//
// TemplateTypes
//


template<class Parent>
inline bool interfaces::TemplateTypes<Parent>::Parse()
{
	PARSE_START;
	{
		FindTemplateTypes();
	}
	PARSE_END;
}

template<class Parent>
inline void TemplateTypes<Parent>::FindTemplateTypes()
{
	LOOP_START(G_TEMPLATE_TYPE);
	{
		HIT(G_ANGLED_BLOCK)
		{
			stackedcontext<TemplateTypeNode> newNode = opNode::Make<TemplateTypeNode>(G_ANGLED_BLOCK);

			// Grab the braces.
			stacked<AngledBlockNode>      braces = opNode::Expect<AngledBlockNode>(G_ANGLED_BLOCK);
			stacked<TemplateTypeBodyNode> body = opNode::Transform<TemplateTypeBodyNode>(braces);

			newNode->SetBody(*body);

			// Grab the id.
			stacked<TerminalNode> id = opNode::ReverseExpect<TerminalNode>(T_ID, *body);

			// Grab basics from the id.
			newNode->CopyBasics(*id);
			newNode->SetName(*id);

			newNode->AppendNode(id);
			newNode->AppendNode(body);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// References
//


template<class Parent>
inline bool interfaces::References<Parent>::Parse()
{
	PARSE_START;
	{
		FindReferences();
	}
	PARSE_END;
}

template<class Parent>
inline void References<Parent>::FindReferences()
{
	LOOP_START(G_REFERENCE)
	{
		if (!this->template IgnoreUntil<T_AMPERSAND, T_AND>())
		{
			done = true;
		}
		else
		{
			bool bRValue = this->IsCurrent(T_AND);
			Token tokId = bRValue ? T_AND : T_AMPERSAND;

			// Only treat & / && as a reference type if preceded by a type node
			// and not inside a value initializer expression (`int x = a & b;` / `bool ok = a && b;`) or requires clause.
			bool bValidPrev =
				this->IsPrevious(G_POINTER) ||
				this->IsPrevious(G_SCOPE) ||
				this->IsPrevious(G_TEMPLATE_TYPE) ||
				this->IsPrevious(T_ID) ||
				this->IsPrevious(T_BASIC_TYPE) ||
				this->IsPrevious(G_FUNDAMENTAL_TYPE) ||
				this->IsPrevious(G_DECLTYPE) ||
				this->IsPrevious(G_CXX_SPLICER) ||
				this->IsPrevious(T_AUTO);

			if (!bValidPrev)
			{
				this->IncrementPosition();
				continue;
			}

			bool bInInitExpr = false;
			bool bSawAssign = false;
			bool bSawUsing = false;
			iterator back = this->GetPosition();
			while (back != this->GetBegin())
			{
				--back;
				Token bt = back->GetId();
				if (bt == T_SEMICOLON || bt == T_COMMA || bt == G_BRACE_BLOCK || bt == G_VISIBILITY_LABEL ||
					bt == G_FUNCTION_DEFINITION || bt == G_CONSTRUCTOR_DEFINITION || bt == G_DESTRUCTOR_DEFINITION ||
					bt == G_PREPROCESSOR_STATEMENT)
					break;
				if (bt == T_REQUIRES) { bInInitExpr = true; break; }
				if (bt == T_ASSIGN) bSawAssign = true;
				if (bt == T_USING) bSawUsing = true;
			}
			if (bInInitExpr || (bSawAssign && !bSawUsing))
			{
				this->IncrementPosition();
				continue;
			}

			stackedcontext<ReferenceNode> newNode = opNode::Make<ReferenceNode>(tokId);
			newNode->SetRValue(bRValue);

			stacked<TerminalNode> ampersand = opNode::Expect<TerminalNode>(tokId);

			stacked<opNode> Type = this->ReverseExpectOr(G_POINTER,
				G_SCOPE,
				G_TEMPLATE_TYPE,
				T_ID,
				T_BASIC_TYPE,
				G_FUNDAMENTAL_TYPE,
				G_DECLTYPE,
				G_CXX_SPLICER,
				T_AUTO,
				*ampersand);

			newNode->SetType(*Type);
			newNode->AppendNode(Type);

			ampersand.Delete();

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Arrays
//


template<class Parent>
inline bool interfaces::Arrays<Parent>::Parse()
{
	PARSE_START;
	{
		FindArrays();
	}
	PARSE_END;
}

template<class Parent>
inline void Arrays<Parent>::FindArrays()
{
	LOOP_START(G_ARRAY)
	{
		HIT(G_BRACKET_BLOCK)
		{
			//TODO: 1. collect all [][]
			//2. if we have an id before it, G_ARRAY
			//3. if we have a type before it, G_TYPE_ARRAY

			stackedcontext<opNode> newNode = opNode::Make<opNode>(G_BRACKET_BLOCK);

			opArray< stacked<BracketBlockNode> > brackets;

			while (this->IsCurrent(G_BRACKET_BLOCK))
			{
				stacked<BracketBlockNode> b = opNode::Expect<BracketBlockNode>(G_BRACKET_BLOCK);
				brackets.push_back(b);
			}

			if (this->IsPrevious(T_ELLIPSIS))
			{
				// C++26 P2662R3 pack indexing: Ts...[0]
				this->ReverseErase(T_ELLIPSIS);
				stackedcontext<TypeArrayNode> node = opNode::Transform<TypeArrayNode>(newNode);
				node->SetPackIndex(true);

				stacked<opNode> Type = opNode::ReverseExpectOr<opNode>(T_ID,
					G_FUNDAMENTAL_TYPE,
					T_BASIC_TYPE,
					G_POINTER,
					G_REFERENCE,
					G_TEMPLATE_TYPE,
					G_SCOPE,
					G_DECLTYPE,
					G_CXX_SPLICER,
					*brackets[0]);

				node->SetType(*Type);
				node->AppendNode(Type);

				this->AppendBrackets(brackets, *node);
				this->InsertNodeAtCurrent(node);
			}
			else if (this->IsPrevious(G_FUNDAMENTAL_TYPE) ||
				this->IsPrevious(T_BASIC_TYPE) ||
				this->IsPrevious(G_POINTER) ||
				this->IsPrevious(G_REFERENCE) ||
				this->IsPrevious(G_TEMPLATE_TYPE) ||
				this->IsPrevious(G_SCOPE) ||
				this->IsPrevious(G_DECLTYPE) ||
				this->IsPrevious(G_CXX_SPLICER))
			{
				stackedcontext<TypeArrayNode> node = opNode::Transform<TypeArrayNode>(newNode);

				//get the type
				stacked<opNode> Type = opNode::ReverseExpectOr<opNode>(G_FUNDAMENTAL_TYPE,
					T_BASIC_TYPE,
					G_POINTER,
					G_REFERENCE,
					G_TEMPLATE_TYPE,
					G_SCOPE,
					G_DECLTYPE,
					G_CXX_SPLICER,
					*brackets[0]);

				node->SetType(*Type);
				node->AppendNode(Type);

				this->AppendBrackets(brackets, *node);
				this->InsertNodeAtCurrent(node);
			}
			else
			{
				//G_ARRAY
				stackedcontext<ArrayNode> node = opNode::Transform<ArrayNode>(newNode);

				//get the name
				stacked<TerminalNode> Name = opNode::ReverseExpect<TerminalNode>(T_ID, *brackets[0]);

				node->SetName(*Name);
				node->AppendNode(Name);

				this->AppendBrackets(brackets, *node);
				this->InsertNodeAtCurrent(node);
			}
		}
	}
	LOOP_END;
}

//
// VisibilityLabels
//


template<class Parent>
template<Token token>
inline void VisibilityLabels<Parent>::FindVisibilityLabel()
{
	LOOP_START(G_VISIBILITY_LABEL)
	{
		HIT(token)
		{
			if (this->IsCurrent(token) && this->Peek(T_COLON))
			{
				stackedcontext<VisibilityLabelNode> newNode = opNode::Make<VisibilityLabelNode>(token);

				stacked<TerminalNode> Label = opNode::Expect<TerminalNode>(token);
				this->Erase(T_COLON);

				newNode->SetLabel(*Label);

				Label.Delete();

				this->InsertNodeAtCurrent(newNode);
			}
			else
			{
				this->IncrementPosition();
			}
		}
	}
	LOOP_END;
}

//
// Scopes
//

template<class Parent>
inline bool interfaces::Scopes<Parent>::Parse()
{
	PARSE_START;
	{
		FindScopes();
	}
	PARSE_END;
}

template<class Parent>
inline void Scopes<Parent>::FindScopes()
{
	LOOP_START(G_SCOPE)
	{
		HIT(T_SCOPE_RESOLUTION)
		{
			//handles...
			// global:
			//[::global]
			//::global::*
			//non-global:
			//name::name
			//name::*

			stackedcontext<ScopeNode> scope = opNode::Make<ScopeNode>(T_SCOPE_RESOLUTION);

			stacked<TerminalNode> scoperesolution = opNode::Expect<TerminalNode>(T_SCOPE_RESOLUTION);

			bool bGlobal = false;
			opArray< stacked<opNode> > scopes;

			//is it a global scope or not?
			if (this->IsPrevious(T_ID) || this->IsPrevious(G_TEMPLATE_TYPE))
			{
				// get the name/initial scope
				stacked<opNode> name = this->ReverseExpectOr(T_ID, G_TEMPLATE_TYPE, *scoperesolution);
				scopes.PushBack(name);
			}
			else
			{
				bGlobal = true;
			}

			scoperesolution.Delete();

			bool bContinue = true;

			if (!bGlobal)
			{
				//name::* case
				if (CheckScopePointer(scope, scopes, bGlobal))
				{
					//got scope pointer, quit
					bContinue = false;
				}
			}

			while (bContinue)
			{
				//grab first forward scope
				stacked<opNode> name = this->ExpectOr(T_ID, G_TEMPLATE_TYPE);
				scopes.PushBack(name);

				if (this->IsCurrent(T_SCOPE_RESOLUTION))
				{
					this->Erase(T_SCOPE_RESOLUTION);

					//check for ...::*
					if (CheckScopePointer(scope, scopes, bGlobal))
					{
						//got scope pointer, quit
						bContinue = false;
					}
				}
				else
				{
					// ...::name
					scope->SetGlobal(bGlobal);

					//add the scopes to this
					int numscopes = scopes.Size();
					for (int i = 0; i < numscopes; i++)
					{
						scope->AddScope(*scopes[i]);
						scope->AppendNode(scopes[i]);
					}

					this->InsertNodeAtCurrent(scope);
					bContinue = false;
				}
			}
		}
	}
	LOOP_END;
}

template<class Parent>
inline bool interfaces::Scopes<Parent>::CheckScopePointer(stacked<ScopeNode>& scope, opArray<stacked<opNode>>& scopes, bool bGlobal)
{
	if (this->IsCurrent(T_STAR))
	{
		stacked<ScopePointerNode> scopepointer = opNode::Transform<ScopePointerNode>(scope);

		int numstars = 0;
		while (this->IsCurrent(T_STAR))
		{
			this->Erase(T_STAR);
			numstars++;
		}

		scopepointer->SetNumStars(numstars);
		scopepointer->SetGlobal(bGlobal);

		//add the scopes to this
		int numscopes = scopes.Size();
		for (int i = 0; i < numscopes; i++)
		{
			scopepointer->AddScope(*scopes[i]);
			scopepointer->AppendNode(scopes[i]);
		}

		this->InsertNodeAtCurrent(scopepointer);
		return true;
	}

	return false;
}

//
// PointerMembers
//

template<class Parent>
inline bool interfaces::PointerMembers<Parent>::Parse()
{
	PARSE_START;
	{
		FindPointerMembers();
	}
	PARSE_END;
}

template<class Parent>
inline void PointerMembers<Parent>::FindPointerMembers()
{
	LOOP_START(G_POINTER_MEMBER);
	{
		HIT(G_SCOPE_POINTER)
		{
			stackedcontext<PointerMemberNode> newNode = opNode::Make<PointerMemberNode>(G_SCOPE_POINTER);

			stacked<ScopePointerNode> scopepointer = opNode::Expect<ScopePointerNode>(G_SCOPE_POINTER);

			newNode->SetScope(*scopepointer);

			stacked<opNode> type = opNode::ReverseExpectOr(T_ID,
				G_SCOPE,
				G_TEMPLATE_TYPE,
				G_POINTER,
				G_REFERENCE,
				T_BASIC_TYPE,
				G_FUNDAMENTAL_TYPE,
				*scopepointer);

			newNode->AppendNode(scopepointer);

			newNode->SetType(*type);
			newNode->AppendNode(type);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Typenames
//

template<class Parent>
inline bool interfaces::Typenames<Parent>::Parse()
{
	PARSE_START;
	{
		FindTypenames();
	}
	PARSE_END;
}

template<class Parent>
inline void Typenames<Parent>::FindTypenames()
{
	LOOP_START(G_TYPENAME)
	{
		HIT(T_TYPENAME)
		{
			stackedcontext<TypenameNode> newNode = opNode::Make<TypenameNode>(T_TYPENAME);

			this->Erase(T_TYPENAME);

			opNode* name = this->ExpectOr(T_ID, G_TEMPLATE_TYPE, G_SCOPE, G_POINTER, G_REFERENCE);

			newNode->SetName(name);
			newNode->AppendNode(name);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// FunctionPointers
//

template<class Parent>
inline bool interfaces::FunctionPointers<Parent>::Parse()
{
	PARSE_START;
	{
		FindFunctionPointers();
	}
	PARSE_END;
}

template<class Parent>
inline void FunctionPointers<Parent>::FindFunctionPointers()
{
	LOOP_START(G_FUNCTION_POINTER)
	{
		HIT(G_PAREN_BLOCK)
		{
			//function pointers are always double paren blocks
			if (!this->Peek(G_PAREN_BLOCK))
			{
				//not a function pointer, move past it
				this->IncrementPosition();
				continue;
			}

			stackedcontext<FunctionPointerNode> newNode = opNode::Make<FunctionPointerNode>(G_PAREN_BLOCK);

			stacked<ParenBlockNode> DeclParen = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
			stacked<FunctionPointerDeclNode> Decl = opNode::Transform<FunctionPointerDeclNode>(DeclParen);
			newNode->SetDecl(*Decl);
			newNode->AppendNode(Decl);

			stacked<ParenBlockNode> Args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
			newNode->SetArguments(*Args);
			newNode->AppendNode(Args);

			this->DecrementPosition();

			//TODO: we will want to have G_CONST_TYPE maybe
			stacked<opNode> ReturnType = this->ExpectOr(G_SCOPE,
				G_TEMPLATE_TYPE,
				G_POINTER,
				G_REFERENCE,
				T_ID,
				T_BASIC_TYPE,
				G_FUNDAMENTAL_TYPE);

			//TODO: we really need to parse Name (why? maybe not)
			//		we also need to look at args probably

			newNode->SetReturn(*ReturnType);
			newNode->PrependNode(ReturnType);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// opDefines
//

template<class Parent>
inline bool interfaces::OPDefines<Parent>::Parse()
{
	PARSE_START;
	{
		FindOPDefines();
	}
	PARSE_END;
}

template<class Parent>
inline void OPDefines<Parent>::FindOPDefines()
{
	LOOP_START(G_OPDEFINE)
	{
		HIT(T_OPDEFINE)
		{
			stackedcontext<OPDefineNode> newNode = opNode::Make<OPDefineNode>(T_OPDEFINE);

			this->Erase(T_OPDEFINE);

			this->EatWhitespaceAndComments();

			stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);
			newNode->SetName(*name);
			newNode->AppendNode(name);

			this->EatWhitespaceAndComments();

			if (this->IsCurrent(G_PAREN_BLOCK))
			{
				stacked<ParenBlockNode> arguments = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				newNode->SetArguments(*arguments);
				newNode->AppendNode(arguments);
			}

			this->EatWhitespaceAndComments();

			stacked<BraceBlockNode> bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
			stacked<OPDefineBodyNode> body = opNode::Transform<OPDefineBodyNode>(bbn);
			newNode->SetBody(*body);
			newNode->AppendNode(body);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Preprocessor
//



//TODO: a couple possible issues remain,
//		we need to make sure this starts on a newline only
//		and we need to know what happens if you have a #define name \, 
//		followed immediately by another directive 
template<class Parent>
template<Token Grammar, Token HitToken, class NodeType>
inline void Preprocessors<Parent>::FindDirective(const string& directivename)
{
	LOOP_START(Grammar)
	{
		HIT(HitToken)
		{
			stackedcontext<NodeType> newNode = opNode::Make<NodeType>(HitToken);

			opNode::Erase(HitToken);

			// check and see that this #____ token is the first thing
			// on the line (except for whitespace) and error if not
			if (this->IsPrevious(T_WHITESPACE))
				this->ReverseErase(T_WHITESPACE);

			if (!this->IsPrevious(T_NEWLINE) && this->GetPosition() != this->GetBegin())
				opError::MessageError(*newNode, "Preprocessor definitions must not be preceeded by any tokens on a line except whitespace.");

			newNode->SetDirectiveName(directivename);

			bool bDone = false;

			while (!bDone)
			{
				this->PushUntilOrAdd(*newNode, T_NEWLINE, T_COMMENT, T_CCOMMENT, T_EOF, T_CONTINUELINE);

				if (this->CurrentNode())
				{
					if (this->CurrentNode()->GetId() == T_NEWLINE
						|| this->CurrentNode()->GetId() == T_COMMENT
						|| this->CurrentNode()->GetId() == T_CCOMMENT
						|| this->CurrentNode()->GetId() == T_EOF)
						bDone = true;
					else
					{
						stacked<TerminalNode> continueline = opNode::Expect<TerminalNode>(T_CONTINUELINE);
						newNode->AppendNode(continueline);
					}
				}
				else
					bDone = true;
			}

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

template<class Parent>
inline bool interfaces::Preprocessors<Parent>::Parse()
{
	PARSE_START;
	{
		FindAllPounds();
	}
	PARSE_END;
}

template<class Parent>
inline void Preprocessors<Parent>::FindPoundDefines()
{
	FindDirective<G_POUND_DEFINE, T_POUND_DEFINE, PoundDefineNode>("define");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundIf()
{
	FindDirective<G_POUND_IF, T_POUND_IF, PoundIfNode>("if");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundIfDef()
{
	FindDirective<G_POUND_IFDEF, T_POUND_IFDEF, PoundIfdefNode>("ifdef");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundIfnDef()
{
	FindDirective<G_POUND_IFNDEF, T_POUND_IFNDEF, PoundIfndefNode>("ifndef");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundEndIf()
{
	FindDirective<G_POUND_ENDIF, T_POUND_ENDIF, PoundEndifNode>("endif");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundInclude()
{
	FindDirective<G_POUND_INCLUDE, T_POUND_INCLUDE, PoundIncludeNode>("include");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundElse()
{
	FindDirective<G_POUND_ELSE, T_POUND_ELSE, PoundElseNode>("else");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundError()
{
	FindDirective<G_POUND_ERROR, T_POUND_ERROR, PoundErrorNode>("error");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundImport()
{
	FindDirective<G_POUND_IMPORT, T_POUND_IMPORT, PoundImportNode>("import");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundLine()
{
	FindDirective<G_POUND_LINE, T_POUND_LINE, PoundLineNode>("line");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundPragma()
{
	FindDirective<G_POUND_PRAGMA, T_POUND_PRAGMA, PoundPragmaNode>("pragma");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundUnDef()
{
	FindDirective<G_POUND_UNDEF, T_POUND_UNDEF, PoundUndefNode>("undef");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundUsing()
{
	FindDirective<G_POUND_USING, T_POUND_USING, PoundUsingNode>("using");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundWarning()
{
	FindDirective<G_POUND_WARNING, T_POUND_WARNING, PoundWarningNode>("warning");
}

template<class Parent>
inline void interfaces::Preprocessors<Parent>::FindPoundEmbed()
{
	FindDirective<G_POUND_EMBED, T_POUND_EMBED, PoundEmbedNode>("embed");
}

//
// opInclude
//

//NOTE: this is now a preparse option
template<class Parent>
inline bool interfaces::OPIncludes<Parent>::PreParse()
{
	PREPARSE_START;
	{
		FindOPIncludes();
	}
	PREPARSE_END;
}

template<class Parent>
inline void OPIncludes<Parent>::FindOPIncludes()
{
	LOOP_START(G_OPINCLUDE)
	{
		HIT(T_OPINCLUDE)
		{
			stackedcontext<OPIncludeNode> newNode = opNode::Make<OPIncludeNode>(T_OPINCLUDE);

			this->Erase(T_OPINCLUDE);

			this->EatWhitespaceAndComments();

			stacked<TerminalNode> FileName = opNode::Expect<TerminalNode>(T_STRING);

			newNode->SetFileName(*FileName);
			newNode->AppendNode(FileName);

			OPIncludeNode* node = *newNode;
			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// ExpandCalls
//


//NOTE: this is a pre-parse interface
template<class Parent>
inline bool ExpandCalls<Parent>::PreParse()
{
	PREPARSE_START;
	{
		FindExpandCalls();
	}
	PREPARSE_END;
}

template<class Parent>
inline void interfaces::ExpandCalls<Parent>::FindExpandCalls()
{
	LOOP_START(G_EXPAND_CALL);
	{
		HIT(T_EXPAND)
		{
			stackedcontext<ExpandCallNode> newNode = opNode::Make<ExpandCallNode>(T_EXPAND);

			this->Erase(T_EXPAND);

			this->EatWhitespaceAndComments();

			stacked<opNode> name = this->Expect(T_ID);

			newNode->SetName(*name);
			newNode->AppendNode(name);

			this->EatWhitespaceAndComments();

			if (this->IsCurrent(G_PAREN_BLOCK))
			{
				stacked<ParenBlockNode> args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				stacked<ExpandCallArgumentListNode> arguments = opNode::Transform<ExpandCallArgumentListNode>(args);

				newNode->SetArguments(*arguments);
				newNode->AppendNode(arguments);
			}

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// opMacros
//


template<class Parent>
inline bool OPMacros<Parent>::PreParse()
{
	PREPARSE_START;
	{
		FindOPMacros();
	}
	PREPARSE_END;
}

template<class Parent>
inline void interfaces::OPMacros<Parent>::FindOPMacros()
{
	LOOP_START(G_OPMACRO)
	{
		HIT(T_OPMACRO)
		{
			stackedcontext<OPMacroNode> newNode = opNode::Make<OPMacroNode>(T_OPMACRO);

			this->Erase(T_OPMACRO);

			this->EatWhitespaceAndComments();

			stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);
			newNode->SetName(*name);
			newNode->AppendNode(name);

			this->EatWhitespaceAndComments();

			if (this->IsCurrent(G_PAREN_BLOCK))
			{
				stacked<ParenBlockNode> args = opNode::Expect<ParenBlockNode>(G_PAREN_BLOCK);
				stacked<OPMacroArgumentListNode> arguments = opNode::Transform<OPMacroArgumentListNode>(args);

				newNode->SetArguments(*arguments);
				newNode->AppendNode(arguments);
			}

			this->EatWhitespaceAndComments();

			stacked<BraceBlockNode> bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
			stacked<OPMacroBodyNode> body = opNode::Transform<OPMacroBodyNode>(bbn);
			newNode->SetBody(*body);
			newNode->AppendNode(body);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// c++ {}
//


template<class Parent>
inline bool interfaces::CPlusPluses<Parent>::Parse()
{
	PARSE_START;
	{
		FindCPlusPluses();
	}
	PARSE_END;
}

template<class Parent>
inline void CPlusPluses<Parent>::FindCPlusPluses()
{
	LOOP_START(G_CPLUSPLUS)
	{
		HIT(T_CPLUSPLUS)
		{
			stackedcontext<CPlusPlusNode> newNode = opNode::Make<CPlusPlusNode>(T_CPLUSPLUS);

			this->Erase(T_CPLUSPLUS);

			this->EatWhitespaceAndComments();

			stacked<BraceBlockNode>    bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);
			stacked<CPlusPlusBodyNode> body = opNode::Transform<CPlusPlusBodyNode>(bbn);

			newNode->SetBody(*body);
			newNode->AppendNode(body);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// FundamentalTypes
//


template<class Parent>
inline bool FundamentalTypes<Parent>::PreParse()
{
	PREPARSE_START;
	{
		FindSigned();
		FindUnsigned();
	}
	PREPARSE_END;
}

template<class Parent>
inline void interfaces::FundamentalTypes<Parent>::FindSigned()
{
	LOOP_START(G_FUNDAMENTAL_TYPE)
	{
		HIT(T_SIGNED)
		{
			stackedcontext<FundamentalTypeNode> newNode = opNode::Make<FundamentalTypeNode>(T_SIGNED);

			this->Erase(T_SIGNED);

			stacked<TerminalNode> type = opNode::Expect<TerminalNode>(T_BASIC_TYPE);

			// error if the type is not signable
			if (!opScanner::IsSignable(type->GetValue()))
			{
				opError::ExpectError("signable basic type", *type);
			}

			newNode->SetType(*type);
			newNode->AppendNode(type);

			newNode->SetIsSigned(true);

			this->InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

template<class Parent>
inline void interfaces::FundamentalTypes<Parent>::FindUnsigned()
{
	LOOP_START(G_FUNDAMENTAL_TYPE)
	{
		HIT(T_UNSIGNED)
		{
			stackedcontext<FundamentalTypeNode> newNode = opNode::Make<FundamentalTypeNode>(T_UNSIGNED);

			opNode::Erase(T_UNSIGNED);

			stacked<TerminalNode> type = opNode::Expect<TerminalNode>(T_BASIC_TYPE);

			// error if the type is not unsignable
			if (!opScanner::IsSignable(type->GetValue()))
				opError::ExpectError("unsignable basic type", *type);

			newNode->SetType(*type);
			newNode->AppendNode(type);

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Constructors
//


template<class Parent>
inline void Constructors<Parent>::FindConstructors(const opString& classname)
{
	LOOP_START(G_CONSTRUCTOR)
	{
		HIT(G_FUNCTION)
		{
			FunctionNode* function = node_cast<FunctionNode>(opNode::CurrentNode());
			TerminalNode* fname = node_cast<TerminalNode>(function->GetName());

			if (fname && fname->GetValue() == classname)
			{
				stackedcontext<ConstructorNode> ctor = opNode::Make<ConstructorNode>(G_FUNCTION);
				stacked<FunctionNode> f = opNode::Expect<FunctionNode>(G_FUNCTION);

				ctor->SetFunction(*f);
				ctor->AppendNode(f);

				opNode::InsertNodeAtCurrent(ctor);
			}
			else
				opNode::IncrementPosition();
		}
	}
	LOOP_END
}

//
// Destructors
//


template<class Parent>
inline void Destructors<Parent>::FindDestructors(const opString& classname)
{
	LOOP_START(G_DESTRUCTOR)
	{
		HIT(G_FUNCTION)
		{
			FunctionNode* function = node_cast<FunctionNode>(opNode::CurrentNode());
			TerminalNode* fname = node_cast<TerminalNode>(function->GetName());

			if (fname
				&& fname->GetValue() == classname
				&& opNode::IsPrevious(T_BITWISE_COMPLEMENT))
			{
				stackedcontext<DestructorNode> dtor = opNode::Make<DestructorNode>(G_FUNCTION);
				stacked<FunctionNode> f = opNode::Expect<FunctionNode>(G_FUNCTION);
				dtor->SetFunction(*f);

				opNode::ReverseErase(T_BITWISE_COMPLEMENT);

				//do we want ~ in the member name or not?
				//fname->PrependValue("~");

				f->GetArguments()->CleanAll();

				// make sure the destructor doesn't have arguments..
				if (!f->GetArguments()->IsEmpty())
					opError::MessageError(*f, "Destructors must have a void parameter list.");

				dtor->AppendNode(f);

				opNode::InsertNodeAtCurrent(dtor);
			}
			else
				opNode::IncrementPosition();
		}
	}
	LOOP_END
}

//
// Friends
//

template<class Parent>
inline bool interfaces::Friends<Parent>::Parse()
{
	PARSE_START;
	{
		FindFriends();
	}
	PARSE_END;
}

template<class Parent>
inline void Friends<Parent>::FindFriends()
{
	LOOP_START(G_FRIEND);
	{
		HIT(T_FRIEND)
		{
			stackedcontext<FriendNode> newNode = opNode::Make<FriendNode>(T_FRIEND);

			opNode::Erase(T_FRIEND);

			stacked<opNode> first = opNode::ExpectOr(T_ID,
				G_SCOPE,
				G_TEMPLATE_TYPE,
				T_CLASS,
				T_STRUCT,
				G_FUNCTION_PROTOTYPE,
				G_FUNCTION_DEFINITION);

			Token tok = first.GetNode()->GetId();

			// If we have something of this form:
			// 
			// friend class Id; or friend struct Id;
			//
			// We know this is a forward declaration.
			if (tok == T_CLASS || tok == T_STRUCT)
			{
				newNode->SetForwardDecl(*first);
				newNode->AppendNode(first);

				stacked<opNode> name = opNode::ExpectOr(T_ID,
					G_SCOPE,
					G_TEMPLATE_TYPE);

				newNode->SetFriend(*name);
				newNode->AppendNode(name);

				opNode::Erase(T_SEMICOLON);

				newNode->SetSemicolon(true);
			}
			// This could just be a friend declaration without
			// the class/struct forward declaration part.
			//
			// friend Id;
			else if (tok != G_FUNCTION_DEFINITION)
			{
				newNode->SetFriend(*first);
				newNode->AppendNode(first);

				opNode::Erase(T_SEMICOLON);

				newNode->SetSemicolon(true);
			}
			// If this is a function definition, we don't require a semicolon.
			else
			{
				newNode->SetFriend(*first);
				newNode->AppendNode(first);
			}

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Typedefs
//


template<class Parent>
inline bool interfaces::Typedefs<Parent>::Parse()
{
	PARSE_START;
	{
		FindTypedefs();
	}
	PARSE_END;
}

template<class Parent>
inline void Typedefs<Parent>::FindTypedefs()
{
	LOOP_START(G_TYPEDEF);
	{
		HIT(T_TYPEDEF)
		{
			stackedcontext<TypedefNode> newNode = opNode::Make<TypedefNode>(T_TYPEDEF);

			opNode::Erase(T_TYPEDEF);

			if (opNode::IsCurrent(T_VOLATILE)
				|| opNode::IsCurrent(T_CONST))
			{
				stacked<TerminalNode> modifier = opNode::ExpectOr<TerminalNode>(T_VOLATILE, T_CONST);

				newNode->SetModifier(*modifier);
				newNode->AppendNode(modifier);
			}

			stacked<opNode> type = opNode::ExpectOr(T_ID,
				G_POINTER,
				G_REFERENCE,
				G_TEMPLATE_TYPE,
				G_SCOPE,
				T_BASIC_TYPE,
				G_FUNDAMENTAL_TYPE,
				G_TYPE_ARRAY,
				G_ARRAY);

			newNode->SetType(*type);
			newNode->AppendNode(type);

			stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);

			newNode->SetName(*name);
			newNode->AppendNode(name);

			// eat the semicolon
			opNode::Erase(T_SEMICOLON);

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

// 
// TemplateDecl
//


template<class Parent>
inline bool interfaces::TemplateDecls<Parent>::Parse()
{
	PARSE_START;
	{
		FindTemplateDecls();
	}
	PARSE_END;
}

template<class Parent>
inline void TemplateDecls<Parent>::FindTemplateDecls()
{
	LOOP_START(G_TEMPLATE_DECL);
	{
		HIT(T_TEMPLATE)
		{
			stackedcontext<TemplateDeclNode> newNode = opNode::Make<TemplateDeclNode>(T_TEMPLATE);
			opNode::Erase(T_TEMPLATE);

			stacked<AngledBlockNode> braces = opNode::Expect<AngledBlockNode>(G_ANGLED_BLOCK);

			newNode->SetBraces(*braces);
			newNode->AppendNode(braces);

			// Optional C++20 requires-clause after template<...>
			if (this->IsCurrent(T_REQUIRES))
			{
				this->Erase(T_REQUIRES);
				stacked<CXXFragmentNode> reqClause = NEWNODE(CXXFragmentNode());
				reqClause->CopyBasics(*newNode);

				bool bContinue = true;
				while (bContinue && this->GetPosition() != this->GetEnd())
				{
					// Consume one primary constraint expression
					if (this->IsCurrent(G_PAREN_BLOCK))
					{
						stacked<opNode> p = this->PopCurrentNode();
						reqClause->AppendNode(p);
					}
					else if (this->IsCurrent(T_REQUIRES))
					{
						// Nested requires-expression: requires [params] { ... }
						stacked<opNode> kw = this->PopCurrentNode();
						reqClause->AppendNode(kw);
						if (this->IsCurrent(G_PAREN_BLOCK))
						{
							stacked<opNode> params = this->PopCurrentNode();
							reqClause->AppendNode(params);
						}
						if (this->IsCurrent(G_BRACE_BLOCK))
						{
							stacked<opNode> body = this->PopCurrentNode();
							reqClause->AppendNode(body);
						}
					}
					else if (this->IsCurrent(T_TRUE) || this->IsCurrent(T_FALSE))
					{
						stacked<opNode> lit = this->PopCurrentNode();
						reqClause->AppendNode(lit);
					}
					else if (this->IsCurrent(T_SCOPE_RESOLUTION) || this->IsCurrent(T_ID))
					{
						// Qualified concept/constant name with optional <args>
						if (this->IsCurrent(T_SCOPE_RESOLUTION))
						{
							stacked<opNode> sr = this->PopCurrentNode();
							reqClause->AppendNode(sr);
						}
						if (this->IsCurrent(T_ID))
						{
							stacked<opNode> id = this->PopCurrentNode();
							reqClause->AppendNode(id);
						}
						while (this->IsCurrent(T_SCOPE_RESOLUTION))
						{
							stacked<opNode> sr = this->PopCurrentNode();
							reqClause->AppendNode(sr);
							if (this->IsCurrent(T_ID))
							{
								stacked<opNode> id = this->PopCurrentNode();
								reqClause->AppendNode(id);
							}
						}
						if (this->IsCurrent(G_ANGLED_BLOCK))
						{
							stacked<opNode> ang = this->PopCurrentNode();
							reqClause->AppendNode(ang);
						}
					}
					else
					{
						break;
					}

					// Continue only if joined by && or ||
					if (this->IsCurrent(T_AND) || this->IsCurrent(T_OR))
					{
						stacked<opNode> op = this->PopCurrentNode();
						reqClause->AppendNode(op);
					}
					else
					{
						bContinue = false;
					}
				}

				newNode->SetRequiresClause(*reqClause);
				newNode->AppendNode(reqClause);
			}

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// CPPConstructs
//

template<class Parent>
inline bool interfaces::CPPConstructs<Parent>::Parse()
{
	PARSE_START;
	{
		FindCPPConstructs();
	}
	PARSE_END;
}

template<class Parent>
inline void CPPConstructs<Parent>::FindCPPConstructs()
{
	FindCPPConstructs<EnumNode, G_ENUM, T_ENUM>();
	FindCPPConstructs<UnionNode, G_UNION, T_UNION>();

	FindCPPConstructObjects<ClassNode, G_CLASS, T_CLASS>();
	FindCPPConstructObjects<StructNode, G_STRUCT, T_STRUCT>();
}


// Find cpp constructs (enum/union).
template<class Parent>
template<class NodeClass, Token Grammar, Token Hit>
inline void CPPConstructs<Parent>::FindCPPConstructs()
{
	LOOP_START(Grammar);
	{
		HIT(Hit)
		{
			stackedcontext<NodeClass> newNode = opNode::Make<NodeClass>(Hit);

			opNode::Erase(Hit);

			// Support C++11 `enum class` / `enum struct`
			if (Hit == T_ENUM)
			{
				EnumNode* enumNode = node_cast<EnumNode>(*newNode);
				if (enumNode && opNode::IsCurrent(T_CLASS))
				{
					opNode::Erase(T_CLASS);
					enumNode->SetScopedClass(true);
				}
				else if (enumNode && opNode::IsCurrent(T_STRUCT))
				{
					opNode::Erase(T_STRUCT);
					enumNode->SetScopedStruct(true);
				}
			}

			// If we have a name, parse it.
			if (opNode::IsCurrent(T_ID))
			{
				stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);

				newNode->SetName(*name);
				newNode->AppendNode(name);
			}

			// Support C++11 enum underlying type: `enum [class] Name : uint8_t { ... };`
			if (Hit == T_ENUM && opNode::IsCurrent(T_COLON))
			{
				opNode::Erase(T_COLON);
				stacked<CXXFragmentNode> underlying = opNode::PushUntil<CXXFragmentNode>(G_BRACE_BLOCK, false);
				EnumNode* enumNode = node_cast<EnumNode>(*newNode);
				if (enumNode && !underlying->IsEmpty())
				{
					enumNode->SetUnderlyingType(*underlying);
					newNode->AppendNode(underlying);
				}
				else
					underlying.Delete();
			}

			// Now we expect a block.
			stacked<BraceBlockNode> bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);

			newNode->SetBody(*bbn);
			newNode->AppendNode(bbn);

			opNode::EatWhitespaceAndComments();
			opNode::Erase(T_SEMICOLON);

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

// Find cpp object constructs (struct/class).
template<class Parent>
template<class NodeClass, Token Grammar, Token Hit>
inline void interfaces::CPPConstructs<Parent>::FindCPPConstructObjects()
{
	LOOP_START(Grammar);
	{
		HIT(Hit)
		{
			stackedcontext<NodeClass> newNode = opNode::Make<NodeClass>(Hit);

			opNode::Erase(Hit);

			// If we have a name, parse it.
			// Also, if we have a name, look for inheritance.
			if (opNode::IsCurrent(T_ID))
			{
				stacked<TerminalNode> name = opNode::Expect<TerminalNode>(T_ID);

				newNode->SetName(*name);
				newNode->AppendNode(name);

				// Look for inheritance.
				stacked<CPPConstructInheritanceNode> i = opNode::PushUntil<CPPConstructInheritanceNode>(G_BRACE_BLOCK);

				if (!i->IsEmpty())
				{
					newNode->SetInheritance(*i);
					newNode->AppendNode(i);
				}
				else
					i.Delete();
			}

			// Now we expect a block.
			stacked<BraceBlockNode> bbn = opNode::Expect<BraceBlockNode>(G_BRACE_BLOCK);

			newNode->SetBody(*bbn);
			newNode->AppendNode(bbn);

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// Templated
//


template<class Parent>
inline bool interfaces::Templated<Parent>::Parse()
{
	PARSE_START;
	{
		FindTemplated();
	}
	PARSE_END;
}

template<class Parent>
inline void Templated<Parent>::FindTemplated()
{
	LOOP_START(G_TEMPLATED);
	{
		HIT(G_TEMPLATE_DECL)
		{
			stackedcontext<TemplatedNode> newNode = opNode::Make<TemplatedNode>(G_TEMPLATE_DECL);
			stacked<TemplateDeclNode>     theTemplate = opNode::Expect<TemplateDeclNode>(G_TEMPLATE_DECL);

			newNode->SetTheTemplate(*theTemplate);
			newNode->AppendNode(theTemplate);

			// Collect optional prefix specifiers between template<...> and the templated declaration
			while (opNode::IsCurrent(T_STATIC) || opNode::IsCurrent(T_INLINE) ||
				   opNode::IsCurrent(T_CONSTEXPR) || opNode::IsCurrent(T_CONSTEVAL) ||
				   opNode::IsCurrent(T_EXPLICIT) || opNode::IsCurrent(T_CONST) ||
				   opNode::IsCurrent(T_VOLATILE) || opNode::IsCurrent(T_FRIEND) ||
				   opNode::IsCurrent(G_CXX_ATTRIBUTE) || opNode::IsCurrent(G_CPLUSPLUS))
			{
				stacked<opNode> mod = this->PopCurrentNode();
				newNode->AppendNode(mod);
			}

			stacked<opNode> templated = opNode::ExpectOr(T_SEMICOLON,
				G_CLASS,
				G_STRUCT,
				G_UNION,
				G_USING,
				G_FUNCTION_DEFINITION,
				G_FUNCTION_PROTOTYPE,
				G_CONSTRUCTOR_DEFINITION,
				G_CONSTRUCTOR_PROTOTYPE,
				G_DESTRUCTOR_DEFINITION,
				G_DESTRUCTOR_PROTOTYPE);

			newNode->SetTemplated(*templated);
			newNode->AppendNode(templated);

			// Eat trailing semicolon on C++11 alias templates and templated ctor/dtor prototypes
			Token templatedId = newNode->GetTemplated()->GetId();
			if ((templatedId == G_USING || templatedId == G_CONSTRUCTOR_PROTOTYPE || templatedId == G_DESTRUCTOR_PROTOTYPE) && opNode::IsCurrent(T_SEMICOLON))
				opNode::Erase(T_SEMICOLON);

			opNode::InsertNodeAtCurrent(newNode);
		}
	}
	LOOP_END;
}

//
// VisibilityLabels
//

template<class Parent>
inline bool VisibilityLabels<Parent>::Parse()
{
	PARSE_START;
	{
		FindVisibilityLabels();
	}
	PARSE_END;
}

//
// RemoveWhitespace
//

template<class Parent>
inline bool RemoveWhitespace<Parent>::Parse()
{
	PARSE_START;
	{
		removeWhitespace();
	}
	PARSE_END;
}

//
// RemoveComments
//

template<class Parent>
inline bool RemoveComments<Parent>::Parse()
{
	PARSE_START;
	{
		removeComments();
	}
	PARSE_END;
}

//
// Clean
//

template<class Parent>
inline bool Clean<Parent>::Parse()
{
	PARSE_START;
	{
		CleanAll();
	}
	PARSE_END;
}

//
// ModifierSupport
//

// looks at auto and specified modifiers
template<NodeType Parent>
inline bool ModifierSupport<Parent>::HasModifier(const opString& modifiername)
{
	if (TerminalNode* node = FetchBasicModifier(modifiername))
	{
		return true;
	}

	if (modifiers)
	{
		if (modifiers->HasModifier(modifiername))
			return true;
	}

	if (GetVisibility(modifiername))
		return true;

	//TODO: should we maybe add these modifiers to this node?

	//handle parent modifiers...
	if (!node_cast<OPObjectNode>(this))
	{
		if (OPObjectNode* p = opNode::FindParent<OPObjectNode>())
		{
			if (p->HasModifier(modifiername))
				return true;
		}
	}

	return false;
}

// only looks at special modifiers
template<NodeType Parent>
inline bool interfaces::ModifierSupport<Parent>::HasModifier(Token modifiertoken)
{
	if (modifiers)
	{
		if (modifiers->HasModifier(modifiertoken))
			return true;
	}

	//this handles visibility...
	if (automodifiers)
	{
		if (automodifiers->HasModifier(modifiertoken))
			return true;
	}

	//handle parent modifiers...
	if (!node_cast<OPObjectNode>(this))
	{
		if (OPObjectNode* p = opNode::FindParent<OPObjectNode>())
		{
			if (p->HasModifier(modifiertoken))
				return true;
		}
	}

	return false;
}

// calls to GetValuedModifier will look at current modifiers, but also
// attempt to fetch automatically generated modifiers
template<NodeType Parent>
inline ValuedModifierNode* interfaces::ModifierSupport<Parent>::GetValuedModifier(const opString& modifiername)
{
	if (ValuedModifierNode* node = FetchValueModifier(modifiername))
	{
		return node;
	}

	if (modifiers)
	{
		if (ValuedModifierNode* node = modifiers->GetValuedModifier(modifiername))
			return node;
	}

	//handle parent modifiers...
	if (!node_cast<OPObjectNode>(this))
	{
		if (OPObjectNode* p = opNode::FindParent<OPObjectNode>())
		{
			return p->GetValuedModifier(modifiername);
		}
	}

	return NULL;
}

template<NodeType Parent>
inline void interfaces::ModifierSupport<Parent>::CreateModifiersNode()
{
	if (automodifiers)
		return;

	stacked<AutoModifiersNode> modnode = NEWNODE(AutoModifiersNode);

	modnode->CopyBasics(this);

	automodifiers = *modnode;

	opNode::AppendNode(modnode);
}

