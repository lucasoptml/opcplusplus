// Translate a function's balanced token blocks into a flow description.
// The original C++ body is never edited. Unknown effects keep ordinary execution.
#include "opCPP.h"
#include <span>

namespace opcpp::flow
{
	typedef std::vector<opNode*> Tokens;
	typedef std::span<opNode* const> Range;

	static Tokens GetTokens(opNode* block)
	{
		Tokens tokens;
		for(opNode::iterator it = block->GetBegin(); it != block->GetEnd(); ++it)
		{
			if(!it->IsWhitespace() && !it->IsComment())
				tokens.push_back(*it);
		}
		return tokens;
	}

	static size_t Find(Range tokens, Token id)
	{
		for(size_t i = 0; i < tokens.size(); ++i)
		{
			if(tokens[i]->GetId() == id)
				return i;
		}
		return tokens.size();
	}

	static bool Take(Range& tokens, Token id)
	{
		if(tokens.empty() || tokens.front()->GetId() != id)
			return false;

		tokens = tokens.subspan(1);
		return true;
	}

	struct Binding
	{
		opString Name;
		bool Optional;
	};

	class Parser
	{
	public:
		explicit Parser(FunctionStatementBase* statement, bool checking = false);
		void CheckBlock(opNode* block);
		opString Parse(BraceBlockNode* body);

	private:
		Binding* FindBinding(opNode* name);
		bool IsParameter(opNode* name);
		bool ReadTarget(Range& tokens, Binding& target, opString& code);
		bool ReadExpression(Range tokens, opString& code, opString* test = NULL);
		bool ReadCondition(Range tokens, opString& code);
		bool ParseIf(Range& tokens, opString& code);
		bool ParseFor(Range& tokens, opString& code);
		bool ParseCountedFor(Range header, Range& tokens, opString& code);
		bool ParseStatement(Range& tokens, opString& code);
		bool HasCall(Range tokens);
		bool ParseBlock(opNode* block, opString& code);

		opString Fallback() const;
		opString FunctionName;
		bool HasDescription = false;
		opNode* Problem = NULL;
		opString Reason;
		std::vector<Binding> Bindings;
		std::vector<opString> Parameters;
	};

	Parser::Parser(FunctionStatementBase* statement, bool checking)
	{
		OPObjectNode* object = statement->FindParent<OPObjectNode>();
		FunctionName = statement->GetMemberName()->GetStringValue();
		if(object)
		{
			bool update = FunctionName == "update" && object->HasModifier("system");
			FunctionName = object->GetName()->GetValue() + "::" + FunctionName;
			OPObjectBodyNode* body = object->GetBody();
			for(opNode::iterator it = body->GetBegin(); it != body->GetEnd(); ++it)
			{
				StatementBase* member = it->ToStatementBase();
				if(!member)
					continue;

				// A manual description takes priority over the generated one.
				FunctionStatementBase* function = member->ToFunctionStatementBase();
				if(update && function && function->HasModifier(T_STATIC) &&
				   function->GetMemberName()->GetStringValue() == "describe")
					HasDescription = true;

				DataStatementBase* data = member->ToDataStatementBase();
				if(!data || data->GetId() != G_DATA_STATEMENT || data->HasModifier(T_STATIC) || data->HasModifier("opstatic"))
					continue;

				opNode* name = data->GetMemberName();
				if(name && name->GetId() == T_ID)
					Bindings.push_back({name->GetStringValue(), node_cast<PointerNode>(data->GetDataType()) != NULL});
			}
		}

		FunctionArgumentListNode* args = statement->GetFunction()->GetArguments();
		for(int i = 0; i < args->GetNumArguments(); ++i)
		{
			DataStatementNode* arg = args->GetArgument(i)->GetDefinition()->GetInnerStatement();
			if(arg && arg->GetName())
			{
				opString name = arg->GetName()->GetStringValue();
				// A parameter can hide a member. Only value inputs are local.
				for(Binding& binding : Bindings)
				{
					if(binding.Name == name)
						binding.Name = "";
				}
				if(checking || (!node_cast<PointerNode>(arg->GetType()) && !node_cast<ReferenceNode>(arg->GetType())))
					Parameters.push_back(name);
			}
		}
	}

	Binding* Parser::FindBinding(opNode* name)
	{
		if(name->GetId() != T_ID)
			return NULL;

		const opString& value = node_cast<TerminalNode>(name)->GetValue();
		for(Binding& binding : Bindings)
		{
			if(binding.Name == value)
				return &binding;
		}
		return NULL;
	}

