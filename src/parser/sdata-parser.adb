--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Finalization;
with SData_Core.Evaluator; use SData_Core.Evaluator;
with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with SData_Core.Config;
with SData_Core.Variables; use SData_Core.Variables;
with SData_Core.Values;    use SData_Core.Values;

--  SData.Parser — recursive-descent parser for the SData command language.
--
--  Entry points:
--    Parse_Statement  parse one statement from an already-initialised context
--    Parse_Program    parse a complete statement list until EOF
--
--  Expression parsing uses a precedence-climbing (Pratt) algorithm:
--    Parse_Expression → Parse_Expression_1(min_prec=1) → Parse_Primary
--  Get_Precedence maps each binary operator token to a numeric level; higher
--  numbers bind more tightly.  Parse_Expression_1 recurses with (prec+1) for
--  left-associative operators so that equal-precedence operators associate left.
--
--  Statements are a flat case dispatch in Parse_Statement.  Some statements
--  (IF, FOR, WHILE, SELECT) recurse back into Parse_Statement / Parse_Block /
--  Parse_If_Body to collect their sub-statement lists.
--
--  The SELECT token is overloaded across three distinct forms:
--    SELECT /ALL          → Stmt_SELECT_FILTER with null Expr (cancel filter)
--    SELECT <expr>        → Stmt_SELECT_FILTER with non-null Expr (set filter)
--    SELECT [<expr>] CASE → Stmt_SELECT (control structure / multi-way branch)
--  The parser distinguishes these by peeking at the token after the optional
--  expression.

