with Ada.Unchecked_Deallocation;

separate (SData.Interpreter)
procedure Execute_Tables (Stmt : Statement_Access) is
   package Values renames SData_Core.Values;
   package IO     renames SData_Core.IO;
   use Ada.Strings;
   use Ada.Strings.Fixed;

   --  DIGITS-aware float formatter (ADR-076) -- replaces the old fixed-
   --  precision Fmt2 (2 decimals) / Fmt4 (4 decimals) so TABLES honors the
   --  DIGITS option the same way STATS already does via To_String_Formatted,
   --  instead of a hardcoded, TABLES-only precision.
   function Fmt (X : Real) return String is
     (Values.To_String_Formatted
        (Values.Value'(Kind => Values.Val_Numeric, Num_Val => X)));

   --  ---- counting-engine types (reused by Tasks 6-10) ----
   type Level is record
      Val   : Values.Value;
      Disp  : Unbounded_String;
      Count : Natural := 0;
   end record;
   package Level_Vectors is new Ada.Containers.Vectors (Positive, Level);

   function Is_Present (V : Values.Value; Include_Missing : Boolean)
      return Boolean is
   begin
      if V.Kind = Values.Val_Missing then
         return Include_Missing;
      end if;
      if V.Kind = Values.Val_String
        and then Ada.Strings.Unbounded.Length (V.Str_Val) = 0
      then
         return Include_Missing;
      end if;
      return True;
   end Is_Present;

   function Disp_Of (V : Values.Value) return Unbounded_String is
   begin
      if V.Kind = Values.Val_Missing
        or else (V.Kind = Values.Val_String
                 and then Ada.Strings.Unbounded.Length (V.Str_Val) = 0)
      then
         return To_Unbounded_String (".");
      end if;
      return To_Unbounded_String (Values.To_String_Formatted (V));
   end Disp_Of;

   function Numeric (V : Values.Value) return Boolean is
     (V.Kind = Values.Val_Numeric or else V.Kind = Values.Val_Integer);

   function As_Real (V : Values.Value) return Real is
     (if V.Kind = Values.Val_Integer then Real (V.Int_Val) else V.Num_Val);

   --  Value-order comparison for two levels.
   function Level_Less (A, B : Level) return Boolean is
   begin
      if Numeric (A.Val) and then Numeric (B.Val) then
         return As_Real (A.Val) < As_Real (B.Val);
      end if;
      return A.Disp < B.Disp;
   end Level_Less;

   package Level_Sorting is new Level_Vectors.Generic_Sorting
     ("<" => Level_Less);

   function Freq_Greater (A, B : Level) return Boolean is
     (if A.Count /= B.Count then A.Count > B.Count else Level_Less (A, B));
   package Freq_Sorting is new Level_Vectors.Generic_Sorting
     ("<" => Freq_Greater);

   Order_Freq      : constant Boolean := Stmt.Table_Order_Freq;
   Include_Missing : constant Boolean := Stmt.Table_MISSING;

   --  /SAVE (ADR-071).  Save_Active implies exactly one request (parser
   --  enforces).  Chisq_Buf accumulates one row per computed chi-square
   --  statistic per BY group -- deferred (not written via the Output_*
   --  staging API until after the whole group loop) because the main
   --  crosstab table occupies that same single staging area while the
   --  group loop runs; First_Phys lets the BY-var values be re-read from
   --  the (untouched) real table afterward, the same way Put_By_Header
   --  already does.
   Save_Active : constant Boolean := Stmt.Table_Save_Len > 0;
   type Chisq_Buf_Row is record
      First_Phys : Positive;
      Statistic  : Unbounded_String;
      Has_DF     : Boolean;
      DF         : Natural;
      Stat_Value : Real;
      Has_Prob   : Boolean;
      Prob       : Real;
   end record;
   package Chisq_Buf_Vectors is new Ada.Containers.Vectors (Positive, Chisq_Buf_Row);
   Chisq_Buf : Chisq_Buf_Vectors.Vector;

   --  Display-text -> Natural map, used both for O(1) level-membership during
   --  accumulation (Build_Levels) and O(1) value->index lookup on a sorted
   --  level vector (Index_Map), plus the two-way cell counts.
   package Count_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Natural,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=");

   --  ---- gathered-column cache (performance only) ----
   --
   --  Once the table has spilled to the SQLite backing store, a read of a
   --  spilled row through Get_Value loads that row's whole segment -- every
   --  column -- so each pass TABLES makes down one column re-read the entire
   --  table (55 requests over a 70-million-cell table took hours).  Instead,
   --  each crossing variable is gathered once: Prefetch_Column loads the one
   --  column in a single indexed query, and its values are copied into a
   --  local vector indexed by physical row, which every later pass (every BY
   --  group, every request naming that variable) reads in O(1).  The cache
   --  is flushed when the next request's columns would not fit in
   --  Max_Table_Cells gathered cells -- the user's own memory budget -- but
   --  a request's own columns are always gathered, so one K-way request
   --  holds K columns even past the budget (STATS likewise holds a column).
   --  It is used only when the table is large enough to have spilled
   --  (total cells >= Max_Table_Cells, an approximation: a wrong guess
   --  costs speed, never results) and the SELECT keeps at least a quarter
   --  of the rows -- for fewer, a full column read costs more than reading
   --  the selected rows (the same rule as STATS's Gather_Group_Values).
   --  Results are identical with or without the cache.
   package Value_Vectors is new Ada.Containers.Vectors (Positive, Values.Value,
                                                        Values."=");
   package Column_Caches is new Ada.Containers.Indefinite_Hashed_Maps
     (Key_Type        => String,
      Element_Type    => Value_Vectors.Vector,
      Hash            => Ada.Strings.Hash,
      Equivalent_Keys => "=",
      "="             => Value_Vectors."=");
   Cache       : Column_Caches.Map;   --  upper-cased name -> column values
   Table_Rows  : constant Natural := SData_Core.Table.Row_Count;
   Use_Cache   : Boolean :=   --  narrowed by the SELECT share below
     SData_Core.Config.Max_Table_Cells > 0
     and then Long_Long_Integer (Table_Rows)
                * Long_Long_Integer (SData_Core.Table.Column_Count)
              >= Long_Long_Integer (SData_Core.Config.Max_Table_Cells);

   --  Make every crossing variable of Req resident in Cache.
   procedure Gather_Request_Columns (Req : Table_Request) is
      Missing : Natural := 0;
      V       : Variable_List;
   begin
      if not Use_Cache then
         return;
      end if;
      V := Req.Vars;
      while V /= null loop
         if not Cache.Contains
                  (To_Upper (V.Var.Start_Name (1 .. V.Var.Start_Len)))
         then
            Missing := Missing + 1;
         end if;
         V := V.Next;
      end loop;
      if Missing = 0 then
         return;
      end if;
      if Long_Long_Integer (Natural (Cache.Length) + Missing)
           * Long_Long_Integer (Table_Rows)
         > Long_Long_Integer (SData_Core.Config.Max_Table_Cells)
      then
         Cache.Clear;
      end if;
      V := Req.Vars;
      while V /= null loop
         declare
            Name : constant String :=
              To_Upper (V.Var.Start_Name (1 .. V.Var.Start_Len));
            Col  : Value_Vectors.Vector;
         begin
            if not Cache.Contains (Name) then
               --  Fill the vector in place in the map: inserting a filled
               --  one would copy the whole column.
               Cache.Insert (Name, Col);
               SData_Core.Table.Prefetch_Column (Name);
               declare
                  Dest : Value_Vectors.Vector renames
                    Cache.Reference (Name).Element.all;
               begin
                  Dest.Reserve_Capacity
                    (Ada.Containers.Count_Type (Table_Rows));
                  for P in 1 .. Table_Rows loop
                     Dest.Append (SData_Core.Table.Get_Value (P, Name));
                  end loop;
               end;
            end if;
         end;
         V := V.Next;
      end loop;
   end Gather_Request_Columns;

   --  Value of Col at physical row P: from Cache when gathered there,
   --  otherwise straight from the table.
   function Cell (P : Positive; Col : String) return Values.Value is
   begin
      if Use_Cache then
         declare
            Cur : constant Column_Caches.Cursor := Cache.Find (To_Upper (Col));
         begin
            if Column_Caches.Has_Element (Cur) then
               return Cache.Constant_Reference (Cur).Element (P);
            end if;
         end;
      end if;
      return SData_Core.Table.Get_Value (P, Col);
   end Cell;

   --  Build the distinct, ordered levels of Col across the given physical rows.
   --  Membership uses a Disp-text -> index map (Pos) so accumulation is
   --  O(rows), not O(rows * distinct-levels) as the old linear scan was.  Pos
   --  is discarded on return; callers needing index lookups on the SORTED
   --  result build a fresh map with Index_Map.
   function Build_Levels (Rows : Row_Index_Vectors.Vector; Col : String)
      return Level_Vectors.Vector
   is
      Levels : Level_Vectors.Vector;
      Pos    : Count_Maps.Map;   --  Disp text -> 1-based index in Levels
   begin
      for P of Rows loop
         declare
            V : constant Values.Value := Cell (P, Col);
         begin
            if Is_Present (V, Include_Missing) then
               declare
                  D  : constant Unbounded_String := Disp_Of (V);
                  Ds : constant String := To_String (D);
               begin
                  if Pos.Contains (Ds) then
                     declare
                        Idx : constant Positive := Pos (Ds);
                        L   : Level := Levels (Idx);
                     begin
                        L.Count := L.Count + 1;
                        Levels.Replace_Element (Idx, L);
                     end;
                  else
                     Levels.Append ((Val => V, Disp => D, Count => 1));
                     Pos.Insert (Ds, Levels.Last_Index);
                  end if;
               end;
            end if;
         end;
      end loop;
      if Order_Freq then
         Freq_Sorting.Sort (Levels);
      else
         Level_Sorting.Sort (Levels);
      end if;
      return Levels;
   end Build_Levels;

   --  ---- two-way helpers ----

   --  Disp-text -> 1-based index over an (already sorted) level vector, so a
   --  value's level index becomes an O(1) lookup rather than a linear scan.
   --  Keys are distinct (Build_Levels dedups by Disp).
   function Index_Map (Levels : Level_Vectors.Vector) return Count_Maps.Map is
      M : Count_Maps.Map;
   begin
      for I in Levels.First_Index .. Levels.Last_Index loop
         M.Insert (To_String (Levels (I).Disp), I);
      end loop;
      return M;
   end Index_Map;

   --  Canonical cell-map key for 1-based level indices (row I, column J).
   function Cell_Key (I, J : Positive) return String is
     (Trim (I'Image, Both) & "|" & Trim (J'Image, Both));

   --  Shared joint-derived levels/marginals/cells for a 2-way crossing.
   --  Only rows where BOTH V1 and V2 are present (per Include_Missing) are
   --  counted.  Levels, marginals, and the cell map all derive from these
   --  jointly-present rows, so orphan levels (values that only ever co-occur
   --  with a missing partner) are dropped, each row/column total equals the
   --  sum of its cells, and the grand total equals the jointly-present row
   --  count.  Both Render_Two_Way_Grid and Build_Count_Matrix consume this so
   --  they always agree (same levels, marginals, and cell counts).
   type Joint_Table is record
      L1, L2  : Level_Vectors.Vector;
      Cells   : Count_Maps.Map;    --  key "i|j" of 1-based level indices
      Grand   : Natural := 0;
      Missing : Natural := 0;
   end record;

   function Build_Joint (Rows   : Row_Index_Vectors.Vector;
                         V1, V2 : String) return Joint_Table
   is
      JT         : Joint_Table;
      Joint_Rows : Row_Index_Vectors.Vector;
   begin
      --  Partition rows into jointly-present vs. missing (any crossing var
      --  missing).  Under /MISSING, Is_Present is always True, so every row
      --  is jointly present and "." becomes a valid level in both margins.
      for P of Rows loop
         declare
            A : constant Values.Value := Cell (P, V1);
            B : constant Values.Value := Cell (P, V2);
         begin
            if Is_Present (A, Include_Missing)
              and then Is_Present (B, Include_Missing)
            then
               Joint_Rows.Append (P);
            else
               JT.Missing := JT.Missing + 1;
            end if;
         end;
      end loop;
      --  Marginal levels derive from jointly-present rows only (drops orphans);
      --  Build_Levels also applies the requested value/frequency ordering, so
      --  under /ORDER=FREQ the margins order by the JOINT marginal.
      JT.L1 := Build_Levels (Joint_Rows, V1);
      JT.L2 := Build_Levels (Joint_Rows, V2);
      --  Cell counts keyed on final (post-sort) level indices; index lookups
      --  go through Disp-text maps (O(1)) rather than a per-row linear scan.
      declare
         P1 : constant Count_Maps.Map := Index_Map (JT.L1);
         P2 : constant Count_Maps.Map := Index_Map (JT.L2);
      begin
         for P of Joint_Rows loop
            declare
               I   : constant Positive :=
                 P1 (To_String (Disp_Of (Cell (P, V1))));
               J   : constant Positive :=
                 P2 (To_String (Disp_Of (Cell (P, V2))));
               Key : constant String := Cell_Key (I, J);
            begin
               if JT.Cells.Contains (Key) then
                  JT.Cells.Replace (Key, JT.Cells (Key) + 1);
               else
                  JT.Cells.Insert (Key, 1);
               end if;
               JT.Grand := JT.Grand + 1;
            end;
         end loop;
      end;
      return JT;
   end Build_Joint;

   --  Two-way grid, modeled on SAS PROC FREQ's classic ASCII crosstab layout
   --  (ADR-076, revised per explicit user direction after the first design
   --  pass -- see 01-architect.md's "Two-Way Grid: Modeled on SAS PROC
   --  FREQ").  A stacked corner-cell legend (Frequency/[Percent]/
   --  Row_Percent/Col_Percent, replacing the old standalone "Cell
   --  contents: ..." line) names the statistics vertically; each V1 level
   --  is a row-BLOCK spanning one print line per statistic; "|" delimits
   --  column boundaries and "-"/"+" rule lines separate blocks.  Each data
   --  column (each V2 level, plus Total) has ONE width shared by every
   --  statistic line in that column -- NOT shared across columns (the one
   --  detail most likely to be gotten backwards; see the asymmetric-width
   --  regression test this ADR requires).  Margin cells (the Total row and
   --  the Total column) stay single-valued (Frequency only, matching this
   --  project's own pre-existing computed values -- real PROC FREQ shows
   --  percentages on its margins too, deliberately not replicated here),
   --  and the Total row gets no closing rule (PROC FREQ's own convention,
   --  not STATS'/Print_Ruled_Table's).
   procedure Render_Two_Way_Grid (Rows : Row_Index_Vectors.Vector;
                                  V1, V2 : String) is
      JT       : constant Joint_Table := Build_Joint (Rows, V1, V2);
      L1       : Level_Vectors.Vector renames JT.L1;
      L2       : Level_Vectors.Vector renames JT.L2;
      Joint    : Count_Maps.Map renames JT.Cells;
      Grand    : Natural renames JT.Grand;
      Missing  : Natural renames JT.Missing;
      Show_Pct : constant Boolean := not Stmt.Table_NOPERCENT;

      Num_Stats : constant Positive := (if Show_Pct then 4 else 3);
      --  Line index within a row-block for each statistic (0 = absent).
      S_Freq    : constant Positive := 1;
      S_Pct     : constant Natural  := (if Show_Pct then 2 else 0);
      S_RowPct  : constant Positive := (if Show_Pct then 3 else 2);
      S_ColPct  : constant Positive := (if Show_Pct then 4 else 3);
      Stat_Names : Row_Cells (1 .. Num_Stats);

      Num_Data_Cols : constant Positive := Natural (L2.Length) + 1;
      Total_Col     : constant Positive := Num_Data_Cols;

      function Col_Header (C : Positive) return String is
        (if C = Total_Col then "Total"
         else V2 & "=" & To_String (L2 (C).Disp));

      --  Frequency for (V1 level I, column C) -- C = Total_Col yields the
      --  row total, matching the Total column's single-valued shape.
      function Freq_At (I, C : Positive) return Natural is
        (if C = Total_Col then L1 (I).Count
         elsif Joint.Contains (Cell_Key (I, C)) then Joint (Cell_Key (I, C))
         else 0);

      --  Column total -- C = Total_Col yields the grand total.
      function Col_Total (C : Positive) return Natural is
        (if C = Total_Col then Grand else L2 (C).Count);

      function Pct_At (I, C : Positive) return Real is
        (if Grand = 0 then 0.0 else 100.0 * Real (Freq_At (I, C)) / Real (Grand));

      function Row_Pct_At (I, C : Positive) return Real is
        (if L1 (I).Count = 0 then 0.0
         else 100.0 * Real (Freq_At (I, C)) / Real (L1 (I).Count));

      function Col_Pct_At (I, C : Positive) return Real is
        (if C = Total_Col or else L2 (C).Count = 0 then 0.0
         else 100.0 * Real (Freq_At (I, C)) / Real (L2 (C).Count));

      Corner_W : Natural := 0;
      Col_W    : array (1 .. Num_Data_Cols) of Natural;

      procedure Print_Rule is
         Line : Unbounded_String :=
           To_Unbounded_String (String'(1 .. Corner_W => '-'));
      begin
         for C in 1 .. Num_Data_Cols loop
            Append (Line, "+" & String'(1 .. Col_W (C) => '-'));
         end loop;
         IO.Put_Line (To_String (Line));
      end Print_Rule;
      procedure Compute_Column_Widths is
      begin
         --  Pass 1: column widths -- header text vs. every value the column
         --  carries.  Total_Col only ever carries Frequency-shaped values.
         for C in 1 .. Num_Data_Cols loop
            Col_W (C) := Col_Header (C)'Length;
         end loop;
         for I in L1.First_Index .. L1.Last_Index loop
            for C in 1 .. Total_Col - 1 loop
               Col_W (C) := Natural'Max
                 (Col_W (C), Trim (Freq_At (I, C)'Image, Both)'Length);
               if Show_Pct then
                  Col_W (C) := Natural'Max (Col_W (C), Fmt (Pct_At (I, C))'Length);
               end if;
               Col_W (C) := Natural'Max (Col_W (C), Fmt (Row_Pct_At (I, C))'Length);
               Col_W (C) := Natural'Max (Col_W (C), Fmt (Col_Pct_At (I, C))'Length);
            end loop;
            Col_W (Total_Col) := Natural'Max
              (Col_W (Total_Col), Trim (L1 (I).Count'Image, Both)'Length);
         end loop;
         for C in 1 .. Total_Col - 1 loop
            Col_W (C) := Natural'Max
              (Col_W (C), Trim (Col_Total (C)'Image, Both)'Length);
         end loop;
         Col_W (Total_Col) := Natural'Max
           (Col_W (Total_Col), Trim (Grand'Image, Both)'Length);

         for S of Stat_Names loop
            Corner_W := Natural'Max (Corner_W, Length (S));
         end loop;
         for L of L1 loop
            Corner_W := Natural'Max (Corner_W, Length (L.Disp));
         end loop;
         Corner_W := Natural'Max (Corner_W, 5);  --  "Total"
      end Compute_Column_Widths;

      procedure Print_Header_Block is
      begin
         --  Corner-legend header block; column headers appear only on the
         --  LAST legend line (Col_Percent -- always present and always last).
         for S in 1 .. Num_Stats loop
            declare
               Line : Unbounded_String := To_Unbounded_String
                 (Ada.Strings.Fixed.Head (To_String (Stat_Names (S)), Corner_W) & "|");
            begin
               if S = Num_Stats then
                  for C in 1 .. Num_Data_Cols loop
                     if C > 1 then
                        Append (Line, "|");
                     end if;
                     Append (Line, Ada.Strings.Fixed.Tail (Col_Header (C), Col_W (C)));
                  end loop;
               end if;
               IO.Put_Line (To_String (Line));
            end;
         end loop;
         Print_Rule;
      end Print_Header_Block;

      procedure Print_Data_Rows is
      begin
         --  One row-BLOCK per V1 level (Num_Stats lines), each followed by a
         --  rule (including the last block, immediately before the Total row).
         for I in L1.First_Index .. L1.Last_Index loop
            for S in 1 .. Num_Stats loop
               declare
                  Label : constant String :=
                    (if S = S_Freq then To_String (L1 (I).Disp) else "");
                  Line  : Unbounded_String := To_Unbounded_String
                    (Ada.Strings.Fixed.Head (Label, Corner_W) & "|");
               begin
                  for C in 1 .. Num_Data_Cols loop
                     if C > 1 then
                        Append (Line, "|");
                     end if;
                     declare
                        Cell : Unbounded_String;
                     begin
                        if S = S_Freq then
                           Cell := To_Unbounded_String
                             (Trim (Freq_At (I, C)'Image, Both));
                        elsif C = Total_Col then
                           Cell := Null_Unbounded_String;
                        elsif S = S_Pct then
                           Cell := To_Unbounded_String (Fmt (Pct_At (I, C)));
                        elsif S = S_RowPct then
                           Cell := To_Unbounded_String (Fmt (Row_Pct_At (I, C)));
                        else
                           Cell := To_Unbounded_String (Fmt (Col_Pct_At (I, C)));
                        end if;
                        Append (Line, Ada.Strings.Fixed.Tail (To_String (Cell), Col_W (C)));
                     end;
                  end loop;
                  IO.Put_Line (To_String (Line));
               end;
            end loop;
            Print_Rule;
         end loop;
      end Print_Data_Rows;

      procedure Print_Total_Row is
      begin
         --  Total row: single line, Frequency-only (margin cells stay
         --  single-valued); no closing rule (PROC FREQ's own convention).
         declare
            Line : Unbounded_String := To_Unbounded_String
              (Ada.Strings.Fixed.Head ("Total", Corner_W) & "|");
         begin
            for C in 1 .. Num_Data_Cols loop
               if C > 1 then
                  Append (Line, "|");
               end if;
               Append (Line,
                       Ada.Strings.Fixed.Tail (Trim (Col_Total (C)'Image, Both), Col_W (C)));
            end loop;
            IO.Put_Line (To_String (Line));
         end;
      end Print_Total_Row;

   begin
      Stat_Names (S_Freq) := To_Unbounded_String ("Frequency");
      if Show_Pct then
         Stat_Names (S_Pct) := To_Unbounded_String ("Percent");
      end if;
      Stat_Names (S_RowPct) := To_Unbounded_String ("Row_Percent");
      Stat_Names (S_ColPct) := To_Unbounded_String ("Col_Percent");

      IO.Put_Line ("Table of " & V1 & " by " & V2);
      IO.New_Line;

      Compute_Column_Widths;

      Print_Header_Block;

      Print_Data_Rows;

      Print_Total_Row;

      if not Include_Missing and then Missing > 0 then
         IO.New_Line;
         IO.Put_Line ("Frequency Missing = " & Trim (Missing'Image, Both));
      end if;
   end Render_Two_Way_Grid;

   --  Build an R x C count matrix for /CHISQ (Task 10) directly from a
   --  Joint_Table so the matrix and the rendered grid are guaranteed to agree
   --  (same joint-derived levels, marginals, and cell counts; no spurious
   --  all-zero rows/cols from orphan levels).  Task 10 obtains L1/L2 labels
   --  from JT.L1/JT.L2 and the grand total from JT.Grand.
   function Build_Count_Matrix (JT : Joint_Table)
      return SData_Core.Statistics.Count_Matrix
   is
      M : SData_Core.Statistics.Count_Matrix
            (1 .. Natural (JT.L1.Length), 1 .. Natural (JT.L2.Length)) :=
              (others => (others => 0));
   begin
      for I in JT.L1.First_Index .. JT.L1.Last_Index loop
         for J in JT.L2.First_Index .. JT.L2.Last_Index loop
            declare
               Key : constant String := Cell_Key (I, J);
            begin
               if JT.Cells.Contains (Key) then
                  M (I, J) := JT.Cells (Key);
               end if;
            end;
         end loop;
      end loop;
      return M;
   end Build_Count_Matrix;

   --  Emit the 2-way chi-square family for V1 x V2 over Rows.  The tests are
   --  computed from the SAME joint-derived cells the grid/list renders (any
   --  partial-missing row already excluded by Build_Joint), so the statistics
   --  and the displayed table always agree on levels, marginals, and N.
   --  ADR-076: thin wrapper over the shared Print_Ruled_Table.  Phi/
   --  Contingency/Cramer's V rows carry blank DF and Prob cells (matching
   --  the /SAVE chi-square file's own established blank-cell convention
   --  for these same three statistics, ADR-071).
   procedure Put_Chisq_2Way (Rows : Row_Index_Vectors.Vector; V1, V2 : String)
   is
      JT : constant Joint_Table := Build_Joint (Rows, V1, V2);
      M  : constant SData_Core.Statistics.Count_Matrix :=
        Build_Count_Matrix (JT);
      R  : constant SData_Core.Statistics.Chi_Square_Result :=
        SData_Core.Statistics.Chi_Square_Tests (M);
   begin
      IO.New_Line;
      if not R.Valid then
         IO.Put_Line ("Statistic DF Value Prob");
         IO.Put_Line
           ("(chi-square not computed: a row or column total is zero)");
         return;
      end if;

      declare
         Headers : constant Row_Cells (1 .. 4) :=
           (To_Unbounded_String ("Statistic"),
            To_Unbounded_String ("DF"),
            To_Unbounded_String ("Value"),
            To_Unbounded_String ("Prob"));
         Out_Rows : Row_Cell_Vectors.Vector;
         Keys     : Opt_String_Vectors.Vector;

         procedure Add (Name, DF, Val, Prob : String) is
         begin
            Out_Rows.Append
              ((To_Unbounded_String (Name), To_Unbounded_String (DF),
                To_Unbounded_String (Val), To_Unbounded_String (Prob)));
            Keys.Append (Null_Unbounded_String);
         end Add;
      begin
         Add ("Chi-Square", Trim (R.DF'Image, Both),
              Fmt (R.Pearson_Stat), Fmt (R.Pearson_P));
         Add ("Likelihood-Ratio_Chi-Square", Trim (R.DF'Image, Both),
              Fmt (R.LR_Stat), Fmt (R.LR_P));
         if R.Has_Yates then
            Add ("Continuity-Adj._Chi-Square", "1",
                 Fmt (R.Yates_Stat), Fmt (R.Yates_P));
         end if;
         Add ("Mantel-Haenszel_Chi-Square", "1", Fmt (R.MH_Stat), Fmt (R.MH_P));
         Add ("Phi_Coefficient", "", Fmt (R.Phi), "");
         Add ("Contingency_Coefficient", "", Fmt (R.Contingency), "");
         Add ("Cramers_V", "", Fmt (R.Cramers_V), "");

         Print_Ruled_Table
           (Num_Label_Cols => 1,
            Headers        => Headers,
            Rows           => Out_Rows,
            Row_Group_Keys => Keys,
            Show_Group_Key => False);
      end;

      IO.New_Line;
      IO.Put_Line ("Sample_Size = " & Trim (R.N'Image, Both));
      if R.Pct_Expected_Lt_5 > 20.0 then
         IO.Put_Line ("WARNING: over 20% of cells have expected count < 5; "
                      & "chi-square may be invalid.");
      end if;
   end Put_Chisq_2Way;

   --  Emit the one-way equal-proportions goodness-of-fit chi-square for Col.
   --  ADR-076: also a thin Print_Ruled_Table wrapper, gaining a proper
   --  "Statistic DF Value Prob" header (the pre-ADR-076 one-way case had no
   --  header line at all) for consistency with the two-way case above.
   procedure Put_Chisq_1Way (Rows : Row_Index_Vectors.Vector; Col : String) is
      L   : constant Level_Vectors.Vector := Build_Levels (Rows, Col);
      V   : SData_Core.Statistics.Count_Vector (1 .. Natural (L.Length));
      Idx : Positive := 1;
   begin
      for Lv of L loop
         V (Idx) := Lv.Count;
         Idx := Idx + 1;
      end loop;
      declare
         R : constant SData_Core.Statistics.GOF_Result :=
           SData_Core.Statistics.Goodness_Of_Fit (V);
      begin
         IO.New_Line;
         IO.Put_Line ("Chi-Square Goodness-of-Fit (equal proportions)");
         if R.Valid then
            declare
               Headers : constant Row_Cells (1 .. 4) :=
                 (To_Unbounded_String ("Statistic"),
                  To_Unbounded_String ("DF"),
                  To_Unbounded_String ("Value"),
                  To_Unbounded_String ("Prob"));
               Out_Rows : Row_Cell_Vectors.Vector;
               Keys     : Opt_String_Vectors.Vector;
            begin
               Out_Rows.Append
                 ((To_Unbounded_String ("Chi-Square"),
                   To_Unbounded_String (Trim (R.DF'Image, Both)),
                   To_Unbounded_String (Fmt (R.Stat)),
                   To_Unbounded_String (Fmt (R.P))));
               Keys.Append (Null_Unbounded_String);
               Print_Ruled_Table
                 (Num_Label_Cols => 1,
                  Headers        => Headers,
                  Rows           => Out_Rows,
                  Row_Group_Keys => Keys,
                  Show_Group_Key => False);
            end;
         else
            IO.Put_Line ("(not computed: fewer than two categories)");
         end if;
      end;
   end Put_Chisq_1Way;

   --  Emit the BY-group header line, e.g. "----- BY G$=p -----", using the
   --  first physical row of the group to read each BY variable's value.
   --  ADR-076: matches STATS' own Group_Key format ("Col = val, Col2 =
   --  val2") for full visual consistency, replacing the old TABLES-only
   --  "----- BY Col=val -----" bracketed-dash format.
   procedure Put_By_Header (First_Phys : Positive) is
      H : Unbounded_String;
   begin
      for I in 1 .. SData_Core.Table.By_Var_Count loop
         if I > 1 then
            Append (H, ", ");
         end if;
         Append (H, SData_Core.Table.By_Var_Name (I) & " = "
                 & Values.To_String_Formatted
                     (SData_Core.Table.Get_Value
                        (First_Phys, SData_Core.Table.By_Var_Name (I))));
      end loop;
      IO.Put_Line (To_String (H));
   end Put_By_Header;

   -----------------------------------------------------------------
   --  /SAVE support (ADR-071) -- builds an Output_* staging table
   --  from the same counting-engine primitives the printers above use,
   --  and buffers chi-square statistic rows for a deferred second write.
   -----------------------------------------------------------------

   --  Insert "_chisq" before the last '.' extension in Full (matching the
   --  directory-boundary-aware scan Full_Path's own Has_Extension uses),
   --  or append it at the end if Full has no extension.  The inserted
   --  literal matches the base name's own case (checked from the last
   --  path separator onward, so an unrelated lower-case directory
   --  component -- e.g. "tests/data/" -- never affects the decision):
   --  an unquoted /SAVE= name is uppercased by the parser (see
   --  sdata-parser.adb's /SAVE and /CHISQFILE= handling) and gets a
   --  matching "_CHISQ", so the whole derived name reads consistently
   --  instead of a jarring "ADULT_RACE_VS_SEX_chisq.CSV".
   function Derive_Chisq_Name (Full : String) return String is
      function Base_Has_Lower (Last : Natural) return Boolean is
         First : Positive := Full'First;
      begin
         for I in reverse Full'First .. Last loop
            if Full (I) = '/' or else Full (I) = '\' then
               First := I + 1;
               exit;
            end if;
         end loop;
         for I in First .. Last loop
            if Full (I) in 'a' .. 'z' then
               return True;
            end if;
         end loop;
         return False;
      end Base_Has_Lower;
   begin
      for I in reverse Full'Range loop
         if Full (I) = '.' then
            declare
               Suffix : constant String :=
                 (if Base_Has_Lower (I - 1) then "_chisq" else "_CHISQ");
            begin
               return Full (Full'First .. I - 1) & Suffix & Full (I .. Full'Last);
            end;
         elsif Full (I) = '/' or else Full (I) = '\' then
            exit;
         end if;
      end loop;
      declare
         Suffix : constant String :=
           (if Base_Has_Lower (Full'Last) then "_chisq" else "_CHISQ");
      begin
         return Full & Suffix;
      end;
   end Derive_Chisq_Name;

   --  True if Reserved (a /SAVE-computed column name: FREQUENCY, PERCENT,
   --  CUM_FREQ, CUM_PERCENT, STATISTIC$, DF, VALUE, or PROB) matches an
   --  active BY variable's name, or (when Req /= null) one of Req's own
   --  crossing variable names -- case-insensitively, matching how
   --  SData_Core.Table.Add_Output_Column's own key canonicalization would
   --  otherwise silently treat them as the same column: Add_Output_Column
   --  no-ops on an existing name, so an unguarded collision here does not
   --  raise -- it silently drops the reserved column and lets the
   --  crossing/BY variable's own later write
   --  clobber the computed value, or vice versa).  Req is null for
   --  Write_Chisq_Save_File's schema, which has no crossing variables of
   --  its own to check.
   function Reserved_Name_Collision
     (Reserved : String; Req : Table_Request) return Boolean
   is
      Up : constant String := To_Upper (Reserved);
   begin
      for I in 1 .. SData_Core.Table.By_Var_Count loop
         if To_Upper (SData_Core.Table.By_Var_Name (I)) = Up then
            return True;
         end if;
      end loop;
      if Req /= null then
         declare
            C : Variable_List := Req.Vars;
         begin
            while C /= null loop
               if To_Upper (C.Var.Start_Name (1 .. C.Var.Start_Len)) = Up then
                  return True;
               end if;
               C := C.Next;
            end loop;
         end;
      end if;
      return False;
   end Reserved_Name_Collision;

   --  Raises a clear, actionable error for a reserved-name collision --
   --  loud failure instead of Add_Output_Column's own silent no-op,
   --  matching this project's established preference --
   --  e.g. the Output_Is_Spilled guard earlier in this same file, and
   --  ADR-0021's CHARSET hard-fail before it).
   procedure Check_Reserved_Name (Name : String; Req : Table_Request) is
   begin
      if Reserved_Name_Collision (Name, Req) then
         raise SData_Core.Script_Error with
           "TABLES: /SAVE column name '" & Name & "' collides with a BY "
           & "or crossing variable of the same name -- rename the "
           & "variable, or drop the option that would add this column "
           & "(e.g. /NOCUM, /NOPERCENT)";
      end if;
   end Check_Reserved_Name;

   --  Declares the Output_* staging schema for the /SAVE crosstab dataset:
   --  active BY vars, then the (single, parser-enforced) request's
   --  crossing variable(s), then Frequency/[Percent]/[Cum_Freq]/
   --  [Cum_Percent] -- the same column set /NOCUM//NOPERCENT would leave
   --  in the printed list-form report (00-brief.md decision 3, revised).
   procedure Init_Save_Schema (Req : Table_Request) is
   begin
      SData_Core.Table.Initialize_Output_Table;
      for I in 1 .. SData_Core.Table.By_Var_Count loop
         declare
            Nm : constant String := SData_Core.Table.By_Var_Name (I);
         begin
            SData_Core.Table.Add_Output_Column
              (Nm, SData_Core.Table.Get_Column_Type (Nm));
         end;
      end loop;
      declare
         C : Variable_List := Req.Vars;
      begin
         while C /= null loop
            declare
               Nm : constant String :=
                 C.Var.Start_Name (1 .. C.Var.Start_Len);
            begin
               SData_Core.Table.Add_Output_Column
                 (Nm, SData_Core.Table.Get_Column_Type (Nm));
            end;
            C := C.Next;
         end loop;
      end;
      Check_Reserved_Name ("FREQUENCY", Req);
      SData_Core.Table.Add_Output_Column
        ("FREQUENCY", SData_Core.Table.Col_Integer);
      if not Stmt.Table_NOPERCENT then
         Check_Reserved_Name ("PERCENT", Req);
         SData_Core.Table.Add_Output_Column
           ("PERCENT", SData_Core.Table.Col_Numeric);
      end if;
      if not Stmt.Table_NOCUM then
         Check_Reserved_Name ("CUM_FREQ", Req);
         SData_Core.Table.Add_Output_Column
           ("CUM_FREQ", SData_Core.Table.Col_Integer);
         if not Stmt.Table_NOPERCENT then
            Check_Reserved_Name ("CUM_PERCENT", Req);
            SData_Core.Table.Add_Output_Column
              ("CUM_PERCENT", SData_Core.Table.Col_Numeric);
         end if;
      end if;
   end Init_Save_Schema;

   --  Appends one Output_* row per observed combination for this group,
   --  to the schema Init_Save_Schema already declared.  Deliberately a
   --  near-duplicate of Render_List's tuple-enumeration (rather than a
   --  refactor of it to also return data) -- Render_List's job is
   --  formatted text, this procedure's is a dataset; keeping them
   --  separate avoids entangling two different concerns in one function.
   procedure Save_Request_Rows (Rows : Row_Index_Vectors.Vector; Req : Table_Request) is
      type Name_Arr is array (Positive range <>) of Unbounded_String;
      K          : Natural := 0;
      C          : Variable_List := Req.Vars;
      First_Phys : constant Positive := Rows.First_Element;
   begin
      while C /= null loop K := K + 1; C := C.Next; end loop;
      declare
         Names  : Name_Arr (1 .. K);
         Levels : array (1 .. K) of Level_Vectors.Vector;
         Pos    : array (1 .. K) of Count_Maps.Map;
         Seen   : Count_Maps.Map;
         Grand  : Natural := 0;

         type Idx_Array is array (1 .. K) of Positive;
         type Tuple_Rec is record
            Idx   : Idx_Array;
            Count : Natural;
         end record;
         package Tuple_Vectors is new Ada.Containers.Vectors (Positive, Tuple_Rec);
         Present : Tuple_Vectors.Vector;

         function Tuple_Less (A, B : Tuple_Rec) return Boolean is
         begin
            for I in 1 .. K loop
               if A.Idx (I) /= B.Idx (I) then
                  return A.Idx (I) < B.Idx (I);
               end if;
            end loop;
            return False;
         end Tuple_Less;
         package Tuple_Sorting is new Tuple_Vectors.Generic_Sorting ("<" => Tuple_Less);
         procedure Resolve_Crossing_Vars is
         begin
            C := Req.Vars;
            for I in 1 .. K loop
               Names (I) := To_Unbounded_String
                 (C.Var.Start_Name (1 .. C.Var.Start_Len));
               Levels (I) := Build_Levels (Rows, To_String (Names (I)));
               Pos (I)    := Index_Map (Levels (I));
               C := C.Next;
            end loop;
         end Resolve_Crossing_Vars;

         procedure Accumulate_Tuples is
         begin
            for P of Rows loop
               declare
                  Key : Unbounded_String;
                  Tup : Idx_Array;
                  OK  : Boolean := True;
               begin
                  for I in 1 .. K loop
                     declare
                        V : constant Values.Value :=
                          Cell (P, To_String (Names (I)));
                     begin
                        if not Is_Present (V, Include_Missing) then
                           OK := False; exit;
                        end if;
                        Tup (I) := Pos (I)(To_String (Disp_Of (V)));
                        if I > 1 then Append (Key, "|"); end if;
                        Append (Key, Trim (Tup (I)'Image, Both));
                     end;
                  end loop;
                  if OK then
                     declare
                        Ks : constant String := To_String (Key);
                     begin
                        if Seen.Contains (Ks) then
                           declare
                              R : Tuple_Rec := Present (Seen (Ks));
                           begin
                              R.Count := R.Count + 1;
                              Present.Replace_Element (Seen (Ks), R);
                           end;
                        else
                           Present.Append ((Idx => Tup, Count => 1));
                           Seen.Insert (Ks, Present.Last_Index);
                        end if;
                     end;
                     Grand := Grand + 1;
                  end if;
               end;
            end loop;
         end Accumulate_Tuples;

         procedure Emit_Sorted_Rows is
         begin
            Tuple_Sorting.Sort (Present);
            declare
               Cum : Natural := 0;
            begin
               for R of Present loop
                  declare
                     F       : constant Natural := R.Count;
                     Pct     : constant Real :=
                       (if Grand = 0 then 0.0 else 100.0 * Real (F) / Real (Grand));
                     Out_Row : Positive;
                  begin
                     Cum := Cum + F;
                     SData_Core.Table.Add_Output_Row;
                     Out_Row := SData_Core.Table.Output_Row_Count;
                     for BI in 1 .. SData_Core.Table.By_Var_Count loop
                        declare
                           BNm : constant String := SData_Core.Table.By_Var_Name (BI);
                        begin
                           SData_Core.Table.Set_Output_Value
                             (Out_Row, BNm,
                              SData_Core.Table.Get_Value (First_Phys, BNm));
                        end;
                     end loop;
                     for I in 1 .. K loop
                        SData_Core.Table.Set_Output_Value
                          (Out_Row, To_String (Names (I)), Levels (I)(R.Idx (I)).Val);
                     end loop;
                     SData_Core.Table.Set_Output_Value
                       (Out_Row, "FREQUENCY",
                        (Kind => Values.Val_Integer, Int_Val => Values.Int (F)));
                     if not Stmt.Table_NOPERCENT then
                        SData_Core.Table.Set_Output_Value
                          (Out_Row, "PERCENT",
                           (Kind => Values.Val_Numeric, Num_Val => Pct));
                     end if;
                     if not Stmt.Table_NOCUM then
                        SData_Core.Table.Set_Output_Value
                          (Out_Row, "CUM_FREQ",
                           (Kind => Values.Val_Integer, Int_Val => Values.Int (Cum)));
                        if not Stmt.Table_NOPERCENT then
                           SData_Core.Table.Set_Output_Value
                             (Out_Row, "CUM_PERCENT",
                              (Kind => Values.Val_Numeric,
                               Num_Val =>
                                 (if Grand = 0 then 0.0
                                  else 100.0 * Real (Cum) / Real (Grand))));
                        end if;
                     end if;
                  end;
               end loop;
            end;
         end Emit_Sorted_Rows;

      begin
         Resolve_Crossing_Vars;

         Accumulate_Tuples;

         Emit_Sorted_Rows;
      end;
   end Save_Request_Rows;

   --  Buffers the same one-way goodness-of-fit chi-square Put_Chisq_1Way
   --  prints, for this group -- computed a second time rather than shared
   --  with the printer, deliberately: TABLES is not a hot path, and
   --  keeping "what prints" and "what /SAVE writes" as two independent
   --  computations avoids entangling the print path with /SAVE's schema.
   procedure Save_Chisq_1Way (Rows : Row_Index_Vectors.Vector; Col : String) is
      L   : constant Level_Vectors.Vector := Build_Levels (Rows, Col);
      V   : SData_Core.Statistics.Count_Vector (1 .. Natural (L.Length));
      Idx : Positive := 1;
   begin
      for Lv of L loop
         V (Idx) := Lv.Count;
         Idx := Idx + 1;
      end loop;
      declare
         R : constant SData_Core.Statistics.GOF_Result :=
           SData_Core.Statistics.Goodness_Of_Fit (V);
      begin
         if R.Valid then
            Chisq_Buf.Append
              ((First_Phys => Rows.First_Element,
                Statistic  => To_Unbounded_String ("Chi-Square"),
                Has_DF     => True, DF => R.DF,
                Stat_Value => R.Stat,
                Has_Prob   => True, Prob => R.P));
         end if;
      end;
   end Save_Chisq_1Way;

   --  Buffers the same chi-square family Put_Chisq_2Way prints, for this
   --  group.  See Save_Chisq_1Way for why this duplicates the computation
   --  rather than sharing it with the printer.
   procedure Save_Chisq_2Way (Rows : Row_Index_Vectors.Vector; V1, V2 : String) is
      JT : constant Joint_Table := Build_Joint (Rows, V1, V2);
      M  : constant SData_Core.Statistics.Count_Matrix := Build_Count_Matrix (JT);
      R  : constant SData_Core.Statistics.Chi_Square_Result :=
        SData_Core.Statistics.Chi_Square_Tests (M);
      FP : constant Positive := Rows.First_Element;

      procedure Add (Name : String; Has_DF : Boolean; DF : Natural;
                     Stat_Value : Real; Has_Prob : Boolean; Prob : Real) is
      begin
         Chisq_Buf.Append
           ((First_Phys => FP, Statistic => To_Unbounded_String (Name),
             Has_DF => Has_DF, DF => DF, Stat_Value => Stat_Value,
             Has_Prob => Has_Prob, Prob => Prob));
      end Add;
   begin
      if not R.Valid then
         return;
      end if;
      Add ("Chi-Square", True, R.DF, R.Pearson_Stat, True, R.Pearson_P);
      Add ("Likelihood-Ratio_Chi-Square", True, R.DF, R.LR_Stat, True, R.LR_P);
      if R.Has_Yates then
         Add ("Continuity-Adj._Chi-Square", True, 1, R.Yates_Stat, True, R.Yates_P);
      end if;
      Add ("Mantel-Haenszel_Chi-Square", True, 1, R.MH_Stat, True, R.MH_P);
      Add ("Phi_Coefficient", False, 0, R.Phi, False, 0.0);
      Add ("Contingency_Coefficient", False, 0, R.Contingency, False, 0.0);
      Add ("Cramers_V", False, 0, R.Cramers_V, False, 0.0);
      Add ("Sample_Size", False, 0, Real (R.N), False, 0.0);
   end Save_Chisq_2Way;

   --  Builds the second Output_* staging table from Chisq_Buf (BY vars +
   --  Statistic$ + DF + Value + Prob, one row per buffered statistic) and
   --  writes it via Open_Output.  Called once, after the main crosstab has
   --  already been fully written -- see the two-pass note at the main
   --  /SAVE dispatch below.
   procedure Write_Chisq_Save_File (File_Name : String) is
   begin
      if Chisq_Buf.Is_Empty then
         return;
      end if;
      SData_Core.Table.Initialize_Output_Table;
      for I in 1 .. SData_Core.Table.By_Var_Count loop
         declare
            Nm : constant String := SData_Core.Table.By_Var_Name (I);
         begin
            SData_Core.Table.Add_Output_Column
              (Nm, SData_Core.Table.Get_Column_Type (Nm));
         end;
      end loop;
      Check_Reserved_Name ("STATISTIC$", null);
      SData_Core.Table.Add_Output_Column ("STATISTIC$", SData_Core.Table.Col_String);
      Check_Reserved_Name ("DF", null);
      SData_Core.Table.Add_Output_Column ("DF", SData_Core.Table.Col_Integer);
      Check_Reserved_Name ("VALUE", null);
      SData_Core.Table.Add_Output_Column ("VALUE", SData_Core.Table.Col_Numeric);
      Check_Reserved_Name ("PROB", null);
      SData_Core.Table.Add_Output_Column ("PROB", SData_Core.Table.Col_Numeric);
      for Row of Chisq_Buf loop
         declare
            Out_Row : Positive;
         begin
            SData_Core.Table.Add_Output_Row;
            Out_Row := SData_Core.Table.Output_Row_Count;
            for BI in 1 .. SData_Core.Table.By_Var_Count loop
               declare
                  BNm : constant String := SData_Core.Table.By_Var_Name (BI);
               begin
                  SData_Core.Table.Set_Output_Value
                    (Out_Row, BNm,
                     SData_Core.Table.Get_Value (Row.First_Phys, BNm));
               end;
            end loop;
            SData_Core.Table.Set_Output_Value
              (Out_Row, "STATISTIC$",
               (Kind => Values.Val_String, Str_Val => Row.Statistic));
            if Row.Has_DF then
               SData_Core.Table.Set_Output_Value
                 (Out_Row, "DF",
                  (Kind => Values.Val_Integer, Int_Val => Values.Int (Row.DF)));
            else
               SData_Core.Table.Set_Output_Value
                 (Out_Row, "DF", (Kind => Values.Val_Missing));
            end if;
            SData_Core.Table.Set_Output_Value
              (Out_Row, "VALUE",
               (Kind => Values.Val_Numeric, Num_Val => Row.Stat_Value));
            if Row.Has_Prob then
               SData_Core.Table.Set_Output_Value
                 (Out_Row, "PROB",
                  (Kind => Values.Val_Numeric, Num_Val => Row.Prob));
            else
               SData_Core.Table.Set_Output_Value
                 (Out_Row, "PROB", (Kind => Values.Val_Missing));
            end if;
         end;
      end loop;
      if SData_Core.Table.Output_Is_Spilled then
         raise SData_Core.Script_Error with
           "TABLES: /SAVE not supported -- the /CHISQ statistics result is "
           & "too large (exceeds the configured spill threshold)";
      end if;
      begin
         SData_Core.File_IO.Open_Output
           (File_Name => File_Name,
            Fmt        => Stmt.Table_Save_Fmt,
            Delimiter  => (if Stmt.Table_Save_DLM_Len > 0
                           then Stmt.Table_Save_DLM (1 .. Stmt.Table_Save_DLM_Len)
                           else ","),
            Write_Header => Stmt.Table_Save_Header,
            Allow_Overwrite => SData_Core.Config.Runtime.Options_SAVEOVERWRT,
            Charset      => (if Stmt.Table_Save_Charset_Len > 0
                             then Stmt.Table_Save_Charset (1 .. Stmt.Table_Save_Charset_Len)
                             else ""),
            Decimals     => (if Stmt.Table_Save_Decimals_Specified
                             then Stmt.Table_Save_Decimals else -1),
            View         => SData_Core.Table.Output_View);
      exception
         --  Write_CSV already prints "SAVE aborted -- file already exists:
         --  ..." before raising -- swallow here rather than let it surface a
         --  second, unhandled-exception-shaped message, matching the SAVE
         --  command's own call sites (sdata-interpreter.adb, sdata_core-
         --  commands.adb).
         when SData_Core.File_IO.Save_Refused => null;
      end;
   end Write_Chisq_Save_File;

   --  ---- one-way renderer ----
   --  ADR-076: thin wrapper over the shared Print_Ruled_Table.  The Total
   --  row's Cum_Freq/Cum_Percent cells are left BLANK, matching the
   --  pre-ADR-076 behavior exactly (the old code never appended those two
   --  fields to the Total line at all, regardless of /NOCUM) -- preserving
   --  that omission, not "completing" it, since computed/shown values are
   --  a Non-Goal of this feature.
   procedure Render_One_Way (Rows : Row_Index_Vectors.Vector; Col : String) is
      Levels   : constant Level_Vectors.Vector := Build_Levels (Rows, Col);
      Total    : Natural := 0;
      Missing  : Natural := 0;
      Cum      : Natural := 0;
      Show_Pct : constant Boolean := not Stmt.Table_NOPERCENT;
      Show_Cum : constant Boolean := not Stmt.Table_NOCUM;

      Col_Count : Positive := 2;  --  Col, Frequency
   begin
      if Show_Pct then Col_Count := Col_Count + 1; end if;
      if Show_Cum then Col_Count := Col_Count + 1; end if;
      if Show_Cum and then Show_Pct then Col_Count := Col_Count + 1; end if;

      for L of Levels loop
         Total := Total + L.Count;
      end loop;
      --  Missing rows for a single var = rows excluded by the present guard.
      for P of Rows loop
         if not Is_Present (Cell (P, Col), Include_Missing)
         then
            Missing := Missing + 1;
         end if;
      end loop;

      IO.Put_Line ("Frequency table for " & Col);
      IO.New_Line;

      declare
         Headers  : Row_Cells (1 .. Col_Count);
         Out_Rows : Row_Cell_Vectors.Vector;
         Keys     : Opt_String_Vectors.Vector;
         Idx      : Positive;
      begin
         Idx := 1;
         Headers (Idx) := To_Unbounded_String (Col); Idx := Idx + 1;
         Headers (Idx) := To_Unbounded_String ("Frequency"); Idx := Idx + 1;
         if Show_Pct then
            Headers (Idx) := To_Unbounded_String ("Percent"); Idx := Idx + 1;
         end if;
         if Show_Cum then
            Headers (Idx) := To_Unbounded_String ("Cum_Freq"); Idx := Idx + 1;
         end if;
         if Show_Cum and then Show_Pct then
            Headers (Idx) := To_Unbounded_String ("Cum_Percent"); Idx := Idx + 1;
         end if;

         for L of Levels loop
            Cum := Cum + L.Count;
            declare
               Pct  : constant Real :=
                 (if Total = 0 then 0.0
                  else 100.0 * Real (L.Count) / Real (Total));
               CPct : constant Real :=
                 (if Total = 0 then 0.0
                  else 100.0 * Real (Cum) / Real (Total));
               Row : Row_Cells (1 .. Col_Count);
               J   : Positive;
            begin
               J := 1;
               Row (J) := L.Disp; J := J + 1;
               Row (J) := To_Unbounded_String (Trim (L.Count'Image, Both)); J := J + 1;
               if Show_Pct then
                  Row (J) := To_Unbounded_String (Fmt (Pct)); J := J + 1;
               end if;
               if Show_Cum then
                  Row (J) := To_Unbounded_String (Trim (Cum'Image, Both)); J := J + 1;
               end if;
               if Show_Cum and then Show_Pct then
                  Row (J) := To_Unbounded_String (Fmt (CPct)); J := J + 1;
               end if;
               Out_Rows.Append (Row);
               Keys.Append (Null_Unbounded_String);
            end;
         end loop;

         --  Total row.
         declare
            Row : Row_Cells (1 .. Col_Count);
            J   : Positive;
         begin
            J := 1;
            Row (J) := To_Unbounded_String ("Total"); J := J + 1;
            Row (J) := To_Unbounded_String (Trim (Total'Image, Both)); J := J + 1;
            if Show_Pct then
               Row (J) := To_Unbounded_String (Fmt (100.0)); J := J + 1;
            end if;
            if Show_Cum then
               Row (J) := Null_Unbounded_String; J := J + 1;
            end if;
            if Show_Cum and then Show_Pct then
               Row (J) := Null_Unbounded_String; J := J + 1;
            end if;
            Out_Rows.Append (Row);
            Keys.Append (Null_Unbounded_String);
         end;

         Print_Ruled_Table
           (Num_Label_Cols => 1,
            Headers        => Headers,
            Rows           => Out_Rows,
            Row_Group_Keys => Keys,
            Show_Group_Key => False);
      end;

      if not Include_Missing and then Missing > 0 then
         IO.New_Line;
         IO.Put_Line ("Frequency Missing = " & Trim (Missing'Image, Both));
      end if;
   end Render_One_Way;

   --  List-form renderer: one row per observed combination of all K crossing
   --  variables.  Used for K>=3 (always) and K=2 with /LIST.
   procedure Render_List (Rows : Row_Index_Vectors.Vector;
                          Req  : Table_Request) is
      type Name_Arr is array (Positive range <>) of Unbounded_String;
      K : Natural := 0;
      C : Variable_List := Req.Vars;
      Show_Pct : constant Boolean := not Stmt.Table_NOPERCENT;
      Show_Cum : constant Boolean := not Stmt.Table_NOCUM;
   begin
      while C /= null loop K := K + 1; C := C.Next; end loop;
      declare
         Names   : Name_Arr (1 .. K);
         Levels  : array (1 .. K) of Level_Vectors.Vector;
         Pos     : array (1 .. K) of Count_Maps.Map;   --  Disp -> level index
         Seen    : Count_Maps.Map;   --  "i1|..|iK" -> 1-based position in Present
         Grand   : Natural := 0;
         Missing : Natural := 0;

         --  One OBSERVED K-tuple of level indices with its frequency.  We
         --  enumerate only observed combinations (<= Grand of them), never the
         --  full Cartesian product of level cardinalities.
         type Idx_Array is array (1 .. K) of Positive;
         type Tuple_Rec is record
            Idx   : Idx_Array;
            Count : Natural;
         end record;
         package Tuple_Vectors is new
           Ada.Containers.Vectors (Positive, Tuple_Rec);
         Present : Tuple_Vectors.Vector;

         --  The old odometer walked tuples in lexicographic order of the
         --  level-index vector (position 1 most significant).  Sorting the
         --  observed tuples the same way reproduces that output exactly.
         function Tuple_Less (A, B : Tuple_Rec) return Boolean is
         begin
            for I in 1 .. K loop
               if A.Idx (I) /= B.Idx (I) then
                  return A.Idx (I) < B.Idx (I);
               end if;
            end loop;
            return False;
         end Tuple_Less;
         package Tuple_Sorting is new
           Tuple_Vectors.Generic_Sorting ("<" => Tuple_Less);
         procedure Resolve_Crossing_Vars is
         begin
            C := Req.Vars;
            for I in 1 .. K loop
               Names (I) := To_Unbounded_String
                 (C.Var.Start_Name (1 .. C.Var.Start_Len));
               Levels (I) := Build_Levels (Rows, To_String (Names (I)));
               Pos (I)    := Index_Map (Levels (I));
               C := C.Next;
            end loop;
         end Resolve_Crossing_Vars;

         procedure Accumulate_Tuples is
         begin
            --  Accumulate one entry per DISTINCT observed tuple, keyed on the
            --  "i1|i2|..." level-index string (Seen -> position in Present).
            for P of Rows loop
               declare
                  Key : Unbounded_String;
                  Tup : Idx_Array;
                  OK  : Boolean := True;
               begin
                  for I in 1 .. K loop
                     declare
                        V : constant Values.Value :=
                          Cell (P, To_String (Names (I)));
                     begin
                        if not Is_Present (V, Include_Missing) then
                           OK := False; exit;
                        end if;
                        Tup (I) := Pos (I)(To_String (Disp_Of (V)));
                        if I > 1 then Append (Key, "|"); end if;
                        Append (Key, Trim (Tup (I)'Image, Both));
                     end;
                  end loop;
                  if OK then
                     declare
                        Ks : constant String := To_String (Key);
                     begin
                        if Seen.Contains (Ks) then
                           declare
                              R : Tuple_Rec := Present (Seen (Ks));
                           begin
                              R.Count := R.Count + 1;
                              Present.Replace_Element (Seen (Ks), R);
                           end;
                        else
                           Present.Append ((Idx => Tup, Count => 1));
                           Seen.Insert (Ks, Present.Last_Index);
                        end if;
                     end;
                     Grand := Grand + 1;
                  else
                     Missing := Missing + 1;
                  end if;
               end;
            end loop;
         end Accumulate_Tuples;

         procedure Build_And_Print_List_Table is
         begin
            --  ADR-076: thin wrapper over the shared Print_Ruled_Table, with
            --  Num_Label_Cols => K crossing-variable columns.  No Total row
            --  (list-form never had one).  Force_Header_When_Empty => True
            --  preserves the pre-ADR-076 behavior of always showing the
            --  header even with zero observed tuples (list-form never had a
            --  "no rows" message, unlike STATS).
            declare
               Col_Count : constant Positive := K + 1
                 + (if Show_Pct then 1 else 0)
                 + (if Show_Cum then 1 else 0)
                 + (if Show_Cum and then Show_Pct then 1 else 0);
               Headers  : Row_Cells (1 .. Col_Count);
               Out_Rows : Row_Cell_Vectors.Vector;
               Keys     : Opt_String_Vectors.Vector;
               Idx      : Positive;
            begin
               Idx := 1;
               for I in 1 .. K loop
                  Headers (Idx) := Names (I); Idx := Idx + 1;
               end loop;
               Headers (Idx) := To_Unbounded_String ("Frequency"); Idx := Idx + 1;
               if Show_Pct then
                  Headers (Idx) := To_Unbounded_String ("Percent"); Idx := Idx + 1;
               end if;
               if Show_Cum then
                  Headers (Idx) := To_Unbounded_String ("Cum_Freq"); Idx := Idx + 1;
               end if;
               if Show_Cum and then Show_Pct then
                  Headers (Idx) := To_Unbounded_String ("Cum_Percent"); Idx := Idx + 1;
               end if;

               --  Emit observed tuples in value order (Tuple_Less == the old
               --  odometer order).  Cost is O(Present * log Present), never
               --  the Cartesian product of level cardinalities.
               Tuple_Sorting.Sort (Present);
               declare
                  Cum : Natural := 0;
               begin
                  for R of Present loop
                     declare
                        F    : constant Natural := R.Count;
                        Pct  : constant Real :=
                          (if Grand = 0 then 0.0
                           else 100.0 * Real (F) / Real (Grand));
                        Row  : Row_Cells (1 .. Col_Count);
                        J    : Positive;
                     begin
                        Cum := Cum + F;
                        J := 1;
                        for I in 1 .. K loop
                           Row (J) := Levels (I)(R.Idx (I)).Disp; J := J + 1;
                        end loop;
                        Row (J) := To_Unbounded_String (Trim (F'Image, Both)); J := J + 1;
                        if Show_Pct then
                           Row (J) := To_Unbounded_String (Fmt (Pct)); J := J + 1;
                        end if;
                        if Show_Cum then
                           Row (J) := To_Unbounded_String (Trim (Cum'Image, Both)); J := J + 1;
                        end if;
                        if Show_Cum and then Show_Pct then
                           Row (J) := To_Unbounded_String
                             (Fmt (if Grand = 0 then 0.0
                                   else 100.0 * Real (Cum) / Real (Grand)));
                           J := J + 1;
                        end if;
                        Out_Rows.Append (Row);
                        Keys.Append (Null_Unbounded_String);
                     end;
                  end loop;
               end;

               Print_Ruled_Table
                 (Num_Label_Cols          => K,
                  Headers                 => Headers,
                  Rows                    => Out_Rows,
                  Row_Group_Keys          => Keys,
                  Show_Group_Key          => False,
                  Force_Header_When_Empty => True);
            end;
         end Build_And_Print_List_Table;

      begin
         Resolve_Crossing_Vars;

         Accumulate_Tuples;

         --  Title.
         declare
            T : Unbounded_String :=
              To_Unbounded_String ("Table of ") & Names (1);
         begin
            for I in 2 .. K loop
               Append (T, " by " & Names (I));
            end loop;
            IO.Put_Line (To_String (T));
         end;
         IO.New_Line;

         Build_And_Print_List_Table;

         if not Include_Missing and then Missing > 0 then
            IO.New_Line;
            IO.Put_Line ("Frequency Missing = " & Trim (Missing'Image, Both));
         end if;
      end;
   end Render_List;

   --  Dispatch one request within one group (extended in Tasks 6-10).
   procedure Render_Request (Rows : Row_Index_Vectors.Vector; Req : Table_Request)
   is
      K   : Natural := 0;
      Cur : Variable_List := Req.Vars;
   begin
      while Cur /= null loop
         K := K + 1;
         Cur := Cur.Next;
      end loop;
      if K = 1 then
         declare
            Col : constant String :=
              Req.Vars.Var.Start_Name (1 .. Req.Vars.Var.Start_Len);
         begin
            Render_One_Way (Rows, Col);
            if Stmt.Table_CHISQ then
               Put_Chisq_1Way (Rows, Col);
               if Save_Active then
                  Save_Chisq_1Way (Rows, Col);
               end if;
            end if;
         end;
      elsif K = 2 then
         declare
            V1 : constant String :=
              Req.Vars.Var.Start_Name (1 .. Req.Vars.Var.Start_Len);
            V2 : constant String :=
              Req.Vars.Next.Var.Start_Name (1 .. Req.Vars.Next.Var.Start_Len);
         begin
            --  Display (grid or /LIST) is independent of the statistics.
            if Stmt.Table_LIST then
               Render_List (Rows, Req);
            else
               Render_Two_Way_Grid (Rows, V1, V2);
            end if;
            if Stmt.Table_CHISQ then
               Put_Chisq_2Way (Rows, V1, V2);
               if Save_Active then
                  Save_Chisq_2Way (Rows, V1, V2);
               end if;
            end if;
         end;
      else
         --  K >= 3: list-form rendering only.
         Render_List (Rows, Req);
         if Stmt.Table_CHISQ then
            IO.Put_Line ("TABLES: /CHISQ is not computed for tables of "
                         & "three or more variables");
         end if;
      end if;
   end Render_Request;

   --  ---- request expansion (ADR-089) ----
   --  The requests as run.  Each factor of a request -- a name, an array
   --  name (virtual or DIM), a dash range or a colon range -- stands for
   --  its variables in order (ADR-089), and a request stands for every
   --  combination of its factors' variables, the leftmost factor varying
   --  slowest (ADR-090): with ARR = A B, ARR*X1:X2 is A*X1 A*X2 B*X1 B*X2.
   --  Every node of the result is allocated here, so Free_Requests can
   --  release all of it without touching the AST.
   procedure Free_Var is new Ada.Unchecked_Deallocation
     (Variable_List_Node, Variable_List);
   procedure Free_Req is new Ada.Unchecked_Deallocation
     (Table_Request_Node, Table_Request);

   procedure Free_Requests (First : in out Table_Request) is
      R : Table_Request := First;
   begin
      while R /= null loop
         declare
            Next_R : constant Table_Request := R.Next;
            V      : Variable_List := R.Vars;
         begin
            while V /= null loop
               declare
                  Next_V : constant Variable_List := V.Next;
               begin
                  Free_Var (V);
                  V := Next_V;
               end;
            end loop;
            Free_Req (R);
            R := Next_R;
         end;
      end loop;
      First := null;
   end Free_Requests;

   function Expand_Requests (First : Table_Request) return Table_Request is
      Head, Tail : Table_Request := null;

      function Name_Of (V : Variable_List) return String is
        (V.Var.Start_Name (1 .. V.Var.Start_Len));

      function Var_Node (Name : String) return Variable_List is
         R : Variable_Range;
      begin
         if Name'Length > Max_Name_Len then
            raise SData_Core.Script_Error with
              "TABLES: variable name too long: '" & Name & "'";
         end if;
         R.Start_Name (1 .. Name'Length) := Name;
         R.Start_Len := Name'Length;
         R.End_Len := 0;
         return new Variable_List_Node'(Var => R, Next => null, others => <>);
      end Var_Node;

      --  The variables one factor stands for.
      function Factor_Names (V : Variable_List) return Name_Vectors.Vector is
         Result : Name_Vectors.Vector;
      begin
         if V.Members /= null then
            --  A group: its items' variables, in order (ADR-092).
            declare
               M : Variable_List := V.Members;
            begin
               while M /= null loop
                  Result.Append (Factor_Names (M));
                  M := M.Next;
               end loop;
            end;
         elsif V.Is_Element then
            --  NAME(i) or NAME(i:j): elements of an array (ADR-092).
            declare
               Arr : constant String := To_Upper (Name_Of (V));
               Lo, Hi : Integer;
            begin
               if not SData_Core.Variables.Has_Array (Arr) then
                  raise SData_Core.Script_Error with
                    "TABLES: " & Name_Of (V) & " is not an array";
               end if;
               SData_Core.Variables.Get_Array_Bounds (Arr, Lo, Hi);
               if V.Elem_Lo < Lo or else V.Elem_Hi > Hi then
                  raise SData_Core.Script_Error with
                    "TABLES: subscript out of range for " & Name_Of (V)
                    & " (" & Trim (Lo'Image, Both) & " to "
                    & Trim (Hi'Image, Both) & ")";
               end if;
               for I in V.Elem_Lo .. V.Elem_Hi loop
                  Result.Append (To_Unbounded_String
                    (SData_Core.Variables.Get_Array_Element_Column (Arr, I)));
               end loop;
            end;
         elsif V.Var.Is_Range then
            declare
               One : Variable_List := new Variable_List_Node'(Var => V.Var, Next => null, others => <>);
            begin
               Result := Expand_Var_List (One);
               Free_Var (One);
            exception
               when others =>
                  Free_Var (One);
                  raise;
            end;
         elsif SData_Core.Variables.Has_Array (Name_Of (V)) then
            Result := SData_Core.Variables.Expand_Array_Names
                        (To_Upper (Name_Of (V)));
            if Result.Is_Empty then
               raise SData_Core.Script_Error with
                 "TABLES: the array " & Name_Of (V) & " has no members";
            end if;
         else
            Result.Append (To_Unbounded_String (Name_Of (V)));
         end if;
         return Result;
      end Factor_Names;

      package Factor_Vectors is new Ada.Containers.Vectors
        (Positive, Name_Vectors.Vector, Name_Vectors."=");

      Req : Table_Request := First;
   begin
      while Req /= null loop
         declare
            Factors : Factor_Vectors.Vector;
            V       : Variable_List := Req.Vars;
         begin
            while V /= null loop
               Factors.Append (Factor_Names (V));
               V := V.Next;
            end loop;
            --  Odometer over the factors: the last index turns fastest.
            declare
               K   : constant Positive := Positive (Factors.Length);
               Idx : array (1 .. K) of Positive := (others => 1);
               Pos : Natural;
            begin
               loop
                  declare
                     R           : constant Table_Request := new Table_Request_Node;
                     Last_V      : Variable_List := null;
                  begin
                     if Head = null then Head := R; else Tail.Next := R; end if;
                     Tail := R;
                     for F in 1 .. K loop
                        declare
                           C : constant Variable_List :=
                             Var_Node (To_String (Factors (F) (Idx (F))));
                        begin
                           if Last_V = null then R.Vars := C; else Last_V.Next := C; end if;
                           Last_V := C;
                        end;
                     end loop;
                  end;
                  Pos := K;
                  while Pos >= 1 and then Idx (Pos) = Natural (Factors (Pos).Length) loop
                     Idx (Pos) := 1;
                     Pos := Pos - 1;
                  end loop;
                  exit when Pos = 0;
                  Idx (Pos) := Idx (Pos) + 1;
               end loop;
            end;
         end;
         Req := Req.Next;
      end loop;
      return Head;
   exception
      when others =>
         Free_Requests (Head);
         raise;
   end Expand_Requests;

   Reqs : Table_Request := null;

begin
   if Pending_Deferred > 0 then
      raise SData_Core.Script_Error with
        "TABLES: pending program statements exist; issue RUN or NEW first";
   end if;

   Reqs := Expand_Requests (Stmt.Requests);

   --  /SAVE takes exactly one table.  The parser counts the requests as
   --  written; an array or range is only counted here, once expanded.
   if Save_Active and then Reqs /= null and then Reqs.Next /= null then
      raise SData_Core.Script_Error with
        "TABLES: /SAVE requires exactly one table, but the request expands"
        & " to more than one";
   end if;

   --  Validate every crossing variable up front -- before any output -- so a
   --  mistyped name raises a clean error instead of silently rendering an empty
   --  table (audit 2026-07-08 remediation #1). Mirrors the STATS/AGGREGATE
   --  Phase-1 unknown-variable check; the render path only ever uses Start_Name,
   --  so that is what we verify.
   declare
      Req : Table_Request := Reqs;
   begin
      while Req /= null loop
         declare
            V : Variable_List := Req.Vars;
         begin
            while V /= null loop
               declare
                  Col : constant String :=
                    V.Var.Start_Name (1 .. V.Var.Start_Len);
               begin
                  if not SData_Core.Table.Has_Column (Col) then
                     raise SData_Core.Script_Error with
                       "TABLES: unknown variable '" & Col & "'";
                  end if;
               end;
               V := V.Next;
            end loop;
         end;
         Req := Req.Next;
      end loop;
   end;

   --  /SAVE (ADR-071): declare the Output_* staging schema once, before the
   --  group loop, so every group's rows accumulate into the same table
   --  (matching STATS/AGGREGATE's own "one combined output table" BY
   --  convention) -- Stmt.Table_Save_Len > 0 implies exactly one request
   --  (checked above, after expansion), so Reqs names it unambiguously.
   if Save_Active then
      Init_Save_Schema (Reqs);
   end if;

   --  Group_Boundaries rebuilds the SELECT filter map internally, so an active
   --  SELECT filter is honored with no separate Execute_Rebuild_Filter call.
   --  It is a read-only view/grouping query -- it does not mutate the table,
   --  PDV, SAVE, the SELECT expression, or BY -- so TABLES stays print-only.
   declare
      Groups      : constant SData_Core.Commands.Row_Group_Vectors.Vector :=
        SData_Core.Commands.Group_Boundaries;
      Multi_Group : constant Boolean :=
        SData_Core.Table.By_Var_Count > 0
          and then Natural (Groups.Length) > 1;
      Selected    : Natural := 0;
   begin
      for G of Groups loop
         Selected := Selected + Natural (G.Length);
      end loop;
      Use_Cache := Use_Cache
        and then Long_Long_Integer (Selected) * 4
                   >= Long_Long_Integer (Table_Rows);
      for G of Groups loop
         if Multi_Group then
            Put_By_Header (G.First_Element);
         end if;
         declare
            Req : Table_Request := Reqs;
         begin
            while Req /= null loop
               Gather_Request_Columns (Req);
               Render_Request (G, Req);
               if Save_Active then
                  Save_Request_Rows (G, Req);
               end if;
               IO.New_Line;
               Req := Req.Next;
            end loop;
         end;
      end loop;
   end;

   --  /SAVE (ADR-071): write the accumulated crosstab now that every group
   --  has been processed, then -- a second, independent pass, since the
   --  single Output_* staging area cannot hold both tables at once -- the
   --  /CHISQ statistics file if one was requested and any group actually
   --  produced a computed (R.Valid) statistic.  Neither write disturbs
   --  Data_Table (SData_Core.Table.Table_View, ADR-071): TABLES stays
   --  print-only.
   if Save_Active then
      if SData_Core.Table.Output_Is_Spilled then
         raise SData_Core.Script_Error with
           "TABLES: /SAVE not supported -- the crosstab result is too "
           & "large (exceeds the configured spill threshold)";
      end if;
      declare
         Full_Save  : constant String :=
           Full_Path (Stmt.Table_Save_File (1 .. Stmt.Table_Save_Len), "SAVE");
         Main_Saved : Boolean := False;
      begin
         begin
            SData_Core.File_IO.Open_Output
              (File_Name => Full_Save,
               Fmt        => Stmt.Table_Save_Fmt,
               Delimiter  => (if Stmt.Table_Save_DLM_Len > 0
                              then Stmt.Table_Save_DLM (1 .. Stmt.Table_Save_DLM_Len)
                              else ","),
               Write_Header => Stmt.Table_Save_Header,
               Allow_Overwrite => SData_Core.Config.Runtime.Options_SAVEOVERWRT,
               Charset      => (if Stmt.Table_Save_Charset_Len > 0
                                then Stmt.Table_Save_Charset
                                       (1 .. Stmt.Table_Save_Charset_Len)
                                else ""),
               Decimals     => (if Stmt.Table_Save_Decimals_Specified
                                then Stmt.Table_Save_Decimals else -1),
               View         => SData_Core.Table.Output_View);
            Main_Saved := True;
         exception
            --  Write_CSV already prints "SAVE aborted -- file already
            --  exists: ..." before raising -- swallow here rather than let
            --  it surface a second, unhandled-exception-shaped message,
            --  matching the SAVE command's own call sites.  Main_Saved
            --  stays False, so the /CHISQ file (below) is skipped too --
            --  a refused main write means /SAVE as a whole did not happen.
            when SData_Core.File_IO.Save_Refused => null;
         end;

         if Main_Saved
           and then Stmt.Table_CHISQ
           and then not Chisq_Buf.Is_Empty
         then
            declare
               Chisq_Name : constant String :=
                 (if Stmt.Table_Chisq_File_Len > 0
                  then Full_Path
                         (Stmt.Table_Chisq_File (1 .. Stmt.Table_Chisq_File_Len),
                          "SAVE")
                  else Derive_Chisq_Name (Full_Save));
            begin
               Write_Chisq_Save_File (Chisq_Name);
            end;
         end if;
      end;
   end if;

   Free_Requests (Reqs);
   IO.Put_Line ("TABLES complete.");
exception
   when others =>
      Free_Requests (Reqs);
      raise;
end Execute_Tables;