	bool Parser::IsParameter(opNode* name)
	{
		if(name->GetId() != T_ID)
			return false;

		for(const opString& parameter : Parameters)
		{
			if(parameter == node_cast<TerminalNode>(name)->GetValue())
				return true;
		}
		return false;
	}

	// Wrap a copy of the executable tokens only. The source, XML and the
	// companion flow description must all see the original expression.
	static void Insert(opNode* block, opNode* before, const opString& text, opNode* site)
	{
		stacked<TerminalNode> token = NEWNODE(TerminalNode(text,T_ID,site->GetLine(),site->GetFile()));
		block->InsertNode(token,before ? block->FindNodeIndex(before) : block->GetEnd());
	}

	static bool Unevaluated(Token id)
	{
		return id == T_SIZEOF || id == T_DECLTYPE || id == T_NOEXCEPT || id == T_ALIGNOF || id == T_TYPEID;
	}

	static bool UnaryStar(Range tokens, size_t i)
	{
		if(!i || tokens[i - 1]->GetId() != T_STAR)
			return false;
		if(i == 1)
			return true;

		Token prev = tokens[i - 2]->GetId();
		// Distinguish "if (ready) *p = x" from "(x + y) * p".
		if(prev == G_PAREN_BLOCK && i >= 3)
		{
			Token keyword = tokens[i - 3]->GetId();
			return keyword == T_IF || keyword == T_WHILE || keyword == T_FOR;
		}

		return (prev >= T_ASSIGN && prev <= T_MODULUS_EQUALS) ||
			prev == T_PLUS || prev == T_MINUS || prev == T_DIVIDE || prev == T_MODULUS ||
			prev == T_EQUALS || prev == T_NOT_EQUALS || prev == T_ELSE || prev == T_DO ||
			prev == T_RETURN || prev == T_SEMICOLON || prev == T_COMMA || prev == T_NEGATION ||
			prev == T_QUESTION_MARK || prev == T_COLON || prev == T_AND || prev == T_OR;
	}

	void Parser::CheckBlock(opNode* block)
	{
		Tokens tokens = GetTokens(block);
		for(size_t i = 0; i < tokens.size(); ++i)
		{
			opNode* node = tokens[i];
			Token id = node->GetId();
			Token prev = i ? tokens[i - 1]->GetId() : T_EOF;
			if(Unevaluated(prev))
				continue;
			if(id == G_PAREN_BLOCK || id == G_BRACE_BLOCK || id == G_BRACKET_BLOCK)
			{
				CheckBlock(node);
				continue;
			}

			// Restrict automatic checks to named parameters and fields. Do not
			// mistake qualified names, declarations or unknown locals for roots.
			if(id != T_ID || prev == T_DOT || prev == T_SCOPE_RESOLUTION || prev == T_BASIC_TYPE ||
			   prev == T_ID || (prev == T_ARROW && (i < 2 || tokens[i - 2]->GetId() != T_THIS)))
				continue;
			bool member = prev == T_ARROW;
			if(!FindBinding(node) && !IsParameter(node))
				continue;

			opNode* start = member ? tokens[i - 2] : node;
			opString label = node->GetStringValue();
			opString prefix;
			size_t j = i + 1;
			while(j < tokens.size())
			{
				Token op = tokens[j]->GetId();
				if(op == G_BRACKET_BLOCK)
				{
					if(tokens[j]->GetBegin() == tokens[j]->GetEnd())
						break;
					prefix = "::opcpp::safety::Index(" + prefix;
					Insert(block,tokens[j],", \"" + label + "\")",tokens[j]);
					CheckBlock(tokens[j]);
					++j;
					continue;
				}
				if((op != T_DOT && op != T_ARROW) || j + 1 == tokens.size() || tokens[j + 1]->GetId() != T_ID)
					break;
				if(op == T_ARROW)
				{
					prefix = "::opcpp::safety::Access(" + prefix;
					Insert(block,tokens[j],", \"" + label + "\")",tokens[j]);
				}
				label = tokens[j + 1]->GetStringValue();
				j += 2;
			}
			// Unary * applies after subscripts and member selections, as in *items[i].
			if(UnaryStar(tokens,member ? i - 2 : i) &&
			   (j == tokens.size() || (tokens[j]->GetId() != T_PLUS_PLUS && tokens[j]->GetId() != T_MINUS_MINUS &&
				tokens[j]->GetId() != G_PAREN_BLOCK)))
			{
				prefix = "::opcpp::safety::Access(" + prefix;
				Insert(block,j < tokens.size() ? tokens[j] : NULL,", \"" + label + "\")",node);
			}
			if(prefix.Length())
				Insert(block,start," " + prefix,start);
			i = j - 1;
		}
	}

