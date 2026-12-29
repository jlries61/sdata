--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling; use Ada.Characters.Handling;
with SData_Core.Variables;

package body SData.Reserved_Keywords is

   function Set return SData_Core.Commands.Reserved_Keyword_Sets.Set is
      use SData_Core.Commands.Reserved_Keyword_Sets;
      S : SData_Core.Commands.Reserved_Keyword_Sets.Set := Empty_Set;
   begin
      --  Mirror SData.Lexer's keyword chain (bare forms, lines 246-314 of
      --  src/lexer/sdata-lexer.adb). Alphabetical for review.
      --  Slash-only forms ("/USE", "/MOCK", etc.) are excluded: a CSV column
      --  name cannot start with '/', so they pose no collision risk. Their bare
      --  equivalents (USE, MOCK, SAVE, SUBMIT, SYSTEM, OUTPUT, ALL) ARE included.
      S.Insert ("AGGREGATE");
      S.Insert ("ALL");
      S.Insert ("AND");
      S.Insert ("APPEND");
      S.Insert ("ARRAY");
      S.Insert ("AS");
      S.Insert ("BREAK");
      S.Insert ("BY");
      S.Insert ("CASE");
      S.Insert ("DELETE");
      S.Insert ("DIM");
      S.Insert ("DIGITS");
      S.Insert ("DISPLAY");
      S.Insert ("DO");
      S.Insert ("DROP");
      S.Insert ("ECHO");
      S.Insert ("ELSE");
      S.Insert ("ELSEIF");
      S.Insert ("END");
      S.Insert ("FOR");
      S.Insert ("FPATH");
      S.Insert ("HEADER");
      S.Insert ("HELP");
      S.Insert ("HOLD");
      S.Insert ("IF");
      S.Insert ("IN");
      S.Insert ("INTERLEAVE");
      S.Insert ("INTO");
      S.Insert ("INSERT");
      S.Insert ("JOIN");
      S.Insert ("KEEP");
      S.Insert ("LET");
      S.Insert ("LIST");
      S.Insert ("MOCK");
      S.Insert ("NAMES");
      S.Insert ("NEW");
      S.Insert ("NEXT");
      S.Insert ("NOT");
      S.Insert ("NOTE");
      S.Insert ("OPTIONS");
      S.Insert ("OR");
      S.Insert ("OTHERWISE");
      S.Insert ("OUTPUT");
      S.Insert ("PRINT");
      S.Insert ("QUIT");
      S.Insert ("REM");
      S.Insert ("REMOVE");
      S.Insert ("RENAME");
      S.Insert ("REPEAT");
      S.Insert ("RSEED");
      S.Insert ("RUN");
      S.Insert ("SAVE");
      S.Insert ("SELECT");
      S.Insert ("SET");
      S.Insert ("SORT");
      S.Insert ("STATS");
      S.Insert ("STEP");
      S.Insert ("SUBMIT");
      S.Insert ("SYSTEM");
      S.Insert ("TABLES");
      S.Insert ("THEN");
      S.Insert ("TO");
      S.Insert ("TRANSPOSE");
      S.Insert ("UNHOLD");
      S.Insert ("UNSET");
      S.Insert ("UNTIL");
      S.Insert ("USE");
      S.Insert ("WEND");
      S.Insert ("WHEN");
      S.Insert ("WHILE");
      S.Insert ("WRITE");
      S.Insert ("XOR");
      return S;
   end Set;

   --  Built once, at elaboration, rather than per Display_Name call.
   Keywords : constant SData_Core.Commands.Reserved_Keyword_Sets.Set := Set;

   function Display_Name (Name : String) return String is
      function Is_ASCII_Letter (C : Character) return Boolean is
        (C in 'A' .. 'Z' | 'a' .. 'z');

      --  S is a bare identifier as the lexer reads one.
      function Is_Ident (S : String) return Boolean is
      begin
         if S'Length = 0
           or else not (Is_ASCII_Letter (S (S'First))
                        or else S (S'First) = '_')
         then
            return False;
         end if;
         for C of S loop
            if not (Is_ASCII_Letter (C)
                    or else C in '0' .. '9' | '_' | '$' | '%' | '.')
            then
               return False;
            end if;
         end loop;
         return not Keywords.Contains (To_Upper (S));
      end Is_Ident;

      --  Name is typeable bare: an identifier, or an array element column
      --  base(n) that a bare subscript base(n) actually reaches (ADR-041).
      --  A shape test is not enough: USE skips registering an array whose
      --  base is also a plain column, a subscript 0 or with leading zeros
      --  names no element, and a virtual array maps n elsewhere -- so ask
      --  the array table which column base(n) resolves to.
      function Is_Bare return Boolean is
         Open : Natural := 0;
      begin
         if Is_Ident (Name) then
            return True;
         end if;
         if Name'Length < 4 or else Name (Name'Last) /= ')' then
            return False;
         end if;
         for I in Name'Range loop
            if Name (I) = '(' then
               Open := I;
               exit;
            end if;
         end loop;
         if Open = 0 or else Open + 1 > Name'Last - 1
           or else Name (Open + 1) not in '1' .. '9'
           or else Name'Last - 1 - Open > 9   --  keeps n within Integer
         then
            return False;
         end if;
         for I in Open + 1 .. Name'Last - 1 loop
            if Name (I) not in '0' .. '9' then
               return False;
            end if;
         end loop;
         declare
            Base : constant String := Name (Name'First .. Open - 1);
            N    : constant Integer :=
              Integer'Value (Name (Open + 1 .. Name'Last - 1));
            Lo, Hi : Integer;
         begin
            if not (Is_Ident (Base)
                    and then SData_Core.Variables.Has_Array (Base))
            then
               return False;
            end if;
            SData_Core.Variables.Get_Array_Bounds (Base, Lo, Hi);
            return N in Lo .. Hi
              and then To_Upper
                         (SData_Core.Variables.Get_Array_Element_Column
                            (Base, N))
                       = To_Upper (Name);
         end;
      exception
         --  A virtual array with fewer constituents than its range.
         when Constraint_Error =>
            return False;
      end Is_Bare;
   begin
      if Is_Bare then
         return Name;
      end if;
      for C of Name loop
         if C = '`' or else C = ASCII.LF or else C = ASCII.CR then
            return Name;
         end if;
      end loop;
      return "`" & Name & "`";
   end Display_Name;

end SData.Reserved_Keywords;
