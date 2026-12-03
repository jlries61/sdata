--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling;  use Ada.Characters.Handling;
with Ada.Strings.Unbounded;    use Ada.Strings.Unbounded;

package body SData.Lexer is

   --  Append one character to a token's text.  Every accumulation site goes
   --  through here so that an over-long token reports itself instead of
   --  failing an index check: a raw CONSTRAINT_ERROR naming a lexer source
   --  line is exactly the kind of internal leak ADR-082 removed from this
   --  same file, and it was reachable from ordinary input (any string
   --  literal longer than Max_Token_Len, e.g. a wide /TYPES= list).
   --  Patching the ten call sites individually would have left the next one
   --  added to bring the crash back.
   function Full_Text (T : Token) return String is
   begin
      return T.Text (1 .. T.Length) & Ada.Strings.Unbounded.To_String (T.Extra);
   end Full_Text;

   procedure Append_Char (T : in out Token; C : Character) is
   begin
      if T.Length >= Max_Token_Len and then T.Kind = Token_String_Literal then
         --  A long string literal (F40): the tail lives in Extra.
         if Ada.Strings.Unbounded.Length (T.Extra) + Max_Token_Len
              >= Max_String_Literal_Len
         then
            raise Script_Error with
               "string literal longer than" & Max_String_Literal_Len'Image &
               " characters at line" & T.Line'Image;
         end if;
         Ada.Strings.Unbounded.Append (T.Extra, C);
         return;
      end if;
      if T.Length >= Max_Token_Len then
         raise Script_Error with
            "token longer than" & Max_Token_Len'Image &
            " characters at line" & T.Line'Image;
      end if;
      T.Length := T.Length + 1;
      T.Text (T.Length) := C;
   end Append_Char;

   ------------------
   -- Initialize --
   ------------------
   --  Prepares the lexer with the input source code.
   procedure Initialize (Ctx : in out Lexer_Context; Source : String) is
      --  A UTF-8 byte-order mark (Windows editors write one at the start of
      --  a script) is not part of the program text (F43).
      Skip : constant Natural :=
        (if Source'Length >= 3
           and then Source (Source'First) = Character'Val (16#EF#)
           and then Source (Source'First + 1) = Character'Val (16#BB#)
           and then Source (Source'First + 2) = Character'Val (16#BF#)
         then 3 else 0);
   begin
      Ctx.Source     := To_Unbounded_String (Source (Source'First + Skip .. Source'Last));
      Ctx.Source_Len := Source'Length - Skip;
      Ctx.Pos := 1;
      Ctx.Line := 1;
      Ctx.Column := 1;
      Ctx.Has_Peeked := False;
      Ctx.Continued_At_EOF := False;
      Ctx.Last_Kind := Token_Newline;
   end Initialize;

   -----------------------
   -- Is_End_Of_Source --
   -----------------------
   function Is_End_Of_Source (Ctx : Lexer_Context) return Boolean is
   begin
      return Ctx.Pos > Ctx.Source_Len;
   end Is_End_Of_Source;

   ------------------
   -- Current_Char --
   ------------------
   function Current_Char (Ctx : Lexer_Context) return Character is
   begin
      if Is_End_Of_Source (Ctx) then
         return ASCII.NUL;
      else
         return Element (Ctx.Source, Ctx.Pos);
      end if;
   end Current_Char;

   -------------
   -- Advance --
   -------------
   --  Moves the read pointer forward by one character and updates line/column.
   procedure Advance (Ctx : in out Lexer_Context) is
   begin
      if not Is_End_Of_Source (Ctx) then
         if Element (Ctx.Source, Ctx.Pos) = ASCII.LF then
            --  Newline reached, increment line and reset column.
            Ctx.Line := Ctx.Line + 1;
            Ctx.Column := 1;
         else
            Ctx.Column := Ctx.Column + 1;
         end if;
         Ctx.Pos := Ctx.Pos + 1;
      end if;
   end Advance;

   ------------------------------------------------------------------
   --  Continuation-line helpers (ADR-072, ADR-080).  A comma that ends
   --  a line continues the statement onto the next physical line; these
   --  decide how far that continuation reaches.
   ------------------------------------------------------------------

   --  Skips spaces, tabs and carriage returns -- never a line feed, so the
   --  caller can tell a blank line (LF next) from a line with content.
   procedure Skip_Blanks (Ctx : in out Lexer_Context) is
   begin
      while not Is_End_Of_Source (Ctx)
        and then Current_Char (Ctx) in ' ' | ASCII.HT | ASCII.CR
      loop
         Advance (Ctx);
      end loop;
   end Skip_Blanks;

   --  True when the read pointer is at the start of a "--" comment.
   function At_Comment (Ctx : Lexer_Context) return Boolean is
   begin
      return not Is_End_Of_Source (Ctx)
        and then Current_Char (Ctx) = '-'
        and then Ctx.Pos < Ctx.Source_Len
        and then Element (Ctx.Source, Ctx.Pos + 1) = '-';
   end At_Comment;

   --  Advances to the LF that ends the current line (or to end of source),
   --  without consuming it.
   procedure Skip_To_Line_End (Ctx : in out Lexer_Context) is
   begin
      while not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) /= ASCII.LF loop
         Advance (Ctx);
      end loop;
   end Skip_To_Line_End;

   --  Called just after the LF that follows a continuation comma has been
   --  consumed.  Skips the lines that are invisible to the statement -- a
   --  comment-only line, or a line holding nothing but a comma (ADR-072
   --  keeps swallowing that) -- and stops at the first of:
   --    * a blank (whitespace-only) line: the statement ends there, so the
   --      blank line's LF is left in place to be returned as an ordinary
   --      Token_Newline (ADR-080, D2);
   --    * end of source: a dangling continuation (the REPL keeps prompting);
   --    * a line with real content, positioned at its first character.
   procedure Skip_Continuation_Lines (Ctx : in out Lexer_Context) is
   begin
      loop
         Skip_Blanks (Ctx);
         if Is_End_Of_Source (Ctx) or else Current_Char (Ctx) = ASCII.LF then
            return;
         elsif At_Comment (Ctx) then
            Skip_To_Line_End (Ctx);
            Advance (Ctx);  -- the comment line's own LF
         elsif Current_Char (Ctx) = ',' then
            declare
               Saved_Pos  : constant Positive := Ctx.Pos;
               Saved_Col  : constant Positive := Ctx.Column;
               Saved_Line : constant Positive := Ctx.Line;
            begin
               Advance (Ctx);
               Skip_Blanks (Ctx);
               if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = ASCII.LF then
                  Advance (Ctx);  -- a comma-only line: swallow it and go on
               else
                  --  The comma starts a line that has more on it, so it is
                  --  content, not a bare continuation mark: put it back.
                  Ctx.Pos := Saved_Pos;
                  Ctx.Column := Saved_Col;
                  Ctx.Line := Saved_Line;
                  return;
               end if;
            end;
         else
            return;
         end if;
      end loop;
   end Skip_Continuation_Lines;

   ----------------------------
   -- Get_Next_Token_Internal --
   ----------------------------
   --  The core logic of the lexer. Skips whitespace and comments, 
   --  and identifies the next token.
   --  E-notation tail of a numeric literal (F49): if the cursor is on E/e
   --  followed by an optional sign and at least one digit, consume it into
   --  T; otherwise leave the cursor and T untouched (so "1e" is the literal 1
   --  then the identifier e, as before).  Shared by the digit-led and the
   --  leading-dot (.5e3) branches.
   procedure Scan_Exponent (Ctx : in out Lexer_Context; T : in out Token) is
      Saved_Pos : constant Positive := Ctx.Pos;
      Saved_Len : constant Natural  := T.Length;
   begin
      if Is_End_Of_Source (Ctx)
         or else not (Current_Char (Ctx) = 'E' or else Current_Char (Ctx) = 'e')
      then
         return;
      end if;
      Append_Char (T, Current_Char (Ctx));
      Advance (Ctx);
      if not Is_End_Of_Source (Ctx)
         and then (Current_Char (Ctx) = '+' or else Current_Char (Ctx) = '-')
      then
         Append_Char (T, Current_Char (Ctx));
         Advance (Ctx);
      end if;
      if not Is_End_Of_Source (Ctx) and then Is_Digit (Current_Char (Ctx)) then
         while not Is_End_Of_Source (Ctx) and then Is_Digit (Current_Char (Ctx)) loop
            Append_Char (T, Current_Char (Ctx));
            Advance (Ctx);
         end loop;
      else
         Ctx.Pos := Saved_Pos;
         T.Length := Saved_Len;
      end if;
   end Scan_Exponent;

   function Get_Next_Token_Internal (Ctx : in out Lexer_Context) return Token is
      T : Token;
      --  Captures whether the PREVIOUS call emitted a continuation comma
      --  (sdata#90 fix) -- consumed immediately so Continued_At_EOF still
      --  reports correctly if nothing follows, even though that comma was
      --  already returned as a real token last call rather than detected
      --  in this one.
      Prior_Continuation : constant Boolean := Ctx.Just_Emitted_Continuation_Comma;
   begin
      Ctx.Just_Emitted_Continuation_Comma := False;

      --  Already at end-of-source when this call starts (a *repeat* query
      --  -- e.g. the parser checking "any more statements?" after already
      --  consuming the EOF token once): nothing new to decide, and
      --  Continued_At_EOF must NOT be reset here.  It was set correctly by
      --  whichever earlier call first reached this exact end-of-source
      --  position (see below), and since Is_End_Of_Source only ever
      --  becomes true and stays true for a given buffer (Advance never
      --  moves backwards), every subsequent repeat query must leave that
      --  earlier verdict alone rather than blindly re-deriving it from
      --  this call's own (empty) local state -- sdata#90's REPL regression
      --  was exactly this: a second, later call at EOF was unconditionally
      --  resetting the flag straight back to False.
      if Is_End_Of_Source (Ctx) then
         T.Kind := Token_EOF;
         T.Line := Ctx.Line;
         T.Column := Ctx.Column;
         T.Length := 0;
         if Prior_Continuation then
            Ctx.Continued_At_EOF := True;
         end if;
         return T;
      end if;

      --  Real progress is being made (not already at EOF) -- fresh scan,
      --  clear any stale continuation-at-EOF marker from a much earlier
      --  point in this same buffer.  Re-asserted below only if *this*
      --  call consumes a trailing-comma continuation and then runs
      --  straight into end-of-source.
      Ctx.Continued_At_EOF := False;
      --  Skip whitespace and handle line continuations/comments.
      loop
         --  Skip simple whitespace.
         while not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) in ' ' | ASCII.HT | ASCII.CR loop
            Advance (Ctx);
         end loop;

         --  Handle line continuation: a comma that ends a line (design.md
         --  sec5.4, ADR-072, ADR-080).  "Ends a line" means only spaces/tabs/CR
         --  and at most one "--" comment follow it before the LF or the end of
         --  input.
         if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = ',' then
            declare
               Saved_Pos  : constant Positive := Ctx.Pos;
               Saved_Col  : constant Positive := Ctx.Column;
               Saved_Line : constant Positive := Ctx.Line;
               Found_Newline : Boolean := False;  -- comma, then LF
               At_End        : Boolean := False;  -- comma, then end of input
            begin
               Advance (Ctx); -- Consume ','
               Skip_Blanks (Ctx);
               --  A trailing comment does not cancel the continuation (D3).
               if At_Comment (Ctx) then
                  Skip_To_Line_End (Ctx);
               end if;

               if Is_End_Of_Source (Ctx) then
                  At_End := True;
               elsif Current_Char (Ctx) = ASCII.LF then
                  Advance (Ctx); -- Consume the LF
                  Found_Newline := True;
                  --  Continue over comment-only and comma-only lines, but stop
                  --  at a blank line (D2).
                  Skip_Continuation_Lines (Ctx);
               end if;

               if Found_Newline then
                  --  Continuation confirmed (sdata#90 fix): the comma is
                  --  still a real token -- return it now, at its own
                  --  source position, with Ctx already advanced past the
                  --  swallowed newline(s)/comments/extra bare continuation
                  --  commas so the *next* call resumes tokenizing right at
                  --  the real content that follows (or at the LF of the blank
                  --  line that ends the statement).  (Formerly this
                  --  discarded the comma via `goto Continue_Loop`, which
                  --  is why comma-delimited lists split across a
                  --  continuation -- USE's dataset list, function-call
                  --  arguments, KEEP=/DROP=/RENAME= lists -- lost their
                  --  separator; space-separated grammars like PRINT's
                  --  argument list never noticed, since they already
                  --  tolerate a literal comma identically to whitespace.)
                  T.Kind := Token_Comma;
                  T.Line := Saved_Line;
                  T.Column := Saved_Col;
                  T.Text (1) := ',';
                  T.Length := 1;
                  T.Continuation := True;
                  Ctx.Just_Emitted_Continuation_Comma := True;
                  return T;
               elsif At_End then
                  --  A comma, then only blanks and/or a comment, then the end
                  --  of input with no final LF (a script whose last line is
                  --  "KEEP A, -- x").  It still ends the line as far as the
                  --  parser is concerned (Continuation), but nothing follows
                  --  to be swallowed and this is not a REPL "..>" wait, so
                  --  Just_Emitted_Continuation_Comma stays clear.
                  T.Kind := Token_Comma;
                  T.Line := Saved_Line;
                  T.Column := Saved_Col;
                  T.Text (1) := ',';
                  T.Length := 1;
                  T.Continuation := True;
                  return T;
               else
                  --  Just a normal comma, backtrack to it and return it as a token later.
                  Ctx.Pos := Saved_Pos;
                  Ctx.Column := Saved_Col;
                  Ctx.Line := Saved_Line;
                  exit;
               end if;
            end;
         elsif not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '-' then
            --  Handle comments starting with '--'.
            declare
               Saved_Pos : constant Positive := Ctx.Pos;
            begin
               Advance (Ctx);
               if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '-' then
                  --  Comment detected, skip to end of line.
                  while not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) /= ASCII.LF loop
                     Advance (Ctx);
                  end loop;
                  goto Continue_Loop;
               else
                  --  Not a comment, treat as a normal minus operator later.
                  Ctx.Pos := Saved_Pos;
                  exit;
               end if;
            end;
         elsif not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = ASCII.LF then
            --  Newline reached, return it as an explicit token (statement separator).
            T.Kind := Token_Newline;
            T.Line := Ctx.Line;
            T.Column := Ctx.Column;
            T.Text (1) := ' ';
            T.Length := 1;
            Advance (Ctx);
            return T;
         else
            exit;
         end if;
         <<Continue_Loop>>
         null;
      end loop;

      T.Line := Ctx.Line;
      T.Column := Ctx.Column;
      T.Length := 0;

      if Is_End_Of_Source (Ctx) then
         T.Kind := Token_EOF;
         --  Remember if we got here only because a trailing-comma
         --  continuation was returned last call with nothing following
         --  it (Prior_Continuation); the REPL treats this as an
         --  incomplete statement awaiting its continuation line.
         Ctx.Continued_At_EOF := Prior_Continuation;
         return T;
      end if;

      declare
         C : constant Character := Current_Char (Ctx);
      begin
         --  Identify Numeric Literals.
         if Is_Digit (C) then
            T.Kind := Token_Numeric_Literal;
            while not Is_End_Of_Source (Ctx) and then (Is_Digit (Current_Char (Ctx)) or Current_Char (Ctx) = '.') loop
               Append_Char (T, Current_Char (Ctx));
               Advance (Ctx);
            end loop;
            -- E-notation: consume E/e followed by optional sign and digits.
            Scan_Exponent (Ctx, T);

         elsif Is_Letter (C) or else C = '_' then
            --  F15: a name may start with an underscore (SAS-style _TYPE_ /
            --  _FREQ_ columns, and the _NAME_$ column STATS and TRANSPOSE
            --  emit); sdata-core's expression lexer already accepted this.
            while not Is_End_Of_Source (Ctx) and then (Is_Alphanumeric (Current_Char (Ctx)) or Current_Char (Ctx) = '_' or Current_Char (Ctx) = '$' or Current_Char (Ctx) = '%' or Current_Char (Ctx) = '.') loop
               Append_Char (T, Current_Char (Ctx));
               Advance (Ctx);
            end loop;

            --  NOTE: keep SData.Reserved_Keywords
            --  (src/sdata-reserved_keywords.adb) in sync — it mirrors this
            --  bare-keyword list for the USE-time reserved-column warning.
            --  Perform keyword lookup (Case-Insensitive).
            declare
               Upper : constant String := To_Upper (T.Text (1 .. T.Length));
            begin
               if Upper = "USE" or Upper = "/USE" then T.Kind := Token_USE;
               elsif Upper = "MOCK" or Upper = "/MOCK" then T.Kind := Token_MOCK;
               elsif Upper = "SAVE" or Upper = "/SAVE" then T.Kind := Token_SAVE;
               elsif Upper = "KEEP" then T.Kind := Token_KEEP;
               elsif Upper = "DROP" then T.Kind := Token_DROP;
               elsif Upper = "HOLD" then T.Kind := Token_HOLD;
               elsif Upper = "UNHOLD" then T.Kind := Token_UNHOLD;
               elsif Upper = "NEW" then T.Kind := Token_NEW;
               elsif Upper = "IF" then T.Kind := Token_IF;
               elsif Upper = "THEN" then T.Kind := Token_THEN;
               elsif Upper = "ELSEIF" then T.Kind := Token_ELSEIF;
               elsif Upper = "ELSE" then T.Kind := Token_ELSE;
               elsif Upper = "FOR" then T.Kind := Token_FOR;
               elsif Upper = "NEXT" then T.Kind := Token_NEXT;
               elsif Upper = "WHILE" then T.Kind := Token_WHILE;
               elsif Upper = "WEND" then T.Kind := Token_WEND;
               elsif Upper = "REPEAT" then T.Kind := Token_REPEAT;
               elsif Upper = "DO" then T.Kind := Token_DO;
               elsif Upper = "UNTIL" then T.Kind := Token_UNTIL;
               elsif Upper = "SELECT" then T.Kind := Token_SELECT;
               elsif Upper = "CASE" then T.Kind := Token_CASE;
               elsif Upper = "WHEN" then T.Kind := Token_WHEN;
               elsif Upper = "OTHERWISE" then T.Kind := Token_OTHERWISE;
               elsif Upper = "SUBMIT" or Upper = "/SUBMIT" then T.Kind := Token_SUBMIT;
               elsif Upper = "LET" then T.Kind := Token_LET;
               elsif Upper = "SET" then T.Kind := Token_SET;
               elsif Upper = "UNSET" then T.Kind := Token_UNSET;
               elsif Upper = "DIM" then T.Kind := Token_DIM;
               elsif Upper = "ARRAY" then T.Kind := Token_ARRAY;
               elsif Upper = "SYSTEM" or Upper = "/SYSTEM" then T.Kind := Token_SYSTEM;
               elsif Upper = "PRINT" then T.Kind := Token_PRINT;
               elsif Upper = "NOTE" then T.Kind := Token_NOTE;
               elsif Upper = "WRITE" then T.Kind := Token_WRITE;
               elsif Upper = "OUTPUT" or Upper = "/OUTPUT" then T.Kind := Token_OUTPUT;
               elsif Upper = "ECHO" then T.Kind := Token_ECHO;
               elsif Upper = "BY" then T.Kind := Token_BY;
               elsif Upper = "AGGREGATE" then T.Kind := Token_AGGREGATE;
               elsif Upper = "TRANSPOSE" then T.Kind := Token_TRANSPOSE;
               elsif Upper = "STATS" then T.Kind := Token_STATS;
               elsif Upper = "TABLES" then T.Kind := Token_TABLES;
               elsif Upper = "SORT" then T.Kind := Token_SORT;
               elsif Upper = "RENAME" then T.Kind := Token_RENAME;
               elsif Upper = "DELETE" then T.Kind := Token_DELETE;
               elsif Upper = "REMOVE" then T.Kind := Token_REMOVE;
               elsif Upper = "RSEED" then T.Kind := Token_RSEED;
               elsif Upper = "NOT" then T.Kind := Token_NOT;
               elsif Upper = "AND" then T.Kind := Token_AND;
               elsif Upper = "OR" then T.Kind := Token_OR;
               elsif Upper = "XOR" then T.Kind := Token_XOR;
               elsif Upper = "OPTIONS" then T.Kind := Token_OPTIONS;
               elsif Upper = "DIGITS" then T.Kind := Token_DIGITS;
               elsif Upper = "FPATH" then T.Kind := Token_FPATH;
               elsif Upper = "HEADER" then T.Kind := Token_HEADER;
               elsif Upper = "ALL" or Upper = "/ALL" then T.Kind := Token_ALL;
               elsif Upper = "AS" then T.Kind := Token_AS;
               elsif Upper = "IN" then T.Kind := Token_IN;
               elsif Upper = "INTERLEAVE" then T.Kind := Token_INTERLEAVE;
               elsif Upper = "JOIN" then T.Kind := Token_JOIN;
               elsif Upper = "APPEND" then T.Kind := Token_APPEND;
               elsif Upper = "REM" then 
                  T.Kind := Token_REM;
                  -- Skip rest of line for REM command (comment).
                  while not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) /= ASCII.LF loop
                     Advance (Ctx);
                  end loop;
               elsif Upper = "HELP" then T.Kind := Token_HELP;
               elsif Upper = "END" then T.Kind := Token_END;
               elsif Upper = "QUIT" then T.Kind := Token_QUIT;
               elsif Upper = "RUN" then T.Kind := Token_RUN;
               elsif Upper = "NAMES" then T.Kind := Token_NAMES;
               elsif Upper = "LIST" then T.Kind := Token_LIST;
               elsif Upper = "INSERT" then T.Kind := Token_INSERT;
               elsif Upper = "DISPLAY" then T.Kind := Token_DISPLAY;
               elsif Upper = "TO" then T.Kind := Token_TO;
               elsif Upper = "STEP" then T.Kind := Token_STEP;
               elsif Upper = "BREAK"     then T.Kind := Token_BREAK;
               elsif Upper = "INTO"      then T.Kind := Token_INTO;
               else
                  T.Kind := Token_Identifier;
               end if;
            end;

         --  Identify String Literals.  String literals are single-line (like
         --  the backtick-quoted identifier below); a newline or EOF reached
         --  before the closing quote is a lex error (issue #88), not a
         --  silently-accepted multi-line literal or a silently-truncated one.
         elsif C = '"' then
            T.Kind := Token_String_Literal;
            Advance (Ctx); -- skip opening quote
            --  Scan to the closing quote.  A doubled quote ("") is an escaped
            --  literal " (design.md, Quote Handling): emit one " and keep
            --  scanning; a lone " terminates the string.  This handles a
            --  doubled quote at ANY position -- middle ("a""b"), start
            --  ("""x"), end ("y"""), and a string that is only an escaped
            --  quote ("""") -- and leaves the empty string ("") intact
            --  (issue #52).  The closing quote is consumed inside the loop.
            declare
               Terminated : Boolean := False;
            begin
               while not Is_End_Of_Source (Ctx)
                 and then Current_Char (Ctx) /= ASCII.LF
               loop
                  if Current_Char (Ctx) = '"' then
                     Advance (Ctx); -- consume the quote
                     if Is_End_Of_Source (Ctx)
                       or else Current_Char (Ctx) /= '"'
                     then
                        Terminated := True;
                        exit;
                     end if;
                     --  Second consecutive quote: an escaped literal ".
                     Append_Char (T, '"');
                     Advance (Ctx); -- consume it, continue within the string
                  else
                     Append_Char (T, Current_Char (Ctx));
                     Advance (Ctx);
                  end if;
               end loop;
               if not Terminated then
                  raise Script_Error with
                    "unterminated string literal at line" & T.Line'Image;
               end if;
            end;

         --  Single-quoted string literals.
         elsif C = ''' then
            T.Kind := Token_String_Literal;
            Advance (Ctx); -- skip opening quote
            while not Is_End_Of_Source (Ctx)
              and then Current_Char (Ctx) /= '''
              and then Current_Char (Ctx) /= ASCII.LF
            loop
               Append_Char (T, Current_Char (Ctx));
               Advance (Ctx);
            end loop;
            if Is_End_Of_Source (Ctx) or else Current_Char (Ctx) = ASCII.LF then
               raise Script_Error with
                 "unterminated string literal at line" & T.Line'Image;
            end if;
            Advance (Ctx); -- skip closing quote

         --  Backtick-quoted identifier: `name`. Lets users reference column
         --  names that collide with reserved keywords or contain spaces/dots.
         --  Content is verbatim (no escapes); newline or EOF before the
         --  closing backtick, or empty content, is a lex error.
         elsif C = '`' then
            Advance (Ctx); -- skip opening backtick
            while not Is_End_Of_Source (Ctx)
              and then Current_Char (Ctx) /= '`'
              and then Current_Char (Ctx) /= ASCII.LF
            loop
               Append_Char (T, Current_Char (Ctx));
               Advance (Ctx);
            end loop;
            if Is_End_Of_Source (Ctx) or else Current_Char (Ctx) = ASCII.LF then
               raise Script_Error with
                 "unterminated quoted identifier at line" & T.Line'Image;
            elsif T.Length = 0 then
               raise Script_Error with
                 "empty quoted identifier at line" & T.Line'Image;
            else
               Advance (Ctx); -- skip closing backtick
               T.Kind := Token_Quoted_Identifier;
            end if;

         --  Identify punctuation and operators.
         else
            case C is
               when '+' => T.Kind := Token_Plus; Advance (Ctx);
               when '-' => T.Kind := Token_Minus; Advance (Ctx);
               when '*' =>
                  Advance (Ctx);
                  if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '*' then
                     T.Kind := Token_Caret; Advance (Ctx);
                  else
                     T.Kind := Token_Star;
                  end if;
               when '/' => T.Kind := Token_Slash; Advance (Ctx);
               when '^' => T.Kind := Token_Caret; Advance (Ctx);
               when '=' => T.Kind := Token_Equal; Advance (Ctx);
               when '<' =>
                  Advance (Ctx);
                  if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '=' then
                     T.Kind := Token_Less_Equal; Advance (Ctx);
                  elsif not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '>' then
                     T.Kind := Token_Not_Equal; Advance (Ctx);
                  else
                     T.Kind := Token_Less;
                  end if;
               when '>' =>
                  Advance (Ctx);
                  if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '=' then
                     T.Kind := Token_Greater_Equal; Advance (Ctx);
                  else
                     T.Kind := Token_Greater;
                  end if;
               when '(' => T.Kind := Token_Left_Paren; Advance (Ctx);
               when ')' => T.Kind := Token_Right_Paren; Advance (Ctx);
               when '{' => T.Kind := Token_Left_Brace; Advance (Ctx);
               when '}' => T.Kind := Token_Right_Brace; Advance (Ctx);
               when ',' => T.Kind := Token_Comma; Advance (Ctx);
               when ';' => T.Kind := Token_Semicolon; Advance (Ctx);
               when ':' => T.Kind := Token_Colon; Advance (Ctx);
               when '$' =>
                  T.Kind := Token_Dollar;
                  T.Text (1) := '$';
                  T.Length := 1;
                  Advance (Ctx);
               when '|' =>
                  T.Kind := Token_Pipe;
                  T.Text (1) := '|';
                  T.Length := 1;
                  Advance (Ctx);
                  --  Consume a second '|' if present (e.g. DLM=||).
                  if not Is_End_Of_Source (Ctx) and then Current_Char (Ctx) = '|' then
                     T.Text (2) := '|';
                     T.Length := 2;
                     Advance (Ctx);
                  end if;
               when '.' =>
                  Advance (Ctx);
                  if not Is_End_Of_Source (Ctx)
                     and then Is_Digit (Current_Char (Ctx))
                  then
                     T.Kind := Token_Numeric_Literal;
                     T.Length := 2;
                     T.Text (1) := '0';
                     T.Text (2) := '.';
                     while not Is_End_Of_Source (Ctx)
                        and then Is_Digit (Current_Char (Ctx))
                     loop
                        Append_Char (T, Current_Char (Ctx));
                        Advance (Ctx);
                     end loop;
                     Scan_Exponent (Ctx, T);
                  elsif not Is_End_Of_Source (Ctx)
                     and then (Current_Char (Ctx) = 'i' or else Current_Char (Ctx) = 'I'
                               or else Current_Char (Ctx) = 'n' or else Current_Char (Ctx) = 'N')
                     and then (Ctx.Pos + 1 > Ctx.Source_Len
                               or else not (Is_Alphanumeric (Element (Ctx.Source, Ctx.Pos + 1))
                                            or else Element (Ctx.Source, Ctx.Pos + 1) = '_'
                                            or else Element (Ctx.Source, Ctx.Pos + 1) = '$'
                                            or else Element (Ctx.Source, Ctx.Pos + 1) = '%'))
                  then
                     --  Typed literal input syntax for IEEE 754 Infinity/NaN
                     --  (.i / -.i, .n; either case) -- issue #71. The word-
                     --  boundary lookahead keeps .info lexing unchanged
                     --  ([Token_Dot]["info" identifier]), exactly as before
                     --  this feature: the digit-check branch above already
                     --  claims '.' followed by a digit, so this arm only
                     --  narrows what used to be a bare Token_Dot followed by
                     --  a stray identifier token (already a parse error in
                     --  every context that matters).
                     T.Kind :=
                       (if Current_Char (Ctx) = 'i' or else Current_Char (Ctx) = 'I'
                        then Token_Infinity else Token_NaN);
                     Advance (Ctx); -- consume the 'i'/'n'
                  else
                     T.Kind := Token_Dot;
                  end if;
               when others =>
                  --  A character the language has no meaning for.  It used
                  --  to be skipped silently, so "LET X = 5 @ + 1" ran as
                  --  "LET X = 5 + 1" and "I#" meant "I" (design.md sec2 gives
                  --  names only the suffixes $ and %); reject it instead.
                  --  Bytes above 127 never reach here: they lex as letters.
                  declare
                     Code : constant Natural := Character'Pos (C);
                  begin
                     raise Script_Error with
                       "unexpected character "
                       & (if Code in 33 .. 126 then """" & C & """"
                          else "(code" & Natural'Image (Code) & ")")
                       & " at line" & Ctx.Line'Image;
                  end;
            end case;
         end if;
      end;

      return T;
   end Get_Next_Token_Internal;

   --------------------
   -- Get_Next_Token --
   --------------------
   function Get_Next_Token_Long (Ctx : in out Lexer_Context) return Token is
      T : Token;
   begin
      if Ctx.Has_Peeked then
         Ctx.Has_Peeked := False;
         T := Ctx.Peeked;
      else
         T := Get_Next_Token_Internal (Ctx);
      end if;
      Ctx.Last_Kind := T.Kind;
      return T;
   end Get_Next_Token_Long;

   function Get_Next_Token (Ctx : in out Lexer_Context) return Token is
      T : constant Token := Get_Next_Token_Long (Ctx);
   begin
      if Ada.Strings.Unbounded.Length (T.Extra) > 0 then
         raise Script_Error with
            "token longer than" & Max_Token_Len'Image &
            " characters at line" & T.Line'Image;
      end if;
      return T;
   end Get_Next_Token;

   ---------------------
   -- Last_Token_Kind --
   ---------------------
   function Last_Token_Kind (Ctx : Lexer_Context) return Token_Kind is
   begin
      return Ctx.Last_Kind;
   end Last_Token_Kind;

   ---------------------
   -- Peek_Next_Token --
   ---------------------
   function Peek_Next_Token (Ctx : in out Lexer_Context) return Token is
   begin
      if not Ctx.Has_Peeked then
         Ctx.Peeked := Get_Next_Token_Internal (Ctx);
         Ctx.Has_Peeked := True;
      end if;
      return Ctx.Peeked;
   end Peek_Next_Token;

   -------------------------------
   -- Ended_With_Continuation --
   -------------------------------
   function Ended_With_Continuation (Ctx : Lexer_Context) return Boolean is
   begin
      return Ctx.Continued_At_EOF;
   end Ended_With_Continuation;

end SData.Lexer;