	bool Checked(FunctionStatementBase* statement)
	{
		return DialectTracker::HasCapability("safety") && !statement->GetFunction()->IsNoexcept();
	}

	void PrintBody(FunctionStatementBase* statement, BraceBlockNode* body, opSectionStream& stream, bool trim)
	{
		if(Checked(statement))
		{
			stacked<BraceBlockNode> copy = body->Clone();
			Parser(statement,true).CheckBlock(*copy);
			if(trim) copy->PrintOriginalTrimmed(stream);
			else copy->PrintOriginal(stream);
		}
		else if(trim) body->PrintOriginalTrimmed(stream);
		else body->PrintOriginal(stream);
	}

	// Keep accesses at component granularity. A second pointer hop would
	// escape the row, so it cannot be treated like a nested value member.
	bool Parser::ReadTarget(Range& tokens, Binding& target, opString& code)
	{
		bool dereference = Take(tokens,T_STAR);
		if(tokens.empty())
			return false;

		Binding* binding = FindBinding(tokens.front());
		if(!binding)
			return false;

		target = *binding;
		tokens = tokens.subspan(1);
		if(target.Optional && !dereference)
		{
			if(!Take(tokens,T_ARROW) || !Take(tokens,T_ID))
				return false;
		}
		else if(dereference && !target.Optional)
			return false;

		if(target.Optional)
			code += "flow.Access(\"" + target.Name + "\"); ";

		while(!tokens.empty())
		{
			if(Take(tokens,T_DOT))
			{
				if(!Take(tokens,T_ID))
					return false;
			}
			else if(tokens.front()->GetId() == G_BRACKET_BLOCK)
			{
				if(!ReadExpression(GetTokens(tokens.front()),code))
					return false;
				code += "flow.Index(\"" + target.Name + "\"); ";
				tokens = tokens.subspan(1);
			}
			else break;
		}
		return true;
	}

	// Point to the actual call, including member calls on external objects.
	bool Parser::HasCall(Range tokens)
	{
		for(size_t i = 1; i < tokens.size(); ++i)
		{
			if(tokens[i]->GetId() == G_PAREN_BLOCK && tokens[i-1]->GetId() == T_ID)
			{
				Problem = tokens[i-1];
				Reason = "unknown effects of call to '" + Problem->GetStringValue() + "'";
				return true;
			}
		}
		return false;
	}

	// Parse reads in ordinary value expressions. Do not execute calls or
	// guess which objects an unfamiliar construct might access.
	bool Parser::ReadExpression(Range tokens, opString& code, opString* test)
	{
		size_t question = Find(tokens,T_QUESTION_MARK);
		if(question < tokens.size())
		{
			size_t colon = Find(tokens,T_COLON);
			if(colon <= question || colon == tokens.size())
				return false;

			code += "flow.If(";
			if(!ReadCondition(tokens.first(question),code))
				return false;
			code += ", [&]{ ";
			if(!ReadExpression(tokens.subspan(question + 1,colon - question - 1),code))
				return false;
			code += "}, [&]{ ";
			if(!ReadExpression(tokens.subspan(colon + 1),code))
				return false;
			code += "}); ";
			return true;
		}

		if(HasCall(tokens))
			return false;

		bool needValue = true;
		while(!tokens.empty())
		{
			Problem = tokens.front();
			Token id = tokens.front()->GetId();
			if(!needValue)
			{
				if(id != T_PLUS && id != T_MINUS && id != T_STAR && id != T_DIVIDE &&
				   id != T_MODULUS && id != T_EQUALS && id != T_NOT_EQUALS &&
				   id != T_LESS_THAN && id != T_GREATER_THAN &&
				   id != T_LESS_THAN_OR_EQUAL_TO && id != T_GREATER_THAN_OR_EQUAL_TO)
					return false;

				tokens = tokens.subspan(1);
				needValue = true;
				continue;
			}

			if(Take(tokens,T_MINUS) || Take(tokens,T_PLUS) || Take(tokens,T_NEGATION))
				continue;

			if(id == G_PAREN_BLOCK)
			{
				if(!ReadExpression(GetTokens(tokens.front()),code))
					return false;
			}
			else if(id != T_NUMBER && id != T_DECIMAL && id != T_EXPONENTIAL &&
					id != T_HEXADECIMAL && id != T_CHAR && id != T_TRUE && id != T_FALSE &&
					!IsParameter(tokens.front()))
			{
				Binding target;
				if(!ReadTarget(tokens,target,code))
					return false;
				if(test && !test->Length())
					*test = target.Name;
				else
					code += "flow.Read(\"" + target.Name + "\"); ";
				needValue = false;
				continue;
			}
			tokens = tokens.subspan(1);
			needValue = false;
		}
		return !needValue;
	}