package body SData.Parser is


   --  Nesting limit (F03).  Parse_Primary (parentheses, unary chains) and
   --  Parse_Statement (nested blocks) each hold one Depth_Guard; past
   --  Config.Max_Nesting_Depth (default 250, --max-nesting) the parse fails with a clean error.  A fixed limit
   --  replaces reliance on stack exhaustion, whose recovery in the GNAT
   --  runtime is racy (intermittent hangs / raw STORAGE_ERROR).  The limit
   --  is far beyond real scripts and well inside the default 8 MB stack.
   Nesting_Depth     : Natural := 0;

   type Depth_Guard is new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Initialize (G : in out Depth_Guard);
   overriding procedure Finalize   (G : in out Depth_Guard);

   procedure Initialize (G : in out Depth_Guard) is
      pragma Unreferenced (G);
   begin
      if Nesting_Depth >= SData_Core.Config.Max_Nesting_Depth then
         raise Script_Error with
            "expression or block nested too deeply (limit"
            & Integer'Image (SData_Core.Config.Max_Nesting_Depth) & " levels)";
      end if;
      Nesting_Depth := Nesting_Depth + 1;
   end Initialize;

   procedure Finalize (G : in out Depth_Guard) is
      pragma Unreferenced (G);
   begin
      Nesting_Depth := Nesting_Depth - 1;
   end Finalize;

   --  A quoted identifier (`name`) is accepted anywhere a bare identifier is.
   function Is_Identifier_Token (T : Token) return Boolean is
     (T.Kind = Token_Identifier
        or else T.Kind = Token_Quoted_Identifier);

   --  The /FMT= names of the OOXML format (S already upper-cased).  XLSX and
   --  MSEXCEL are aliases (ADR-087); every /FMT= site uses this one test.
   function Is_OOXML_Name (S : String) return Boolean is
     (S = "OOXML" or else S = "XLSX" or else S = "MSEXCEL");

   --  Flag-value checks shared by USE, SAVE, TABLES and OUTPUT: an invalid
   --  value is an error, never a silent default (F32).
   function Require_Yes_No (Val_Tok : Token; Flag : String) return Boolean is
      V : constant String := To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
   begin
      if V /= "YES" and then V /= "NO" then
         raise Script_Error with
            "/" & Flag & "= must be YES or NO at line" & Val_Tok.Line'Image;
      end if;
      return V = "YES";
   end Require_Yes_No;

   procedure Require_Dlm (Val_Tok : Token) is
   begin
      if Val_Tok.Length = 0 then
         raise Script_Error with
            "/DLM= must not be empty at line" & Val_Tok.Line'Image;
      end if;
   end Require_Dlm;

   --  USE /PREFIX= (ADR-088): the value, an unquoted name or a quoted
   --  string, must be a letter or _ followed by letters, digits or _, so
   --  every generated name (<prefix>1, <prefix>2, ...) can be typed bare.
   function Require_Prefix
     (Val_Tok : Token; Slash : Boolean := True) return String is
      V  : constant String := Val_Tok.Text (1 .. Val_Tok.Length);
      OK : Boolean := V'Length in 1 .. Max_Prefix_Len
                      and then (V (V'First) in 'A' .. 'Z' | 'a' .. 'z' | '_');
   begin
      for C of V loop
         OK := OK and then C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_';
      end loop;
      if not OK or else Val_Tok.Kind = Token_Quoted_Identifier then
         raise Script_Error with
            (if Slash then "/" else "") & "PREFIX= must be a name of at most"
            & Max_Prefix_Len'Image
            & " characters: a letter or _ followed by letters, digits"
            & " or _ at line" & Val_Tok.Line'Image;
      end if;
      return V;
   end Require_Prefix;

   --  Join the tokens of a hyphenated character-set name ("ISO", "-", "8859",
   --  "-", "1"; or "UTF", "-", "16" and a bare LE/BE) into one string.  First
   --  has already been consumed.
   function Join_Charset_Tokens
     (Ctx : in out Parser_Context; First : Token) return String
   is
      Result : Unbounded_String := To_Unbounded_String (First.Text (1 .. First.Length));
   begin
      while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Minus loop
         declare
            Dash : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Mid  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            pragma Unreferenced (Dash);
         begin
            Append (Result, "-" & Mid.Text (1 .. Mid.Length));
         end;
      end loop;
      declare
         Nxt : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
      begin
         if Is_Identifier_Token (Nxt)
           and then (To_Upper (Nxt.Text (1 .. Nxt.Length)) = "LE"
                     or else To_Upper (Nxt.Text (1 .. Nxt.Length)) = "BE")
         then
            declare
               Suf : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               Append (Result, Suf.Text (1 .. Suf.Length));
            end;
         end if;
      end;
      return To_String (Result);
   end Join_Charset_Tokens;

   --  Use Identifier_Text wherever an identifier token's name is read, so the
   --  intent ("this is an identifier, bare or quoted") is explicit. Quoted-id
   --  tokens already store backtick-stripped text, so this is equivalent to a
   --  raw Text slice — the helper is for clarity/consistency.
   --
   --  Raw identifier text (verbatim; callers upper-case on lookup as before).
   function Identifier_Text (T : Token) return String is
     (T.Text (1 .. T.Length));

   --  ADR-080, D1: in a position where the grammar has no comma role (a
   --  slash-option loop, the TABLES request list, the AGGREGATE outvar
   --  list), only a comma that ENDS a line -- a continuation -- is allowed.
   --  A comma in the middle of a line is a syntax error, not something to
   --  skip silently.  (Comma-delimited grammars never call this.)
   procedure Reject_Mid_Line_Comma (Comma : Token) is
   begin
      if not Comma.Continuation then
         raise Script_Error with
            "unexpected "","" at line" & Comma.Line'Image
            & ": a comma here may only end a line (continuation)";
      end if;
   end Reject_Mid_Line_Comma;

   --  A terminal comma is always a continuation marker (design.md sec5.4;
   --  ADR-072), even in a grammar that has no comma role of its own
   --  (space/star-separated TABLES requests, "/flag"-style option loops for
   --  TABLES/TRANSPOSE/STATS/USE/SAVE, AGGREGATE's outvar=func(...) list).
   --  Call before every Peek-based "is there more?" decision in such a
   --  grammar, so a statement split across lines with a trailing comma
   --  doesn't leave that comma sitting in front of the next real token,
   --  where it would otherwise be misread as ending the statement one
   --  token too early.  A comma in the middle of a line is not a continuation
   --  and is rejected here (Reject_Mid_Line_Comma, ADR-080 D1).
   procedure Skip_Continuation_Comma (Ctx : in out Parser_Context) is
   begin
      loop
         declare
            P : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
         begin
            exit when P.Kind /= Token_Comma;
            Reject_Mid_Line_Comma (P);
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                    pragma Unreferenced (Discard);
            begin null; end;
         end;
      end loop;
   end Skip_Continuation_Comma;

   ------------------
   -- Initialize --
   ------------------
   procedure Initialize (Ctx : in out Parser_Context; Source : String) is
   begin
      Initialize (Ctx.Lex_Ctx, Source);
   end Initialize;

   ---------------------------------------------------------------------------
   --  Token_To_String — reconstruct the source text of a single token.
   --
   --  Used by Collect_Line_Text to rebuild a parseable string from the token
   --  stream for forwarding to SData_Core.Evaluator.Parse_Expression.
   --  String literals are re-quoted (Ada style: "..." with "" for embedded ").
   --  Operator tokens are mapped to their canonical character sequences.
   ---------------------------------------------------------------------------
   function Token_To_String (T : Token) return String is
      Raw : constant String := T.Text (1 .. T.Length);
   begin
      case T.Kind is
         when Token_Identifier | Token_Quoted_Identifier | Token_Numeric_Literal =>
            return Raw;
         when Token_String_Literal =>
            --  Re-quote: scan for embedded '"' and double them.
            declare
               Buf : String (1 .. Raw'Length * 2 + 2);
               Len : Natural := 0;
            begin
               Len := Len + 1; Buf (Len) := '"';
               for Ch of Raw loop
                  if Ch = '"' then
                     Len := Len + 1; Buf (Len) := '"';
                     Len := Len + 1; Buf (Len) := '"';
                  else
                     Len := Len + 1; Buf (Len) := Ch;
                  end if;
               end loop;
               Len := Len + 1; Buf (Len) := '"';
               return Buf (1 .. Len);
            end;
         --  Keywords that appear in expressions:
         when Token_NOT  => return "NOT";
         when Token_AND  => return "AND";
         when Token_OR   => return "OR";
         when Token_XOR  => return "XOR";
         when Token_IF   => return "IF";
         when Token_NEXT => return "NEXT";
         --  Operators and punctuation:
         when Token_Plus          => return "+";
         when Token_Minus         => return "-";
         when Token_Star          => return "*";
         when Token_Slash         => return "/";
         when Token_Caret         => return "**";
         when Token_Equal         => return "=";
         when Token_Not_Equal     => return "<>";
         when Token_Less          => return "<";
         when Token_Less_Equal    => return "<=";
         when Token_Greater       => return ">";
         when Token_Greater_Equal => return ">=";
         when Token_Left_Paren    => return "(";
         when Token_Right_Paren   => return ")";
         when Token_Left_Brace    => return "(";  -- treat {} as ()
         when Token_Right_Brace   => return ")";
         when Token_Comma         => return ",";
         when Token_Semicolon     => return ";";
         when Token_Colon         => return ":";
         when Token_Dot           => return ".";
         when others => return Raw;
      end case;
   end Token_To_String;

   ---------------------------------------------------------------------------
   --  Collect_Select_Filter_Text — drain the token stream for a SELECT filter
   --  expression, reconstructing tokens as a space-separated string suitable
   --  for SData_Core.Evaluator.Parse_Expression.
   --
   --  Stops (without consuming) at:
   --    Token_Newline, Token_EOF, Token_Slash, Token_Semicolon, Token_Colon,
   --    Token_CASE, Token_WHEN, Token_OTHERWISE.
   --
   --  Top-level commas (outside parentheses) separate conjuncts in a SELECT
   --  filter; they are converted to " AND " in the output so that the resulting
   --  string parses as a single expression.  Commas inside parentheses (e.g.,
   --  function arguments) are preserved as-is.
   ---------------------------------------------------------------------------
   function Collect_Select_Filter_Text (Ctx : in out Parser_Context) return String is
      Buf         : Unbounded_String := Null_Unbounded_String;
      Tok         : Token;
      First_Token : Boolean := True;
      Depth       : Natural := 0; -- parenthesis depth
   begin
      loop
         declare
            P : constant Token_Kind := Peek_Next_Token (Ctx.Lex_Ctx).Kind;
         begin
            exit when P = Token_Newline   or else P = Token_EOF   or else
                      P = Token_Slash     or else P = Token_Semicolon or else
                      P = Token_CASE      or else P = Token_WHEN  or else
                      P = Token_OTHERWISE or else P = Token_Colon;
         end;
         Tok := Get_Next_Token (Ctx.Lex_Ctx);
         --  Track paren depth so we only promote top-level commas.
         if Tok.Kind = Token_Left_Paren or else Tok.Kind = Token_Left_Brace then
            Depth := Depth + 1;
         elsif Tok.Kind = Token_Right_Paren or else Tok.Kind = Token_Right_Brace then
            if Depth > 0 then Depth := Depth - 1; end if;
         end if;
         --  Top-level comma → conjunct separator (AND).
         if Tok.Kind = Token_Comma and then Depth = 0 then
            Append (Buf, " AND");
            First_Token := False;
         else
            if not First_Token then
               Append (Buf, " ");
            end if;
            Append (Buf, Token_To_String (Tok));
            First_Token := False;
         end if;
      end loop;
      return To_String (Buf);
   end Collect_Select_Filter_Text;

   --  Forward declarations for mutual recursion.
   function Parse_Expression (Ctx : in out Parser_Context) return Expression_Access;
   --  Like Parse_Expression, but a missing expression is a syntax error
   --  ("Expected expression <Where> at line N") instead of a null that flows
   --  into the AST -- where it surfaced as a hang (DO..UNTIL with no
   --  condition), an Ada access check leaking to the user, or a silently
   --  ignored statement.  Use wherever the grammar demands an expression;
   --  PRINT/NOTE, which treat a non-expression as the end of the argument
   --  list, keep calling Parse_Expression directly.
   function Parse_Required_Expression
     (Ctx : in out Parser_Context; Where : String) return Expression_Access;
   function Parse_Expression_List (Ctx : in out Parser_Context; Closing : Token_Kind) return Expression_List;
   function Parse_Statement (Ctx : in out Parser_Context) return Statement_Access;
   --  Parse an IF/ELSEIF statement starting from the condition (IF token already consumed).
   function Parse_If_Statement (Ctx : in out Parser_Context) return Statement_Access;

   --  Parse a block of statements for the body of a block-form IF clause.
   --  Stops when it encounters ELSE, ELSEIF, or END (any of which is consumed).
   --  Returns the terminating token kind via Term_Kind.
   function Parse_If_Body (Ctx      : in out Parser_Context;
                           Term_Kind : out Token_Kind) return Statement_Access;

   function Parse_Select_Body (Ctx : in out Parser_Context) return Statement_Access;

   function Parse_Select_Body (Ctx : in out Parser_Context) return Statement_Access is
      First, Current, New_Stmt : Statement_Access := null;
   begin
      loop
         --  Skip blank lines / colons.
         while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Newline or else
               Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon loop
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
         end loop;
         --  Check for next case or end select.
         declare Peek : constant Token_Kind := Peek_Next_Token (Ctx.Lex_Ctx).Kind; begin
            exit when Peek = Token_CASE or else Peek = Token_WHEN or else
                      Peek = Token_OTHERWISE or else Peek = Token_END or else
                      Peek = Token_EOF;
         end;
         New_Stmt := Parse_Statement (Ctx);
         if New_Stmt = null then return First; end if;
         if First = null then First := New_Stmt; Current := New_Stmt;
         else Current.Next := New_Stmt; Current := New_Stmt; end if;
      end loop;
      return First;
   end Parse_Select_Body;

   function Parse_If_Body (Ctx      : in out Parser_Context;
                           Term_Kind : out Token_Kind) return Statement_Access is
      First, Current, New_Stmt : Statement_Access := null;
   begin
      loop
         --  Skip blank lines / colons.
         while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Newline or else
               Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon loop
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
         end loop;
         --  Check terminators.
         declare Peek : constant Token_Kind := Peek_Next_Token (Ctx.Lex_Ctx).Kind; begin
            if Peek = Token_ELSE or else Peek = Token_ELSEIF or else
               Peek = Token_END
            then
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               Term_Kind := Peek;
               return First;
            elsif Peek = Token_EOF then
               raise Incomplete_Statement;
            end if;
         end;
         New_Stmt := Parse_Statement (Ctx);
         if New_Stmt = null then Term_Kind := Token_EOF; return First; end if;
         if First = null then First := New_Stmt; Current := New_Stmt;
         else Current.Next := New_Stmt; Current := New_Stmt; end if;
      end loop;
   end Parse_If_Body;

   --  Parse an IF (or ELSEIF) statement starting from the condition expression.
   --  The IF/ELSEIF keyword has already been consumed by the caller.
   function Parse_If_Statement (Ctx : in out Parser_Context) return Statement_Access is
      S : constant Statement_Access := new Statement (Stmt_IF);
   begin
      S.Condition := Parse_Required_Expression (Ctx, "after IF");
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_THEN then
         raise Script_Error with "Expected THEN after IF condition.";
      else
         declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
      end if;
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Newline or else
         Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_EOF
      then
         --  Block form.
         declare Term : Token_Kind; begin
            S.Then_Branch := Parse_If_Body (Ctx, Term);
            if Term = Token_ELSEIF then
               S.Else_Branch := Parse_If_Statement (Ctx);
            elsif Term = Token_ELSE then
               declare Term2 : Token_Kind; begin
                  S.Else_Branch := Parse_If_Body (Ctx, Term2);
                  if Term2 = Token_END and then
                     Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_IF then
                     declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                  end if;
               end;
            elsif Term = Token_END then
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_IF then
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               end if;
               S.Else_Branch := null;
            end if;
         end;
      else
         --  Inline form.
         S.Then_Branch := Parse_Statement (Ctx);
         --  A comma that ends the THEN-clause's line makes the next line part
         --  of the same logical line, so ELSEIF/ELSE stay reachable exactly as
         --  if there had been no line break.  The THEN-branch statement's own
         --  end-of-statement check has already skipped that comma (ADR-080), and
         --  a comma in the middle of the line is an error there; a plain newline
         --  with no comma still ends the inline form here, leaving ELSEIF/ELSE on
         --  a following line to be rejected as an unrelated statement, per the
         --  documented single-line-form contract.
         if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_ELSEIF then
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
            S.Else_Branch := Parse_If_Statement (Ctx);
         elsif Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_ELSE then
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
            S.Else_Branch := Parse_Statement (Ctx);
         else
            S.Else_Branch := null;
         end if;
      end if;
      return S;
   end Parse_If_Statement;
   function Parse_Rename_List (Ctx : in out Parser_Context) return Rename_List;

   ---------------------------
   -- Parse_Expression_List --
   ---------------------------
   function Parse_Expression_List (Ctx : in out Parser_Context; Closing : Token_Kind) return Expression_List is
      Head, Last, New_Node : Expression_List := null;
   begin
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Closing then
         return null;
      end if;

      loop
         declare
            Expr     : constant Expression_Access := Parse_Required_Expression (Ctx, "in an argument list");
            Is_Range : Boolean := False;
            Expr_End : Expression_Access := null;
         begin
            if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon then
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               Is_Range := True;
               Expr_End := Parse_Required_Expression (Ctx, "after ':' in a range");
            end if;

            New_Node := new Expression_List_Node'(Expr     => Expr,
                                             Is_Range => Is_Range,
                                             Expr_End => Expr_End,
                                             Next     => null);
            if Head = null then
               Head := New_Node;
            else
               Last.Next := New_Node;
            end if;
            Last := New_Node;
         end;

         if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma then
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
         else
            exit;
         end if;
      end loop;

      return Head;
   end Parse_Expression_List;

   -----------------
   -- Parse_Block --
   -----------------
   --  Parses a sequence of statements until a specific terminating token is reached.
   function Parse_Block (Ctx : in out Parser_Context; End_Tok : Token_Kind) return Statement_Access is
      First, Current, New_Stmt : Statement_Access := null;
   begin
      loop
         --  Skip separators.
         while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Newline or else 
               Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon loop
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
         end loop;

         --  Check if we've reached the end of the block or EOF.
         if Peek_Next_Token (Ctx.Lex_Ctx).Kind = End_Tok then
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
            exit;
         elsif Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_EOF then
            raise Incomplete_Statement;
         end if;

         New_Stmt := Parse_Statement (Ctx);
         if New_Stmt = null then exit; end if;

         if First = null then
            First := New_Stmt;
            Current := New_Stmt;
         else
            Current.Next := New_Stmt;
            Current := New_Stmt;
         end if;
      end loop;
      return First;
   end Parse_Block;

   -------------------
   -- Parse_Primary --
   -------------------
   --  Parses the smallest complete unit of an expression: a literal, a
   --  parenthesised sub-expression, a variable reference, or a function call.
   --
   --  Token_NEXT and Token_IF are lexed as keywords but can also appear as
   --  function calls (e.g. NEXT("X") or IF(cond, t, f)).  They are therefore
   --  handled identically to Token_Identifier here: if followed by '(' or '{'
   --  they become an Expr_Function_Call node; otherwise an Expr_Variable node.
   function Parse_Primary (Ctx : in out Parser_Context) return Expression_Access is
      Guard : Depth_Guard;
      pragma Unreferenced (Guard);
      Tok : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
      Node : Expression_Access;
   begin
      case Tok.Kind is
         when Token_Minus | Token_NOT =>
            declare
               Op_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               Node := new Expression (Expr_Unary_Op);
               Node.UOp := (if Op_Tok.Kind = Token_NOT then Op_Not else Op_Neg);
               Node.Operand := Parse_Primary (Ctx);
               return Node;
            end;
         when others =>
            --  Not the start of an operand: leave the token where it is for
            --  the caller.  Consuming it first (and then returning null) made
            --  a stray token vanish without trace -- "PRINT 1 RUN" discarded
            --  the RUN and looked like a complete statement (ADR-080).  These
            --  are exactly the kinds the case below builds a node for.
            if Tok.Kind not in Token_Numeric_Literal | Token_String_Literal
                 | Token_Identifier | Token_Quoted_Identifier | Token_NEXT
                 | Token_IF | Token_Left_Paren | Token_Dot | Token_Infinity
                 | Token_NaN
            then
               return null;
            end if;
            declare
               --  The Long variant: an expression operand may be a string
               --  literal longer than Max_Token_Len (F40).
               Actual_Tok : constant Token := Get_Next_Token_Long (Ctx.Lex_Ctx);
            begin
               case Actual_Tok.Kind is
                  when Token_Numeric_Literal =>
                     Node := new Expression (Expr_Numeric_Literal);
                     declare
                        S       : constant String := Actual_Tok.Text (1 .. Actual_Tok.Length);
                        Has_Dot : Boolean := False;
                     begin
                        for Ch of S loop
                           --  An exponent makes it a float too: 1e10 * 1e10
                           --  must promote, not overflow int64 (F48).
                           if Ch in '.' | 'e' | 'E' then Has_Dot := True; exit; end if;
                        end loop;
                        Node.Value := Real'Value (S);
                        if not Has_Dot then
                           begin
                              Node.Int_Value  := Int'Value (S);
                              Node.Is_Integer := True;
                           exception
                              when Constraint_Error => null;  --  Exceeds Int'Last; stay Real.
                           end;
                        end if;
                     end;
                     return Node;

                  when Token_String_Literal =>
                     Node := new Expression (Expr_String_Literal);
                     Node.Str_Value := To_Unbounded_String (Full_Text (Actual_Tok));
                     return Node;

                  when Token_Identifier | Token_Quoted_Identifier | Token_NEXT | Token_IF =>
                     if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren or else
                        Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Brace then
                        declare
                           LP : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Closing : constant Token_Kind := (if LP.Kind = Token_Left_Paren then Token_Right_Paren else Token_Right_Brace);
                        begin
                           if Has_Array (To_Upper (Identifier_Text (Actual_Tok))) then
                              Node := new Expression (Expr_Array_Access);
                              Node.Arr_Len := Actual_Tok.Length;
                              Node.Arr_Name (1 .. Actual_Tok.Length) := Identifier_Text (Actual_Tok);
                              Node.Arr_Idx := Parse_Expression_List (Ctx, Closing);
                           else
                              Node := new Expression (Expr_Function_Call);
                              Node.Func_Len := Actual_Tok.Length;
                              Node.Func_Name (1 .. Actual_Tok.Length) := Identifier_Text (Actual_Tok);
                              Node.Arguments := Parse_Expression_List (Ctx, Closing);
                           end if;

                           declare
                              Next_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           begin
                              if Next_Tok.Kind /= Closing then
                                 raise Script_Error with "Expected closing '" &
                                    (if Closing = Token_Right_Paren then ")" else "]") &
                                    "' after arguments of """ &
                                    Identifier_Text (Actual_Tok) & """ at line"
                                    & Next_Tok.Line'Image;
                              end if;
                           end;
                        end;
                        return Node;
                     else
                        Node := new Expression (Expr_Variable);
                        Node.Var_Len := Actual_Tok.Length;
                        Node.Var_Name (1 .. Actual_Tok.Length) := Identifier_Text (Actual_Tok);
                        return Node;
                     end if;

                  when Token_Left_Paren =>
                     Node := Parse_Required_Expression (Ctx, "after '('");
                     declare
                        Closer : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     begin
                        if Closer.Kind /= Token_Right_Paren then
                           raise Script_Error with
                              "Expected ')' to close parenthesised expression at line"
                              & Closer.Line'Image;
                        end if;
                     end;
                     return Node;

                  when Token_Dot =>
                     return new Expression (Expr_Missing);

                  when Token_Infinity =>
                     Node := new Expression (Expr_Numeric_Literal);
                     Node.Value      := Pos_Inf;
                     Node.Is_Integer := False;
                     return Node;

                  when Token_NaN =>
                     Node := new Expression (Expr_Numeric_Literal);
                     Node.Value      := NaN_Val;
                     Node.Is_Integer := False;
                     return Node;

                  when others =>
                     return null;
               end case;
            end;
      end case;
   end Parse_Primary;

   --------------------
   -- Get_Precedence --
   --------------------
   function Get_Precedence (Kind : Token_Kind) return Integer is
   begin
      case Kind is
         when Token_OR | Token_XOR => return 5;
         when Token_AND => return 6;
         when Token_Equal | Token_Not_Equal | Token_Less | Token_Less_Equal | Token_Greater | Token_Greater_Equal => return 10;
         when Token_Plus | Token_Minus => return 20;
         when Token_Star | Token_Slash => return 30;
         when Token_Caret => return 40;
         when others => return 0;
      end case;
   end Get_Precedence;

   -------------------
   -- To_Binary_Op --
   -------------------
   function To_Binary_Op (Kind : Token_Kind) return Binary_Op is
   begin
      case Kind is
         when Token_Plus => return Op_Add;
         when Token_Minus => return Op_Sub;
         when Token_Star => return Op_Mul;
         when Token_Slash => return Op_Div;
         when Token_Caret => return Op_Pow;
         when Token_Equal => return Op_Eq;
         when Token_Not_Equal => return Op_Ne;
         when Token_Less => return Op_Lt;
         when Token_Less_Equal => return Op_Le;
         when Token_Greater => return Op_Gt;
         when Token_Greater_Equal => return Op_Ge;
         when Token_AND => return Op_And;
         when Token_OR => return Op_Or;
         when Token_XOR => return Op_Xor;
         when others => raise Program_Error;
      end case;
   end To_Binary_Op;

   ------------------------
   -- Parse_Expression_1 --
   ------------------------
   --  Precedence-climbing (Pratt) binary-operator parser.
   --  Starts by parsing a primary, then repeatedly peeks at the next token:
   --    * If its precedence is below Min_Precedence, stop.
   --    * Otherwise consume the operator and recurse with (prec + 1) as the
   --      new minimum, which makes all built-in operators left-associative
   --      (a right-associative operator would recurse with the same prec).
   function Parse_Expression_1 (Ctx : in out Parser_Context; Min_Precedence : Integer) return Expression_Access is
      Left : Expression_Access := Parse_Primary (Ctx);
   begin
      if Left = null then return null; end if;

      loop
         declare
            Tok : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
            Prec : constant Integer := Get_Precedence (Tok.Kind);
         begin
            if Prec < Min_Precedence then
               exit;
            end if;
            
            declare
               Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               Right : constant Expression_Access := Parse_Expression_1 (Ctx, Prec + 1);
               New_Node : Expression_Access;
            begin
               if Right = null then
                  raise Script_Error with
                     "Expected expression after operator at line" & Tok.Line'Image;
               end if;
               New_Node := new Expression (Expr_Binary_Op);
               New_Node.Left := Left;
               New_Node.Right := Right;
               New_Node.Op := To_Binary_Op (Tok.Kind);
               Left := New_Node;
            end;
         end;
      end loop;
      return Left;
   end Parse_Expression_1;

   ----------------------
   -- Parse_Expression --
   ----------------------
   function Parse_Expression (Ctx : in out Parser_Context) return Expression_Access is
   begin
      return Parse_Expression_1 (Ctx, 1);
   end Parse_Expression;

   -------------------------------
   -- Parse_Required_Expression --
   -------------------------------
   function Parse_Required_Expression
     (Ctx : in out Parser_Context; Where : String) return Expression_Access
   is
      --  Captured before parsing: a failed Parse_Expression may have moved
      --  the lexer on, and the error belongs where the expression should
      --  have started.
      Start_Line : constant Positive := Peek_Next_Token (Ctx.Lex_Ctx).Line;
      E : constant Expression_Access := Parse_Expression (Ctx);
   begin
      if E = null then
         raise Script_Error with
            "Expected expression " & Where & " at line" & Start_Line'Image;
      end if;
      return E;
   end Parse_Required_Expression;

   -------------------------
   -- Parse_Variable_List --
   -------------------------
   --  Parses a whitespace- or comma-separated list of variable names, with
   --  optional range syntax.  A range is written as either A-Z or A:Z and
   --  expands at execution time to all columns between the two named columns
   --  in their current table order.  Each entry is stored as a Variable_Range
   --  node; Is_Range is True only for the two-name form.
   function Parse_Variable_List (Ctx : in out Parser_Context) return Variable_List is
      First : Variable_List := null;
      Last  : Variable_List := null;
      Tok   : Token;
   begin
      loop
         Tok := Peek_Next_Token (Ctx.Lex_Ctx);
         exit when not Is_Identifier_Token (Tok);

         Tok := Get_Next_Token (Ctx.Lex_Ctx);
         declare
            Node : constant Variable_List := new Variable_List_Node;
         begin
            Node.Var.Start_Name (1 .. Tok.Length) := Identifier_Text (Tok);
            Node.Var.Start_Len := Tok.Length;

            declare
               P : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
            begin
               if P.Kind = Token_Minus or else P.Kind = Token_Colon then
                  declare
                     Sep     : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     End_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if not Is_Identifier_Token (End_Tok) then
                        raise Script_Error with
                           "Expected identifier after '" & Sep.Kind'Image
                           & "' in range at line" & End_Tok.Line'Image;
                     else
                        Node.Var.Is_Range       := True;
                        Node.Var.Is_Colon_Range := (Sep.Kind = Token_Colon);
                        Node.Var.End_Name (1 .. End_Tok.Length) := Identifier_Text (End_Tok);
                        Node.Var.End_Len := End_Tok.Length;
                     end if;
                  end;
               end if;
            end;
            
            if First = null then
               First := Node;
            else
               Last.Next := Node;
            end if;
            Last := Node;
         end;
         
         --  The comma between list items is optional, and it can also be the
         --  separator between two OPTIONS when the list is the value of one
         --  ("USE f (KEEP=A, HEADER=YES)"), so what follows a mid-line comma
         --  must not be restricted to names.  The one thing that is never
         --  valid there is a "/": a statement-level list followed by a slash
         --  option ("DISPLAY ID, /FIRST=2") has no comma role, and consuming
         --  the comma here is what used to let it through (ADR-080, D1).  A
         --  comma that ends a line is a continuation and may be followed by
         --  anything.
         if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma then
            declare
               Comma : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Slash then
                  Reject_Mid_Line_Comma (Comma);
               end if;
            end;
         end if;
      end loop;
      return First;
   end Parse_Variable_List;

   -----------------------
   -- Parse_Rename_List --
   -----------------------
   ---------------------------------------------------------------------------
   --  Parse_Types_Value  (ADR-084)
   --
   --  Parses either /TYPES= surface syntax into ONE canonical string of the
   --  form "NAME,NAME$,NAME%".  The suffix form *is* the canonical form, so
   --  only the keyword form needs rewriting -- which is why supporting two
   --  syntaxes costs one branch here and nothing at all downstream: the AST,
   --  the interpreter and sdata-core never learn there were two spellings.
   --
   --    suffix  :  /TYPES="AMOUNT,CODE$,QTY%"       (primary; already canonical)
   --    keyword :  /TYPES=(AMOUNT=NUM CODE=CHAR)    (alias; rewritten here)
   --
   --  First_Tok is the value token the caller has ALREADY consumed -- both
   --  option dispatchers read it before branching on the option name, so this
   --  takes it rather than re-reading.  A '(' there selects the keyword form.
   --
   --  Over-length is an ERROR, never a silent Natural'Min truncation: unlike
   --  DLM=/CHARSET=/SHEET=, whose values are bounded by nature, this list
   --  scales with column count, and a silently dropped declaration would
   --  leave that column on inference -- exactly what /TYPES= exists to
   --  prevent.
   ---------------------------------------------------------------------------
   function Parse_Types_Value
     (Ctx : in out Parser_Context; First_Tok : Token) return String
   is
      Buf : String (1 .. Max_Types_Spec_Len) := (others => ' ');
      Len : Natural := 0;

      procedure Append_Entry (S : String) is
         Need : constant Natural := S'Length + (if Len > 0 then 1 else 0);
      begin
         if Len + Need > Max_Types_Spec_Len then
            raise Script_Error with
               "/TYPES= specification exceeds" & Max_Types_Spec_Len'Image &
               " characters; split the USE or declare fewer columns";
         end if;
         if Len > 0 then
            Len := Len + 1;
            Buf (Len) := ',';
         end if;
         Buf (Len + 1 .. Len + S'Length) := S;
         Len := Len + S'Length;
      end Append_Entry;

   begin
      if First_Tok.Kind /= Token_Left_Paren then
         --  Suffix form: the token text is already canonical.
         if First_Tok.Length > Max_Types_Spec_Len then
            raise Script_Error with
               "/TYPES= specification exceeds" & Max_Types_Spec_Len'Image &
               " characters; split the USE or declare fewer columns";
         end if;
         return First_Tok.Text (1 .. First_Tok.Length);
      end if;

      --  Keyword form.  '(' is already consumed; read name=KEYWORD entries
      --  until ')'.  A comma between entries is tolerated but not required,
      --  matching Parse_Rename_List's own behavior inside its parens.
      loop
         declare
            Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
         begin
            exit when Tok.Kind = Token_Right_Paren;
            if not Is_Identifier_Token (Tok) then
               raise Script_Error with
                  "Expected a column name in /TYPES=( ... ) at line"
                  & Tok.Line'Image;
            end if;
            declare
               Nm : constant String := Identifier_Text (Tok);
               Eq : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               if Eq.Kind /= Token_Equal then
                  raise Script_Error with
                     "Expected '=' after """ & Nm &
                     """ in /TYPES=( ... ) at line" & Eq.Line'Image;
               end if;
               declare
                  KW_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  KW     : constant String :=
                     To_Upper (KW_Tok.Text (1 .. KW_Tok.Length));
               begin
                  if KW = "CHAR" or else KW = "CHARACTER" then
                     Append_Entry (Nm & "$");
                  elsif KW = "INT" or else KW = "INTEGER" then
                     Append_Entry (Nm & "%");
                  elsif KW = "NUM" or else KW = "NUMERIC"
                     or else KW = "FLOAT"
                  then
                     Append_Entry (Nm);
                  else
                     raise Script_Error with
                        "Unknown type """ & KW & """ in /TYPES=; expected " &
                        "CHAR, INT or NUM, at line" & KW_Tok.Line'Image;
                  end if;
               end;
            end;
         end;
         if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma then
            declare
               Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               pragma Unreferenced (Discard);
            begin null; end;
         end if;
      end loop;
      return Buf (1 .. Len);
   end Parse_Types_Value;

   function Parse_Rename_List (Ctx : in out Parser_Context) return Rename_List is
      First : Rename_List := null;
      Last  : Rename_List := null;
      Tok   : Token;
   begin
      loop
         Tok := Get_Next_Token (Ctx.Lex_Ctx);
         exit when not Is_Identifier_Token (Tok);

         declare
            Pair : constant Rename_List := new Rename_Pair_Node;
         begin
            Pair.Old_Len := Tok.Length;
            Pair.Old_Name (1 .. Tok.Length) := Identifier_Text (Tok);

            declare
               Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               if Eq_Tok.Kind /= Token_Equal then
                  raise Script_Error with
                     "Expected '=' in RENAME list at line" & Eq_Tok.Line'Image;
               end if;
            end;

            Tok := Get_Next_Token (Ctx.Lex_Ctx);
            if not Is_Identifier_Token (Tok) then
               raise Script_Error with
                  "Expected identifier after '=' in RENAME list at line" & Tok.Line'Image;
            end if;
            
            Pair.New_Len := Tok.Length;
            Pair.New_Name (1 .. Tok.Length) := Identifier_Text (Tok);
            
            if First = null then First := Pair; else Last.Next := Pair; end if;
            Last := Pair;
         end;

         if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma then
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
         else
            exit;
         end if;
      end loop;
      return First;
   end Parse_Rename_List;

   ------------------------
   -- Parse_Spec_Options --
   ------------------------
   --  Parses a parenthesised per-dataset/per-target option block of the form:
   --    "(" option { "," option } ")"
   --
   --  Supported options:
   --    KEEP   = name_list
   --    DROP   = name_list
   --    RENAME = ( old=new { "," old=new } )
   --    IN     = identifier        (USE only; error if Allow_IN is False)
   --    IF     = expression        (USE and SAVE; error if Allow_IF is False)
   --    HEADER = YES|NO
   --    FMT    = CSV|ODF|ODS|OOXML|XLSX|C5|C45  (C5/C45: USE only)
   --    CHARSET = string           (may be multi-token: e.g. UTF-16 LE)
   --    DLM    = string
   --    SHEET  = string
   --    NSCAN  = integer           (USE only; error if Allow_USE_Only is False)
   --    SKIP   = integer           (USE only; error if Allow_USE_Only is False)
   --    MAXROWS = integer          (USE only; error if Allow_USE_Only is False)
   --    MISSING = string           (USE and SAVE, like DLM/CHARSET/SHEET; ADR-083.
   --                                USE: comma-separated token list, split
   --                                downstream. SAVE: verbatim write token.)
   --
   --  On entry: peeked token is Token_Left_Paren (not yet consumed).
   --  On exit:  Token_Right_Paren has been consumed.
   procedure Parse_Spec_Options
     (Ctx            : in out Parser_Context;
      Opts           : in out Spec_Options;
      Allow_IN       : Boolean;
      Allow_IF       : Boolean;
      Allow_USE_Only : Boolean)
   is
      Tok : Token;
   begin
      --  Consume the opening paren.
      declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;

      loop
         --  Skip commas between options.
         while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma loop
            declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
         end loop;

         Tok := Peek_Next_Token (Ctx.Lex_Ctx);

         case Tok.Kind is

            when Token_Right_Paren =>
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               exit;

            when Token_KEEP =>
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after KEEP in spec option at line" & Eq_Tok.Line'Image;
                  end if;
               end;
               Opts.Keep_Vars := Parse_Variable_List (Ctx);

            when Token_DROP =>
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after DROP in spec option at line" & Eq_Tok.Line'Image;
                  end if;
               end;
               Opts.Drop_Vars := Parse_Variable_List (Ctx);

            when Token_RENAME =>
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after RENAME in spec option at line" & Eq_Tok.Line'Image;
                  end if;
               end;
               declare
                  LP_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if LP_Tok.Kind /= Token_Left_Paren then
                     raise Script_Error with
                        "Expected '(' after RENAME= in spec option at line" & LP_Tok.Line'Image;
                  end if;
               end;
               Opts.Rename_Pairs := Parse_Rename_List (Ctx);
               declare
                  RP_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if RP_Tok.Kind /= Token_Right_Paren then
                     raise Script_Error with
                        "Expected ')' after RENAME pairs in spec option at line"
                        & RP_Tok.Line'Image;
                  end if;
               end;

            when Token_IN =>
               declare
                  IN_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if not Allow_IN then
                     raise Script_Error with
                        "IN= not allowed in SAVE spec options at line" & IN_Tok.Line'Image;
                  end if;
               end;
               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after IN in spec option at line" & Eq_Tok.Line'Image;
                  end if;
               end;
               declare
                  Id : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if not Is_Identifier_Token (Id) then
                     raise Script_Error with
                        "Expected identifier after IN= in spec option at line" & Id.Line'Image;
                  end if;
                  Opts.IN_Name_Len := Id.Length;
                  Opts.IN_Name (1 .. Id.Length) := Identifier_Text (Id);
               end;

            when Token_IF =>
               declare
                  IF_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if not Allow_IF then
                     raise Script_Error with
                        "IF= not allowed in USE spec options at line" & IF_Tok.Line'Image;
                  end if;
               end;
               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after IF in spec option at line" & Eq_Tok.Line'Image;
                  end if;
               end;
               Opts.IF_Expr := Parse_Required_Expression (Ctx, "after IF=");

            when Token_HEADER =>
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after HEADER in spec option at line" & Eq_Tok.Line'Image;
                  end if;
               end;
               declare
                  Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  Val_Str : constant String :=
                     To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
               begin
                  Opts.Header_Specified := True;
                  if Val_Str = "YES" then
                     Opts.Header_Val := True;
                  elsif Val_Str = "NO" then
                     Opts.Header_Val := False;
                  else
                     raise Script_Error with
                        "Invalid HEADER value " & Val_Str
                        & " (expected YES or NO) at line" & Val_Tok.Line'Image;
                  end if;
               end;

            when Token_Identifier | Token_Quoted_Identifier =>
               --  Generic keyword=value options: FMT, HEADER, CHARSET, DLM,
               --  NSCAN, SKIP, MAXROWS, SHEET.
               declare
                  Key_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  Key_Up  : constant String :=
                     To_Upper (Key_Tok.Text (1 .. Key_Tok.Length));
               begin
                  declare
                     Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if Eq_Tok.Kind /= Token_Equal then
                        raise Script_Error with
                           "Expected '=' after " & Key_Up & " in spec option at line"
                           & Eq_Tok.Line'Image;
                     end if;
                  end;

                  if Key_Up = "FMT" then
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        Val_Str : constant String :=
                           To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
                     begin
                        Opts.Format_Specified := True;
                        if Val_Str = "CSV" then
                           Opts.Fmt_Override := SData_Core.Config.CSV;
                        elsif Val_Str = "ODF" or else Val_Str = "ODS" then
                           Opts.Fmt_Override := SData_Core.Config.ODF;
                        elsif Is_OOXML_Name (Val_Str) then
                           Opts.Fmt_Override := SData_Core.Config.OOXML;
                        elsif Val_Str = "C5" or else Val_Str = "C45" then
                           --  C4.5/C5.0 is read-only (ADR-085).
                           if not Allow_USE_Only then
                              raise Script_Error with
                                 "C5 format is read-only (USE only) at line"
                                 & Val_Tok.Line'Image;
                           end if;
                           Opts.Fmt_Override := SData_Core.Config.C5;
                        else
                           raise Script_Error with
                              "Unknown format """ & Val_Str &
                              """ in spec option FMT= at line" & Val_Tok.Line'Image;
                        end if;
                     end;

                  elsif Key_Up = "CHARSET" then
                     --  Consume multi-token charset names (e.g. UTF-16 LE).
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        Name : constant String := Join_Charset_Tokens (Ctx, Val_Tok);
                        Len  : constant Natural := Natural'Min (Name'Length, Max_Charset_Len);
                     begin
                        Opts.Charset_Val (1 .. Len) := Name (Name'First .. Name'First + Len - 1);
                        Opts.Charset_Len := Len;
                     end;

                  elsif Key_Up = "DLM" then
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        VLen    : constant Natural :=
                           Natural'Min (Val_Tok.Length, Max_Delimiter_Len);
                     begin
                        Require_Dlm (Val_Tok);
                        Opts.DLM_Val (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                        Opts.DLM_Len := VLen;
                     end;

                  elsif Key_Up = "SHEET" then
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        VLen    : constant Natural :=
                           Natural'Min (Val_Tok.Length, Max_Sheet_Name_Len);
                     begin
                        Opts.Sheet_Name (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                        Opts.Sheet_Name_Len := VLen;
                     end;

                  elsif Key_Up = "NSCAN"
                     or else Key_Up = "SKIP"
                     or else Key_Up = "MAXROWS"
                  then
                     if not Allow_USE_Only then
                        raise Script_Error with
                           Key_Up & "= not allowed in SAVE spec options at line"
                           & Key_Tok.Line'Image;
                     end if;
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        N       : constant Natural :=
                           Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                     begin
                        if Key_Up = "NSCAN" then
                           Opts.NSCAN_Val := N;
                           Opts.NSCAN_Specified := True;
                        elsif Key_Up = "SKIP" then
                           Opts.Skip_Val := N;
                           Opts.Skip_Specified := True;
                        else
                           Opts.Maxrows_Val := N;
                           Opts.Maxrows_Specified := True;
                        end if;
                     end;

                  elsif Key_Up = "TYPES" then
                     --  ADR-084: USE only, same gate as NSCAN/SKIP/MAXROWS --
                     --  declaring a column's type is meaningless for an
                     --  output target, whose types come from the table.
                     if not Allow_USE_Only then
                        raise Script_Error with
                           "TYPES= not allowed in SAVE spec options at line"
                           & Key_Tok.Line'Image;
                     end if;
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        Canon   : constant String :=
                           Parse_Types_Value (Ctx, Val_Tok);
                     begin
                        Opts.Types_Val (1 .. Canon'Length) := Canon;
                        Opts.Types_Len := Canon'Length;
                     end;

                  elsif Key_Up = "PREFIX" then
                     --  ADR-088: USE only, like TYPES= -- an output target's
                     --  column names come from the table.
                     if not Allow_USE_Only then
                        raise Script_Error with
                           "PREFIX= not allowed in SAVE spec options at line"
                           & Key_Tok.Line'Image;
                     end if;
                     declare
                        P : constant String :=
                           Require_Prefix (Get_Next_Token (Ctx.Lex_Ctx),
                                           Slash => False);
                     begin
                        Opts.Prefix_Val (1 .. P'Length) := P;
                        Opts.Prefix_Len := P'Length;
                     end;

                  elsif Key_Up = "MISSING" then
                     --  ADR-083: legal as a per-dataset/per-target paren
                     --  option for BOTH USE and SAVE, same as DLM/CHARSET/
                     --  SHEET above and unlike NSCAN/SKIP/MAXROWS (which are
                     --  gated to USE only).  For USE this means a
                     --  multi-dataset merge can give each input its own
                     --  MISSING= token list, exactly like each input can
                     --  already have its own NSCAN=/SKIP=/MAXROWS= -- the
                     --  statement-level slash form (Apply_Legacy_Slash_Option,
                     --  below) remains available too, as the same
                     --  single-dataset/single-target convenience it already
                     --  is for every other option in this list.  For USE the
                     --  value is a comma-separated token list, split
                     --  downstream in sdata-core; for SAVE it is used
                     --  verbatim (never split) as the write token.
                     declare
                        Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        VLen    : constant Natural :=
                           Natural'Min (Val_Tok.Length, Max_Missing_Spec_Len);
                     begin
                        Opts.Missing_Val (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                        Opts.Missing_Len := VLen;
                     end;

                  elsif Key_Up = "DECIMALS" then
                     declare
                        Peek : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
                     begin
                        if Peek.Kind = Token_Minus then
                           raise Script_Error with
                              "/DECIMALS= requires a non-negative integer at line"
                              & Peek.Line'Image;
                        else
                           declare
                              Val_Tok : constant Token :=
                                 Get_Next_Token (Ctx.Lex_Ctx);
                           begin
                              Opts.Decimals_Val :=
                                 Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                              Opts.Decimals_Specified := True;
                           exception
                              when Constraint_Error =>
                                 raise Script_Error with
                                    "/DECIMALS= requires a non-negative integer at line"
                                    & Val_Tok.Line'Image;
                           end;
                        end if;
                     end;

                  else
                     raise Script_Error with
                        "Unknown spec option """ & Key_Up & """ at line" & Key_Tok.Line'Image;
                  end if;
               end;

            when Token_EOF | Token_Newline =>
               raise Script_Error with
                  "Unexpected end of input inside spec option list at line" & Tok.Line'Image;

            when others =>
               declare
                  Bad_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  raise Script_Error with
                     "Unexpected token """ &
                     Bad_Tok.Text (1 .. Bad_Tok.Length) &
                     """ in spec option list at line" & Bad_Tok.Line'Image;
               end;

         end case;
      end loop;
   end Parse_Spec_Options;

   ---------------------------------------------------------------------------
   --  Apply_Legacy_Slash_Option
   --
   --  Parses one /FLAG=VALUE legacy slash-option and applies it to Opts.
   --  On entry, the "/" and flag name token have already been consumed;
   --  Flag_Tok is the flag name token, Flag_Name is its uppercased text.
   --  This procedure peeks for "=", consumes it and the value, and applies
   --  the recognised option to Opts.
   --
   --  Recognised for both USE and SAVE:
   --    FMT  HEADER  CHARSET  DLM  SHEET  MISSING
   --  Recognised for USE only (Allow_USE_Only = True):
   --    NSCAN  SKIP  MAXROWS
   --
   --  Unknown flag names produce an error message.  The caller is responsible
   --  for guarding against multi-dataset / paren-block conflicts before calling
   --  this procedure; it only handles the option dispatch itself.
   ---------------------------------------------------------------------------
   procedure Apply_Legacy_Slash_Option
     (Ctx            : in out Parser_Context;
      Flag_Tok       : Token;
      Flag_Name      : String;
      Opts           : in out Spec_Options;
      Allow_USE_Only : Boolean;
      Context_Name   : String)
   is
      Peeked : Token;
   begin
      Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
      if Peeked.Kind = Token_Equal then
         declare
            Eq_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Val_Str : constant String :=
               To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
            pragma Unreferenced (Eq_Tok);
         begin
            if Flag_Name = "FMT" then
               Opts.Format_Specified := True;
               if Val_Str = "CSV" then
                  Opts.Fmt_Override := SData_Core.Config.CSV;
               elsif Val_Str = "ODF" or else Val_Str = "ODS" then
                  Opts.Fmt_Override := SData_Core.Config.ODF;
               elsif Is_OOXML_Name (Val_Str) then
                  Opts.Fmt_Override := SData_Core.Config.OOXML;
               elsif Val_Str = "C5" or else Val_Str = "C45" then
                  --  C4.5/C5.0 is read-only (ADR-085).
                  if not Allow_USE_Only then
                     raise Script_Error with
                        "C5 format is read-only (USE only) at line"
                        & Val_Tok.Line'Image;
                  end if;
                  Opts.Fmt_Override := SData_Core.Config.C5;
               else
                  raise Script_Error with
                     "/FMT= must be CSV, ODF, OOXML, or C5 (USE only) at line"
                     & Val_Tok.Line'Image;
               end if;

            elsif Flag_Name = "HEADER"
               or else Flag_Tok.Kind = Token_HEADER
            then
               Opts.Header_Specified := True;
               Opts.Header_Val := Require_Yes_No (Val_Tok, "HEADER");

            elsif Flag_Name = "CHARSET" then
               --  Multi-token charset (e.g. UTF-16 LE).
               declare
                  Name : constant String := Join_Charset_Tokens (Ctx, Val_Tok);
                  Len  : constant Natural := Natural'Min (Name'Length, Max_Charset_Len);
               begin
                  Opts.Charset_Val (1 .. Len) := Name (Name'First .. Name'First + Len - 1);
                  Opts.Charset_Len := Len;
               end;

            elsif Flag_Name = "DLM" then
               declare
                  VLen : constant Natural :=
                     Natural'Min (Val_Tok.Length, Max_Delimiter_Len);
               begin
                  Require_Dlm (Val_Tok);
                  Opts.DLM_Val (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Opts.DLM_Len := VLen;
               end;

            elsif Flag_Name = "DECIMALS" then
               if Val_Tok.Kind = Token_Minus then
                  raise Script_Error with
                     "/DECIMALS= requires a non-negative integer at line"
                     & Val_Tok.Line'Image;
               else
                  begin
                     Opts.Decimals_Val :=
                        Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                     Opts.Decimals_Specified := True;
                  exception
                     when Constraint_Error =>
                        raise Script_Error with
                           "/DECIMALS= requires a non-negative integer at line"
                           & Val_Tok.Line'Image;
                  end;
               end if;

            elsif Flag_Name = "SHEET" then
               declare
                  VLen : constant Natural :=
                     Natural'Min (Val_Tok.Length, Max_Sheet_Name_Len);
               begin
                  Opts.Sheet_Name (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Opts.Sheet_Name_Len := VLen;
               end;

            elsif Flag_Name = "NSCAN" then
               if Allow_USE_Only then
                  Opts.NSCAN_Val :=
                     Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                  Opts.NSCAN_Specified := True;
               else
                  raise Script_Error with
                     "NSCAN= not allowed in " & Context_Name &
                     " slash-options at line" & Flag_Tok.Line'Image;
               end if;

            elsif Flag_Name = "SKIP" then
               if Allow_USE_Only then
                  Opts.Skip_Val :=
                     Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                  Opts.Skip_Specified := True;
               else
                  raise Script_Error with
                     "SKIP= not allowed in " & Context_Name &
                     " slash-options at line" & Flag_Tok.Line'Image;
               end if;

            elsif Flag_Name = "MAXROWS" then
               if Allow_USE_Only then
                  Opts.Maxrows_Val :=
                     Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                  Opts.Maxrows_Specified := True;
               else
                  raise Script_Error with
                     "MAXROWS= not allowed in " & Context_Name &
                     " slash-options at line" & Flag_Tok.Line'Image;
               end if;

            elsif Flag_Name = "TYPES" then
               --  ADR-084: USE only, matching NSCAN/SKIP/MAXROWS above.
               if not Allow_USE_Only then
                  raise Script_Error with
                     "TYPES= not allowed in " & Context_Name &
                     " slash-options at line" & Flag_Tok.Line'Image;
               end if;
               declare
                  Canon : constant String := Parse_Types_Value (Ctx, Val_Tok);
               begin
                  Opts.Types_Val (1 .. Canon'Length) := Canon;
                  Opts.Types_Len := Canon'Length;
               end;

            elsif Flag_Name = "PREFIX" then
               --  ADR-088: USE only, matching TYPES= above.
               if not Allow_USE_Only then
                  raise Script_Error with
                     "PREFIX= not allowed in " & Context_Name &
                     " slash-options at line" & Flag_Tok.Line'Image;
               end if;
               declare
                  P : constant String := Require_Prefix (Val_Tok);
               begin
                  Opts.Prefix_Val (1 .. P'Length) := P;
                  Opts.Prefix_Len := P'Length;
               end;

            elsif Flag_Name = "MISSING" then
               --  ADR-083: legal here for both USE and SAVE (unlike
               --  NSCAN/SKIP/MAXROWS, which are USE-only) -- this is the
               --  statement-level slash form, used by USE always (MISSING=
               --  is statement-level only for USE -- see Parse_Spec_Options'
               --  rejection of it as a per-dataset paren option) and by
               --  SAVE for the legacy single-target path.  Case preserved
               --  (Val_Tok.Text, not the upper-cased Val_Str) -- a MISSING
               --  token is matched against real data values, which are
               --  themselves case-sensitive.
               declare
                  VLen : constant Natural :=
                     Natural'Min (Val_Tok.Length, Max_Missing_Spec_Len);
               begin
                  Opts.Missing_Val (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Opts.Missing_Len := VLen;
               end;

            else
               raise Script_Error with
                  "Unknown " & Context_Name & " option /" &
                  Flag_Name & "= at line" & Flag_Tok.Line'Image;
            end if;
         end;
      end if;
   end Apply_Legacy_Slash_Option;

   ------------------------------
   -- Apply_Statement_Defaults --
   ------------------------------
   --  A USE statement-level slash option is a default for every dataset in
   --  the statement: it fills each option the dataset's own "(...)" block
   --  (or its "[sheet]" suffix) left unset, and a per-dataset value wins
   --  (ADR-091, sdata#144).
   procedure Apply_Statement_Defaults
     (Defaults : Spec_Options;
      Opts     : in out Spec_Options)
   is
   begin
      if Defaults.Format_Specified and then not Opts.Format_Specified then
         Opts.Format_Specified := True;
         Opts.Fmt_Override     := Defaults.Fmt_Override;
      end if;
      if Defaults.Header_Specified and then not Opts.Header_Specified then
         Opts.Header_Specified := True;
         Opts.Header_Val       := Defaults.Header_Val;
      end if;
      if Defaults.Charset_Len > 0 and then Opts.Charset_Len = 0 then
         Opts.Charset_Val := Defaults.Charset_Val;
         Opts.Charset_Len := Defaults.Charset_Len;
      end if;
      if Defaults.DLM_Len > 0 and then Opts.DLM_Len = 0 then
         Opts.DLM_Val := Defaults.DLM_Val;
         Opts.DLM_Len := Defaults.DLM_Len;
      end if;
      if Defaults.Sheet_Name_Len > 0 and then Opts.Sheet_Name_Len = 0 then
         Opts.Sheet_Name     := Defaults.Sheet_Name;
         Opts.Sheet_Name_Len := Defaults.Sheet_Name_Len;
      end if;
      if Defaults.NSCAN_Specified and then not Opts.NSCAN_Specified then
         Opts.NSCAN_Specified := True;
         Opts.NSCAN_Val       := Defaults.NSCAN_Val;
      end if;
      if Defaults.Skip_Specified and then not Opts.Skip_Specified then
         Opts.Skip_Specified := True;
         Opts.Skip_Val       := Defaults.Skip_Val;
      end if;
      if Defaults.Maxrows_Specified and then not Opts.Maxrows_Specified then
         Opts.Maxrows_Specified := True;
         Opts.Maxrows_Val       := Defaults.Maxrows_Val;
      end if;
      if Defaults.Missing_Len > 0 and then Opts.Missing_Len = 0 then
         Opts.Missing_Val := Defaults.Missing_Val;
         Opts.Missing_Len := Defaults.Missing_Len;
      end if;
      if Defaults.Types_Len > 0 and then Opts.Types_Len = 0 then
         Opts.Types_Val := Defaults.Types_Val;
         Opts.Types_Len := Defaults.Types_Len;
      end if;
      if Defaults.Prefix_Len > 0 and then Opts.Prefix_Len = 0 then
         Opts.Prefix_Val := Defaults.Prefix_Val;
         Opts.Prefix_Len := Defaults.Prefix_Len;
      end if;
   end Apply_Statement_Defaults;

   --------------------
   -- Parse_USE_Stmt --
   --------------------
   --  Parses the body of a USE statement.  Accepts the new multi-dataset
   --  grammar:
   --
   --    USE dataset_spec { , dataset_spec }
   --        [ /BY=var_list ] [ /INTERLEAVE | /JOIN | /APPEND ]
   --        [ /FMT=... /HEADER=... /CHARSET=... /DLM=... /NSCAN=... /SKIP=...
   --          /MAXROWS=... ]    (legacy single-dataset slash-options only)
   --
   --    dataset_spec := filename [ AS alias ] [ ( per_dataset_options ) ]
   --                  | MOCK
   --
   --  On entry: the USE keyword has already been consumed.
   --  Stmt must be a freshly allocated Statement (Stmt_USE).
   --
   --  After this procedure, Stmt.Dataset_List is always populated (even for a
   --  single-dataset USE).  For single-dataset (Mode = MM_Single) the legacy
   --  fields (File_Path, File_Len, Is_Mock, Format_Specified, …) are also set
   --  so that the existing Execute_USE path continues to work unchanged.
   procedure Parse_USE_Stmt
     (Ctx  : in out Parser_Context;
      Stmt : Statement_Access)
   is
      --  -----------------------------------------------------------------------
      --  Local helper: parse one filename token into a Dataset_Spec.
      --  Handles MOCK keyword, unquoted→uppercase rule, and [sheet] syntax.
      --  On entry, the filename token has NOT been consumed yet.
      --  On exit, Spec.File_Path / Spec.File_Len / Spec.Is_Mock /
      --  Spec.Opts.Sheet_Name / Spec.Opts.Sheet_Name_Len are filled in.
      --  -----------------------------------------------------------------------
      procedure Parse_Filename_Into (Spec : Dataset_Spec_Access) is
         File_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
      begin
         --  This used to accept ANY token kind here, blindly copying its
         --  Text/Length as if it were filename text -- including a
         --  reserved-keyword token like Token_QUIT.  Harmless before
         --  ADR-072 made the continuation
         --  comma a real, persistent token (a bare trailing comma was
         --  simply discarded, so USE's dataset-list loop never called this
         --  a second time unless the user deliberately wrote a same-line
         --  "USE a, QUIT"); afterwards, an utterly ordinary trailing comma
         --  at the end of a USE line, followed by the next statement on
         --  the next line, silently swallowed that next statement as a
         --  bogus second dataset spec instead of raising anything.  Reject
         --  anything that isn't shaped like a filename, loudly, instead.
         --  Token_EOF is deliberately exempted: that's the legitimate
         --  "still awaiting a continuation line" case in the REPL (an
         --  incomplete comma-delimited list left dangling at end of
         --  input) -- raising here would propagate out of Parse_Program
         --  before Run_REPL ever gets to check Ended_With_Continuation,
         --  turning a graceful "..>" prompt into a hard error. Letting it
         --  through preserves the pre-existing (harmless-if-silent)
         --  empty-filename-spec behavior for that one case; every other
         --  wrong-shaped token still raises.
         if File_Tok.Kind /= Token_MOCK
           and then File_Tok.Kind /= Token_String_Literal
           and then File_Tok.Kind /= Token_Identifier
           and then File_Tok.Kind /= Token_EOF
         then
            raise Script_Error with
              "Expected a filename in USE at line" & File_Tok.Line'Image;
         end if;
         if File_Tok.Kind = Token_MOCK then
            Spec.Is_Mock  := True;
            Spec.File_Len := 0;
         else
            Spec.File_Len := File_Tok.Length;
            Spec.File_Path (1 .. File_Tok.Length) :=
               File_Tok.Text (1 .. File_Tok.Length);
            --  Unquoted filenames → uppercase (matches original rule).
            if File_Tok.Kind /= Token_String_Literal then
               for I in 1 .. Spec.File_Len loop
                  Spec.File_Path (I) := To_Upper (Spec.File_Path (I));
               end loop;
            end if;
            --  Sheet selection: "filename[sheetname]" bracket syntax.
            if Spec.File_Len > 2
               and then Spec.File_Path (Spec.File_Len) = ']'
            then
               declare
                  Open_Pos : Natural := 0;
               begin
                  for I in reverse 1 .. Spec.File_Len - 1 loop
                     if Spec.File_Path (I) = '[' then
                        Open_Pos := I;
                        exit;
                     end if;
                  end loop;
                  if Open_Pos > 0 then
                     declare
                        SLen : constant Natural :=
                           Natural'Min (Spec.File_Len - Open_Pos - 1,
                                        Max_Sheet_Name_Len);
                     begin
                        Spec.Opts.Sheet_Name (1 .. SLen) :=
                           Spec.File_Path (Open_Pos + 1 .. Open_Pos + SLen);
                        Spec.Opts.Sheet_Name_Len := SLen;
                        Spec.File_Len := Open_Pos - 1;
                     end;
                  end if;
               end;
            end if;
         end if;
      end Parse_Filename_Into;

      --  -----------------------------------------------------------------------
      --  State
      --  -----------------------------------------------------------------------
      Saw_BY         : Boolean := False;
      Saw_INTERLEAVE : Boolean := False;
      Saw_JOIN       : Boolean := False;
      Saw_APPEND     : Boolean := False;
      --  Statement-level slash options other than the merge modes: defaults
      --  for every dataset (Apply_Statement_Defaults).
      Defaults       : Spec_Options;
      Peeked         : Token;

   begin  -- Parse_USE_Stmt

      --  -----------------------------------------------------------------------
      --  Parse the dataset list.
      --  A USE with no path at all (bare "USE") is legal: File_Len stays 0.
      --  -----------------------------------------------------------------------
      Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
      if Peeked.Kind = Token_Newline
         or else Peeked.Kind = Token_EOF
      then
         --  Bare USE — no datasets.  Leave Dataset_List empty and Mode MM_Single.
         Stmt.Mode := MM_Single;
         Stmt.File_Len := 0;
         return;
      end if;

      if Peeked.Kind /= Token_Slash then
         --  We have at least one dataset spec to parse.
         loop
            declare
               Spec : constant Dataset_Spec_Access := new Dataset_Spec;
            begin
               Parse_Filename_Into (Spec);

               --  Optional AS alias.
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_AS then
                  declare
                     Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  AS
                     Alias_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     pragma Unreferenced (Discard);
                  begin
                     if not Is_Identifier_Token (Alias_Tok) then
                        raise Script_Error with
                           "Expected identifier after AS in USE at line"
                           & Alias_Tok.Line'Image;
                     else
                        Spec.Alias_Len := Alias_Tok.Length;
                        Spec.Alias (1 .. Alias_Tok.Length) :=
                           Identifier_Text (Alias_Tok);
                     end if;
                  end;
               end if;

               --  Optional per-dataset paren options block.
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren then
                  --  ADR-074/sdata#92: IF= is now allowed as a per-dataset
                  --  USE option (SAS WHERE=-style row filter, applied
                  --  before RENAME=/KEEP=/DROP= -- see
                  --  Execute_USE_Single/Execute_USE_Multi in
                  --  sdata-interpreter-execute_declarative.adb).
                  Parse_Spec_Options
                    (Ctx,
                     Spec.Opts,
                     Allow_IN       => True,
                     Allow_IF       => True,
                     Allow_USE_Only => True);
               end if;

               Stmt.Dataset_List.Append (Spec);
            end;

            --  Continue only if there is a comma (more datasets).
            Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
            exit when Peeked.Kind /= Token_Comma;
            declare
               Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  ,
               pragma Unreferenced (Discard);
            begin null; end;
         end loop;
      end if;

      --  -----------------------------------------------------------------------
      --  Reject slash-options with no datasets (e.g. "USE /BY=X").
      --  A bare USE (no datasets, no options) is allowed; slash-options
      --  require at least one dataset to operate on.
      --  -----------------------------------------------------------------------
      if Stmt.Dataset_List.Is_Empty
         and then Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Slash
      then
         raise Script_Error with
            "USE requires at least one dataset at line"
            & Peek_Next_Token (Ctx.Lex_Ctx).Line'Image;
      end if;

      --  -----------------------------------------------------------------------
      --  Parse whole-statement slash-options.
      --  -----------------------------------------------------------------------
      loop
         Skip_Continuation_Comma (Ctx);
         Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
         exit when Peeked.Kind /= Token_Slash;

         declare
            Discard  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  /
            Flag_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Flag_Name : constant String :=
               To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
            pragma Unreferenced (Discard);
         begin
            if Flag_Tok.Kind = Token_BY or else Flag_Name = "BY" then
               --  /BY=var_list
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Equal then
                  declare
                     Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     pragma Unreferenced (Eq);
                  begin
                     Stmt.By_Vars := Parse_Variable_List (Ctx);
                  end;
               else
                  raise Script_Error with
                     "Expected '=' after /BY in USE at line"
                     & Peek_Next_Token (Ctx.Lex_Ctx).Line'Image;
               end if;
               Saw_BY := True;

            elsif Flag_Tok.Kind = Token_INTERLEAVE or else Flag_Name = "INTERLEAVE" then
               Saw_INTERLEAVE := True;

            elsif Flag_Tok.Kind = Token_JOIN or else Flag_Name = "JOIN" then
               Saw_JOIN := True;

            elsif Flag_Tok.Kind = Token_APPEND or else Flag_Name = "APPEND" then
               Saw_APPEND := True;

            else
               --  Any other slash option is a default for every dataset;
               --  it is collected here and applied after the loop.
               Apply_Legacy_Slash_Option
                 (Ctx,
                  Flag_Tok,
                  Flag_Name,
                  Defaults,
                  Allow_USE_Only => True,
                  Context_Name   => "USE");
            end if;
         end;
      end loop;

      for Spec of Stmt.Dataset_List loop
         Apply_Statement_Defaults (Defaults, Spec.Opts);
      end loop;

      --  -----------------------------------------------------------------------
      --  Validate mode combinations.
      --  -----------------------------------------------------------------------
      if Saw_APPEND
         and then (Saw_BY or else Saw_INTERLEAVE or else Saw_JOIN)
      then
         raise Script_Error with
            "/APPEND cannot be combined with /BY, /INTERLEAVE, or /JOIN";
      elsif Saw_APPEND and then Natural (Stmt.Dataset_List.Length) < 2 then
         raise Script_Error with "/APPEND requires multiple datasets in USE";
      elsif Saw_INTERLEAVE and then Saw_JOIN then
         raise Script_Error with
            "/INTERLEAVE and /JOIN cannot both be specified in USE";
      elsif (Saw_INTERLEAVE or else Saw_JOIN) and then not Saw_BY then
         raise Script_Error with "/INTERLEAVE and /JOIN require /BY= in USE";
      elsif Natural (Stmt.Dataset_List.Length) = 1
            and then (Saw_INTERLEAVE or else Saw_JOIN)
      then
         raise Script_Error with
            "/INTERLEAVE and /JOIN require multiple datasets in USE";
      end if;

      --  -----------------------------------------------------------------------
      --  Determine Merge_Mode and populate Stmt fields.
      --  -----------------------------------------------------------------------
      if Natural (Stmt.Dataset_List.Length) <= 1 then
         --  Single-dataset (or zero-dataset bare USE): legacy path.
         Stmt.Mode := MM_Single;
         if not Stmt.Dataset_List.Is_Empty then
            declare
               Spec : constant Dataset_Spec_Access :=
                  Stmt.Dataset_List.First_Element;
            begin
               --  Copy filename fields.
               Stmt.File_Len := Spec.File_Len;
               Stmt.File_Path (1 .. Spec.File_Len) :=
                  Spec.File_Path (1 .. Spec.File_Len);
               Stmt.Is_Mock := Spec.Is_Mock;

               --  Copy format options from Spec.Opts to legacy Stmt fields.
               Stmt.Format_Specified := Spec.Opts.Format_Specified;
               Stmt.Fmt_Override     := Spec.Opts.Fmt_Override;
               Stmt.Header_Specified := Spec.Opts.Header_Specified;
               Stmt.Header_Val       := Spec.Opts.Header_Val;
               Stmt.NSCAN_Val        := Spec.Opts.NSCAN_Val;
               Stmt.Skip_Val         := Spec.Opts.Skip_Val;
               Stmt.Maxrows_Val      := Spec.Opts.Maxrows_Val;
               Stmt.Missing_Len      := Spec.Opts.Missing_Len;
               Stmt.Missing_Val (1 .. Spec.Opts.Missing_Len) :=
                  Spec.Opts.Missing_Val (1 .. Spec.Opts.Missing_Len);
               Stmt.Types_Len        := Spec.Opts.Types_Len;
               Stmt.Types_Val (1 .. Spec.Opts.Types_Len) :=
                  Spec.Opts.Types_Val (1 .. Spec.Opts.Types_Len);
               Stmt.Prefix_Len       := Spec.Opts.Prefix_Len;
               Stmt.Prefix_Val (1 .. Spec.Opts.Prefix_Len) :=
                  Spec.Opts.Prefix_Val (1 .. Spec.Opts.Prefix_Len);

               --  Sheet name.
               Stmt.Sheet_Name_Len := Spec.Opts.Sheet_Name_Len;
               Stmt.Sheet_Name (1 .. Spec.Opts.Sheet_Name_Len) :=
                  Spec.Opts.Sheet_Name (1 .. Spec.Opts.Sheet_Name_Len);

               --  Delimiter.
               Stmt.DLM_Len := Spec.Opts.DLM_Len;
               Stmt.DLM_Path (1 .. Spec.Opts.DLM_Len) :=
                  Spec.Opts.DLM_Val (1 .. Spec.Opts.DLM_Len);

               --  Charset → Output_CHARSET_Val (existing field used for USE).
               Stmt.Output_CHARSET_Len := Spec.Opts.Charset_Len;
               Stmt.Output_CHARSET_Val (1 .. Spec.Opts.Charset_Len) :=
                  Spec.Opts.Charset_Val (1 .. Spec.Opts.Charset_Len);
            end;
         end if;

      else
         --  Multi-dataset.
         if Saw_APPEND then
            Stmt.Mode := MM_Append;
         elsif Saw_INTERLEAVE then
            Stmt.Mode := MM_Interleave;
         elsif Saw_JOIN then
            Stmt.Mode := MM_Join;
         elsif Saw_BY then
            Stmt.Mode := MM_Match;
         else
            Stmt.Mode := MM_Positional;
         end if;
      end if;

   end Parse_USE_Stmt;

   ---------------------
   -- Parse_SAVE_Stmt --
   ---------------------
   --
   --  Parses the SAVE statement with multi-target grammar:
   --
   --    SAVE save_spec [, save_spec ...] [ /HEADER=... /CHARSET=... /DLM=... /FMT=... /SHEET=... ]
   --
   --  save_spec := filename[[sheet]] [AS alias] [ ( per_target_options ) ]
   --
   --  Legacy single-target form (no paren block) with slash-options is preserved.
   --  Empty SAVE (no filename) clears pending saves — preserved.
   --
   --  After parsing:
   --    - Stmt.Save_List has one entry per spec.
   --    - For single-target: legacy Stmt fields are also populated for backward compat.
   --
   procedure Parse_SAVE_Stmt
     (Ctx  : in out Parser_Context;
      Stmt : Statement_Access)
   is
      --  -----------------------------------------------------------------------
      --  Local helper: parse one filename token into a Save_Spec.
      --  Handles unquoted→uppercase rule, [sheet] bracket syntax.
      --  On entry, the filename token has NOT been consumed yet.
      --  On exit, Spec.File_Path / Spec.File_Len /
      --  Spec.Opts.Sheet_Name / Spec.Opts.Sheet_Name_Len are filled in.
      --  -----------------------------------------------------------------------
      procedure Parse_Filename_Into_Save (Spec : Save_Spec_Access) is
         File_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
      begin
         --  Same guard as Parse_Filename_Into (USE) -- see its comment for
         --  the full explanation, including why Token_EOF is deliberately
         --  exempted (the REPL's own graceful continuation-prompt case).
         --  SAVE has no MOCK case.
         if File_Tok.Kind /= Token_String_Literal
           and then File_Tok.Kind /= Token_Identifier
           and then File_Tok.Kind /= Token_EOF
         then
            raise Script_Error with
              "Expected a filename in SAVE at line" & File_Tok.Line'Image;
         end if;
         Spec.File_Len := File_Tok.Length;
         Spec.File_Path (1 .. File_Tok.Length) :=
            File_Tok.Text (1 .. File_Tok.Length);
         --  Unquoted filenames → uppercase (matches original rule).
         if File_Tok.Kind /= Token_String_Literal then
            for I in 1 .. Spec.File_Len loop
               Spec.File_Path (I) := To_Upper (Spec.File_Path (I));
            end loop;
         end if;
         --  Sheet selection: "filename[sheetname]" bracket syntax.
         if Spec.File_Len > 2
            and then Spec.File_Path (Spec.File_Len) = ']'
         then
            declare
               Open_Pos : Natural := 0;
            begin
               for I in reverse 1 .. Spec.File_Len - 1 loop
                  if Spec.File_Path (I) = '[' then
                     Open_Pos := I;
                     exit;
                  end if;
               end loop;
               if Open_Pos > 0 then
                  declare
                     SLen : constant Natural :=
                        Natural'Min (Spec.File_Len - Open_Pos - 1,
                                     Max_Sheet_Name_Len);
                  begin
                     Spec.Opts.Sheet_Name (1 .. SLen) :=
                        Spec.File_Path (Open_Pos + 1 .. Open_Pos + SLen);
                     Spec.Opts.Sheet_Name_Len := SLen;
                     Spec.File_Len := Open_Pos - 1;
                  end;
               end if;
            end;
         end if;
      end Parse_Filename_Into_Save;

      --  -----------------------------------------------------------------------
      --  State
      --  -----------------------------------------------------------------------
      --  True if the first (and only, for single-target) spec had an explicit
      --  "(" ... ")" per-target options block.  Used to decide whether legacy
      --  slash-options are permissible.
      First_Had_Paren_Block : Boolean := False;
      Peeked                : Token;

   begin  -- Parse_SAVE_Stmt

      --  -----------------------------------------------------------------------
      --  Parse the target list.
      --  A SAVE with no path (bare "SAVE") means clear pending saves.
      --  -----------------------------------------------------------------------
      Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
      if Peeked.Kind = Token_Newline
         or else Peeked.Kind = Token_EOF
      then
         --  Bare SAVE — clear pending saves.  Leave Save_List empty.
         Stmt.File_Len := 0;
         return;
      end if;

      if Peeked.Kind /= Token_Slash then
         --  We have at least one target spec to parse.
         loop
            declare
               Spec : constant Save_Spec_Access := new Save_Spec;
            begin
               Parse_Filename_Into_Save (Spec);

               --  Optional AS alias.
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_AS then
                  declare
                     Discard   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  AS
                     Alias_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     pragma Unreferenced (Discard);
                  begin
                     if not Is_Identifier_Token (Alias_Tok) then
                        raise Script_Error with
                           "Expected identifier after AS in SAVE at line"
                           & Alias_Tok.Line'Image;
                     else
                        Spec.Alias_Len := Alias_Tok.Length;
                        Spec.Alias (1 .. Alias_Tok.Length) :=
                           Identifier_Text (Alias_Tok);
                     end if;
                  end;
               end if;

               --  Optional per-target paren options block.
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren then
                  --  Track whether the very first spec had an explicit paren block.
                  if Stmt.Save_List.Is_Empty then
                     First_Had_Paren_Block := True;
                  end if;
                  Parse_Spec_Options
                    (Ctx,
                     Spec.Opts,
                     Allow_IN       => False,
                     Allow_IF       => True,
                     Allow_USE_Only => False);
               end if;

               Stmt.Save_List.Append (Spec);
            end;

            --  Continue only if there is a comma (more targets).
            Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
            exit when Peeked.Kind /= Token_Comma;
            declare
               Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  ,
               pragma Unreferenced (Discard);
            begin null; end;
         end loop;
      end if;

      --  -----------------------------------------------------------------------
      --  Parse whole-statement slash-options.
      --  These are only allowed when there is exactly one spec and it had no
      --  paren block (backward compatibility with legacy single-target SAVE).
      --  -----------------------------------------------------------------------
      loop
         Skip_Continuation_Comma (Ctx);
         Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
         exit when Peeked.Kind /= Token_Slash;

         declare
            Discard   : Token := Get_Next_Token (Ctx.Lex_Ctx);  --  /
            Flag_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Flag_Name : constant String :=
               To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
            pragma Unreferenced (Discard);
         begin
            --  Slash-options are legacy single-target only.
            declare
               N : constant Natural := Natural (Stmt.Save_List.Length);
            begin
               if N /= 1 or else First_Had_Paren_Block then
                  raise Script_Error with
                     "/" & Flag_Name &
                     " is only allowed with a single target and" &
                     " no per-target paren options at line" & Flag_Tok.Line'Image;
               else
                  Apply_Legacy_Slash_Option
                    (Ctx,
                     Flag_Tok,
                     Flag_Name,
                     Stmt.Save_List.First_Element.Opts,
                     Allow_USE_Only => False,
                     Context_Name   => "SAVE");
               end if;
            end;
         end;
      end loop;

      --  -----------------------------------------------------------------------
      --  Populate legacy Stmt fields for single-target (back-compat).
      --  Also populate legacy fields even for multi-target so downstream code
      --  that only reads Stmt.File_Path for single-target continues to work.
      --  -----------------------------------------------------------------------
      if not Stmt.Save_List.Is_Empty then
         if Natural (Stmt.Save_List.Length) = 1 then
            --  Single-target: copy Spec fields into legacy Stmt fields.
            declare
               Spec : constant Save_Spec_Access :=
                  Stmt.Save_List.First_Element;
            begin
               Stmt.File_Len := Spec.File_Len;
               Stmt.File_Path (1 .. Spec.File_Len) :=
                  Spec.File_Path (1 .. Spec.File_Len);

               Stmt.Format_Specified := Spec.Opts.Format_Specified;
               Stmt.Fmt_Override     := Spec.Opts.Fmt_Override;
               Stmt.Header_Specified := Spec.Opts.Header_Specified;
               Stmt.Header_Val       := Spec.Opts.Header_Val;

               Stmt.Sheet_Name_Len := Spec.Opts.Sheet_Name_Len;
               Stmt.Sheet_Name (1 .. Spec.Opts.Sheet_Name_Len) :=
                  Spec.Opts.Sheet_Name (1 .. Spec.Opts.Sheet_Name_Len);

               Stmt.DLM_Len := Spec.Opts.DLM_Len;
               Stmt.DLM_Path (1 .. Spec.Opts.DLM_Len) :=
                  Spec.Opts.DLM_Val (1 .. Spec.Opts.DLM_Len);

               Stmt.Decimals_Specified := Spec.Opts.Decimals_Specified;
               Stmt.Decimals_Val       := Spec.Opts.Decimals_Val;

               Stmt.Missing_Len := Spec.Opts.Missing_Len;
               Stmt.Missing_Val (1 .. Spec.Opts.Missing_Len) :=
                  Spec.Opts.Missing_Val (1 .. Spec.Opts.Missing_Len);

               Stmt.Output_CHARSET_Len := Spec.Opts.Charset_Len;
               Stmt.Output_CHARSET_Val (1 .. Spec.Opts.Charset_Len) :=
                  Spec.Opts.Charset_Val (1 .. Spec.Opts.Charset_Len);
            end;
         end if;
      end if;

   end Parse_SAVE_Stmt;

   ----------------------
   -- Parse_AGGREGATE  --
   ----------------------
   --  Parses "<outvar> = <fn>(<invar>) ..." into Stmt.Agg_List.  Catches the
   --  parse-time errors of the AGGREGATE catalog (design spec sec 5):
   --    #1 empty spec list, #2 unknown function, #3 missing argument,
   --    #9 duplicate outvar.  The remaining errors (#4..#8, #10) are checked
   --    later (interpreter / Execute_AGGREGATE).  Invar kind is resolved here
   --    against the live array registry (Has_Array), matching Parse_Primary.
   procedure Parse_AGGREGATE
     (Ctx  : in out Parser_Context;
      Stmt : Statement_Access)
   is
      --  #9 helper: has this (upper-cased) outvar already been parsed?
      function Already_Seen (Name : String) return Boolean is
         U : constant String := To_Upper (Name);
      begin
         for I in Stmt.Agg_List.First_Index .. Stmt.Agg_List.Last_Index loop
            declare
               S : constant Aggregate_Spec_Access := Stmt.Agg_List (I);
            begin
               if To_Upper (S.Outvar (1 .. S.Outvar_Len)) = U then
                  return True;
               end if;
            end;
         end loop;
         return False;
      end Already_Seen;
   begin
      loop
         Skip_Continuation_Comma (Ctx);
         exit when not Is_Identifier_Token (Peek_Next_Token (Ctx.Lex_Ctx));
         declare
            Out_Tok : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
            Outvar  : constant String := Identifier_Text (Out_Tok);
            Spec    : constant Aggregate_Spec_Access := new Aggregate_Spec;
            Eq_Tok  : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
         begin
            if Eq_Tok.Kind /= Token_Equal then
               raise Script_Error with
                 "AGGREGATE: expected '=' after outvar '" & Outvar & "'";
            end if;

            --  #9 duplicate outvar (within this command).
            if Already_Seen (Outvar) then
               raise Script_Error with
                 "AGGREGATE: duplicate outvar name '" & Outvar & "'";
            end if;

            Spec.Outvar_Len := Out_Tok.Length;
            Spec.Outvar (1 .. Out_Tok.Length) := Outvar;

            declare
               Fn_Tok : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
               Fn     : constant String := Identifier_Text (Fn_Tok);
            begin
               if not Is_Identifier_Token (Fn_Tok) then
                  raise Script_Error with
                    "AGGREGATE: expected a function name after '" &
                    Outvar & " ='";
               end if;
               --  #2 unknown function.
               if not Is_Aggregate (To_Upper (Fn)) then
                  raise Script_Error with
                    "AGGREGATE: '" & Fn &
                    "' is not a registered aggregate function";
               end if;
               Spec.Fn_Name_Len := Fn_Tok.Length;
               Spec.Fn_Name (1 .. Fn_Tok.Length) := Fn;

               if Get_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Left_Paren then
                  raise Script_Error with
                    "AGGREGATE: expected '(' after function '" & Fn & "'";
               end if;

               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Right_Paren then
                  --  Empty argument list: only N() is legal (#3 otherwise).
                  --  Consume the ')' so a following spec is not swallowed.
                  declare
                     Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     null;
                  end;
                  if To_Upper (Fn) /= "N" then
                     raise Script_Error with
                       "AGGREGATE: function '" & Fn & "' requires an argument";
                  end if;
                  Spec.Invar_Kind := Invar_Empty;
               else
                  declare
                     In_Tok : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
                     Invar  : constant String := Identifier_Text (In_Tok);
                  begin
                     if not Is_Identifier_Token (In_Tok) then
                        raise Script_Error with
                          "AGGREGATE: expected a variable name as the "
                          & "argument to '" & Fn & "'";
                     end if;
                     Spec.Invar_Name_Len := In_Tok.Length;
                     Spec.Invar_Name (1 .. In_Tok.Length) := Invar;

                     --  F36: AGGREGATE takes a single variable (or array
                     --  element); a range there used to fail with a puzzling
                     --  "expected ')'".  Say what is wrong.
                     if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon
                        or else Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Minus
                     then
                        raise Script_Error with
                          "AGGREGATE: a variable range is not supported as the "
                          & "argument to '" & Fn & "'; name one variable or an array";
                     end if;

                     if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren
                     then
                        --  Array element: <name>(<positive int literal>)
                        declare
                           Discard : constant Token :=
                             Get_Next_Token (Ctx.Lex_Ctx);  --  '('
                           Idx_Tok : constant Token :=
                             Get_Next_Token (Ctx.Lex_Ctx);
                        begin
                           if Idx_Tok.Kind /= Token_Numeric_Literal then
                              raise Script_Error with
                                "AGGREGATE: array subscript for '" & Invar &
                                "' must be a positive integer literal";
                           end if;
                           Spec.Invar_Index :=
                             Integer'Value (Idx_Tok.Text (1 .. Idx_Tok.Length));
                           Spec.Invar_Kind := Invar_Array_Element;
                           if Get_Next_Token (Ctx.Lex_Ctx).Kind
                             /= Token_Right_Paren
                           then
                              raise Script_Error with
                                "AGGREGATE: expected ')' after subscript for '"
                                & Invar & "'";
                           end if;
                        end;
                     else
                        --  Bare name: could be a scalar column or a whole
                        --  array.  The array registry is not yet populated at
                        --  parse time in batch mode (USE has not run), so defer
                        --  the scalar-vs-array decision to Execute_AGGREGATE.
                        Spec.Invar_Kind := Invar_Scalar;
                     end if;
                  end;

                  --  ADR-075/sdata#93: an optional second, comma-separated
                  --  argument -- "PCTL(<invar>, <p>)"'s percentile. Gated on
                  --  the function name: a comma here for any OTHER function
                  --  (e.g. "SUM(x, 5)") must be a clear parse error, not
                  --  silently accepted and passed through to Emit_Group's
                  --  trailing-sentinel append -- every non-PCTL handler
                  --  (Handle_Sum, etc.) has no concept of a percentile
                  --  sentinel and would silently fold the "5" into its own
                  --  computation as if it were one more data value.
                  if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma
                    and then To_Upper (Fn) /= "PCTL"
                  then
                     raise Script_Error with
                       "AGGREGATE: function '" & Fn &
                       "' does not take a second argument";
                  end if;
                  --  The converse: PCTL *without* a comma-percentile must
                  --  also be a clear error, not silently fall through to
                  --  Handle_Pctl treating the LAST data value as if it were
                  --  the percentile (confirmed reachable: an integer-typed
                  --  invar whose last group value happens to fall in
                  --  0..100 would otherwise silently compute a nonsensical
                  --  result instead of raising anything).
                  if To_Upper (Fn) = "PCTL"
                    and then Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Comma
                  then
                     raise Script_Error with
                       "AGGREGATE: function 'PCTL' requires a percentile " &
                       "argument, e.g. PCTL(x, 50)";
                  end if;
                  if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma then
                     declare
                        Discard  : constant Token :=
                          Get_Next_Token (Ctx.Lex_Ctx);  --  ','
                        Pct_Tok  : constant Token :=
                          Get_Next_Token (Ctx.Lex_Ctx);
                        pragma Unreferenced (Discard);
                     begin
                        if Pct_Tok.Kind /= Token_Numeric_Literal
                          or else (for some C of
                                     Pct_Tok.Text (1 .. Pct_Tok.Length) =>
                                       C = '.')
                        then
                           raise Script_Error with
                             "AGGREGATE: percentile argument to '" & Fn &
                             "' must be an integer literal (0..100), not '" &
                             Pct_Tok.Text (1 .. Pct_Tok.Length) & "'";
                        end if;
                        declare
                           P : constant Integer :=
                             Integer'Value (Pct_Tok.Text (1 .. Pct_Tok.Length));
                        begin
                           if P < 0 or else P > 100 then
                              raise Script_Error with
                                "AGGREGATE: percentile argument to '" & Fn &
                                "' must be between 0 and 100, got" & P'Image;
                           end if;
                           Spec.Has_Pctl_Value := True;
                           Spec.Pctl_Value     := P;
                        end;
                     end;
                  end if;

                  if Get_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Right_Paren then
                     raise Script_Error with
                       "AGGREGATE: expected ')' to close '" & Fn & "('";
                  end if;
               end if;
            end;

            Stmt.Agg_List.Append (Spec);
         end;
      end loop;

      --  #1 at least one outvar spec required.
      if Stmt.Agg_List.Is_Empty then
         raise Script_Error with
           "AGGREGATE: at least one outvar spec required";
      end if;
   end Parse_AGGREGATE;

   ---------------------
   -- Parse_TRANSPOSE --
   ---------------------
   --  Parses the slash-options for TRANSPOSE and records them in Stmt's
   --  Stmt_TRANSPOSE fields.  Uses a USE-style slash-option loop.
   --  Parse-time errors (hard-stop):
   --    #1 both /ID and /ARRAY → mutually exclusive
   --    #2 /KEEP= or /DROP= with empty list → requires at least one variable
   --    #3 /NAME value not ending in $ → character column required
   procedure Parse_TRANSPOSE
     (Ctx  : in out Parser_Context;
      Stmt : Statement_Access)
   is
      Peeked    : Token;
      Saw_KEEP  : Boolean := False;
      Saw_DROP  : Boolean := False;
      Saw_NAME  : Boolean := False;
      Saw_ID    : Boolean := False;
      Saw_ARRAY : Boolean := False;
   begin
      loop
         Skip_Continuation_Comma (Ctx);
         Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
         exit when Peeked.Kind /= Token_Slash;

         declare
            Discard   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  /
            Flag_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Flag_Name : constant String :=
               To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
            pragma Unreferenced (Discard);
         begin
            if Flag_Name = "KEEP" then
               if Saw_KEEP then
                  raise Script_Error with
                    "TRANSPOSE: /KEEP may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with
                    "TRANSPOSE: expected '=' after /KEEP";
               end if;
               declare
                  Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Eq);
               begin
                  null;
               end;
               Stmt.Keep_Vars := Parse_Variable_List (Ctx);
               if Stmt.Keep_Vars = null then
                  raise Script_Error with
                    "TRANSPOSE: /KEEP= requires at least one variable";
               end if;
               Saw_KEEP := True;

            elsif Flag_Name = "DROP" then
               if Saw_DROP then
                  raise Script_Error with
                    "TRANSPOSE: /DROP may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with
                    "TRANSPOSE: expected '=' after /DROP";
               end if;
               declare
                  Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Eq);
               begin
                  null;
               end;
               Stmt.Drop_Vars := Parse_Variable_List (Ctx);
               if Stmt.Drop_Vars = null then
                  raise Script_Error with
                    "TRANSPOSE: /DROP= requires at least one variable";
               end if;
               Saw_DROP := True;

            elsif Flag_Name = "NAME" then
               if Saw_NAME then
                  raise Script_Error with
                    "TRANSPOSE: /NAME may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with
                    "TRANSPOSE: expected '=' after /NAME";
               end if;
               declare
                  Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Eq);
               begin
                  null;
               end;
               declare
                  Id_Tok  : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
                  Id_Text : constant String := Identifier_Text (Id_Tok);
               begin
                  if not Is_Identifier_Token (Id_Tok) then
                     raise Script_Error with
                       "TRANSPOSE: expected an identifier after /NAME=";
                  end if;
                  if Id_Text (Id_Text'Last) /= '$' then
                     raise Script_Error with
                       "TRANSPOSE: /NAME column '" & Id_Text &
                       "' must end in $ (character column required)";
                  end if;
                  Stmt.Name_Col (1 .. Id_Tok.Length) := Id_Text;
                  Stmt.Name_Col_Len := Id_Tok.Length;
               end;
               Saw_NAME := True;

            elsif Flag_Name = "ID" then
               if Saw_ID then
                  raise Script_Error with
                    "TRANSPOSE: /ID may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with
                    "TRANSPOSE: expected '=' after /ID";
               end if;
               declare
                  Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Eq);
               begin
                  null;
               end;
               declare
                  Id_Tok  : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
                  Id_Text : constant String := Identifier_Text (Id_Tok);
               begin
                  if not Is_Identifier_Token (Id_Tok) then
                     raise Script_Error with
                       "TRANSPOSE: expected an identifier after /ID=";
                  end if;
                  Stmt.Id_Col (1 .. Id_Tok.Length) := Id_Text;
                  Stmt.Id_Col_Len := Id_Tok.Length;
               end;
               Stmt.Has_Id := True;
               Saw_ID := True;

            elsif Flag_Name = "ARRAY" then
               if Saw_ARRAY then
                  raise Script_Error with
                    "TRANSPOSE: /ARRAY may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with
                    "TRANSPOSE: expected '=' after /ARRAY";
               end if;
               declare
                  Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Eq);
               begin
                  null;
               end;
               declare
                  Id_Tok  : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
                  Id_Text : constant String := Identifier_Text (Id_Tok);
               begin
                  if not Is_Identifier_Token (Id_Tok) then
                     raise Script_Error with
                       "TRANSPOSE: expected an identifier after /ARRAY=";
                  end if;
                  Stmt.Array_Col (1 .. Id_Tok.Length) := Id_Text;
                  Stmt.Array_Col_Len := Id_Tok.Length;
               end;
               Stmt.Has_Array := True;
               Saw_ARRAY := True;

            else
               raise Script_Error with
                 "TRANSPOSE: unknown option /" & Flag_Name;
            end if;
         end;
      end loop;

      --  Error #1: /ID and /ARRAY are mutually exclusive.
      if Saw_ID and then Saw_ARRAY then
         raise Script_Error with
           "TRANSPOSE: /ID and /ARRAY are mutually exclusive";
      end if;
   end Parse_TRANSPOSE;

   -----------------
   -- Parse_STATS --
   -----------------
   --  Parses "STATS [var ...] [/STATS=stat ...] [/NOPRINT]".  The bare list
   --  (analysis variables) is optional; slash-options follow.  Parse-time
   --  errors: duplicate /STATS, duplicate /NOPRINT, /STATS without '=' or list.
   procedure Parse_STATS
     (Ctx  : in out Parser_Context;
      Stmt : Statement_Access)
   is
      Saw_STATS    : Boolean := False;
      Saw_NOPRINT  : Boolean := False;

      --  Parses "/STATS="'s list: a mix of bare statistic names (as before)
      --  and NAME "(" <integer 0..100> ")" call forms (ADR-075/sdata#93 --
      --  "PCTL(p)"; the grammar itself doesn't special-case the name, any
      --  registered statistic could in principle take this shape). Stops at
      --  '/' or end of statement, matching Parse_Variable_List's own
      --  termination rule. A dedicated list type (Stat_Request_List), not a
      --  reuse of the shared, ranged Variable_List KEEP/DROP/SORT use --
      --  see Stat_Request's own declaration comment in sdata-ast.ads.
      function Parse_Stat_Request_List return Stat_Request_List is
         First : Stat_Request_List := null;
         Last  : Stat_Request_List := null;
         Tok   : Token;
      begin
         loop
            Tok := Peek_Next_Token (Ctx.Lex_Ctx);
            exit when not Is_Identifier_Token (Tok);
            Tok := Get_Next_Token (Ctx.Lex_Ctx);
            declare
               Name  : constant String := Identifier_Text (Tok);
               Node  : constant Stat_Request_List := new Stat_Request_Node;
            begin
               Node.Stat.Name (1 .. Tok.Length) := Name;
               Node.Stat.Name_Len := Tok.Length;

               --  ADR-075/sdata#93: the "NAME(<integer>)" call form is
               --  gated to "PCTL" specifically -- "SUM(5)" or similar for
               --  any other statistic must be a clear parse error, not
               --  silently accepted and folded into that statistic's own
               --  computation as an extra data value (Handle_Sum etc. have
               --  no concept of a trailing percentile sentinel).
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren
                 and then To_Upper (Name) /= "PCTL"
               then
                  raise Script_Error with
                    "STATS: statistic '" & Name &
                    "' does not take an argument";
               end if;
               --  The converse: bare "PCTL" (no parenthesized percentile)
               --  must also be a clear error, not silently fall through to
               --  Handle_Pctl treating the LAST group value as if it were
               --  the percentile (confirmed reachable: an integer-typed
               --  analysis variable whose last group value happens to fall
               --  in 0..100 would otherwise silently compute a nonsensical
               --  result instead of raising anything).
               if To_Upper (Name) = "PCTL"
                 and then Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Left_Paren
               then
                  raise Script_Error with
                    "STATS: statistic 'PCTL' requires a percentile " &
                    "argument, e.g. PCTL(50)";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren then
                  declare
                     Discard : constant Token :=
                       Get_Next_Token (Ctx.Lex_Ctx);  --  '('
                     Pct_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     pragma Unreferenced (Discard);
                  begin
                     if Pct_Tok.Kind /= Token_Numeric_Literal
                       or else (for some C of
                                  Pct_Tok.Text (1 .. Pct_Tok.Length) =>
                                    C = '.')
                     then
                        raise Script_Error with
                          "STATS: percentile argument to '" & Name &
                          "' must be an integer literal (0..100), not '" &
                          Pct_Tok.Text (1 .. Pct_Tok.Length) & "'";
                     end if;
                     declare
                        P : constant Integer :=
                          Integer'Value (Pct_Tok.Text (1 .. Pct_Tok.Length));
                     begin
                        if P < 0 or else P > 100 then
                           raise Script_Error with
                             "STATS: percentile argument to '" & Name &
                             "' must be between 0 and 100, got" & P'Image;
                        end if;
                        Node.Stat.Has_Pctl_Value := True;
                        Node.Stat.Pctl_Value     := P;
                     end;
                     if Get_Next_Token (Ctx.Lex_Ctx).Kind
                       /= Token_Right_Paren
                     then
                        raise Script_Error with
                          "STATS: expected ')' after percentile argument to '"
                          & Name & "'";
                     end if;
                  end;
               end if;

               if First = null then
                  First := Node;
               else
                  Last.Next := Node;
               end if;
               Last := Node;
            end;
         end loop;
         return First;
      end Parse_Stat_Request_List;
   begin
      --  Optional bare variable list (stops at '/' or end of statement).
      Stmt.Stats_Vars := Parse_Variable_List (Ctx);

      loop
         Skip_Continuation_Comma (Ctx);
         exit when Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Slash;
         declare
            Discard   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '/'
            Flag_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Flag_Name : constant String :=
              To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
            pragma Unreferenced (Discard);
         begin
            if Flag_Name = "STATS" then
               if Saw_STATS then
                  raise Script_Error with
                    "STATS: /STATS may be specified at most once";
               end if;
               Saw_STATS := True;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "STATS: expected '=' after /STATS";
               end if;
               declare
                  Eat : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '='
                  pragma Unreferenced (Eat);
               begin
                  Stmt.Stats_Stats := Parse_Stat_Request_List;
               end;
               if Stmt.Stats_Stats = null then
                  raise Script_Error with
                    "STATS: /STATS= requires at least one statistic";
               end if;
            elsif Flag_Name = "NOPRINT" then
               if Saw_NOPRINT then
                  raise Script_Error with
                    "STATS: /NOPRINT may be specified at most once";
               end if;
               Saw_NOPRINT := True;
               Stmt.Stats_No_Print := True;
            else
               raise Script_Error with
                 "STATS: unknown option '/" & Flag_Name & "'";
            end if;
         end;
      end loop;
   end Parse_STATS;

   --  True when the next two tokens are '(' and then a number or '-': after
   --  a name in a TABLES request that is a subscript, NAME(i) or NAME(i:j);
   --  '(' followed by a name starts a group instead (ADR-092).  Looks ahead
   --  on a copy of the lexer state, which it then puts back.
   function Next_Is_Subscript (Ctx : in out Parser_Context) return Boolean is
      Saved  : constant SData.Lexer.Lexer_Context := Ctx.Lex_Ctx;
      Result : Boolean := False;
   begin
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren then
         declare
            Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            pragma Unreferenced (Discard);
         begin
            Result := Peek_Next_Token (Ctx.Lex_Ctx).Kind
                        in Token_Numeric_Literal | Token_Minus;
         end;
      end if;
      Ctx.Lex_Ctx := Saved;
      return Result;
   exception
      when others =>
         Ctx.Lex_Ctx := Saved;
         return False;
   end Next_Is_Subscript;

   --  "(i)" or "(i:j)" after an array name in a TABLES request: integer
   --  literals, each with an optional leading '-' (DIM's custom bounds).
   procedure Parse_Table_Subscript (Ctx : in out Parser_Context; N : Variable_List) is
      --  Integer'Image without the leading blank of a non-negative value.
      function Img (V : Integer) return String is
        (if V < 0 then V'Image else V'Image (V'Image'First + 1 .. V'Image'Last));
      function Bound return Integer is
         Neg : Boolean := False;
         T   : Token := Get_Next_Token (Ctx.Lex_Ctx);
      begin
         if T.Kind = Token_Minus then
            Neg := True;
            T := Get_Next_Token (Ctx.Lex_Ctx);
         end if;
         if T.Kind /= Token_Numeric_Literal then
            raise Script_Error with
              "TABLES: expected an integer subscript after "
              & N.Var.Start_Name (1 .. N.Var.Start_Len) & "(";
         end if;
         declare
            V : constant Integer := Integer'Value (Identifier_Text (T));
         begin
            return (if Neg then -V else V);
         end;
      exception
         when Constraint_Error =>
            raise Script_Error with
              "TABLES: subscript " & Identifier_Text (T) & " of "
              & N.Var.Start_Name (1 .. N.Var.Start_Len)
              & " is not an integer";
      end Bound;
      Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '('
      pragma Unreferenced (Discard);
   begin
      N.Is_Element := True;
      N.Elem_Lo := Bound;
      N.Elem_Hi := N.Elem_Lo;
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon then
         declare
            Colon : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            pragma Unreferenced (Colon);
         begin
            N.Elem_Hi := Bound;
         end;
      end if;
      if Get_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Right_Paren then
         raise Script_Error with
           "TABLES: expected ')' after the subscript of "
           & N.Var.Start_Name (1 .. N.Var.Start_Len);
      end if;
      if N.Elem_Lo > N.Elem_Hi then
         raise Script_Error with
           "TABLES: invalid element range "
           & N.Var.Start_Name (1 .. N.Var.Start_Len) & "("
           & Img (N.Elem_Lo) & ":" & Img (N.Elem_Hi)
           & ") (the first subscript is larger)";
      end if;
   end Parse_Table_Subscript;

   ----------------------
   -- Parse_Table_Item --
   ----------------------
   --  One item of a TABLES request, outside or inside a group: a name, a
   --  dash range (A-C, table order), a colon range (X1:X3, numeric order)
   --  or an array element NAME(i) / NAME(i:j) (ADR-092).  Ranges are kept as
   --  ranges and expanded when TABLES runs, against the table as it is then
   --  (ADR-089); an array name needs no syntax here.  A colon range is
   --  checked now, so a malformed one is a parse error (F36).
   function Parse_Table_Item (Ctx : in out Parser_Context) return Variable_List is
      T : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
      N : constant Variable_List := new Variable_List_Node;
      Name : constant String := Identifier_Text (T);
   begin
      N.Var.Start_Name (1 .. Name'Length) := Name;
      N.Var.Start_Len := Name'Length;
      N.Var.End_Len := 0;
      if Next_Is_Subscript (Ctx) then
         Parse_Table_Subscript (Ctx, N);
         return N;
      end if;
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind not in Token_Colon | Token_Minus then
         return N;
      end if;
      declare
         Sep   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
         End_T : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
         Hi_S  : constant String :=
            (if Is_Identifier_Token (End_T) then Identifier_Text (End_T) else "");
      begin
         if Sep.Kind = Token_Minus then
            if Hi_S'Length = 0 then
               raise Script_Error with
                  "TABLES: expected a variable name after '-' in a range";
            end if;
         else
            declare
               function Split (S : String; Prefix_Last : out Natural;
                               Num : out Natural) return Boolean is
                  I : Natural := S'Last;
               begin
                  while I >= S'First and then S (I) in '0' .. '9' loop
                     I := I - 1;
                  end loop;
                  Prefix_Last := I;
                  if I = S'Last then Num := 0; return False; end if;
                  Num := Natural'Value (S (I + 1 .. S'Last));
                  return True;
               exception
                  when Constraint_Error => Num := 0; return False;
               end Split;
               Lo_P, Hi_P, Lo_N, Hi_N : Natural;
            begin
               if Hi_S'Length = 0
                  or else not Split (Name, Lo_P, Lo_N)
                  or else not Split (Hi_S, Hi_P, Hi_N)
                  or else To_Upper (Name (Name'First .. Lo_P))
                          /= To_Upper (Hi_S (Hi_S'First .. Hi_P))
               then
                  raise Script_Error with
                     "TABLES: invalid range " & Name & ":" & Hi_S
                     & " (names must share a prefix and end in a number)";
               end if;
            end;
         end if;
         N.Var.Is_Range := True;
         N.Var.Is_Colon_Range := Sep.Kind = Token_Colon;
         N.Var.End_Name (1 .. Hi_S'Length) := Hi_S;
         N.Var.End_Len := Hi_S'Length;
      end;
      return N;
   end Parse_Table_Item;

   ------------------------
   -- Parse_Table_Factor --
   ------------------------
   --  One factor of a TABLES request: an item (Parse_Table_Item) or a
   --  parenthesised group of items, "(a b-d x1:x3 arr x(2))", standing for
   --  its items' variables in order (ADR-092).  Groups do not nest and do
   --  not contain '*' (user decision, 2026-12-30); an empty group is an
   --  error.  Continuation commas may fall between items.
   function Parse_Table_Factor (Ctx : in out Parser_Context) return Variable_List is
   begin
      if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Left_Paren then
         return Parse_Table_Item (Ctx);
      end if;
      declare
         Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '('
         pragma Unreferenced (Discard);
         G    : constant Variable_List := new Variable_List_Node;
         Last : Variable_List := null;
      begin
         G.Var.Start_Len := 0;
         G.Var.End_Len := 0;
         loop
            Skip_Continuation_Comma (Ctx);
            declare
               P : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
            begin
               exit when P.Kind = Token_Right_Paren;
               if Is_Identifier_Token (P) then
                  declare
                     Item : constant Variable_List := Parse_Table_Item (Ctx);
                  begin
                     if Last = null then G.Members := Item; else Last.Next := Item; end if;
                     Last := Item;
                  end;
               elsif P.Kind = Token_Left_Paren then
                  raise Script_Error with "TABLES: groups cannot be nested";
               elsif P.Kind = Token_Star then
                  raise Script_Error with
                    "TABLES: a group cannot contain '*' (cross the group instead)";
               else
                  raise Script_Error with
                    "TABLES: expected a variable name or ')' in a group";
               end if;
            end;
         end loop;
         declare
            Close : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  ')'
            pragma Unreferenced (Close);
         begin
            null;
         end;
         if G.Members = null then
            raise Script_Error with "TABLES: empty group '()'";
         end if;
         return G;
      end;
   end Parse_Table_Factor;

   ------------------
   -- Parse_TABLES --
   ------------------
   --  Parses "TABLES request [request ...] [/option ...]".
   --  A request is: factor (* factor)*, where a factor is a name, a dash
   --  range (A-C), a colon range (X1:X3), an array element X(i) / X(i:j) or
   --  a parenthesised group of those (ADR-092).  Ranges, array names,
   --  elements and groups are expanded when TABLES runs, crossing every
   --  combination (ADR-089, ADR-090).  Requests repeat until '/' or end of statement.  Then the
   --  slash-option loop handles /CHISQ /MISSING /LIST /NOCUM /NOPERCENT
   --  /ORDER=FREQ|INTERNAL.
   --  Parse-time errors:
   --    #1  no request before first '/' or end of statement
   --    #2  '*' not followed by an identifier
   --    #3  duplicate option flag
   --    #4  /ORDER missing '=' or bad value
   --    #5  unknown slash-option
   --    #6  /SAVE given with more than one request (ADR-071)
   --    #7  /FMT, /CHARSET, /HEADER, /DLM, /DECIMALS, or /CHISQFILE given
   --        without /SAVE (/CHISQFILE also requires /CHISQ)
   procedure Parse_TABLES
     (Ctx  : in out Parser_Context;
      Stmt : Statement_Access)
   is
      First_Req  : Table_Request := null;
      Last_Req   : Table_Request := null;
      Saw_ORDER  : Boolean := False;
   begin
      --  One or more requests, each: factor (* factor)*
      loop
         Skip_Continuation_Comma (Ctx);
         exit when not Is_Identifier_Token (Peek_Next_Token (Ctx.Lex_Ctx))
           and then Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Left_Paren;
         declare
            Req : constant Table_Request := new Table_Request_Node;
            VL  : Variable_List;
         begin
            Req.Vars := Parse_Table_Factor (Ctx);
            VL := Req.Vars;
            Skip_Continuation_Comma (Ctx);
            while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Star loop
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       pragma Unreferenced (Discard);
               begin
                  --  A continuation comma may fall right after '*' too
                  --  (e.g. "ID*,\n  SALARY") -- not just between complete
                  --  "*ident" pairs.
                  Skip_Continuation_Comma (Ctx);
                  if not Is_Identifier_Token (Peek_Next_Token (Ctx.Lex_Ctx))
                    and then Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Left_Paren
                  then
                     raise Script_Error with
                       "TABLES: expected a variable name or group after '*'";
                  end if;
                  VL.Next := Parse_Table_Factor (Ctx);
                  VL := VL.Next;
               end;
               Skip_Continuation_Comma (Ctx);
            end loop;
            if First_Req = null then First_Req := Req; else Last_Req.Next := Req; end if;
            Last_Req := Req;
         end;
      end loop;

      if First_Req = null then
         raise Script_Error with "TABLES: expected a variable name";
      end if;
      Stmt.Requests := First_Req;

      --  Options: /CHISQ /MISSING /LIST /NOCUM /NOPERCENT /ORDER=FREQ|INTERNAL
      loop
         Skip_Continuation_Comma (Ctx);
         exit when Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Slash;
         declare
            Discard  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '/'
            Flag_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            Flag     : constant String := To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
            pragma Unreferenced (Discard);
         begin
            if Flag = "CHISQ" then
               if Stmt.Table_CHISQ then raise Script_Error with "TABLES: /CHISQ may be specified at most once"; end if;
               Stmt.Table_CHISQ := True;
            elsif Flag = "MISSING" then
               if Stmt.Table_MISSING then raise Script_Error with "TABLES: /MISSING may be specified at most once"; end if;
               Stmt.Table_MISSING := True;
            elsif Flag = "LIST" then
               if Stmt.Table_LIST then raise Script_Error with "TABLES: /LIST may be specified at most once"; end if;
               Stmt.Table_LIST := True;
            elsif Flag = "NOCUM" then
               if Stmt.Table_NOCUM then raise Script_Error with "TABLES: /NOCUM may be specified at most once"; end if;
               Stmt.Table_NOCUM := True;
            elsif Flag = "NOPERCENT" then
               if Stmt.Table_NOPERCENT then raise Script_Error with "TABLES: /NOPERCENT may be specified at most once"; end if;
               Stmt.Table_NOPERCENT := True;
            elsif Flag = "ORDER" then
               if Saw_ORDER then raise Script_Error with "TABLES: /ORDER may be specified at most once"; end if;
               Saw_ORDER := True;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /ORDER";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       Val : constant String := To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
               begin
                  if Val = "FREQ" then
                     Stmt.Table_Order_Freq := True;
                  elsif Val = "INTERNAL" then
                     Stmt.Table_Order_Freq := False;   --  default
                  else
                     raise Script_Error with "TABLES: /ORDER= must be FREQ or INTERNAL";
                  end if;
               end;

            --  /SAVE=<filename> and its suboptions (ADR-071).  All share
            --  TABLES's existing flat /KEY=value slash-loop grammar --
            --  there is no nested paren clause the way USE/SAVE's own
            --  Dataset_Spec/Save_Spec syntax has, since a request already
            --  precedes these options positionally.
            elsif Flag = "SAVE" then
               --  REVIEW: an unquoted absolute path (e.g. /SAVE=/tmp/x.csv)
               --  fails to parse as one filename token -- the leading '/'
               --  reads as a new slash-option, same as SAVE's own filename
               --  parsing today (SAVE /tmp/x.csv fails identically, with a
               --  different but equally unhelpful message). Not a
               --  regression, not fixed here -- flagging in case a follow-up
               --  issue against SAVE/TABLES's shared filename-token grammar
               --  is wanted. Quoted and relative unquoted paths both work.
               if Stmt.Table_Save_Len > 0 then
                  raise Script_Error with "TABLES: /SAVE may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /SAVE";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       VLen : constant Natural :=
                          Natural'Min (Val_Tok.Length, Max_Path_Len);
               begin
                  Stmt.Table_Save_File (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Stmt.Table_Save_Len := VLen;
                  --  Unquoted filenames -> uppercase (matches USE/SAVE).
                  if Val_Tok.Kind /= Token_String_Literal then
                     for I in 1 .. Stmt.Table_Save_Len loop
                        Stmt.Table_Save_File (I) := To_Upper (Stmt.Table_Save_File (I));
                     end loop;
                  end if;
               end;

            elsif Flag = "FMT" then
               if Stmt.Table_Save_Fmt_Specified then
                  raise Script_Error with "TABLES: /FMT may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /FMT";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       Val : constant String := To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
               begin
                  Stmt.Table_Save_Fmt_Specified := True;
                  if Val = "CSV" then
                     Stmt.Table_Save_Fmt := SData_Core.Config.CSV;
                  elsif Val = "ODF" or else Val = "ODS" then
                     Stmt.Table_Save_Fmt := SData_Core.Config.ODF;
                  elsif Is_OOXML_Name (Val) then
                     Stmt.Table_Save_Fmt := SData_Core.Config.OOXML;
                  elsif Val = "C5" or else Val = "C45" then
                     --  C4.5/C5.0 is read-only (ADR-085).
                     raise Script_Error with
                        "TABLES: C5 format is read-only (USE only) at line"
                        & Val_Tok.Line'Image;
                  else
                     raise Script_Error with
                        "TABLES: /FMT= must be CSV, ODF, OOXML, or C5 (USE only)";
                  end if;
               end;

            elsif Flag = "CHARSET" then
               if Stmt.Table_Save_Charset_Len > 0 then
                  raise Script_Error with "TABLES: /CHARSET may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /CHARSET";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       VLen : constant Natural :=
                          Natural'Min (Val_Tok.Length, Max_Charset_Len);
               begin
                  Stmt.Table_Save_Charset (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Stmt.Table_Save_Charset_Len := VLen;
               end;

            elsif Flag = "HEADER" then
               if Stmt.Table_Save_Header_Specified then
                  raise Script_Error with "TABLES: /HEADER may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /HEADER";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       Val : constant String := To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
               begin
                  if Val /= "YES" and then Val /= "NO" then
                     raise Script_Error with "TABLES: /HEADER= must be YES or NO";
                  end if;
                  Stmt.Table_Save_Header_Specified := True;
                  Stmt.Table_Save_Header := (Val = "YES");
               end;

            elsif Flag = "DLM" then
               if Stmt.Table_Save_DLM_Len > 0 then
                  raise Script_Error with "TABLES: /DLM may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /DLM";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       VLen : constant Natural :=
                          Natural'Min (Val_Tok.Length, Max_Delimiter_Len);
               begin
                  Require_Dlm (Val_Tok);
                  Stmt.Table_Save_DLM (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Stmt.Table_Save_DLM_Len := VLen;
               end;

            elsif Flag = "DECIMALS" then
               if Stmt.Table_Save_Decimals_Specified then
                  raise Script_Error with "TABLES: /DECIMALS may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /DECIMALS";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Peek : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Peek.Kind = Token_Minus then
                     raise Script_Error with
                        "TABLES: /DECIMALS= requires a non-negative integer";
                  end if;
                  declare
                     Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     begin
                        Stmt.Table_Save_Decimals :=
                           Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                     exception
                        when Constraint_Error =>
                           raise Script_Error with
                              "TABLES: /DECIMALS= requires a non-negative integer";
                     end;
                     Stmt.Table_Save_Decimals_Specified := True;
                  end;
               end;

            elsif Flag = "CHISQFILE" then
               if Stmt.Table_Chisq_File_Len > 0 then
                  raise Script_Error with "TABLES: /CHISQFILE may be specified at most once";
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                  raise Script_Error with "TABLES: expected '=' after /CHISQFILE";
               end if;
               declare Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx); pragma Unreferenced (Eq);
                       Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       VLen : constant Natural :=
                          Natural'Min (Val_Tok.Length, Max_Path_Len);
               begin
                  Stmt.Table_Chisq_File (1 .. VLen) := Val_Tok.Text (1 .. VLen);
                  Stmt.Table_Chisq_File_Len := VLen;
                  --  Unquoted filenames -> uppercase (matches USE/SAVE).
                  if Val_Tok.Kind /= Token_String_Literal then
                     for I in 1 .. Stmt.Table_Chisq_File_Len loop
                        Stmt.Table_Chisq_File (I) := To_Upper (Stmt.Table_Chisq_File (I));
                     end loop;
                  end if;
               end;

            else
               raise Script_Error with "TABLES: unknown option '/" & Flag & "'";
            end if;
         end;
      end loop;

      --  Post-loop validation (ADR-071).
      if Stmt.Table_Save_Len > 0 then
         if First_Req.Next /= null then
            raise Script_Error with "TABLES: /SAVE requires exactly one request";
         end if;
      else
         if Stmt.Table_Save_Fmt_Specified then
            raise Script_Error with "TABLES: /FMT requires /SAVE";
         end if;
         if Stmt.Table_Save_Charset_Len > 0 then
            raise Script_Error with "TABLES: /CHARSET requires /SAVE";
         end if;
         if Stmt.Table_Save_Header_Specified then
            raise Script_Error with "TABLES: /HEADER requires /SAVE";
         end if;
         if Stmt.Table_Save_DLM_Len > 0 then
            raise Script_Error with "TABLES: /DLM requires /SAVE";
         end if;
         if Stmt.Table_Save_Decimals_Specified then
            raise Script_Error with "TABLES: /DECIMALS requires /SAVE";
         end if;
      end if;
      if Stmt.Table_Chisq_File_Len > 0 then
         if Stmt.Table_Save_Len = 0 then
            raise Script_Error with "TABLES: /CHISQFILE requires /SAVE";
         end if;
         if not Stmt.Table_CHISQ then
            raise Script_Error with "TABLES: /CHISQFILE requires /CHISQ";
         end if;
      end if;
   end Parse_TABLES;

   ---------------------
   -- Parse_Statement --
   ---------------------
   function Parse_Statement (Ctx : in out Parser_Context) return Statement_Access is
      Guard : Depth_Guard;
      pragma Unreferenced (Guard);
      Tok : Token := Get_Next_Token (Ctx.Lex_Ctx);
      Stmt : Statement_Access;
   begin
      --  A comma that ends a line is a continuation marker (design.md sec5.4;
      --  ADR-072, ADR-080) -- it survives as a real Token_Comma so a
      --  comma-delimited grammar can consume it as the separator it is there.
      --  One that nothing consumed reaches here with nothing to join: the
      --  first body statement of a block whose header line ended in a comma
      --  ("WHILE X < 2," / body), or a line holding only a comma.  Treat it
      --  like the leading Token_Colon/Token_Newline noise skipped below.  A
      --  comma in the middle of a line is not skipped: it is no statement
      --  separator, and falls through to "Unrecognized command".
      while Tok.Kind = Token_Colon or else Tok.Kind = Token_Newline
         or else (Tok.Kind = Token_Comma and then Tok.Continuation)
      loop
         Tok := Get_Next_Token (Ctx.Lex_Ctx);
      end loop;

      if Tok.Kind = Token_EOF then
         return null;
      end if;

      case Tok.Kind is
         when Token_LET | Token_SET =>
            declare
               Var_Tok      : constant Token  := Get_Next_Token (Ctx.Lex_Ctx);
               Is_Arr       : Boolean         := False;
               A_Idx        : Expression_Access := null;
               A_Idx_List   : Expression_List := null;
               A_Is_Slice   : Boolean         := False;
            begin
               if Var_Tok.Kind in Token_Numeric_Literal | Token_String_Literal
               then
                  raise Script_Error with
                     "Expected a variable name after "
                     & (if Tok.Kind = Token_LET then "LET" else "SET")
                     & " at line" & Var_Tok.Line'Image;
               end if;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren or else
                  Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Brace then
                  Is_Arr := True;
                  declare
                     LP      : constant Token      := Get_Next_Token (Ctx.Lex_Ctx);
                     Closing : constant Token_Kind :=
                        (if LP.Kind = Token_Left_Paren then Token_Right_Paren else Token_Right_Brace);
                     First   : constant Expression_Access := Parse_Required_Expression (Ctx, "in an array subscript");
                     Peek    : constant Token_Kind := Peek_Next_Token (Ctx.Lex_Ctx).Kind;
                  begin
                     if Peek = Token_Colon then
                        --  Range form: (lo : hi) — assign to every element lo..hi
                        declare
                           Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); -- consume ':'
                           Second  : constant Expression_Access := Parse_Required_Expression (Ctx, "after ':' in an array range");
                           Lo_Node : constant Expression_List :=
                              new Expression_List_Node'(Expr => First,  Next => null, others => <>);
                           Hi_Node : constant Expression_List :=
                              new Expression_List_Node'(Expr => Second, Next => null, others => <>);
                        begin
                           Lo_Node.Next := Hi_Node;
                           A_Idx_List   := Lo_Node;
                           A_Is_Slice   := True;
                        end;
                     elsif Peek = Token_Comma then
                        --  List form: (i, j, k, ...) — assign to each listed index
                        declare
                           Head : constant Expression_List :=
                              new Expression_List_Node'(Expr => First, Next => null, others => <>);
                           Last : Expression_List := Head;
                        begin
                           while Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Comma loop
                              declare
                                 Discard  : constant Token := Get_Next_Token (Ctx.Lex_Ctx); -- ','
                                 New_Node : constant Expression_List :=
                                    new Expression_List_Node'(Expr => Parse_Required_Expression (Ctx, "in an array subscript"), Next => null, others => <>);
                              begin
                                 Last.Next := New_Node;
                                 Last      := New_Node;
                              end;
                           end loop;
                           A_Idx_List := Head;
                        end;
                     else
                        --  Single-index form (existing behaviour)
                        A_Idx := First;
                     end if;
                     declare
                        Closer : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     begin
                        if Closer.Kind /= Closing then
                           raise Script_Error with
                              "Expected matching closing parenthesis/brace in array"
                              & " assignment at line" & Closer.Line'Image;
                        end if;
                     end;
                  end;
               end if;

               declare
                  Eq_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Eq_Tok.Kind /= Token_Equal then
                     raise Script_Error with
                        "Expected '=' after variable name """ &
                        Identifier_Text (Var_Tok) & """ in " &
                        (if Tok.Kind = Token_LET then "LET" else "SET") &
                        " statement at line" & Eq_Tok.Line'Image;
                  end if;
               end;

               Stmt := new Statement ((if Tok.Kind = Token_LET then Stmt_LET else Stmt_SET));
               Stmt.Var_Len      := Var_Tok.Length;
               Stmt.Var_Name (1 .. Var_Tok.Length) := Identifier_Text (Var_Tok);
               Stmt.Is_Array     := Is_Arr;
               Stmt.Arr_Idx      := A_Idx;
               Stmt.Arr_Idx_List := A_Idx_List;
               Stmt.Arr_Is_Slice := A_Is_Slice;
               Stmt.Expr         := Parse_Required_Expression (Ctx, "after '=' in an assignment");

               --  Early type-conflict detection (issue #31).  A scalar
               --  assignment whose right-hand side is a literal of a kind that
               --  conflicts with the target's suffix-derived kind can never
               --  succeed at run time, so reject it here — when the statement
               --  is first entered — instead of deferring to RUN.  The check
               --  is limited to literals: the runtime type rule compares the
               --  suffix-derived Expected kind against the value kind *before*
               --  consulting the column's actual (data-dependent) type, so a
               --  string literal into a non-'$' name (or a numeric literal
               --  into a '$' name) is unconditionally a mismatch regardless of
               --  what the variable later holds.  Non-literal right-hand sides
               --  (variables, expressions, function calls) stay deferred.
               if not Is_Arr and then Stmt.Expr /= null
                 and then (Stmt.Expr.Kind = Expr_String_Literal
                           or else Stmt.Expr.Kind = Expr_Numeric_Literal)
               then
                  declare
                     Name      : constant String := Identifier_Text (Var_Tok);
                     Expected  : constant Value_Kind := Get_Expected_Kind (Name);
                     RHS_Is_Str : constant Boolean :=
                        Stmt.Expr.Kind = Expr_String_Literal;
                     function Kind_Name (K : Value_Kind) return String is
                       (case K is
                          when Val_String  => "string",
                          when Val_Integer => "integer",
                          when others      => "numeric");
                  begin
                     if (Expected = Val_String) /= RHS_Is_Str then
                        raise Script_Error with
                          "Type mismatch for variable """ & Name
                          & """: cannot assign a "
                          & (if RHS_Is_Str then "string" else "numeric")
                          & " literal to " & Kind_Name (Expected)
                          & " variable """ & Name & """"
                          & (if RHS_Is_Str
                             then "; use a '$' suffix for a string variable"
                             else "");
                     end if;
                  end;
               end if;
            end;

         when Token_REPEAT =>
            --  REPEAT n: data-step record count (issue #63 / ADR-054 --
            --  formerly also matched a bare REPEAT/UNTIL loop here via
            --  lookahead; that loop is now spelled DO/UNTIL, see
            --  Token_DO below, so REPEAT unconditionally means this).
            --  A clean, migration-specific error (rather than an unguarded
            --  Natural'Value crash) matters here more than at most other
            --  numeric-argument sites in this file: a bare REPEAT with no
            --  count is exactly the pre-#63 REPEAT/UNTIL loop spelling, the
            --  single most likely mistake a script written before this
            --  rename will make.
            if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Numeric_Literal then
               raise Script_Error with
                 "REPEAT requires a record count (e.g. REPEAT 10); for a "
                 & "REPEAT/UNTIL-style loop, use DO/UNTIL instead";
            end if;
            declare
               Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               Stmt := new Statement (Stmt_REPEAT);
               Stmt.Count := Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
            end;

         when Token_DO =>
            --  DO/UNTIL loop (issue #63 / ADR-054: renamed from REPEAT/UNTIL
            --  to resolve the keyword overload with Stmt_REPEAT above).
            Stmt := new Statement (Stmt_LOOP_DO);
            Stmt.Do_Body   := Parse_Block (Ctx, Token_UNTIL);
            Stmt.Until_Cond := Parse_Required_Expression (Ctx, "after UNTIL");

         when Token_PRINT | Token_NOTE =>
            Stmt := new Statement
               (if Tok.Kind = Token_PRINT then Stmt_PRINT else Stmt_NOTE);
            Stmt.Print_Args := null;
            declare
               Last_Arg : Expression_List := null;
               Expr : Expression_Access;
            begin
               loop
                  declare
                     P : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
                  begin
                     exit when P.Kind = Token_Newline or else P.Kind = Token_Colon or else P.Kind = Token_EOF
                               or else P.Kind = Token_ELSE or else P.Kind = Token_ELSEIF;
                     if P.Kind = Token_Comma or else P.Kind = Token_Semicolon then
                        declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                        --  ADR-081: a semicolon means "print the next item
                        --  right after this one", and one that ends the
                        --  statement suppresses the newline.  A comma is a
                        --  plain separator (a space), as before.
                        if P.Kind = Token_Semicolon then
                           Stmt.Print_Trailing_Semi := True;
                           if Last_Arg /= null then
                              Ada.Strings.Unbounded.Replace_Element
                                (Stmt.Print_Seps,
                                 Ada.Strings.Unbounded.Length (Stmt.Print_Seps), ';');
                           end if;
                        end if;
                     end if;
                  end;

                  Expr := Parse_Expression (Ctx);
                  exit when Expr = null;

                  declare
                     New_Arg : constant Expression_List := new Expression_List_Node'(Expr => Expr, Next => null, others => <>);
                  begin
                     if Stmt.Print_Args = null then Stmt.Print_Args := New_Arg;
                     else Last_Arg.Next := New_Arg; end if;
                     Last_Arg := New_Arg;
                     Ada.Strings.Unbounded.Append (Stmt.Print_Seps, ' ');
                     Stmt.Print_Trailing_Semi := False;
                  end;
               end loop;
            end;

         when Token_USE =>
            Stmt := new Statement (Stmt_USE);
            Parse_USE_Stmt (Ctx, Stmt);

         when Token_SAVE =>
            Stmt := new Statement (Stmt_SAVE);
            Parse_SAVE_Stmt (Ctx, Stmt);

         when Token_SUBMIT | Token_SYSTEM | Token_FPATH =>
            declare
               File_Tok : Token;
               Peeked   : Token;
            begin
               if Tok.Kind = Token_SUBMIT then Stmt := new Statement (Stmt_SUBMIT);
               elsif Tok.Kind = Token_SYSTEM then Stmt := new Statement (Stmt_SYSTEM);
               else Stmt := new Statement (Stmt_FPATH); end if;

               Peeked := Peek_Next_Token (Ctx.Lex_Ctx);

               if Peeked.Kind = Token_Newline or else Peeked.Kind = Token_Semicolon or else Peeked.Kind = Token_EOF then
                  Stmt.File_Len := 0;
               elsif Peeked.Kind = Token_Slash then
                  -- Starts with a flag, so no file path
                  Stmt.File_Len := 0;
               elsif Tok.Kind = Token_SYSTEM then
                  --  design.md: a quoted command is taken literally, anything
                  --  else is a variable or expression (F30).  A literal is
                  --  just the simplest expression, so all forms evaluate at
                  --  execution time.
                  Stmt.Expr := Parse_Required_Expression (Ctx, "after SYSTEM");
               else
                  File_Tok := Get_Next_Token (Ctx.Lex_Ctx);
                  Stmt.File_Len := File_Tok.Length;
                  Stmt.File_Path (1 .. File_Tok.Length) := File_Tok.Text (1 .. File_Tok.Length);
                  -- Rule: Unquoted filenames converted to uppercase
                  if File_Tok.Kind /= Token_String_Literal then
                     for I in 1 .. Stmt.File_Len loop
                        Stmt.File_Path (I) := To_Upper (Stmt.File_Path (I));
                     end loop;
                  end if;
                  --  Sheet selection: "filename[sheetname]" syntax.
                  --  If the filename ends with [...], extract the bracket
                  --  contents as the sheet name and remove them from the path.
                  if Stmt.File_Len > 2
                     and then Stmt.File_Path (Stmt.File_Len) = ']'
                  then
                     declare
                        Open_Pos : Natural := 0;
                     begin
                        for I in reverse 1 .. Stmt.File_Len - 1 loop
                           if Stmt.File_Path (I) = '[' then
                              Open_Pos := I;
                              exit;
                           end if;
                        end loop;
                        if Open_Pos > 0 then
                           declare
                              SLen : constant Natural :=
                                 Natural'Min (Stmt.File_Len - Open_Pos - 1,
                                             Max_Sheet_Name_Len);
                           begin
                              Stmt.Sheet_Name (1 .. SLen) :=
                                 Stmt.File_Path (Open_Pos + 1 .. Open_Pos + SLen);
                              Stmt.Sheet_Name_Len := SLen;
                              Stmt.File_Len := Open_Pos - 1;
                           end;
                        end if;
                     end;
                  end if;
               end if;

               if Tok.Kind = Token_FPATH then
                  -- Handle FPATH flags
                  declare
                     procedure Process_Flag (T : Token) is
                        Flag_Name : constant String := To_Upper (T.Text (1 .. T.Length));
                     begin
                        if Flag_Name = "USE" or T.Kind = Token_USE then Stmt.Use_Flag := True;
                        elsif Flag_Name = "SAVE" or T.Kind = Token_SAVE then Stmt.Save_Flag := True;
                        elsif Flag_Name = "SUBMIT" or T.Kind = Token_SUBMIT then Stmt.Submit_Flag := True;
                        elsif Flag_Name = "OUTPUT" or T.Kind = Token_OUTPUT then Stmt.Output_Flag := True;
                        end if;
                     end Process_Flag;
                  begin
                     loop
                        Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
                        if Peeked.Kind = Token_Slash then
                           declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                                   Flag_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           begin
                              Process_Flag (Flag_Tok);
                           end;
                        elsif Peeked.Kind = Token_USE or else Peeked.Kind = Token_SAVE or else Peeked.Kind = Token_SUBMIT or else Peeked.Kind = Token_OUTPUT then
                           Process_Flag (Get_Next_Token (Ctx.Lex_Ctx));
                        else
                           exit;
                        end if;
                     end loop;
                  end;
               else
                  -- For SUBMIT/SYSTEM, parse optional slashes/params
                  loop
                     Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
                     if Peeked.Kind = Token_Slash then
                        declare
                           Discard  : Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Flag_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Flag_Name : constant String := To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
                        begin
                           Peeked := Peek_Next_Token (Ctx.Lex_Ctx);
                           if Peeked.Kind = Token_Equal then
                              Discard := Get_Next_Token (Ctx.Lex_Ctx);
                              declare
                                 Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                                 Val_Str : constant String := To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
                              begin
                                 if Flag_Name = "FMT" then
                                    Stmt.Format_Specified := True;
                                    if Val_Str = "CSV" then Stmt.Fmt_Override := SData_Core.Config.CSV;
                                    elsif Val_Str = "ODF" or else Val_Str = "ODS" then Stmt.Fmt_Override := SData_Core.Config.ODF;
                                    elsif Is_OOXML_Name (Val_Str) then Stmt.Fmt_Override := SData_Core.Config.OOXML;
                                    else
                                       raise Script_Error with
                                          "/FMT= must be CSV, ODF, or OOXML at line" & Val_Tok.Line'Image;
                                    end if;
                                 elsif Flag_Name = "DLM" then
                                    Require_Dlm (Val_Tok);
                                    Stmt.DLM_Len := Val_Tok.Length;
                                    Stmt.DLM_Path (1 .. Val_Tok.Length) := Val_Tok.Text (1 .. Val_Tok.Length);
                                 elsif Flag_Name = "HEADER"
                                    or else Flag_Tok.Kind = Token_HEADER
                                 then
                                    Stmt.Header_Specified := True;
                                    Stmt.Header_Val := Require_Yes_No (Val_Tok, "HEADER");
                                 elsif Flag_Name = "SHEET" then
                                    declare
                                       VLen : constant Natural :=
                                          Natural'Min (Val_Tok.Length, Max_Sheet_Name_Len);
                                    begin
                                       Stmt.Sheet_Name (1 .. VLen) :=
                                          Val_Tok.Text (1 .. VLen);
                                       Stmt.Sheet_Name_Len := VLen;
                                    end;
                                 elsif Flag_Name = "CHARSET" then
                                    --  Consume multi-token charset names (e.g. UTF - 16 LE)
                                    declare
                                       Name : constant String := Join_Charset_Tokens (Ctx, Val_Tok);
                                       Len  : constant Natural := Natural'Min (Name'Length, Max_Charset_Len);
                                    begin
                                       Stmt.Output_CHARSET_Val (1 .. Len) := Name (Name'First .. Name'First + Len - 1);
                                       Stmt.Output_CHARSET_Len := Len;
                                    end;
                                 end if;
                              end;
                           end if;
                        end;
                     else exit; end if;
                  end loop;
               end if;
            end;

         when Token_KEEP | Token_DROP | Token_HOLD | Token_UNHOLD | Token_UNSET =>
            if Tok.Kind = Token_KEEP then Stmt := new Statement (Stmt_KEEP);
            elsif Tok.Kind = Token_DROP then Stmt := new Statement (Stmt_DROP);
            elsif Tok.Kind = Token_HOLD then Stmt := new Statement (Stmt_HOLD);
            elsif Tok.Kind = Token_UNSET then Stmt := new Statement (Stmt_UNSET);
            else Stmt := new Statement (Stmt_UNHOLD); end if;
            --  UNSET /ALL: removes every genuine temporary variable (skips
            --  HELD names -- see Unset_All). Mirrors HELP /ALL's parsing.
            if Tok.Kind = Token_UNSET
               and then Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Slash
            then
               declare
                  Slash_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  Arg_Tok   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Slash_Tok);
               begin
                  if To_Upper (Arg_Tok.Text (1 .. Arg_Tok.Length)) = "ALL" then
                     Stmt.All_Flag := True;
                  else
                     raise Script_Error with
                        "Expected ALL after '/' in UNSET statement at line"
                        & Arg_Tok.Line'Image;
                  end if;
               end;
            else
               Stmt.Vars := Parse_Variable_List (Ctx);
            end if;

         when Token_ARRAY | Token_DIM =>
            declare
               New_Kind : constant Statement_Kind := (if Tok.Kind = Token_ARRAY then Stmt_ARRAY else Stmt_DIM);
            begin
               Stmt := new Statement (New_Kind);
               if New_Kind = Stmt_ARRAY then
                  declare
                     P_Arr : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if P_Arr.Kind = Token_Newline or else P_Arr.Kind = Token_Semicolon
                        or else P_Arr.Kind = Token_EOF
                     then
                        null;  --  Bare ARRAY: list virtual arrays (Arr_Name_Len stays 0)
                     else
                        declare
                           Name_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        begin
                           Stmt.Arr_Name_Len := Name_Tok.Length;
                           Stmt.Arr_Name (1 .. Name_Tok.Length) := Identifier_Text (Name_Tok);
                           Stmt.Arr_Vars := Parse_Variable_List (Ctx);
                        end;
                     end if;
                  end;
               else
                  --  DIM arrayname (lower TO upper) [/TEMP]
                  declare
                     Name_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     Stmt.Arr_Name_Len := Name_Tok.Length;
                     Stmt.Arr_Name (1 .. Name_Tok.Length) := Identifier_Text (Name_Tok);
                     declare
                        Tok_LP : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     begin
                        if Tok_LP.Kind /= Token_Left_Paren then
                           raise Script_Error with
                              "Expected '(' after DIM array name at line" & Tok_LP.Line'Image;
                        end if;

                        Stmt.Arr_Start_Expr := Parse_Expression (Ctx);
                        if Stmt.Arr_Start_Expr = null then
                           raise Script_Error with
                              "Expected bound expression in DIM at line"
                              & Peek_Next_Token (Ctx.Lex_Ctx).Line'Image;
                        end if;

                        declare
                           Tok_Next : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        begin
                           if Tok_Next.Kind = Token_TO then
                              Stmt.Arr_End_Expr := Parse_Expression (Ctx);
                              if Stmt.Arr_End_Expr = null then
                                 raise Script_Error with
                                    "Expected upper bound expression after TO at line"
                                    & Peek_Next_Token (Ctx.Lex_Ctx).Line'Image;
                              end if;
                              declare
                                 Closer : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                              begin
                                 if Closer.Kind /= Token_Right_Paren then
                                    raise Script_Error with
                                       "Expected ')' after DIM bounds at line"
                                       & Closer.Line'Image;
                                 end if;
                              end;
                           elsif Tok_Next.Kind = Token_Right_Paren then
                              Stmt.Arr_End_Expr := Stmt.Arr_Start_Expr;
                              Stmt.Arr_Start_Expr := new Expression (Expr_Numeric_Literal);
                              Stmt.Arr_Start_Expr.Value      := 1.0;
                              Stmt.Arr_Start_Expr.Is_Integer := True;
                              Stmt.Arr_Start_Expr.Int_Value  := 1;
                           else
                              raise Script_Error with
                                 "Expected TO or ')' in DIM bounds at line" & Tok_Next.Line'Image;
                           end if;
                        end;
                     end;

                     if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Slash then
                        declare
                           Discard_Slash : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Tok_Temp      : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        begin
                           if Tok_Temp.Length >= 4 and then To_Upper (Tok_Temp.Text (1 .. 4)) = "TEMP" then
                              Stmt.Is_Temporary_Dim := True;
                           else
                              raise Script_Error with
                                 "Expected TEMP after / in DIM statement at line"
                                 & Tok_Temp.Line'Image;
                           end if;
                        end;
                     end if;
                  end;
               end if;
            end;

         when Token_SELECT =>
            --  Three-way disambiguation (see package header for overview):
            --    1. SELECT /ALL  — slash token comes first; no expression.
            --    2. SELECT CASE / SELECT WHEN — no leading expression, or an
            --       expression immediately followed by CASE/WHEN/OTHERWISE.
            --    3. SELECT <expr> — expression not followed by CASE/WHEN;
            --       treated as a record-filter predicate.
            --
            --  For case 3 (SELECT_FILTER), tokens are collected into a plain
            --  string and parsed by SData_Core.Evaluator.Parse_Expression so
            --  that the same parser can be used standalone by data-vandal.
            --  Top-level commas in the token stream are converted to " AND " by
            --  Collect_Select_Filter_Text before the string is forwarded.
            declare
               First_Branch, Last_Branch : Case_Branch := null;
               Tok_Local : Token;
               Saved_Expr : Expression_Access := null;
               Is_Block : Boolean := False;
               Select_Case_Kw : Boolean := False;
            begin
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Slash then
                  --  SELECT /ALL cancels any active record filter.
                  --  Consume the slash, then the ALL flag.
                  declare
                     Discard_Slash : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     Flag_Tok      : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if Flag_Tok.Kind /= Token_ALL then
                        raise Script_Error with
                           "Expected ALL after SELECT / at line" & Flag_Tok.Line'Image;
                     end if;
                  end;
                  Stmt := new Statement (Stmt_SELECT_FILTER);
                  --  Stmt.Expr remains null, signalling filter cancellation.
               else
               --  design.md spells the multi-way branch "SELECT CASE expr";
               --  the CASE keyword directly after SELECT is accepted and
               --  skipped (F11), so both spellings give the same statement.
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_CASE then
                  declare
                     Discard_Case : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     null;
                  end;
                  Select_Case_Kw := True;
               end if;

               --  Collect the optional expression text (everything up to CASE /
               --  WHEN / OTHERWISE / EOL / EOF), converting top-level commas to
               --  AND conjunctions in the process.
               declare
                  Collected : constant String := Collect_Select_Filter_Text (Ctx);
               begin
                  if Collected'Length > 0 then
                     Saved_Expr :=
                        SData_Core.Evaluator.Parse_Expression (Collected);
                  end if;
               end;

               -- Skip separators to see if a CASE/WHEN/OTHERWISE follows.
               loop
                  Tok_Local := Peek_Next_Token (Ctx.Lex_Ctx);
                  exit when Tok_Local.Kind /= Token_Newline and then Tok_Local.Kind /= Token_Colon;
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               end loop;

               --  EOF here means SELECT appeared at end of input with no CASE following.
               --  In interactive mode the REPL catches this and waits for more input;
               --  in batch mode it means an unterminated block.
               if Tok_Local.Kind = Token_EOF then
                  raise Incomplete_Statement;
               end if;

               Is_Block := Tok_Local.Kind = Token_CASE or else
                           Tok_Local.Kind = Token_WHEN or else
                           Tok_Local.Kind = Token_OTHERWISE;

               if Select_Case_Kw and then not Is_Block then
                  raise Script_Error with
                     "SELECT CASE must be followed by CASE, WHEN or OTHERWISE at line"
                     & Tok_Local.Line'Image;
               end if;

               if not Is_Block then
                  -- Record filter form: SELECT <expr>
                  -- (Top-level commas were already converted to AND conjunctions
                  --  by Collect_Select_Filter_Text, so no further comma loop is
                  --  needed here.)
                  Stmt := new Statement (Stmt_SELECT_FILTER);
                  Stmt.Expr := Saved_Expr;
               else
                  -- Control structure form: SELECT [<expr>] CASE...
                  Stmt := new Statement (Stmt_SELECT);
                  Stmt.Selector := Saved_Expr;
                  
                  loop
                     exit when Tok_Local.Kind = Token_END;
                     if Tok_Local.Kind = Token_EOF then
                        raise Incomplete_Statement;
                     end if;
                     
                     if Tok_Local.Kind = Token_CASE or else Tok_Local.Kind = Token_WHEN then
                        declare
                           Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Branch : constant Case_Branch := new Case_Branch_Node;
                           LP : constant Boolean := Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Left_Paren;
                        begin
                           if LP then
                              declare Discard_LP : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                           end if;

                           declare
                              Last_Cond : Expression_List := null;
                           begin
                              loop
                                 declare
                                    E : constant Expression_Access := Parse_Required_Expression (Ctx, "after CASE/WHEN");
                                    L : constant Expression_List := new Expression_List_Node'(Expr => E, Next => null, others => <>);
                                 begin
                                    if Branch.Conditions = null then Branch.Conditions := L; else Last_Cond.Next := L; end if;
                                    Last_Cond := L;
                                 end;
                                 exit when Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Comma;
                                 declare Discard_Comma : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                              end loop;
                           end;

                           if LP then
                              declare
                                 Closer : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                              begin
                                 if Closer.Kind /= Token_Right_Paren then
                                    raise Script_Error with
                                       "Expected ')' after CASE conditions at line"
                                       & Closer.Line'Image;
                                 end if;
                              end;
                           end if;

                           Branch.Branch_Body := Parse_Select_Body (Ctx);
                           if First_Branch = null then First_Branch := Branch; else Last_Branch.Next := Branch; end if;
                           Last_Branch := Branch;
                        end;
                     elsif Tok_Local.Kind = Token_OTHERWISE then
                        declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        begin Stmt.Otherwise_Part := Parse_Select_Body (Ctx); end;
                     else
                        -- Should not happen due to exit when Tok_Local.Kind not case/end
                        declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                     end if;

                     -- Skip separators for next iteration.
                     loop
                        Tok_Local := Peek_Next_Token (Ctx.Lex_Ctx);
                        exit when Tok_Local.Kind /= Token_Newline and then Tok_Local.Kind /= Token_Colon;
                        declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                     end loop;
                  end loop;

                  declare
                     End_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if End_Tok.Kind /= Token_END then
                        raise Script_Error with
                           "Expected END after SELECT at line" & End_Tok.Line'Image;
                     end if;
                  end;
                  if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_SELECT then
                     declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                  end if;
                  Stmt.Branches := First_Branch;
               end if;
               end if; --  end else (not Token_ALL)
            end;

         when Token_SORT | Token_BY =>
            Stmt := new Statement ((if Tok.Kind = Token_SORT then Stmt_SORT else Stmt_BY));
            Stmt.Sort_Vars := Parse_Variable_List (Ctx);

         when Token_AGGREGATE =>
            Stmt := new Statement (Stmt_AGGREGATE);
            Parse_AGGREGATE (Ctx, Stmt);

         when Token_TRANSPOSE =>
            Stmt := new Statement (Stmt_TRANSPOSE);
            Parse_TRANSPOSE (Ctx, Stmt);

         when Token_STATS =>
            Stmt := new Statement (Stmt_STATS);
            Parse_STATS (Ctx, Stmt);

         when Token_TABLES =>
            Stmt := new Statement (Stmt_TABLES);
            Parse_TABLES (Ctx, Stmt);

         when Token_DELETE =>
            --  Bare DELETE: deferred, marks current record for deletion
            --  (issue #63 / ADR-054 -- formerly also matched DELETE n[-m]
            --  here via lookahead; that program-buffer command is now
            --  spelled REMOVE n[-m], see Token_REMOVE below, so DELETE
            --  unconditionally means this). A migration-specific hint for
            --  the single most likely pre-#63 mistake: DELETE followed by
            --  a number used to mean the program-buffer command.
            if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Numeric_Literal then
               raise Script_Error with
                 "DELETE takes no argument (it deletes the current record); "
                 & "to remove program-buffer line(s), use REMOVE n[-m] instead";
            end if;
            Stmt := new Statement (Stmt_DELETE);

         when Token_REMOVE =>
            --  REMOVE n[-m]: immediate program-buffer deletion (issue #63 /
            --  ADR-054: renamed from DELETE n[-m] to resolve the keyword
            --  overload with Stmt_DELETE above).
            declare
               Num_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               From_Num : Positive;
            begin
               --  Num_Tok.Kind must be checked before Real'Value: a .i/.n
               --  literal (Token_Infinity/Token_NaN, issue #71) carries no
               --  text, so an unconditional Real'Value on it would raise an
               --  uncaught Constraint_Error instead of a clean parse error.
               if Num_Tok.Kind /= Token_Numeric_Literal then
                  raise Script_Error with
                    "REMOVE requires a program-buffer line number; "
                    & "Infinity/NaN literals (.i, .n) are not valid here";
               end if;
               From_Num := Positive (Real'Value (Num_Tok.Text (1 .. Num_Tok.Length)));
               Stmt := new Statement (Stmt_PROGRAM_REMOVE);
               Stmt.Remove_From := From_Num;
               Stmt.Remove_To   := From_Num;
               declare
                  Maybe_Minus : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
               begin
                  if Maybe_Minus.Kind = Token_Minus then
                     declare
                        Ignored  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        To_Tok   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        pragma Unreferenced (Ignored);
                     begin
                        if To_Tok.Kind /= Token_Numeric_Literal then
                           raise Script_Error with
                             "REMOVE requires a program-buffer line number; "
                             & "Infinity/NaN literals (.i, .n) are not valid here";
                        end if;
                        Stmt.Remove_To := Positive (Real'Value (To_Tok.Text (1 .. To_Tok.Length)));
                     end;
                  end if;
               end;
            end;

         when Token_INSERT =>
            --  INSERT [ n | $ ] — set the program-buffer insertion cursor.
            --  Numeric n -> after line n (0 = beginning).  $ or nothing -> end.
            Stmt := new Statement (Stmt_PROGRAM_INSERT);
            declare
               Next_Tok : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
            begin
               if Next_Tok.Kind = Token_Numeric_Literal then
                  declare
                     Num_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     Stmt.Insert_At_End := False;
                     Stmt.Insert_Line   :=
                        Natural (Real'Value (Num_Tok.Text (1 .. Num_Tok.Length)));
                  end;
               elsif Next_Tok.Kind = Token_Minus then
                  --  Negative argument (e.g. INSERT -3): consume the '-' and the
                  --  following number (if any) so they do not dangle, and flag
                  --  the statement invalid for a runtime warning (Task 2).
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin null; end;
                  if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Numeric_Literal then
                     declare Discard2 : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     begin null; end;
                  end if;
                  Stmt.Insert_At_End := False;
                  Stmt.Insert_Bad    := True;
               elsif Next_Tok.Kind = Token_Dollar then
                  --  Consume the $; end-of-buffer is the default.
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin null; end;
                  Stmt.Insert_At_End := True;
               else
                  --  Bare INSERT — end of buffer.
                  Stmt.Insert_At_End := True;
               end if;
            end;

         when Token_BREAK =>
            declare
               S : constant Statement_Access :=
                  new Statement (Stmt_BREAK);
            begin
               S.Expr := null;
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_WHEN then
                  declare
                     Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     pragma Unreferenced (Discard);
                  begin
                     S.Expr := Parse_Required_Expression (Ctx, "after BREAK WHEN");
                  end;
               end if;
               Stmt := S;
            end;

         when Token_WRITE =>
            Stmt := new Statement (Stmt_WRITE);
            --  Optional target list: WRITE [target [, target ...]]
            --  Each target is an identifier (alias) or implicitly a filename.
            --  Empty list (bare WRITE) preserves legacy semantics (write to all
            --  registered SAVE targets).
            declare
               Peeked : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
            begin
               if Is_Identifier_Token (Peeked) then
                  Stmt.Write_Targets := Parse_Variable_List (Ctx);
               end if;
            end;

         when Token_RSEED =>
            Stmt := new Statement (Stmt_RSEED);
            Stmt.Seed_Expr := Parse_Required_Expression (Ctx, "after RSEED");

         when Token_OUTPUT =>
            declare
               Tok_Next : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
            begin
               Stmt := new Statement (Stmt_OUTPUT);
               if Tok_Next.Kind = Token_String_Literal or else
                  Is_Identifier_Token (Tok_Next) or else
                  (Tok_Next.Kind >= Token_USE and then Tok_Next.Kind <= Token_STEP) then
                  declare
                     File_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  begin
                     Stmt.File_Len := File_Tok.Length;
                     Stmt.File_Path (1 .. File_Tok.Length) := File_Tok.Text (1 .. File_Tok.Length);
                     -- Rule: Unquoted filenames converted to uppercase
                     if File_Tok.Kind /= Token_String_Literal then
                        for I in 1 .. Stmt.File_Len loop
                           Stmt.File_Path (I) := To_Upper (Stmt.File_Path (I));
                        end loop;
                     end if;
                  end;
               else
                  Stmt.File_Len := 0; -- Cancel output redirection
               end if;
               -- Parse OUTPUT-specific flags: /FMT= and /CHARSET=
               loop
                  declare P : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if P.Kind = Token_Slash then
                        declare
                           Discard   : Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Flag_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Flag_Name : constant String := To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
                        begin
                           Discard := Peek_Next_Token (Ctx.Lex_Ctx);
                           if Discard.Kind = Token_Equal then
                              Discard := Get_Next_Token (Ctx.Lex_Ctx);
                              declare
                                 Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                                 Val_Str : constant String := To_Upper (Val_Tok.Text (1 .. Val_Tok.Length));
                              begin
                                 if Flag_Name = "FMT" then
                                    declare
                                       L : constant Natural := Natural'Min (Val_Str'Length, 8);
                                    begin
                                       Stmt.Output_FMT_Val (1 .. L) := Val_Str (Val_Str'First .. Val_Str'First + L - 1);
                                       Stmt.Output_FMT_Len := L;
                                    end;
                                 elsif Flag_Name = "CHARSET" then
                                    declare
                                       Name : constant String := Join_Charset_Tokens (Ctx, Val_Tok);
                                       Len  : constant Natural := Natural'Min (Name'Length, Max_Charset_Len);
                                    begin
                                       Stmt.Output_CHARSET_Val (1 .. Len) := Name (Name'First .. Name'First + Len - 1);
                                       Stmt.Output_CHARSET_Len := Len;
                                    end;
                                 else
                                    raise Script_Error with
                                       "OUTPUT: unknown option /" & Flag_Name
                                       & " at line" & Flag_Tok.Line'Image;
                                 end if;
                              end;
                           else
                              raise Script_Error with
                                 "OUTPUT: option /" & Flag_Name
                                 & " requires =value at line" & Flag_Tok.Line'Image;
                           end if;
                        end;
                     else exit; end if;
                  end;
               end loop;
            end;

         when Token_ECHO =>
            --  Peek first (mirrors Token_REPEAT's idiom above): validate
            --  before allocating Stmt or consuming the token, so an invalid
            --  or missing argument raises a clean error instead of being
            --  silently swallowed and treated as OFF, doesn't leak the
            --  Statement node, and leaves the offending token in the stream
            --  rather than consuming it as part of this malformed statement.
            declare
               Peek_Tok   : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
               Peek_Upper : constant String :=
                  To_Upper (Peek_Tok.Text (1 .. Peek_Tok.Length));
            begin
               if Peek_Upper /= "ON" and then Peek_Upper /= "OFF" then
                  raise Script_Error with "ECHO requires ON or OFF";
               end if;
               declare
                  Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  pragma Unreferenced (Val_Tok);
               begin
                  Stmt := new Statement (Stmt_ECHO);
                  Stmt.Echo_State := Peek_Upper = "ON";
               end;
            end;

         when Token_DIGITS =>
            declare
               Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
            begin
               Stmt := new Statement (Stmt_DIGITS);
               Stmt.Digits_Count := Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
            end;

         when Token_OPTIONS =>
            declare
               Peek : constant Token_Kind := Peek_Next_Token (Ctx.Lex_Ctx).Kind;
            begin
               Stmt := new Statement (Stmt_OPTIONS);
               if Peek /= Token_Newline and then Peek /= Token_EOF then
                  declare
                     Key_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     Key_Str : constant String :=
                        To_Upper (Key_Tok.Text (1 .. Key_Tok.Length));
                     --  A character-set name may span tokens (UTF-8, UTF-16LE).
                     Val_Str : constant String :=
                        (if To_Upper (Key_Tok.Text (1 .. Key_Tok.Length)) = "CHARSET"
                         then Join_Charset_Tokens (Ctx, Val_Tok)
                         else Val_Tok.Text (1 .. Val_Tok.Length));
                     K_Len   : constant Natural :=
                        Natural'Min (Key_Tok.Length, Max_Name_Len);
                     V_Len   : constant Natural :=
                        Natural'Min (Val_Str'Length, 256);
                  begin
                     if Val_Tok.Kind = Token_Minus then
                        raise Script_Error with
                           "OPTIONS " & Key_Str & ": value must not be negative at line"
                           & Val_Tok.Line'Image;
                     end if;
                     Stmt.Options_Key (1 .. K_Len) := Key_Str (Key_Str'First .. Key_Str'First + K_Len - 1);
                     Stmt.Options_Key_Len := K_Len;
                     Stmt.Options_Val (1 .. V_Len) := Val_Str (Val_Str'First .. Val_Str'First + V_Len - 1);
                     Stmt.Options_Val_Len := V_Len;
                  end;
               end if;
               --  Options_Key_Len = 0 means bare OPTIONS — display current values.
            end;

         when Token_RENAME =>
            Stmt := new Statement (Stmt_RENAME);
            Stmt.Rename_Pairs := Parse_Rename_List (Ctx);

         when Token_RUN =>
            Stmt := new Statement (Stmt_RUN);

         when Token_IF =>
            --  Delegate to Parse_If_Statement (IF token already consumed).
            Stmt := Parse_If_Statement (Ctx);

         when Token_WHILE =>
            Stmt := new Statement (Stmt_WHILE);
            Stmt.While_Cond := Parse_Required_Expression (Ctx, "after WHILE");
            Stmt.While_Body := Parse_Block (Ctx, Token_WEND);

         when Token_FOR =>
            Stmt := new Statement (Stmt_FOR);
            declare
               Var_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
               Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); -- '='
            begin
               Stmt.For_Var_Len := Var_Tok.Length;
               Stmt.For_Var (1 .. Var_Tok.Length) := Identifier_Text (Var_Tok);
               Stmt.For_Start := Parse_Required_Expression (Ctx, "after FOR variable =");
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_TO then
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               end if;
               Stmt.For_End := Parse_Required_Expression (Ctx, "as the FOR end value");
               if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_STEP then
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
                  Stmt.For_Step := Parse_Required_Expression (Ctx, "after STEP");
               end if;
               Stmt.For_Body := Parse_Block (Ctx, Token_NEXT);
               
               --  Skip the optional variable name after NEXT.
               if Is_Identifier_Token (Peek_Next_Token (Ctx.Lex_Ctx)) then
                  declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
               end if;
            end;

         when Token_DISPLAY =>
            Stmt := new Statement (Stmt_DISPLAY);
            --  Optional bare variable list (stops at '/' or end of
            --  statement), then optional slash-options -- modeled directly
            --  on Parse_STATS's own structure (the closest existing
            --  precedent: STATS also parses an optional bare leading
            --  varlist before its own slash-options).
            Stmt.Display_Vars := Parse_Variable_List (Ctx);

            loop
               Skip_Continuation_Comma (Ctx);
               exit when Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Slash;
               declare
                  Discard   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '/'
                  Flag_Tok  : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                  Flag_Name : constant String :=
                    To_Upper (Flag_Tok.Text (1 .. Flag_Tok.Length));
                  pragma Unreferenced (Discard);
               begin
                  if Flag_Name = "FIRST" or else Flag_Name = "LAST" then
                     --  /FIRST and /LAST may both be given in one statement
                     --  (user-directed revision, mid-implementation: a
                     --  "head + tail" union, not mutually exclusive -- see
                     --  ADR-078 and Display_Table's Compute_Display_Order).
                     --  A duplicate of the SAME flag ("/FIRST=5 /FIRST=3")
                     --  is still rejected -- a different mistake from
                     --  giving both flags, and one that deserves its own,
                     --  correctly-worded message rather than a mutual-
                     --  exclusion message that no longer even applies
                     --  (found during code review: the original combined
                     --  check reported a confusing "/FIRST and /LAST may
                     --  not both be specified" even for a same-flag
                     --  duplicate, which was simply wrong; removing the
                     --  mutual-exclusion rule entirely per this revision
                     --  makes that specific wording moot too, but the
                     --  underlying "don't silently accept a repeated
                     --  option" principle still holds).
                     if (Flag_Name = "FIRST" and then Stmt.Has_First_N)
                       or else (Flag_Name = "LAST" and then Stmt.Has_Last_N)
                     then
                        raise Script_Error with
                          "DISPLAY: /" & Flag_Name & " may be specified at most once";
                     end if;
                     if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                        raise Script_Error with
                          "DISPLAY: expected '=' after /" & Flag_Name;
                     end if;
                     declare
                        Eq   : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '='
                        Peek : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
                        pragma Unreferenced (Eq);
                     begin
                        if Peek.Kind = Token_Minus then
                           raise Script_Error with
                             "DISPLAY: /" & Flag_Name & "= requires a non-negative integer";
                        end if;
                        declare
                           Val_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           N       : Natural;
                        begin
                           begin
                              N := Natural'Value (Val_Tok.Text (1 .. Val_Tok.Length));
                           exception
                              when Constraint_Error =>
                                 raise Script_Error with
                                   "DISPLAY: /" & Flag_Name & "= requires a non-negative integer";
                           end;
                           if Flag_Name = "FIRST" then
                              Stmt.Has_First_N := True;
                              Stmt.First_N     := N;
                           else
                              Stmt.Has_Last_N := True;
                              Stmt.Last_N     := N;
                           end if;
                        end;
                     end;
                  elsif Flag_Name = "BY" then
                     if Stmt.Display_By_Vars /= null then
                        raise Script_Error with "DISPLAY: /BY may be specified at most once";
                     end if;
                     if Peek_Next_Token (Ctx.Lex_Ctx).Kind /= Token_Equal then
                        raise Script_Error with "DISPLAY: expected '=' after /BY";
                     end if;
                     declare
                        Eq : constant Token := Get_Next_Token (Ctx.Lex_Ctx);  --  '='
                        pragma Unreferenced (Eq);
                     begin
                        Stmt.Display_By_Vars := Parse_Variable_List (Ctx);
                     end;
                     if Stmt.Display_By_Vars = null then
                        raise Script_Error with
                          "DISPLAY: /BY= requires at least one variable";
                     end if;
                  else
                     raise Script_Error with "DISPLAY: unknown option '/" & Flag_Name & "'";
                  end if;
               end;
            end loop;

         when Token_END | Token_QUIT | Token_NAMES | Token_LIST | Token_NEW | Token_HELP =>
            declare
               K : constant Statement_Kind := (if Tok.Kind = Token_END then Stmt_END
                                             elsif Tok.Kind = Token_QUIT then Stmt_QUIT
                                             elsif Tok.Kind = Token_NEW then Stmt_NEW
                                             elsif Tok.Kind = Token_HELP then Stmt_HELP
                                             elsif Tok.Kind = Token_LIST then Stmt_LIST
                                             else Stmt_NAMES);
            begin
               Stmt := new Statement (K);
               if K = Stmt_HELP then
                  declare
                     Next_T : constant Token := Peek_Next_Token (Ctx.Lex_Ctx);
                  begin
                     if Next_T.Kind = Token_Slash then
                        declare
                           Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                           Arg_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        begin
                           if To_Upper(Arg_Tok.Text(1..Arg_Tok.Length)) = "ALL" then
                              Stmt.Var_Len := 4;
                              Stmt.Var_Name (1 .. 4) := "/ALL";
                           end if;
                        end;
                     elsif Next_T.Kind /= Token_Newline and then Next_T.Kind /= Token_Colon and then 
                           Next_T.Kind /= Token_EOF then
                        declare
                           Arg_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                        begin
                           Stmt.Var_Len := (if Arg_Tok.Length > Max_Name_Len then Max_Name_Len else Arg_Tok.Length);
                           Stmt.Var_Name (1 .. Stmt.Var_Len) := Arg_Tok.Text (1 .. Stmt.Var_Len);
                        end;
                     else
                        Stmt.Var_Len := 0;
                     end if;
                  end;
               elsif K = Stmt_NEW
                  and then Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Slash
               then
                  --  NEW /PROGRAM: clears only the queued program. Mirrors
                  --  HELP /ALL's parsing.
                  declare
                     Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     Arg_Tok : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                     pragma Unreferenced (Discard);
                  begin
                     if To_Upper (Arg_Tok.Text (1 .. Arg_Tok.Length)) = "PROGRAM" then
                        Stmt.Program_Only := True;
                     else
                        raise Script_Error with
                           "Expected PROGRAM after '/' in NEW statement at line"
                           & Arg_Tok.Line'Image;
                     end if;
                  end;
               end if;
            end;

         when Token_REM =>
            --  REM (or its "--" alias, already converted by the lexer) introduces
            --  a comment that runs to end-of-line.  The lexer consumes the rest of
            --  the token text as the REM token itself, so skipping it and parsing
            --  the next statement is all that is needed here.
            return Parse_Statement (Ctx);

         when others =>
            raise Script_Error with
               "Unrecognized command """
               --  Punctuation tokens (a "/", a stray ",") carry no text of
               --  their own; name them rather than printing an empty pair of
               --  quotes.
               & (if Tok.Length = 0 then Token_To_String (Tok)
                  else Tok.Text (1 .. Tok.Length)) &
               """ at line " & Tok.Line'Image & " — type HELP for a list of commands";
      end case;

      --  Statement terminator rule (ADR-080): a statement must be followed by
      --  a newline, a colon, or the end of input -- or by a keyword that
      --  closes or continues the block it sits in.  Anything else is a second
      --  statement run onto this line without a colon.  A comma that ends the
      --  line only marks that the next line is joined on, so it is skipped
      --  and what follows it is checked: "LET X = 1," / "PRINT X" is
      --  "LET X = 1 PRINT X", an error, while a comma before a blank line or
      --  the end of input joins nothing and is harmless.  A comma in the
      --  middle of a line is never a separator between statements, so it is
      --  not skipped and fails the check below.  A statement that already
      --  consumed its own newline or colon (SELECT scans past separators
      --  looking for CASE, for one) is finished, and what is peeked now
      --  starts the next line.
      if Last_Token_Kind (Ctx.Lex_Ctx) not in Token_Newline | Token_Colon then
         declare
            Follower : Token := Peek_Next_Token (Ctx.Lex_Ctx);
         begin
            if Follower.Kind = Token_Comma and then Follower.Continuation then
               declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx);
                       pragma Unreferenced (Discard);
               begin null; end;
               Follower := Peek_Next_Token (Ctx.Lex_Ctx);
            end if;
            if Follower.Kind not in Token_Newline | Token_Colon | Token_EOF
                 --  Block structure: the terminators Parse_If_Body,
                 --  Parse_Select_Body and the FOR/WHILE/DO Parse_Block
                 --  callers look for, plus the inline IF's ELSE/ELSEIF.
                 | Token_ELSE | Token_ELSEIF | Token_END | Token_NEXT
                 | Token_WEND | Token_UNTIL | Token_CASE | Token_WHEN
                 | Token_OTHERWISE
            then
               raise Script_Error with
                  "syntax error: unexpected """
                  & Token_To_String (Follower)
                  & """ after statement at line" & Follower.Line'Image;
            end if;
         end;
      end if;

      if Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Colon or else Peek_Next_Token (Ctx.Lex_Ctx).Kind = Token_Newline then
         declare Discard : constant Token := Get_Next_Token (Ctx.Lex_Ctx); begin null; end;
      end if;

      return Stmt;
   exception
      --  A numeric operand that does not parse or does not fit (an Ada
      --  'Value or range check failing) is a user error, not a crash (F18, F33).
      when Constraint_Error =>
         raise Script_Error with
            "invalid number or value out of range in statement at line"
            & Tok.Line'Image;
   end Parse_Statement;

   -------------------
   -- Parse_Program --
   -------------------
   function Parse_Program (Ctx : in out Parser_Context) return Statement_Access is
      First, Current, New_Stmt : Statement_Access := null;
   begin
      loop
         New_Stmt := Parse_Statement (Ctx);
         exit when New_Stmt = null;
         if First = null then First := New_Stmt; Current := New_Stmt;
         else Current.Next := New_Stmt; Current := New_Stmt; end if;
      end loop;
      return First;
   end Parse_Program;

   -------------------------------
   -- Ended_With_Continuation --
   -------------------------------
   function Ended_With_Continuation (Ctx : Parser_Context) return Boolean is
   begin
      return SData.Lexer.Ended_With_Continuation (Ctx.Lex_Ctx);
   end Ended_With_Continuation;

end SData.Parser;