	bool Parser::ReadCondition(Range tokens, opString& code)
	{
		if(tokens.empty())
			return false;
		if(tokens.size() == 1 && (tokens.front()->GetId() == T_TRUE || tokens.front()->GetId() == T_FALSE))
		{
			code += tokens.front()->GetId() == T_TRUE ? "true" : "false";
			return true;
		}
		if(tokens.size() == 1 && tokens.front()->GetId() == G_PAREN_BLOCK)
			return ReadCondition(GetTokens(tokens.front()),code);

		// Split the lowest precedence operator first. The right side is lazy.
		for(Token op : {T_OR,T_AND})
		{
			size_t split = Find(tokens,op);
			if(split == tokens.size())
				continue;

			code += op == T_OR ? "flow.Or(" : "flow.And(";
			if(!ReadCondition(tokens.first(split),code))
				return false;
			code += ", [&]{ return ";
			if(!ReadCondition(tokens.subspan(split + 1),code))
				return false;
			code += "; })";
			return true;
		}

		if(Take(tokens,T_NEGATION))
		{
			code += "flow.Not(";
			if(!ReadCondition(tokens,code))
				return false;
			code += ")";
			return true;
		}

		Binding* binding = FindBinding(tokens.front());
		if(binding && binding->Optional)
		{
			bool compareNull = tokens.size() == 3 && tokens[2]->GetId() == T_NULLPTR &&
				(tokens[1]->GetId() == T_EQUALS || tokens[1]->GetId() == T_NOT_EQUALS);
			if(tokens.size() == 1 || compareNull)
			{
				bool absent = compareNull && tokens[1]->GetId() == T_EQUALS;
				if(absent)
					code += "flow.Not(";
				code += "flow.Present(\"" + binding->Name + "\")";
				if(absent)
					code += ")";
				return true;
			}
		}

		opString reads;
		opString test;
		if(!ReadExpression(tokens,reads,&test))
			return false;

		// Values are unknown at generation time. Keep both successors.
		if(reads.Length())
			code += "[&]{ " + reads + "return ";
		if(test.Length())
			code += "flow.Test(\"" + test + "\")";
		else
			code += "flow.Unknown()";
		if(reads.Length())
			code += "; }()";
		return true;
	}

	bool Parser::ParseIf(Range& tokens, opString& code)
	{
		if(tokens.empty() || tokens.front()->GetId() != G_PAREN_BLOCK)
			return false;

		code += "flow.If(";
		if(!ReadCondition(GetTokens(tokens.front()),code))
			return false;

		tokens = tokens.subspan(1);
		code += ", [&]{ ";
		if(!ParseStatement(tokens,code))
			return false;
		if(Take(tokens,T_ELSE))
		{
			code += "}, [&]{ ";
			if(!ParseStatement(tokens,code))
				return false;
		}
		code += "}); ";
		return true;
	}

	// Recognize a zero-based literal bound and a unit increment. An index
	// used in a data test is still unknown to the effect analysis.
	bool Parser::ParseCountedFor(Range header, Range& tokens, opString& code)
	{
		if(header.size() != 11 || header[1]->GetId() != T_ID ||
		   header[2]->GetId() != T_ASSIGN || header[3]->GetStringValue() != "0" ||
		   header[4]->GetId() != T_SEMICOLON || header[6]->GetId() != T_LESS_THAN ||
		   header[7]->GetId() != T_NUMBER || header[8]->GetId() != T_SEMICOLON)
			return false;

		opNode* index = header[1];
		opString name = index->GetStringValue();
		bool prefix = header[9]->GetId() == T_PLUS_PLUS;
		if(header[prefix ? 9 : 10]->GetId() != T_PLUS_PLUS ||
		   header[prefix ? 10 : 9]->GetStringValue() != name || header[5]->GetStringValue() != name ||
		   FindBinding(index) || IsParameter(index))
			return false;

		code += "flow.For(" + header[7]->GetStringValue() + ", [&](auto){ ";
		Parameters.push_back(name);
		bool ok = ParseStatement(tokens,code);
		Parameters.pop_back();
		code += "}); ";
		return ok;
	}

	bool Parser::ParseFor(Range& tokens, opString& code)
	{
		if(tokens.empty() || tokens.front()->GetId() != G_PAREN_BLOCK)
			return false;

		Tokens header = GetTokens(tokens.front());
		tokens = tokens.subspan(1);

		if(Find(header,T_SEMICOLON) != header.size())
			return ParseCountedFor(header,tokens,code);

		// A range variable refers to an element of the source component.
		size_t colon = Find(header,T_COLON);
		if(colon < 2 || colon == header.size() || header[colon - 1]->GetId() != T_ID)
			return false;

		Range range = Range(header).subspan(colon + 1);
		Binding source;
		if(!ReadTarget(range,source,code) || !range.empty())
			return false;

		opNode* variable = header[colon - 1];
		if(FindBinding(variable) || IsParameter(variable))
			return false;

		code += "flow.ForEach(\"" + source.Name + "\", [&]{ ";
		Parameters.push_back(variable->GetStringValue());
		bool ok = ParseStatement(tokens,code);
		Parameters.pop_back();
		code += "}); ";
		return ok;
	}

	bool Parser::ParseStatement(Range& tokens, opString& code)
	{
		if(tokens.empty())
			return false;

		opNode* first = tokens.front();
		Problem = first;
		if(Take(tokens,G_BRACE_BLOCK))
			return ParseBlock(first,code);
		if(Take(tokens,T_IF))
			return ParseIf(tokens,code);
		if(Take(tokens,T_FOR))
			return ParseFor(tokens,code);

		size_t end = Find(tokens,T_SEMICOLON);
		if(end == tokens.size())
			return false;

		Range statement = tokens.first(end);
		tokens = tokens.subspan(end + 1);
		if(statement.empty())
			return true;

		if(Take(statement,T_RETURN))
		{
			if(!statement.empty() && !ReadExpression(statement,code))
				return false;
			code += "flow.Return(); ";
			return true;
		}
		if(Take(statement,T_BREAK) || Take(statement,T_CONTINUE))
		{
			code += first->GetId() == T_BREAK ? "flow.Break(); " : "flow.Continue(); ";
			return statement.empty();
		}

		if(HasCall(statement))
			return false;

		bool prefix = Take(statement,T_PLUS_PLUS) || Take(statement,T_MINUS_MINUS);
		Binding target;
		if(!ReadTarget(statement,target,code))
			return false;

		if(prefix || Take(statement,T_PLUS_PLUS) || Take(statement,T_MINUS_MINUS))
		{
			code += "flow.Update(\"" + target.Name + "\"); ";
			return statement.empty();
		}

		if(statement.empty())
			return false;
		Token op = statement.front()->GetId();
		if(op < T_ASSIGN || op > T_MODULUS_EQUALS)
			return false;

		if(!ReadExpression(statement.subspan(1),code))
			return false;

		code += op == T_ASSIGN ? "flow.Write(\"" : "flow.Update(\"";
		code += target.Name + "\"); ";
		return true;
	}

	bool Parser::ParseBlock(opNode* block, opString& code)
	{
		Tokens body = GetTokens(block);
		Range tokens(body);
		while(!tokens.empty())
		{
			if(!ParseStatement(tokens,code))
				return false;
		}
		return true;
	}

	opString Parser::Parse(BraceBlockNode* body)
	{
		opString code;
		if(ParseBlock(body,code))
			return code;

		if(Reason.Length())
			return Fallback();
		Reason = "unsupported expression in flow analysis";

		if(Problem->GetId() == T_ID)
		{
			opString name = Problem->GetStringValue();
			Reason = "cannot resolve the effects of '" + name + "'";
		}
		else if(Problem->GetId() == G_PAREN_BLOCK)
			Reason = "cannot infer the effects of this call";
		else if(Problem->GetId() == T_FOR)
			Reason = "expected a component range or a zero-based loop with a literal bound";
		else if(Problem->GetId() == T_WHILE || Problem->GetId() == T_DO || Problem->GetId() == T_SWITCH)
			Reason = "unsupported control statement '" + Problem->GetStringValue() + "'";

		// Discard partial results. Preserve the reason for compile-time
		// inspection even if diagnostics are disabled for this invocation.
		return Fallback();
	}

	opString Parser::Fallback() const
	{
		if(!HasDescription && !opParameters::Get().Silent)
		{
			opString location = Problem->GetFile()->GetAbsoluteFileName() + "(" + Problem->GetLine() + ")";
			Log(location + " : warning OPCPP1001: " + FunctionName + " - " + Reason
				+ ". Treating the body as external. Use a manual flow description if its effects are known.");
		}
		return "flow.External(\"" + Reason + "\");";
	}

	void Transform(FunctionStatementBase* statement, BraceBlockNode* body, opNode* arguments)
	{
		Parser parser(statement);
		opString code = parser.Parse(body);
		if(code.Length())
			arguments->AppendTerminalNode(code,T_ID);
	}
}
