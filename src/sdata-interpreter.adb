--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with SData.Help;
with SData_Core.Commands;
with SData_Core.Signals;
with SData_Core.Table;     use SData_Core.Table;
with SData_Core.Values;    use SData_Core.Values;
with SData_Core.Variables; use SData_Core.Variables;
with SData_Core.Evaluator; use SData_Core.Evaluator;
with GNAT.Strings; use GNAT.Strings;
with SData.System;
with SData_Core.Statistics;
with SData.Parser; use SData.Parser;
with Ada.Streams.Stream_IO;
with SData_Core.Config;         use SData_Core.Config;
with SData_Core.Config.Runtime;
with SData_Core.IO;        use SData_Core.IO;
with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Strings.Hash;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;    use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Ada.Text_IO.Unbounded_IO;
with SData.Transient_Table;
with SData.Merge;
with SData.Reserved_Keywords;
with SData_Core.File_IO;

--  SData.Interpreter — statement executor and data step engine.
--
--  Execution model (three tiers). This comment and CLAUDE.md's own tier
--  table had drifted independently from a shared original text for months
--  without either being revisited before a 2026-08-13 re-audit caught it;
--  both are descriptive copies -- the operational ground truth for the
--  Declarative tier specifically is the ADR-056 loop-placement-warning set
--  below (search this file for "Stmt.Kind in Stmt_ARRAY"), since that is
--  the one place the boundary has a real, checked consequence rather than
--  just being documentation. Keep both copies in sync with that set when
--  either changes.
--    Declarative       Commands such as USE, BY, SELECT, REPEAT, SAVE, FPATH,
--                      RENAME, HOLD, UNHOLD, RSEED execute immediately and
--                      configure interpreter state or shape the data step
--                      that follows.
--    Immediate         RUN, SORT, AGGREGATE, TRANSPOSE, STATS, NEW, NAMES,
--                      SYSTEM, HELP execute immediately but are not purely
--                      declarative.
--    Deferred          LET, SET, PRINT, IF, FOR, WHILE, WRITE, DELETE are
--                      queued in the statement list between two RUN markers and
--                      executed once per record inside Run_One_Step.
--
--  Data step (Run_One_Step):
--    1. Optionally rebuild the SELECT filter index map.
--    2. Determine the iteration count (logical row count when filtered,
--       Repeat_Count when REPEAT is active, or Row_Count otherwise).
--    3. For each logical row: load the PDV, set BOG/EOG indicators, execute
--       the deferred statement body, then flush the PDV to the output table
--       (unless an explicit WRITE has already done so or the record was
--       deleted).
--    4. Commit the output table, clear the stale filter map, and reset
--       Repeat_Active so subsequent RUNs iterate the committed table.
--
--  SELECT filter:
--    Select_Filter_Expr stores the filter expression persistently across RUNs.
--    At the start of each Run_One_Step the expression is re-evaluated for
--    every physical row to build a fresh Index_Array (logical→physical map).
--    All navigation functions (RECNO, BOF, EOF, BOG, EOG, LAG, NEXT) then
--    operate in logical space; filtered-out rows are completely invisible.

package body SData.Interpreter is

   --  Per-record execution context, created once per data step and threaded
   --  through the entire execution chain.  Eliminates the Global_Record_Deleted
   --  package variable and makes per-record state visible in signatures.
   --  BY variable names are queried directly from SData_Core.Table (single source
   --  of truth); no local copy is kept here.
   type Step_Context is record
      Deleted : Boolean := False;
      BOG     : Boolean := False;
      EOG     : Boolean := False;
      --  Nesting depth of FOR/WHILE/DO-UNTIL loop bodies currently executing
      --  (0 = not inside one). Used by Execute_Statement's P15 loop-warning
      --  check; maintained by Execute_Control_Flow.
      Loop_Depth : Natural := 0;
   end record;

   --  Program buffer vector — canonical program store; provides both indexed
   --  access (LIST, DELETE) and traversal order for RUN.
   type Program_Entry is record
      Stmt   : Statement_Access;
      Source : Unbounded_String;
   end record;
   package Program_Vectors is new Ada.Containers.Vectors (Positive, Program_Entry);
   Active_Program_Vec : Program_Vectors.Vector;

   --  Vector of physical row indices — used by the TABLES counting engine
   --  (Execute_Tables subunit) for level building.  Renamed onto sdata-core's
   --  public instantiation so Group_Boundaries results feed the renderers
   --  directly, with no per-group type conversion (milestone refactor R3).
   package Row_Index_Vectors renames SData_Core.Commands.Row_Index_Vectors;

   --  Count of deferred statements queued since the most recent RUN (or NEW).
   --  These are "pending / un-run": their per-record effect has not yet been
   --  committed to the table.  AGGREGATE refuses to run while any are pending
   --  (error #10) because it would otherwise silently aggregate the table
   --  without their effect; a RUN (which executes and resets the count) or NEW
   --  resolves the condition.  Maintained by BOTH execution paths — the REPL
   --  (Add_To_Active_Program / Run_Active_Program) and the batch linked-list
   --  walker in Execute — so #10 fires consistently in interactive and script
   --  modes.
   Pending_Deferred : Natural := 0;

   --  Set by Ensure_Pending_Flushed (issue #70 / ADR-055) immediately before
   --  it performs an implicit RUN's commit, and consumed by Commit_Step
   --  (reset to False either way). A registered SAVE is one-shot -- consumed
   --  by whichever commit point reaches it first (Flush_Pending_Save clears
   --  it after writing) -- so without this, an implicit RUN's own commit
   --  would silently steal the write meant for the triggering command's
   --  result. When True, Commit_Step passes Flush_Save => False through to
   --  SData_Core.Commands.Execute_Commit_Step for this one commit only,
   --  leaving the SAVE registered for the triggering command's own
   --  save-flush (SORT's direct Execute_Commit_Step call, or
   --  AGGREGATE/TRANSPOSE/STATS's Commit_Reshaped_Table) to pick up.
   Suppress_Next_Save_Flush : Boolean := False;

   --  Program-buffer insertion cursor (REPL editing, issue #32).
   --  When Append_Mode is True, newly queued deferred statements append
   --  (default).  When False, they are inserted after line Insert_Point
   --  (0 = before line 1) and the cursor advances past each one.  Sticky:
   --  persists across RUN; reset to append only by USE, REPEAT, or NEW
   --  (Clear_Deferred_Program / Clear_Active_Program) or another INSERT.
   Append_Mode  : Boolean := True;
   Insert_Point : Natural := 0;

   --  Sole consumer: Run_REPL's dispatch decision (sdata_main.adb) -- batch
   --  mode (Execute, below) never calls this, it has its own separate
   --  deferred-kind exclusion list.  Stmt_TABLES was missing here even
   --  though Execute_Statement dispatches it as Immediate: the REPL queued
   --  a bare TABLES statement as if deferred, and process_one_record.adb's
   --  per-record whitelist doesn't cover it either, so it silently never
   --  ran (issue #68).  Keep this list and Execute_Statement's case in sync.
   --  Stmt_UNSET was the same bug: absent here,
   --  UNSET was queued as deferred in the REPL and, being absent from
   --  process_one_record.adb's whitelist too, never fired at all
   --  interactively -- unlike batch, where Execute's own exclusion list
   --  already dispatched it immediately. UNSET is genuinely single-shot
   --  Immediate by design (it deallocates a temporary variable *now*; if a
   --  not-yet-run deferred SET/LET for the same name precedes it in the
   --  same pending span, UNSET correctly has nothing to remove yet -- that's
   --  Immediate semantics acting on current state, not a bug, and the
   --  variable can simply be redefined by a later SET), so the fix here is
   --  the only piece needed: no change to the per-record whitelist.
   function Is_Immediate (Kind : Statement_Kind) return Boolean is
   begin
      return Kind in
         Stmt_USE | Stmt_SAVE | Stmt_KEEP | Stmt_DROP |
         Stmt_RENAME | Stmt_NAMES | Stmt_LIST | Stmt_DISPLAY | Stmt_RUN | Stmt_QUIT | Stmt_END |
         Stmt_HOLD | Stmt_UNHOLD | Stmt_ARRAY | Stmt_DIM | Stmt_REPEAT | Stmt_NEW |
         Stmt_DIGITS | Stmt_HELP | Stmt_OUTPUT | Stmt_RSEED | Stmt_FPATH |
         Stmt_ECHO | Stmt_SORT | Stmt_BY | Stmt_SELECT_FILTER | Stmt_SUBMIT |
         Stmt_SYSTEM | Stmt_PROGRAM_REMOVE | Stmt_OPTIONS | Stmt_AGGREGATE |
         Stmt_TRANSPOSE | Stmt_STATS | Stmt_TABLES | Stmt_PROGRAM_INSERT |
         Stmt_UNSET | Stmt_NOTE;
   end Is_Immediate;

   procedure Set_Interactive (Val : Boolean) is
   begin
      SData_Core.IO.Set_Interactive (Val);
   end Set_Interactive;

   type Step_Action is (Action_Continue, Action_Step, Action_Run);

   --  Result type for the Group_Flags pure function.
   type Group_Flags_Result is record
      BOG : Boolean;
      EOG : Boolean;
   end record;

   --  Forward declarations for internal logic.
   procedure Execute_Statement    (Stmt : Statement_Access; Ctx : in out Step_Context);
   procedure Execute_List         (List : Statement_Access; Ctx : in out Step_Context; Boundary : Statement_Access := null);
   procedure Execute_Assignment      (Stmt : Statement_Access);
   procedure Execute_Print        (Stmt : Statement_Access);
   procedure Execute_Note         (Stmt : Statement_Access);
   procedure Print_Value_List     (Args : Expression_List;
                                    Check_Permanent : access procedure (Arr_Name : String; Idx : Integer) := null;
                                    Seps : String := "";
                                    Trailing_Semi : Boolean := False);
   procedure Execute_Control_Flow (Stmt : Statement_Access; Ctx : in out Step_Context);
   procedure Execute_Metadata        (Stmt : Statement_Access);
   procedure Execute_Program_Remove  (Stmt : Statement_Access);
   procedure Execute_Program_Insert  (Stmt : Statement_Access);
   procedure Execute_Declarative     (Stmt : Statement_Access);
   procedure Execute_USE (Stmt : Statement_Access);
   procedure Execute_IO           (Stmt : Statement_Access; Loop_Depth : Natural := 0);
   procedure Execute_Tables          (Stmt : Statement_Access);
   --  C5: entry-time single-statement checker (body is a separate subunit).
   procedure Analyze_One          (Stmt : Statement_Access);
   --  ADR-062: unknown-function/arity static checks, reused (not duplicated)
   --  by RSEED/NOTE/DIM/SAVE's IF= at their own dispatch points -- declared
   --  here, ahead of the Execute_Note/Execute_Metadata/Execute_Declarative
   --  subunit stubs below, so those subunits can see them (a subunit only
   --  has visibility into what is declared before its stub in the parent
   --  body). Check_Expr and Check_Statement remain mutually recursive with
   --  Check_Body; their bodies stay where Check_Body already is, this is
   --  only the forward declaration.
   procedure Check_Statement (S : Statement_Access; Check_Undefined : Boolean);
   procedure Check_Expr (E : Expression_Access; Check_Undefined : Boolean);
   function  Group_Flags (Logical_I     : Positive;
                          Logical_Count : Natural)
                          return Group_Flags_Result;
   procedure Process_One_Record   (Logical_I        : Positive;
                                    Logical_Count    : Natural;
                                    Start            : Statement_Access;
                                    Boundary         : Statement_Access;
                                    Global_Has_Write : Boolean;
                                    Ctx              : in out Step_Context;
                                    Pause_After      : Boolean := False;
                                    Action           : out Step_Action);
   procedure Commit_Step;
   procedure Run_One_Step         (Start, Boundary : Statement_Access);

   function Full_Path (Path : String; Category : String) return String;

   --  Set to track columns provided by the input file (to skip reset).
   package Name_Sets is new Ada.Containers.Indefinite_Hashed_Sets
     (Element_Type => String,
      Hash         => Ada.Strings.Hash,
      Equivalent_Elements => "=");
   Input_File_Columns : Name_Sets.Set;

   --  Set of script files currently in the SUBMIT execution chain (for cycle detection).
   Submit_Chain : Name_Sets.Set;

   --  ADR-081: a PRINT/NOTE ending in a semicolon leaves its output line
   --  unfinished (as in Bywater BASIC).  Set by Print_Value_List and cleared
   --  when a PRINT/NOTE ends its line; Print_Run_Complete closes an
   --  unfinished line first so the RUN message does not run on to it.
   Print_Line_Open : Boolean := False;

   --  ADR-058: submitted-file paths that have already produced at least one
   --  ADR-056 declarative-in-loop warning while loop-nested. SUBMIT
   --  re-parses its file fresh on every call (unlike an inline loop body's
   --  static, reused AST), so ADR-056's own per-AST-node Warned_In_Loop flag
   --  can't dedupe across repeated SUBMIT invocations of the same file --
   --  this set does that instead, keyed by the same Full_Path-normalized
   --  value Submit_Chain already uses. Persists for the session; cleared at
   --  NEW (Clear_Warned_Submit_Paths), matching Warned_In_Loop's own
   --  effective scope (which ends only when NEW discards the active
   --  program).
   Warned_Submit_Paths : Name_Sets.Set;

   --  Shared semantic-checker state — populated by Analyze_Deferred (Pass 1)
   --  and left empty by Analyze_One.  Visible to both separate subunits so
   --  the shared Check_Statement / Check_Expr helpers (defined below, before the
   --  "is separate" stubs) can access it without duplication.
   Introduced : Name_Sets.Set;

   --  Maximum SUBMIT nesting depth.  Cycle detection (Submit_Chain) catches a
   --  file re-entering itself; this bounds a chain of *distinct* files so deep
   --  nesting cannot exhaust the stack.  Submit_Chain.Length is the current
   --  depth, since one entry is inserted per active SUBMIT level.
   Max_Submit_Depth : constant := 64;

   --  Multi-target SAVE registration. When non-empty, supersedes the
   --  single-target Save_File_* fields in SData_Core.Config.Runtime
   --  for the duration of the next RUN. Cleared by RUN flush, by an
   --  empty SAVE statement, or by NEW.
   type Save_Target is record
      File_Path : Unbounded_String;
      Alias     : Unbounded_String;        --  empty = no alias
      Opts      : SData.AST.Spec_Options;
   end record;
   type Save_Target_Access is access all Save_Target;
   package Save_Target_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Save_Target_Access);
   Registered_Saves : Save_Target_Vectors.Vector;

   --  Names of IN= variables created by the most recent multi-dataset USE.
   --  These are read-only Integer columns carrying provenance; user code is
   --  rejected from overwriting them via LET or SET.  Cleared on NEW or on
   --  any subsequent USE (single or multi-dataset).
   Readonly_IN_Names : Name_Sets.Set;

   procedure Register_Readonly_IN_Name (Name : String) is
   begin
      Readonly_IN_Names.Include (To_Upper (Name));
   end Register_Readonly_IN_Name;

   procedure Clear_Readonly_IN_Names is
   begin
      Readonly_IN_Names.Clear;
   end Clear_Readonly_IN_Names;

   function Is_Readonly_IN_Name (Name : String) return Boolean is
   begin
      return Readonly_IN_Names.Contains (To_Upper (Name));
   end Is_Readonly_IN_Name;

   --  Names of IN= variables scheduled for automatic removal once the next
   --  RUN completes -- design.md calls IN= a "temporary" provenance
   --  variable, and this is what makes that true: usable in LET/IF during
   --  the upcoming RUN (nothing consults this set before then), gone
   --  afterward, and never written by a deferred SAVE (Commit_Step applies
   --  pending mods, this set included, before it flushes any pending SAVE).
   --  Consumed by Apply_Pending_Mods via a silent, Has_Column-guarded drop
   --  distinct from Execute_DROP's user-facing validate-and-raise path, so
   --  an unrelated KEEP that already removed the column (Execute_KEEP drops
   --  everything not named) never causes a spurious "does not exist" error;
   --  a KEEP that names the IN= variable explicitly leaves it alone, so it
   --  becomes a genuine permanent variable (design.md sec3.5's "Temporary ->
   --  Permanent via KEEP"), same as any other column. Cleared on NEW, at
   --  the start of every USE (single- or multi-dataset), and by
   --  Apply_Pending_Mods itself once consumed -- same lifecycle as
   --  Readonly_IN_Names above.
   Auto_Drop_IN_Names : Name_Sets.Set;

   procedure Register_Auto_Drop_IN_Name (Name : String) is
   begin
      Auto_Drop_IN_Names.Include (To_Upper (Name));
   end Register_Auto_Drop_IN_Name;

   procedure Clear_Auto_Drop_IN_Names is
   begin
      Auto_Drop_IN_Names.Clear;
   end Clear_Auto_Drop_IN_Names;

   --  Reset per record; set True by any WRITE that fires during the
   --  iteration; consulted at end-of-record to decide whether to
   --  auto-flush.
   Write_Fired_This_Iter : Boolean := False;

   --  Targets that received a WRITE in the current iteration.
   --  Populated by Execute_Statement (Stmt_WRITE); consumed and cleared by
   --  the end-of-record handler.  Stores Save_Target_Access values
   --  rather than indices so the handler doesn't need to re-look them up.
   package Pending_Write_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Save_Target_Access);
   Pending_Writes_This_Iter : Pending_Write_Vectors.Vector;

   --  Per-target accumulator buffers (Follow-on C: per-record routing).
   --  One buffer per registered SAVE target; populated record-by-record
   --  during the data step; flushed to disk at end of Commit_Step.
   type Target_Buffer is record
      Target      : Save_Target_Access;
      Buffer      : SData.Transient_Table.Table;
      Initialized : Boolean := False;  --  schema lazily set on first append
   end record;
   type Target_Buffer_Access is access all Target_Buffer;
   package Target_Buffer_Vectors is new Ada.Containers.Vectors
     (Index_Type => Positive, Element_Type => Target_Buffer_Access);
   Target_Buffers : Target_Buffer_Vectors.Vector;

   --  Initialize_Target_Buffers — create one empty Target_Buffer per
   --  registered SAVE target.  Called at the start of Run_One_Step when
   --  Registered_Saves is non-empty.  Schema is lazily populated on first
   --  record append (Append_Pdv_To_Buffer).
   procedure Initialize_Target_Buffers is
      procedure Free_TB is new Ada.Unchecked_Deallocation
        (Target_Buffer, Target_Buffer_Access);
   begin
      --  Clear any stale buffers first.
      for B of Target_Buffers loop
         declare Tmp : Target_Buffer_Access := B; begin Free_TB (Tmp); end;
      end loop;
      Target_Buffers.Clear;
      for T of Registered_Saves loop
         declare
            B : constant Target_Buffer_Access := new Target_Buffer;
         begin
            B.Target      := T;
            B.Initialized := False;
            Target_Buffers.Append (B);
         end;
      end loop;
   end Initialize_Target_Buffers;

   --  Append_Pdv_To_Buffer — copy the current PDV state into B.Buffer.
   --  On first call (B.Initialized = False) the PDV schema (all current PDV
   --  slot names, including LET-derived columns) is captured from
   --  SData_Core.Variables.Get_PDV_Names.  This mirrors the columns that
   --  Flush_PDV_To_Output would write to the output table.
   procedure Append_Pdv_To_Buffer (B : Target_Buffer_Access) is
      --  Get_PDV_Names returns a heap-allocated list of all current PDV slot
      --  names (including LET-derived columns), mirroring the columns that
      --  Flush_PDV_To_Output would write.  Freed at the end of this procedure.
      PDV_List : GNAT.Strings.String_List_Access :=
                    SData_Core.Variables.Get_PDV_Names;
      PDV_N    : constant Natural :=
                    (if PDV_List = null then 0 else PDV_List.all'Length);
   begin
      if not B.Initialized then
         --  Lazy schema initialization from the PDV name list.  Column type
         --  is inferred from the current slot value (same logic as
         --  Flush_PDV_To_Output).
         for I in 1 .. PDV_N loop
            declare
               Name : constant String := PDV_List.all (I).all;
               V    : constant SData_Core.Values.Value :=
                         SData_Core.Variables.Get_PDV_Value (I);
               Typ  : SData_Core.Table.Column_Type :=
                         SData_Core.Table.Col_Numeric;
            begin
               if V.Kind = SData_Core.Values.Val_Integer then
                  Typ := SData_Core.Table.Col_Integer;
               elsif V.Kind = SData_Core.Values.Val_String then
                  Typ := SData_Core.Table.Col_String;
               end if;
               B.Buffer.Add_Column (Name, Typ);
            end;
         end loop;
         B.Initialized := True;
      end if;
      --  Append a new row and populate it from the current PDV slot values.
      B.Buffer.Add_Row;
      declare
         R_Out : constant Positive :=
            SData.Transient_Table.Row_Count (B.Buffer);
      begin
         for I in 1 .. PDV_N loop
            declare
               Name : constant String := PDV_List.all (I).all;
               V    : constant SData_Core.Values.Value :=
                         SData_Core.Variables.Get_PDV_Value (I);
            begin
               if B.Buffer.Has_Column (Name) then
                  B.Buffer.Set_Value (R_Out, Name, V);
               end if;
            end;
         end loop;
      end;
      --  Free the heap-allocated String_List returned by Get_PDV_Names.
      GNAT.Strings.Free (PDV_List);
   end Append_Pdv_To_Buffer;

   --  Clear_Target_Buffers — free and clear the Target_Buffers vector.
   --  Called after Commit_Step write loop and by the NEW handler.
   procedure Clear_Target_Buffers is
      procedure Free_TB is new Ada.Unchecked_Deallocation
        (Target_Buffer, Target_Buffer_Access);
   begin
      for B of Target_Buffers loop
         declare Tmp : Target_Buffer_Access := B; begin Free_TB (Tmp); end;
      end loop;
      Target_Buffers.Clear;
   end Clear_Target_Buffers;

   --  Should_Write — evaluate a target's IF= expression.
   --  Returns True when the expression is absent or evaluates to non-zero /
   --  non-missing (i.e. the record should be routed to this target).
   function Should_Write (T : Save_Target_Access) return Boolean is
   begin
      if T.Opts.IF_Expr = null then
         return True;
      end if;
      return Is_True (Evaluate (T.Opts.IF_Expr));
   end Should_Write;

   --  Column modifications state.  A dash range (VAR1-VAR5, "table order")
   --  cannot be expanded to individual column names at KEEP/DROP's own
   --  Declarative-tier dispatch time: the endpoints frequently don't exist
   --  in the table yet (e.g. LET-created columns are Deferred and only
   --  materialize at the following RUN).  So a dash-range entry stores its
   --  endpoints unresolved and is expanded against the table's final
   --  post-commit schema in Apply_Pending_Mods, matching how single names
   --  and colon ranges are already resolved late.
   type Column_Mod_Kind is (Mod_Keep, Mod_Drop);
   type Column_Mod_Node;
   type Column_Mod_List is access Column_Mod_Node;
   type Column_Mod_Node is record
      Kind     : Column_Mod_Kind;
      Name     : String (1 .. Max_Name_Len);
      Len      : Natural;
      Is_Range : Boolean := False;
      End_Name : String (1 .. Max_Name_Len) := (others => ' ');
      End_Len  : Natural := 0;
      Next     : Column_Mod_List;
   end record;

   procedure Free_Mod is new Ada.Unchecked_Deallocation (Column_Mod_Node, Column_Mod_List);

   Pending_Mods      : Column_Mod_List := null;
   Pending_Mods_Tail : Column_Mod_List := null;

   --  Persistent SELECT filter expression now lives in
   --  SData_Core.Config.Runtime.Select_Filter_Expr, managed by
   --  SData_Core.Commands.Execute_SELECT.  The filter map is rebuilt from
   --  that expression at the start of every RUN so that it is always valid
   --  against the current table.



   procedure Add_To_Active_Program (Stmt : Statement_Access; Source : String := "") is
   begin
      if Stmt = null then return; end if;
      --  C5: run entry-time fast feedback before queuing.  A violation raises
      --  SData_Core.Script_Error; the statement is never appended.
      Analyze_One (Stmt);
      if Append_Mode then
         Active_Program_Vec.Append ((Stmt => Stmt, Source => To_Unbounded_String (Source)));
      else
         --  Insert after line Insert_Point (vector index Insert_Point + 1),
         --  then advance the cursor so consecutive inserts keep their order.
         Active_Program_Vec.Insert
           (Before   => Insert_Point + 1,
            New_Item => (Stmt => Stmt, Source => To_Unbounded_String (Source)));
         Insert_Point := Insert_Point + 1;
      end if;
      --  A newly queued deferred statement is pending until the next RUN.
      Pending_Deferred := Pending_Deferred + 1;
   end Add_To_Active_Program;

   procedure Finish_Print_Line is
   begin
      if Print_Line_Open then
         New_Line;
         Print_Line_Open := False;
      end if;
   end Finish_Print_Line;

   procedure Clear_Deferred_Program is
   begin
      for E of Active_Program_Vec loop
         SData.AST.Free_Program (E.Stmt);
      end loop;
      Active_Program_Vec.Clear;
      Pending_Deferred := 0;
      Append_Mode  := True;
      Insert_Point := 0;
   end Clear_Deferred_Program;

   procedure Clear_Active_Program is
   begin
      SData_Core.Config.Runtime.Clear_Select_Filter;
      for E of Active_Program_Vec loop
         SData.AST.Free_Program (E.Stmt);
      end loop;
      Active_Program_Vec.Clear;
      Pending_Deferred := 0;
      Append_Mode  := True;
      Insert_Point := 0;
      SData_Core.Table.Clear_Index_Map;
      SData_Core.Table.Clear_By_Vars;
   end Clear_Active_Program;

   --  ADR-058: clears the "already warned" record for loop-nested SUBMIT
   --  files, matching Warned_In_Loop's own effective scope ending at NEW.
   procedure Clear_Warned_Submit_Paths is
   begin
      Warned_Submit_Paths.Clear;
   end Clear_Warned_Submit_Paths;

   --  NEW /PROGRAM's REPL-side worker. Deliberately narrower than
   --  Clear_Active_Program: clears only the queued deferred-statement
   --  buffer and the INSERT cursor, leaving the active SELECT filter, BY
   --  grouping, and index map untouched -- those are declarative state
   --  already in effect, not part of "the queued program" in the sense
   --  /PROGRAM promises to clear.
   procedure Clear_Program_Only is
   begin
      for E of Active_Program_Vec loop
         SData.AST.Free_Program (E.Stmt);
      end loop;
      Active_Program_Vec.Clear;
      Pending_Deferred := 0;
      Append_Mode  := True;
      Insert_Point := 0;
   end Clear_Program_Only;

   procedure Debug_Trace (Msg : String; Level : Positive) is
   begin
      if SData_Core.Config.Debug_Level >= Level then
         Put_Line_Error ("[debug] " & Msg);
      end if;
   end Debug_Trace;

   function Debug_Value (V : Value) return String is
   begin
      case V.Kind is
         when Val_Numeric  =>
            return To_String_Formatted (V);
         when Val_Integer  =>
            return To_String_Formatted (V);
         when Val_String   =>
            return """" & To_String (V.Str_Val) & """";
         when Val_Missing  =>
            return "<missing>";
      end case;
   end Debug_Value;

   Break_Triggered : exception;

   procedure Inspect_PDV
     (Logical_I     :        Positive;
      Logical_Count :        Natural;
      Action        :    out Step_Action)
   is separate;

   function Friendly_Message
     (E : Ada.Exceptions.Exception_Occurrence) return String is
      Msg : constant String := Ada.Exceptions.Exception_Message (E);
   begin
      --  Keep a message the program wrote itself; replace the compiler's
      --  "unit.adb:NNN ... check failed" / "bad input for 'Value" text.
      if Ada.Strings.Fixed.Index (Msg, ".adb:") > 0
         or else Ada.Strings.Fixed.Index (Msg, "bad input for") > 0
         or else Ada.Strings.Fixed.Index (Msg, "explicit raise") > 0
         or else Msg'Length = 0
      then
         return "numeric overflow or value out of range";
      end if;
      return Msg;
   end Friendly_Message;

   function Nesting_Too_Deep_Message return String is
     ("Error: expression or block nested too deeply (out of stack space)");

   function Program_Buffer_Length return Natural is
     (Natural (Active_Program_Vec.Length));

   procedure Run_Active_Program is
   begin
      if Active_Program_Vec.Is_Empty then
         Execute (null);
      else
         declare
            Last    : constant Positive := Natural (Active_Program_Vec.Length);
            Run_Cap : Statement_Access := new Statement (Stmt_RUN);

            --  Restore every transiently-set Next pointer to null and free the
            --  synthetic cap.  This MUST run whether Execute returns normally
            --  or propagates an exception (e.g. a per-record type mismatch in
            --  the REPL, where the error is not continued-on): otherwise the
            --  vector entries stay chained together, and a later
            --  Clear_Active_Program walks one entry's Next chain and frees the
            --  following entries too, double-freeing them on the next loop
            --  iteration (issue #31 — NEW after a failed RUN crashing with
            --  "s-intman.adb:136 explicit raise").
            procedure Unchain is
            begin
               for I in 1 .. Last loop
                  Active_Program_Vec (I).Stmt.Next := null;
               end loop;
               SData.AST.Free_Program (Run_Cap);
            end Unchain;
         begin
            --  Transiently chain vector entries and cap with a synthetic
            --  Stmt_RUN so Execute's outer loop triggers deferred processing.
            --  The program persists across RUN; only NEW/USE/REPEAT replaces it.
            for I in 1 .. Last - 1 loop
               Active_Program_Vec (I).Stmt.Next :=
                  Active_Program_Vec (I + 1).Stmt;
            end loop;
            Active_Program_Vec (Last).Stmt.Next := Run_Cap;
            begin
               Execute (Active_Program_Vec (1).Stmt);
            exception
               when others =>
                  Unchain;
                  raise;
            end;
            Unchain;
         end;
      end if;
      --  The buffer has now been run; nothing is pending.
      Pending_Deferred := 0;
   end Run_Active_Program;

   procedure Add_Pending_Mod (Kind : Column_Mod_Kind; Name : String) is
      New_Mod : constant Column_Mod_List := new Column_Mod_Node;
      Upper   : constant String := To_Upper (Name);
   begin
      New_Mod.Kind := Kind; New_Mod.Len := Upper'Length;
      New_Mod.Name (1 .. Upper'Length) := Upper; New_Mod.Next := null;
      if Pending_Mods = null then Pending_Mods := New_Mod;
      else Pending_Mods_Tail.Next := New_Mod; end if;
      Pending_Mods_Tail := New_Mod;
   end Add_Pending_Mod;

   procedure Add_Pending_Range_Mod
     (Kind : Column_Mod_Kind; Start_Name, End_Name : String)
   is
      New_Mod : constant Column_Mod_List := new Column_Mod_Node;
      U_Start : constant String := To_Upper (Start_Name);
      U_End   : constant String := To_Upper (End_Name);
   begin
      New_Mod.Kind := Kind; New_Mod.Len := U_Start'Length;
      New_Mod.Name (1 .. U_Start'Length) := U_Start;
      New_Mod.Is_Range := True;
      New_Mod.End_Len := U_End'Length;
      New_Mod.End_Name (1 .. U_End'Length) := U_End;
      New_Mod.Next := null;
      if Pending_Mods = null then Pending_Mods := New_Mod;
      else Pending_Mods_Tail.Next := New_Mod; end if;
      Pending_Mods_Tail := New_Mod;
   end Add_Pending_Range_Mod;

   procedure Clear_Pending_Mods is
   begin
      while Pending_Mods /= null loop
         declare Tmp : Column_Mod_List := Pending_Mods;
         begin Pending_Mods := Pending_Mods.Next; Free_Mod (Tmp);
         end;
      end loop;
      Pending_Mods_Tail := null;
   end Clear_Pending_Mods;

   --  Apply_Pending_Mods — two-pass KEEP-then-DROP logic, plus a third pass
   --  for auto-scheduled IN= removal.
   --  Pass 1: if any Mod_Keep entry exists, gather the keep list into a
   --          Name_Vectors.Vector and delegate to Execute_KEEP (which drops
   --          every column NOT in the list).
   --  Pass 2: gather Mod_Drop entries and delegate to Execute_DROP.
   --  This ordering ensures KEEP and DROP can coexist without surprises.
   --  Pass 3: silently drop any still-present Auto_Drop_IN_Names entry not
   --          named in this cycle's KEEP (see that set's own declaration
   --          comment for why this can't reuse Pass 2's Execute_DROP call).
   procedure Apply_Pending_Mods is
      Keep_Names : Name_Vectors.Vector;
      Drop_Names : Name_Vectors.Vector;
      Has_Keep   : Boolean := False;
      Curr       : Column_Mod_List := Pending_Mods;

      procedure Append_Name (Kind : Column_Mod_Kind; Name : String) is
      begin
         case Kind is
            when Mod_Keep =>
               Has_Keep := True;
               Keep_Names.Append (To_Unbounded_String (Name));
            when Mod_Drop =>
               Drop_Names.Append (To_Unbounded_String (Name));
         end case;
      end Append_Name;

      function Kept (Name : String) return Boolean is
      begin
         for K of Keep_Names loop
            if To_String (K) = Name then return True; end if;
         end loop;
         return False;
      end Kept;
   begin
      while Curr /= null loop
         if not Curr.Is_Range then
            Append_Name (Curr.Kind, Curr.Name (1 .. Curr.Len));
         else
            --  Resolve the dash range against the table's schema as it
            --  stands now (post Commit_Output_Table), not as it stood when
            --  KEEP/DROP was dispatched.
            declare
               Start_Name : constant String := Curr.Name (1 .. Curr.Len);
               End_Name   : constant String := Curr.End_Name (1 .. Curr.End_Len);
               Start_Idx, End_Idx : Natural := 0;
            begin
               for I in 1 .. Column_Count loop
                  declare Name : constant String := Column_Name (I); begin
                     if Name = Start_Name then Start_Idx := I; end if;
                     if Name = End_Name   then End_Idx   := I; end if;
                  end;
               end loop;
               if Start_Idx > 0 and End_Idx > 0 then
                  if Start_Idx > End_Idx then
                     declare T : constant Natural := Start_Idx; begin Start_Idx := End_Idx; End_Idx := T; end;
                  end if;
                  for I in Start_Idx .. End_Idx loop
                     Append_Name (Curr.Kind, Column_Name (I));
                  end loop;
               end if;
            end;
         end if;
         Curr := Curr.Next;
      end loop;

      if Has_Keep then
         SData_Core.Commands.Execute_KEEP (Keep_Names);
      end if;
      if not Drop_Names.Is_Empty then
         SData_Core.Commands.Execute_DROP (Drop_Names);
      end if;

      for Name of Auto_Drop_IN_Names loop
         if not (Has_Keep and then Kept (Name))
            and then Has_Column (Name)
         then
            Drop_Column (Name);
         end if;
      end loop;
      Clear_Auto_Drop_IN_Names;

      Clear_Pending_Mods;
   end Apply_Pending_Mods;

   procedure Clear_Registered_Saves is
   begin
      for T of Registered_Saves loop
         --  Opts shares ownership of access fields (Keep_Vars, Drop_Vars,
         --  Rename_Pairs, IF_Expr) with the AST. The AST owns and frees
         --  them via Free_Program; we just null our references.
         T.Opts.Keep_Vars     := null;
         T.Opts.Drop_Vars     := null;
         T.Opts.Rename_Pairs  := null;
         T.Opts.IF_Expr       := null;
         declare
            procedure Free is new Ada.Unchecked_Deallocation
              (Save_Target, Save_Target_Access);
            Tmp : Save_Target_Access := T;
         begin
            Free (Tmp);
         end;
      end loop;
      Registered_Saves.Clear;
   end Clear_Registered_Saves;

   --  Splits Name into an alphabetic prefix and trailing integer suffix.
   --  Returns True on success; Prefix and Num are set on success only.
   function Split_Numeric_Suffix (Name   :     String;
                                   Prefix : out Unbounded_String;
                                   Num    : out Natural) return Boolean is
      I : Integer := Name'Last;
   begin
      while I >= Name'First and then Name (I) in '0' .. '9' loop
         I := I - 1;
      end loop;
      if I = Name'Last then
         Prefix := Null_Unbounded_String; Num := 0; return False;
      end if;
      Prefix := To_Unbounded_String (Name (Name'First .. I));
      Num    := Natural'Value (Name (I + 1 .. Name'Last));
      return True;
   end Split_Numeric_Suffix;

   --  Expand a colon range (Start_Name:End_Name) into a numerically ordered
   --  vector of names.  Returns an empty vector if either name lacks a
   --  numeric suffix or the alphabetic prefixes differ.
   --  When Create_Missing is True, variables not found in the current table
   --  are added as missing-valued columns (used for ARRAY declarations).
   function Expand_Colon_Names (Start_Name    : String;
                                 End_Name      : String;
                                 Create_Missing : Boolean := False)
      return Name_Vectors.Vector
   is
      Result       : Name_Vectors.Vector;
      Start_Prefix : Unbounded_String;
      End_Prefix   : Unbounded_String;
      Start_Num    : Natural;
      End_Num      : Natural;
      Lo, Hi       : Natural;
   begin
      if not Split_Numeric_Suffix (Start_Name, Start_Prefix, Start_Num) or else
         not Split_Numeric_Suffix (End_Name,   End_Prefix,   End_Num)
      then
         return Result;  -- names lack numeric suffixes — silent no-op
      end if;
      if Start_Prefix /= End_Prefix then
         return Result;  -- mismatched prefixes — silent no-op
      end if;
      Lo := Natural'Min (Start_Num, End_Num);
      Hi := Natural'Max (Start_Num, End_Num);
      declare
         Pfx : constant String := To_String (Start_Prefix);
      begin
         for N in Lo .. Hi loop
            declare
               Var_Name : constant String :=
                  Pfx & Ada.Strings.Fixed.Trim (Natural'Image (N), Ada.Strings.Both);
            begin
               if Create_Missing and then not Has_Column (Var_Name) then
                  Add_Column (Var_Name, Col_Numeric);
               end if;
               Result.Append (To_Unbounded_String (Var_Name));
            end;
         end loop;
      end;
      return Result;
   end Expand_Colon_Names;

   --  Expand_Var_List -- expands an AST variable list against the table as it
   --  stands now: a plain name stays itself, a colon range (X1:X3) becomes
   --  the numbered names X1..X3, and a dash range (A-C) becomes every column
   --  from A to C in table order.  For the Immediate/Declarative commands
   --  (STATS, TRANSPOSE, BY, SORT) whose operands are resolved at dispatch;
   --  KEEP/DROP/ARRAY defer dash ranges (see Expand_Range).  An unresolvable
   --  range is an error rather than a silent single-variable fallback (F36).
   function Expand_Var_List (V : Variable_List) return Name_Vectors.Vector is
      Result : Name_Vectors.Vector;
      Cur    : Variable_List := V;
   begin
      while Cur /= null loop
         declare
            Start_Name : constant String :=
               To_Upper (Cur.Var.Start_Name (1 .. Cur.Var.Start_Len));
         begin
            if not Cur.Var.Is_Range then
               --  A plain name is passed through as written (consumers
               --  upper-case it themselves and quote it in messages).
               Result.Append (To_Unbounded_String
                                (Cur.Var.Start_Name (1 .. Cur.Var.Start_Len)));
            else
               declare
                  End_Name : constant String :=
                     To_Upper (Cur.Var.End_Name (1 .. Cur.Var.End_Len));
               begin
                  if Cur.Var.Is_Colon_Range then
                     declare
                        Names : constant Name_Vectors.Vector :=
                           Expand_Colon_Names (Start_Name, End_Name);
                     begin
                        if Names.Is_Empty then
                           raise Script_Error with
                              "invalid range " & Start_Name & ":" & End_Name
                              & " (names must share a prefix and end in a number)";
                        end if;
                        for N of Names loop Result.Append (N); end loop;
                     end;
                  else
                     declare
                        Lo, Hi : Natural := 0;
                     begin
                        for I in 1 .. Column_Count loop
                           if Column_Name (I) = Start_Name then Lo := I; end if;
                           if Column_Name (I) = End_Name   then Hi := I; end if;
                        end loop;
                        if Lo = 0 or else Hi = 0 then
                           raise Script_Error with
                              "undefined variable in range " & Start_Name
                              & "-" & End_Name;
                        end if;
                        if Lo > Hi then
                           declare T : constant Natural := Lo; begin Lo := Hi; Hi := T; end;
                        end if;
                        for I in Lo .. Hi loop
                           Result.Append (To_Unbounded_String (Column_Name (I)));
                        end loop;
                     end;
                  end if;
               end;
            end if;
         end;
         Cur := Cur.Next;
      end loop;
      return Result;
   end Expand_Var_List;

   procedure Expand_Range (Kind : Column_Mod_Kind; Range_Spec : Variable_Range) is
      Start_Name : constant String := (if Range_Spec.Start_Len in 1 .. Max_Name_Len then To_Upper (Range_Spec.Start_Name (1 .. Range_Spec.Start_Len)) else "");
      End_Name   : constant String := (if Range_Spec.End_Len in 1 .. Max_Name_Len then To_Upper (Range_Spec.End_Name (1 .. Range_Spec.End_Len)) else "");
   begin
      if not Range_Spec.Is_Range then
         Add_Pending_Mod (Kind, Start_Name);
      elsif Range_Spec.Is_Colon_Range then
         --  Colon range: numeric order; no creation for DROP, create for others.
         declare
            Names : constant Name_Vectors.Vector :=
               Expand_Colon_Names (Start_Name, End_Name,
                                   Create_Missing => (Kind /= Mod_Drop));
         begin
            for N of Names loop
               Add_Pending_Mod (Kind, To_String (N));
            end loop;
         end;
      else
         --  Dash range: table order.  The endpoints frequently don't exist
         --  yet at this Declarative-tier dispatch point (e.g. LET-created
         --  columns are Deferred, materializing only at the next RUN), so
         --  resolution is deferred to Apply_Pending_Mods, once the table's
         --  schema is final for this step.
         Add_Pending_Range_Mod (Kind, Start_Name, End_Name);
      end if;
   end Expand_Range;

   --  Has_Output_Statement — pre-scan to detect any explicit WRITE within the
   --  current data step body (between two RUN markers).  When a WRITE is found,
   --  the automatic end-of-record flush is suppressed so the step has full
   --  control over which records are written and when.
   function Has_Output_Statement (Stmt : Statement_Access; Boundary : Statement_Access := null) return Boolean is
      Curr : Statement_Access := Stmt;
   begin
      while Curr /= null and then Curr /= Boundary loop
         if Curr.Kind = Stmt_WRITE then return True; end if;

         case Curr.Kind is
            when Stmt_IF =>
               if Has_Output_Statement (Curr.Then_Branch) or else
                  Has_Output_Statement (Curr.Else_Branch) then
                  return True;
               end if;
            when Stmt_FOR =>
               if Has_Output_Statement (Curr.For_Body) then return True; end if;
            when Stmt_WHILE =>
               if Has_Output_Statement (Curr.While_Body) then return True; end if;
            when Stmt_LOOP_DO =>
               if Has_Output_Statement (Curr.Do_Body) then return True; end if;
            when Stmt_SELECT =>
               declare
                  Branch : Case_Branch := Curr.Branches;
               begin
                  while Branch /= null loop
                     if Has_Output_Statement (Branch.Branch_Body) then return True; end if;
                     Branch := Branch.Next;
                  end loop;
                  if Has_Output_Statement (Curr.Otherwise_Part) then return True; end if;
               end;
            when others => null;
         end case;
         Curr := Curr.Next;
      end loop;
      return False;
   end Has_Output_Statement;




   function Full_Path (Path : String; Category : String) return String is
      Cat  : constant String := To_Upper (Category);
      Base : Unbounded_String := Null_Unbounded_String;
      Result : Unbounded_String;

      function Has_Extension (S : String) return Boolean is
      begin
         for I in reverse S'Range loop
            if S (I) = '.' then
               return True;
            elsif S (I) = '/' or else S (I) = '\' then
               return False;
            end if;
         end loop;
         return False;
      end Has_Extension;
   begin
      -- 1. Handle absolute paths
      if Path'Length >= 1 and then (Path (Path'First) = '/' or else (Path'Length >= 2 and then Path (Path'First + 1) = ':')) then
         Result := To_Unbounded_String (Path);
      else
         -- 2. Handle FPATH prepending
         if Cat = "USE" then
            Base := SData_Core.Config.Runtime.FPath_Use;
         elsif Cat = "SAVE" then
            Base := SData_Core.Config.Runtime.FPath_Save;
         elsif Cat = "SUBMIT" then
            Base := SData_Core.Config.Runtime.FPath_Submit;
         elsif Cat = "OUTPUT" then
            Base := SData_Core.Config.Runtime.FPath_Output;
         end if;

         if Base /= Null_Unbounded_String and then To_String (Base) /= "" then
            declare
               B : constant String := To_String (Base);
            begin
               if B (B'Last) = '/' or else B (B'Last) = '\' then
                  Result := To_Unbounded_String (B & Path);
               else
                  Result := To_Unbounded_String (B & "/" & Path);
               end if;
            end;
         else
            Result := To_Unbounded_String (Path);
         end if;
      end if;

      -- 3. Append default extensions if missing
      declare
         S : constant String := To_String (Result);
      begin
         if To_Upper (S) = "MOCK" or else To_Upper (S) = "MOCK_DATA" then
            return S;
         end if;
         if not Has_Extension (S) then
            if Cat = "USE" or else Cat = "SAVE" then
               return S & ".CSV";
            elsif Cat = "SUBMIT" then
               return S & ".CMD";
            elsif Cat = "OUTPUT" then
               return S & ".DAT";
            end if;
         end if;
         return S;
      end;
   end Full_Path;

   --  LET / SET — body extracted to subunit.
   procedure Execute_Assignment (Stmt : Statement_Access) is separate;

   --  PRINT — format and emit expression list or bare column dump.
   procedure Execute_Print (Stmt : Statement_Access) is separate;

   --  NOTE (ADR-059) — Immediate-tier counterpart to PRINT: requires at
   --  least one argument, rejects any argument referencing a permanent
   --  variable anywhere in its expression tree, then reuses PRINT's own
   --  printing logic via Print_Value_List.
   procedure Execute_Note (Stmt : Statement_Access) is separate;

   --  Shared by Execute_Print (non-bare argument list) and Execute_Note
   --  (after its permanent-variable check passes) — extracted so both
   --  commands render identically without duplicating the formatting logic.
   --  Check_Permanent (ADR-063), when non-null, is invoked on each resolved
   --  array element immediately before it is printed, using the SAME
   --  Evaluate result this procedure already computed to resolve the index
   --  -- NOTE passes its per-element check here rather than re-evaluating
   --  the index itself beforehand, because an index expression may not be
   --  idempotent (e.g. RANDOM()); evaluating it twice could check one
   --  element and print a different one. PRINT passes no check (null).
   procedure Print_Value_List (Args : Expression_List;
                                Check_Permanent : access procedure (Arr_Name : String; Idx : Integer) := null;
                                Seps : String := "";
                                Trailing_Semi : Boolean := False) is separate;

   --  IF / WHILE / FOR / LOOP_REPEAT / SELECT — all control flow constructs.
   procedure Execute_Control_Flow (Stmt : Statement_Access; Ctx : in out Step_Context) is separate;

   --  Shared renderer for DISPLAY (ADR-069): a SAS PROC PRINT-style boxed
   --  table -- an Obs column (sequential over the SELECT-filtered logical
   --  row order, the same numbering the old REC# column used) plus one
   --  column per name in Cols, right-justified for numeric/integer columns
   --  and left-justified for character columns.  Column widths are
   --  computed once, globally, before any output is written (same two-pass
   --  approach as Display_Stats_Table).
   --
   --  Unlike Display_Stats_Table, DISPLAY has no BY-grouping (design.md's
   --  DISPLAY entry never mentions BY, and neither call site below ever
   --  inspected By_Var_Count) -- this always renders exactly one box.  A
   --  zero-row result still prints the header + rule + rule with no data
   --  rows -- deliberately the opposite of ADR-068's "(No rows to
   --  display)" message for STATS; see ADR-069's Consequences for why the
   --  two commands' zero-row cases read differently to a user.
   --
   --  SData_Core.Table.Get_Column_Type raises Constraint_Error for a
   --  column name that doesn't exist, but a DISPLAY varlist may name one
   --  (a typo) -- Has_Column guards every call so an unknown column
   --  degrades to right-justified rather than crashing, matching the
   --  pre-existing silent "." behaviour Get_Value_Upper already gives a
   --  missing column (see Execute_Metadata's Resolve, which never
   --  validates a varlist name against the schema either).
   procedure Display_Table
     (Cols      : Name_Vectors.Vector;
      By_Cols   : Name_Vectors.Vector := Name_Vectors.Empty_Vector;
      Has_First : Boolean := False; First_N : Natural := 0;
      Has_Last  : Boolean := False; Last_N  : Natural := 0)
   is
   begin
      --  ADR-070: a SELECT with no intervening RUN leaves Filter_Map stale
      --  (it is normally rebuilt at the start of Run_One_Step). DISPLAY is
      --  an Immediate-tier command and may run before any RUN, so it must
      --  rebuild the map itself before reading the logical row set.
      --  Execute_Rebuild_Filter is a documented no-op with no SELECT
      --  active, so this is safe (and cheap) to call unconditionally --
      --  data-vandal's own DISPLAY (data_vandal-interpreter.adb) already
      --  does exactly this, for the identical reason.
      SData_Core.Commands.Execute_Rebuild_Filter;

      if Cols.Is_Empty then
         Put_Line ("(No columns to display)");
         return;
      end if;

      --  ADR-078: /BY= names must exist -- validated up front, before any
      --  output, matching TABLES's own "validate every crossing variable
      --  up front" precedent (a mistyped name raises a clean error instead
      --  of silently sorting on missing values, which would be a
      --  no-op-shaped bug rather than a loud one).
      for Name of By_Cols loop
         if not Has_Column (To_String (Name)) then
            raise SData_Core.Script_Error with
              "DISPLAY: unknown variable '" & To_String (Name) & "'";
         end if;
      end loop;

      declare
         Rows       : constant Natural := SData_Core.Table.Logical_Row_Count;
         Col_Count  : constant Positive := Positive (Cols.Length);
         Gap        : constant String := "  ";
         Obs_Header : constant String := "Obs";

         Widths       : array (0 .. Col_Count) of Natural;
         Left_Justify : array (1 .. Col_Count) of Boolean;

         function Col_Name (I : Positive) return String is
           (To_String (Cols.Element (I)));

         function Cell (R : Positive; I : Positive) return String is
           (To_String_Formatted
              (Get_Value_Upper (Logical_To_Physical (R), Col_Name (I))));

         function Obs_Cell (R : Positive) return String is
           (Ada.Strings.Fixed.Trim (R'Image, Ada.Strings.Both));

         Rule_Width : Natural;

         procedure Print_Rule is
         begin
            Put_Line ((1 .. Rule_Width => '-'));
         end Print_Rule;

         procedure Print_Header is
         begin
            Put (Ada.Strings.Fixed.Tail (Obs_Header, Widths (0)));
            for I in 1 .. Col_Count loop
               Put (Gap);
               if Left_Justify (I) then
                  Put (Ada.Strings.Fixed.Head (Col_Name (I), Widths (I)));
               else
                  Put (Ada.Strings.Fixed.Tail (Col_Name (I), Widths (I)));
               end if;
            end loop;
            New_Line;
         end Print_Header;

         --  ADR-078: the row ORDER to display -- a permutation (and
         --  possibly a truncation) of the logical row numbers, computed
         --  without touching the Data Table, the SELECT filter, or any
         --  subsequent command (unlike the real SORT command, which
         --  reorders the table in place -- confirmed the wrong tool for a
         --  print-time-only reorder). Order (Natural range <>) rather than
         --  Positive range <> so Rows = 0 still yields a legal empty array
         --  (a Positive index subtype cannot represent the null range
         --  1 .. 0, since 0 is not a valid Positive value).
         type Row_Order_Array is array (Natural range <>) of Positive;

         function Row_Less (R1, R2 : Positive) return Boolean is
         begin
            for Name of By_Cols loop
               declare
                  Col : constant String := To_String (Name);
                  V1  : constant Value := Get_Value_Upper (Logical_To_Physical (R1), Col);
                  V2  : constant Value := Get_Value_Upper (Logical_To_Physical (R2), Col);
                  Num1 : constant Boolean := V1.Kind = Val_Numeric or else V1.Kind = Val_Integer;
                  Num2 : constant Boolean := V2.Kind = Val_Numeric or else V2.Kind = Val_Integer;
               begin
                  if Num1 and then Num2 then
                     declare
                        R1v : constant Real := (if V1.Kind = Val_Integer
                                                 then Real (V1.Int_Val) else V1.Num_Val);
                        R2v : constant Real := (if V2.Kind = Val_Integer
                                                 then Real (V2.Int_Val) else V2.Num_Val);
                     begin
                        if R1v /= R2v then
                           return R1v < R2v;
                        end if;
                     end;
                  else
                     declare
                        S1 : constant String := To_String_Formatted (V1);
                        S2 : constant String := To_String_Formatted (V2);
                     begin
                        if S1 /= S2 then
                           return S1 < S2;
                        end if;
                     end;
                  end if;
               end;
            end loop;
            --  Every /BY= key tied (or no /BY= given, so the loop above
            --  never ran): fall back to original row order, guaranteeing a
            --  deterministic, reproducible result even though
            --  Ada.Containers.Generic_Sorting is not itself guaranteed
            --  stable.
            return R1 < R2;
         end Row_Less;

         package Row_Order_Vectors is new Ada.Containers.Vectors (Positive, Positive);
         package Row_Order_Sorting is new Row_Order_Vectors.Generic_Sorting ("<" => Row_Less);

         Order_Vec : Row_Order_Vectors.Vector;

         --  Included (P) marks whether the P'th element of the (possibly
         --  /BY=-sorted) Order_Vec is displayed. /FIRST= and /LAST= may
         --  BOTH be given (user-directed revision, mid-implementation --
         --  not mutually exclusive): the result is the UNION of "the
         --  first First_N positions" and "the last Last_N positions",
         --  naturally deduplicated when the two ranges overlap or cover
         --  the whole table, with no separator between the two blocks.
         --  1 .. Rows on a Natural-typed Rows resolves to a Natural index
         --  subtype (not Positive), so Rows = 0 still yields the legal
         --  null range 1 .. 0.
         Included  : array (1 .. Rows) of Boolean := (others => False);
         Sel_Count : Natural := 0;
      begin
         for I in 1 .. Col_Count loop
            Left_Justify (I) :=
              Has_Column (Col_Name (I))
              and then Get_Column_Type (Col_Name (I)) = Col_String;
         end loop;

         --  Build the natural order, then /BY=-sort it if requested.
         for R in 1 .. Rows loop
            Order_Vec.Append (R);
         end loop;
         if not By_Cols.Is_Empty then
            Row_Order_Sorting.Sort (Order_Vec);
         end if;

         --  Mark which (sorted) positions to display. "n larger than
         --  Rows" clamps rather than errors, matching USE /MAXROWS='s own
         --  established behavior. Neither option given -> show everything
         --  (today's pre-ADR-078 default, unchanged).
         if not Has_First and then not Has_Last then
            Included := (others => True);
         else
            if Has_First then
               for P in 1 .. Natural'Min (First_N, Rows) loop
                  Included (P) := True;
               end loop;
            end if;
            if Has_Last then
               for P in Rows - Natural'Min (Last_N, Rows) + 1 .. Rows loop
                  Included (P) := True;
               end loop;
            end if;
         end if;
         for P in Included'Range loop
            if Included (P) then
               Sel_Count := Sel_Count + 1;
            end if;
         end loop;

         declare
            --  1-based (not 0-based) so Sel_Count = 0 yields the legal
            --  null range 1 .. 0 -- Natural's own range includes 0 but
            --  not -1, so a 0-based "0 .. Sel_Count - 1" would raise
            --  Constraint_Error computing the upper bound at Sel_Count = 0.
            Order : Row_Order_Array (1 .. Sel_Count);
            J     : Natural := 0;
         begin
            for P in Included'Range loop
               if Included (P) then
                  J := J + 1;
                  Order (J) := Order_Vec.Element (P);
               end if;
            end loop;

            --  Pass 1: compute column widths from headers and every
            --  DISPLAYED cell (not every logical row -- a value in a row
            --  /FIRST=//LAST= excludes must not widen the table).
            Widths (0) := Obs_Header'Length;
            for I in 1 .. Col_Count loop
               Widths (I) := Col_Name (I)'Length;
            end loop;
            for Idx of Order loop
               Widths (0) := Natural'Max (Widths (0), Obs_Cell (Idx)'Length);
               for I in 1 .. Col_Count loop
                  Widths (I) := Natural'Max (Widths (I), Cell (Idx, I)'Length);
               end loop;
            end loop;

            Rule_Width := Widths (0);
            for I in 1 .. Col_Count loop
               Rule_Width := Rule_Width + Gap'Length + Widths (I);
            end loop;

            --  Pass 2: print.  Header + rule + rule always appear, even
            --  with zero displayed rows (design decision -- see procedure
            --  header comment; ADR-078 must not add a separate "empty
            --  order" message here, preserving that behavior exactly).
            Print_Header;
            Print_Rule;
            for Idx of Order loop
               --  Obs always names the row's REAL logical position
               --  (Idx), never a 1..k relabeling of the display order --
               --  so a user can still cross-reference "row 47" after a
               --  /BY= resort or a /LAST= truncation.
               Put (Ada.Strings.Fixed.Tail (Obs_Cell (Idx), Widths (0)));
               for I in 1 .. Col_Count loop
                  Put (Gap);
                  if Left_Justify (I) then
                     Put (Ada.Strings.Fixed.Head (Cell (Idx, I), Widths (I)));
                  else
                     Put (Ada.Strings.Fixed.Tail (Cell (Idx, I), Widths (I)));
                  end if;
               end loop;
               New_Line;
            end loop;
            Print_Rule;
         end;
      end;
   end Display_Table;

   --  "All columns" entry point for bare DISPLAY -- kept as its own named
   --  procedure (rather than inlined at the one call site) since it is a
   --  meaningful, independently-nameable concept.  Since ADR-069, this is
   --  a thin delegation to the shared Display_Table renderer above, not
   --  its own copy of the print logic.
   procedure Display_All_Columns
     (By_Cols   : Name_Vectors.Vector := Name_Vectors.Empty_Vector;
      Has_First : Boolean := False; First_N : Natural := 0;
      Has_Last  : Boolean := False; Last_N  : Natural := 0)
   is
      Cols : Name_Vectors.Vector;
   begin
      for I in 1 .. Column_Count loop
         Cols.Append (To_Unbounded_String (Column_Name (I)));
      end loop;
      Display_Table (Cols, By_Cols, Has_First, First_N, Has_Last, Last_N);
   end Display_All_Columns;

   --  Print_Ruled_Table (ADR-076) -- shared two-pass width/alignment/rule
   --  renderer, generalized from STATS' own original "minimal box" table
   --  (below) so both STATS and TABLES (one-way, list-form, /CHISQ --
   --  src/sdata-interpreter-execute_tables.adb, a subunit of this package
   --  body and therefore able to see this declaration, textually placed
   --  before the "Execute_Tables ... is separate;" stub -- the same
   --  parent-body-visible-to-subunit mechanism Row_Index_Vectors above
   --  already relies on) get identical column-aligned, rule-bracketed
   --  output.  The first Num_Label_Cols columns are left-aligned (Head,
   --  pad right); every remaining column is right-aligned (Tail, pad
   --  left).  Row_Group_Keys (one entry per row, ALWAYS provided -- a
   --  caller with no real BY-style grouping passes the same constant value,
   --  e.g. Null_Unbounded_String, for every row) drives the same
   --  "start a new header block when the key changes" logic STATS' own
   --  print step originated; Show_Group_Key controls whether that key is
   --  also announced as its own line (STATS: only when BY variables are
   --  active; TABLES: only when BY grouping is active -- both map to
   --  "is there more than one group possible", not "is grouping supported
   --  at all").
   type Row_Cells is array (Positive range <>) of Unbounded_String;
   package Row_Cell_Vectors is new Ada.Containers.Indefinite_Vectors
     (Positive, Row_Cells);
   package Opt_String_Vectors is new Ada.Containers.Vectors
     (Positive, Unbounded_String);

   procedure Print_Ruled_Table
     (Num_Label_Cols        : Positive;
      Headers               : Row_Cells;
      Rows                  : Row_Cell_Vectors.Vector;
      Row_Group_Keys        : Opt_String_Vectors.Vector;
      Show_Group_Key        : Boolean;
      Empty_Message         : String := "(No rows to display)";
      --  When True, an empty Rows still prints Header/Rule/Rule (an empty
      --  box) instead of Empty_Message -- TABLES' list-form never had a
      --  "no rows" message pre-ADR-076 (its header always printed even
      --  with zero observed tuples); STATS' own pre-ADR-076 special case
      --  (Empty_Message, no header at all) stays the default so its
      --  behavior is unchanged.
      Force_Header_When_Empty : Boolean := False)
   is
      Col_Count  : constant Positive := Headers'Length;
      Gap        : constant String := "  ";
      Widths     : array (1 .. Col_Count) of Natural;
      Rule_Width : Natural;

      procedure Print_Rule is
      begin
         Put_Line ((1 .. Rule_Width => '-'));
      end Print_Rule;

      procedure Print_Header is
      begin
         for C in 1 .. Col_Count loop
            if C > 1 then
               Put (Gap);
            end if;
            if C <= Num_Label_Cols then
               Put (Ada.Strings.Fixed.Head (To_String (Headers (C)), Widths (C)));
            else
               Put (Ada.Strings.Fixed.Tail (To_String (Headers (C)), Widths (C)));
            end if;
         end loop;
         New_Line;
      end Print_Header;

      Prev_Key    : Unbounded_String;
      First_Group : Boolean := True;
   begin
      if Rows.Is_Empty then
         if Force_Header_When_Empty then
            for C in 1 .. Col_Count loop
               Widths (C) := Length (Headers (C));
            end loop;
            Rule_Width := Widths (1);
            for C in 2 .. Col_Count loop
               Rule_Width := Rule_Width + Gap'Length + Widths (C);
            end loop;
            Print_Header;
            Print_Rule;
         else
            Put_Line (Empty_Message);
         end if;
         return;
      end if;

      --  Pass 1: compute column widths from headers and every cell.
      for C in 1 .. Col_Count loop
         Widths (C) := Length (Headers (C));
      end loop;
      for R in Rows.First_Index .. Rows.Last_Index loop
         declare
            Row : Row_Cells renames Rows (R);
         begin
            for C in 1 .. Col_Count loop
               Widths (C) := Natural'Max (Widths (C), Length (Row (C)));
            end loop;
         end;
      end loop;

      Rule_Width := Widths (1);
      for C in 2 .. Col_Count loop
         Rule_Width := Rule_Width + Gap'Length + Widths (C);
      end loop;

      --  Pass 2: print, grouping contiguous rows that share a group key.
      for R in Rows.First_Index .. Rows.Last_Index loop
         declare
            Key : constant Unbounded_String := Row_Group_Keys (R);
         begin
            if R = Rows.First_Index or else Key /= Prev_Key then
               if not First_Group then
                  Print_Rule;
                  New_Line;
               end if;
               First_Group := False;
               if Show_Group_Key then
                  Put_Line (To_String (Key));
               end if;
               Print_Header;
               Print_Rule;
               Prev_Key := Key;
            end if;
         end;

         declare
            Row : Row_Cells renames Rows (R);
         begin
            for C in 1 .. Col_Count loop
               if C > 1 then
                  Put (Gap);
               end if;
               if C <= Num_Label_Cols then
                  Put (Ada.Strings.Fixed.Head (To_String (Row (C)), Widths (C)));
               else
                  Put (Ada.Strings.Fixed.Tail (To_String (Row (C)), Widths (C)));
               end if;
            end loop;
            New_Line;
         end;
      end loop;

      Print_Rule;
   end Print_Ruled_Table;

   --  STATS' own default printout (ADR-068): a SAS PROC MEANS-style "minimal
   --  box" table -- a left-justified Variable column (from the result
   --  table's _NAME_$ column) plus one right-justified column per requested
   --  statistic, in Execute_STATS' own emission order (the caller's /STATS=
   --  order, never re-sorted to a SAS canonical order).  When BY variables
   --  are active, each contiguous run of rows sharing the same BY-key
   --  values gets a plain "KEY = value[, KEY2 = value2...]" label line
   --  before its own box, with a blank line between consecutive boxes.
   --
   --  The result table's schema is always [BY columns] _NAME_$ [stat
   --  columns] (SData_Core.Commands.Execute_STATS, sdata-core).  This
   --  procedure locates _NAME_$ by name rather than trusting the
   --  interpreter's live By_Var_Count, because STATS clears the active BY
   --  as part of its own teardown before this print step ever runs
   --  (design.md sec7.1; empirically confirmed by tests/stats_by_cleared.cmd)
   --  -- By_Var_Count could already read 0 by now even when the just-built
   --  result table does have BY-key columns.
   --
   --  Column widths are computed once, globally across the whole result
   --  table, not per BY-group, so every group's box lines up identically.
   --  Since ADR-076, this is a thin wrapper over the shared Print_Ruled_Table
   --  -- its own output must stay byte-identical to the pre-ADR-076 version
   --  (verified against the full STATS test suite, zero expected-output
   --  changes).
   procedure Display_Stats_Table is
      Name_Col : Natural := 0;
   begin
      for I in 1 .. Column_Count loop
         if To_Upper (Column_Name (I)) = "_NAME_$" then
            Name_Col := I;
            exit;
         end if;
      end loop;

      if Name_Col = 0 then
         Put_Line ("STATS: internal error - _NAME_$ column not found in result table");
         return;
      end if;

      declare
         Rows_Count : constant Natural := SData_Core.Table.Logical_Row_Count;
         Stat_First : constant Positive := Name_Col + 1;
         Col_Count  : constant Positive := 1 + (Column_Count - Name_Col);

         Headers : Row_Cells (1 .. Col_Count);
         Rows    : Row_Cell_Vectors.Vector;
         Keys    : Opt_String_Vectors.Vector;

         function Group_Key_Text (R : Positive) return Unbounded_String is
            S : Unbounded_String;
         begin
            for I in 1 .. Name_Col - 1 loop
               if I > 1 then
                  Append (S, ", ");
               end if;
               Append (S, Column_Name (I) & " = " &
                          To_String_Formatted
                            (Get_Value_Upper (Logical_To_Physical (R), Column_Name (I))));
            end loop;
            return S;
         end Group_Key_Text;
      begin
         if Rows_Count = 0 then
            Put_Line ("(No rows to display)");
            return;
         end if;

         Headers (1) := To_Unbounded_String ("Variable");
         for C in Stat_First .. Column_Count loop
            Headers (1 + C - Name_Col) := To_Unbounded_String (Column_Name (C));
         end loop;

         for R in 1 .. Rows_Count loop
            declare
               Row : Row_Cells (1 .. Col_Count);
            begin
               Row (1) := To_Unbounded_String
                 (To_String_Formatted
                    (Get_Value_Upper (Logical_To_Physical (R), Column_Name (Name_Col))));
               for C in Stat_First .. Column_Count loop
                  Row (1 + C - Name_Col) := To_Unbounded_String
                    (To_String_Formatted
                       (Get_Value_Upper (Logical_To_Physical (R), Column_Name (C))));
               end loop;
               Rows.Append (Row);
               Keys.Append (Group_Key_Text (R));
            end;
         end loop;

         Print_Ruled_Table
           (Num_Label_Cols => 1,
            Headers        => Headers,
            Rows           => Rows,
            Row_Group_Keys => Keys,
            Show_Group_Key => Name_Col > 1);
      end;
   end Display_Stats_Table;

   --  KEEP / DROP / HOLD / UNHOLD / UNSET / RENAME / ARRAY / DIM / NAMES.
   procedure Execute_Metadata (Stmt : Statement_Access) is separate;

   --  Execute_Program_Remove — removes entries From..To (1-based) from the
   --  program buffer vector.
   procedure Execute_Program_Remove (Stmt : Statement_Access) is
      From : constant Positive := Stmt.Remove_From;
      To   : constant Positive := Stmt.Remove_To;
      Last : constant Natural  := Natural (Active_Program_Vec.Length);
   begin
      if Last = 0 then
         Put_Line_Error ("Warning: program buffer is empty.");
         return;
      end if;
      if From > Last or else To > Last or else From > To then
         Put_Line_Error ("Warning: DELETE range out of range (buffer has"
                         & Last'Image & " entries).");
         return;
      end if;
      --  Free deleted AST nodes.
      for I in From .. To loop
         declare
            E : Program_Entry := Active_Program_Vec (I);
         begin
            SData.AST.Free_Program (E.Stmt);
         end;
      end loop;
      --  Remove from vector (iterate backwards to preserve indices).
      for I in reverse From .. To loop
         Active_Program_Vec.Delete (I);
      end loop;
      --  Deleting queued lines may have removed pending (un-run) statements;
      --  the pending count can never exceed what remains in the buffer.
      Pending_Deferred :=
        Natural'Min (Pending_Deferred, Natural (Active_Program_Vec.Length));
      --  Keep the insertion cursor meaningful after deletion (issue #32).
      if not Append_Mode then
         declare
            Span : constant Natural := To - From + 1;  --  lines removed
            New_Last : constant Natural := Natural (Active_Program_Vec.Length);
         begin
            if Insert_Point >= To then
               Insert_Point := Insert_Point - Span;       --  cursor after span
            elsif Insert_Point >= From - 1 then
               Insert_Point := From - 1;                  --  cursor inside span
            end if;                                        --  else: before span, keep
            if Insert_Point > New_Last then
               Insert_Point := New_Last;                  --  final clamp
            end if;
         end;
      end if;
   end Execute_Program_Remove;

   --  Execute_Program_Insert — set the program-buffer insertion cursor.
   --  $/bare INSERT -> append mode.  INSERT n -> after line n (0 = start);
   --  n beyond the buffer warns and clamps to end (append).  Prints a
   --  one-line confirmation either way.
   procedure Execute_Program_Insert (Stmt : Statement_Access) is
      Last : constant Natural := Natural (Active_Program_Vec.Length);
   begin
      if Stmt.Insert_Bad then
         Put_Line_Error ("Warning: INSERT line number must be >= 0; "
                         & "insertion point unchanged.");
         return;
      elsif Stmt.Insert_At_End then
         Append_Mode  := True;
         Insert_Point := 0;
         Put_Line ("Insertion point set at end (append).");
      elsif Stmt.Insert_Line > Last then
         Put_Line_Error ("Warning: INSERT line" & Stmt.Insert_Line'Image
                         & " out of range (buffer has" & Last'Image
                         & " entries); inserting at end.");
         Append_Mode  := True;
         Insert_Point := 0;
         Put_Line ("Insertion point set at end (append).");
      elsif Stmt.Insert_Line = 0 then
         Append_Mode  := False;
         Insert_Point := 0;
         Put_Line ("Insertion point set at beginning.");
      else
         Append_Mode  := False;
         Insert_Point := Stmt.Insert_Line;
         Put_Line ("Insertion point set after line"
                   & Stmt.Insert_Line'Image & ".");
      end if;
   end Execute_Program_Insert;

   --  Convert a DLM string (e.g. "," "\t" "TAB" "|") to a single Character.
   --  Shared across subunits (Execute_Declarative's SAVE/OPTIONS arms and
   --  Execute_USE) -- declared here, before their "is separate"
   --  stubs, so each sees it without duplication (same pattern as
   --  Check_Statement/Check_Expr above, and the Introduced comment's
   --  rationale for shared subunit state).
   function Dlm_To_Str (S : String) return String is
      U : constant String := To_Upper (S);
   begin
      if U'Length = 0                then return ","; end if;
      if U = "\T" or else U = "TAB" then return "" & ASCII.HT; end if;
      if U = "NEWLINE"              then return "" & ASCII.LF; end if;
      if U = "PIPE"                 then return "|"; end if;
      if U = "SPACE"                then return " "; end if;
      if U = "COMMA"                then return ","; end if;
      return S;
   end Dlm_To_Str;

   --  SAVE / SORT / BY / REPEAT / SELECT (filter) / DIGITS / RSEED / NEW / OPTIONS.
   procedure Execute_Declarative (Stmt : Statement_Access) is separate;

   --  USE -- split out of Execute_Declarative (refactor; was a 610-line case
   --  arm, SOFTWARE_STANDARDS_REVIEW.md section 2 finding) into its own
   --  subunit, matching the pattern every other declarative command
   --  category and Execute_Tables already use.
   procedure Execute_USE (Stmt : Statement_Access) is separate;

   --  SUBMIT / SYSTEM / OUTPUT / FPATH — external interaction and I/O routing.
   --  Loop_Depth (ADR-058) is the caller's Ctx.Loop_Depth at the SUBMIT
   --  dispatch site; only the Stmt_SUBMIT branch reads it.
   procedure Execute_IO (Stmt : Statement_Access; Loop_Depth : Natural := 0) is separate;

   --  TABLES — frequency / crosstabulation report (counting engine + rendering).
   procedure Execute_Tables (Stmt : Statement_Access) is separate;

   --  -----------------------------------------------------------------------
   --  Shared semantic-checker helpers
   --
   --  Declared at package-body scope so both separate subunits — Analyze_Deferred
   --  (whole-block pre-RUN pass) and Analyze_One (entry-time single-statement
   --  pass) — see the same single copy.  This replaces ~240 duplicate lines
   --  that the two subunits previously carried independently.
   --
   --  The ONLY behavioural difference between the two passes is the undefined-
   --  variable check in Check_Expr's Expr_Variable arm:
   --    • Analyze_Deferred: raises on an undefined name (C4 check).
   --    • Analyze_One: no-op (forward references to names introduced by a later,
   --      not-yet-entered statement would be false positives).
   --  This is factored through the Check_Undefined Boolean parameter, threaded
   --  from Check_Statement into Check_Expr.
   --
   --  A second difference — the Expr_Function_Call guard "Introduced.Contains(FN)"
   --  (needed in the batch path because a DIM later in the block makes what the
   --  parser sees as a function call into array access) — falls out naturally:
   --  Analyze_One clears the package-level Introduced set before calling
   --  Check_Statement, so Contains is always False there, identical to omitting
   --  the check.  Has_Array still guards live arrays on the entry path.
   --  -----------------------------------------------------------------------

   function U (S : String) return String renames To_Upper;

   --  Reserved bare identifiers: names that evaluate to a value when used
   --  WITHOUT parentheses.  Delegates to SData_Core.Evaluator.Is_Zero_Arg_Fallback,
   --  the single source of truth shared with the evaluator's bare-identifier
   --  fallback arm.  No local list to drift.
   function Is_Reserved_Bare_Name (Name : String) return Boolean is
     (SData_Core.Evaluator.Is_Zero_Arg_Fallback (Name));

   --  BY-group flags FIRST.<byvar> / LAST.<byvar> are created as temporary
   --  variables per record during RUN (see sdata-interpreter-process_one_record),
   --  so they do NOT exist at pre-RUN analyze time.  A reference is legitimate
   --  exactly when the suffix names a current BY variable (BY has already
   --  executed -- it is a declarative command -- so the BY set is live here).
   function Is_Group_Flag (Name : String) return Boolean is
      Up           : constant String := U (Name);
      Suffix_First : Natural := 0;
   begin
      if Up'Length > 6 and then Up (Up'First .. Up'First + 5) = "FIRST." then
         Suffix_First := Up'First + 6;
      elsif Up'Length > 5 and then Up (Up'First .. Up'First + 4) = "LAST." then
         Suffix_First := Up'First + 5;
      else
         return False;
      end if;
      declare
         Suffix : constant String := Up (Suffix_First .. Up'Last);
      begin
         for I in 1 .. SData_Core.Table.By_Var_Count loop
            if U (SData_Core.Table.By_Var_Name (I)) = Suffix then
               return True;
            end if;
         end loop;
         return False;
      end;
   end Is_Group_Flag;

   --  A name is "defined" if it is a table column, a session variable (whether
   --  or not its current value is missing), an array, a reserved bare
   --  pseudo-identifier, a live BY-group flag, or introduced anywhere in this
   --  deferred block (forward references are legal because we collect the full
   --  environment before any check runs).  Session-variable existence uses
   --  Variables.Defined rather than Get_Type: a SET variable persists across a
   --  REPEAT/RUN boundary while holding a missing value, and Get_Type would
   --  then wrongly report it Val_Missing (i.e. undefined).
   function Is_Defined (Name : String) return Boolean is
      Up : constant String := U (Name);
   begin
      return SData_Core.Table.Has_Column (Up)
        or else SData_Core.Variables.Has_Array (Up)
        or else SData_Core.Variables.Defined (Up)
        or else Is_Reserved_Bare_Name (Up)
        or else Is_Group_Flag (Up)
        or else Introduced.Contains (Up);
   end Is_Defined;

   --  Functions the parser turns into Expr_Function_Call nodes but that the
   --  evaluator dispatches SPECIALLY, outside Dispatch_Table -- so
   --  Is_Known_Function returns False for them even though they are valid.
   --  Confirmed by auditing SData_Core.Evaluator.Evaluate_Function: only IF
   --  is intercepted before the Dispatch_Table lookup (for lazy evaluation).
   --  Every other special-form name (LAG/NEXT/OBS and their $-variants,
   --  the identifier-ref functions) IS registered in Dispatch_Table with an
   --  arity, so it is handled by the normal path.  A whitelisted name is
   --  neither flagged as unknown nor arity-checked (its arity is not
   --  registered).
   function Is_Special_Function (Name : String) return Boolean is
     (U (Name) = "IF");

   --  Count the arguments in an expression list (each range counts as one).
   function Arg_Count (L : Expression_List) return Natural is
      N : Natural := 0;
      C : Expression_List := L;
   begin
      while C /= null loop
         N := N + 1;
         C := C.Next;
      end loop;
      return N;
   end Arg_Count;

   --  True if the expression tree contains any call to a special (polymorphic)
   --  function whose return type is NOT determined by its name's suffix — e.g.,
   --  IF can return any kind depending on its arguments, so
   --  Static_Result_Kind(IF(...)) wrongly returns Val_Numeric (the default for
   --  unsuffixed names).  When such a call appears in the RHS, defer the
   --  type-mismatch check to runtime for soundness.
   function Expr_Contains_Special_Call
     (E : Expression_Access) return Boolean
   is
      C : Expression_List;
   begin
      if E = null then
         return False;
      end if;
      case E.Kind is
         when Expr_Function_Call =>
            if Is_Special_Function (E.Func_Name (1 .. E.Func_Len)) then
               return True;
            end if;
            C := E.Arguments;
            while C /= null loop
               if Expr_Contains_Special_Call (C.Expr) then
                  return True;
               end if;
               if C.Is_Range
                  and then Expr_Contains_Special_Call (C.Expr_End)
               then
                  return True;
               end if;
               C := C.Next;
            end loop;
            return False;
         when Expr_Binary_Op =>
            return Expr_Contains_Special_Call (E.Left)
              or else Expr_Contains_Special_Call (E.Right);
         when Expr_Unary_Op =>
            return Expr_Contains_Special_Call (E.Operand);
         when Expr_Array_Access =>
            C := E.Arr_Idx;
            while C /= null loop
               if Expr_Contains_Special_Call (C.Expr) then
                  return True;
               end if;
               if C.Is_Range
                  and then Expr_Contains_Special_Call (C.Expr_End)
               then
                  return True;
               end if;
               C := C.Next;
            end loop;
            return False;
         when others =>
            return False;
      end case;
   end Expr_Contains_Special_Call;

   --  Map a Value_Kind to the human-readable type name used in error messages.
   function Kind_Name (K : Value_Kind) return String is
     (case K is when Val_String  => "string",
                when Val_Integer => "integer",
                when others      => "numeric");

   --  Check_Statement's forward declaration now lives with the other
   --  forward declarations near the top of this package body (ADR-062),
   --  since Execute_Note/Execute_Metadata/Execute_Declarative need to see
   --  it too. Check_Body below still relies on it for their mutual
   --  recursion (compound statements carry nested statement bodies).

   --  Validate every statement in a body chain.
   procedure Check_Body (B : Statement_Access; Check_Undefined : Boolean) is
      S : Statement_Access := B;
   begin
      while S /= null loop
         Check_Statement (S, Check_Undefined);
         S := S.Next;
      end loop;
   end Check_Body;

   --  Recursively validate an expression tree: reject calls to unknown
   --  functions and calls to known functions with an out-of-range argument
   --  count.  Recurses into every sub-expression.
   --  When Check_Undefined is True, the Expr_Variable arm also rejects bare
   --  identifiers that are not defined (column, variable, array, reserved name,
   --  BY-group flag, or a name in the current Introduced set).  When False the
   --  arm is a no-op, reproducing Analyze_One's behaviour (forward references
   --  are resolved only at the whole-block level in Analyze_Deferred).
   procedure Check_Expr (E : Expression_Access; Check_Undefined : Boolean) is
   begin
      if E = null then
         return;
      end if;
      case E.Kind is
         when Expr_Binary_Op =>
            Check_Expr (E.Left,    Check_Undefined);
            Check_Expr (E.Right,   Check_Undefined);
         when Expr_Unary_Op =>
            Check_Expr (E.Operand, Check_Undefined);
         when Expr_Array_Access =>
            declare
               C : Expression_List := E.Arr_Idx;
            begin
               while C /= null loop
                  Check_Expr (C.Expr, Check_Undefined);
                  if C.Is_Range then
                     Check_Expr (C.Expr_End, Check_Undefined);
                  end if;
                  C := C.Next;
               end loop;
            end;
         when Expr_Function_Call =>
            declare
               FN : constant String := E.Func_Name (1 .. E.Func_Len);
            begin
               --  A name parsed as a function call but registered as a live
               --  array (Has_Array) OR introduced as one in the current block
               --  (Introduced.Contains) is really array access — batch parses
               --  X(1) as a call because DIM has not run yet, so the forward-
               --  reference set catches it.  On the entry path (Analyze_One),
               --  DIM is an immediate command so any declared array is already
               --  in Has_Array; Introduced is empty there, making
               --  Introduced.Contains always False — naturally equivalent to
               --  omitting it, while Has_Array still guards live arrays.
               --  A whitelisted special-form name (IF) is also excluded.
               if not SData_Core.Variables.Has_Array (U (FN))
                 and then not Introduced.Contains (U (FN))
                 and then not Is_Special_Function (FN)
               then
                  if not Is_Known_Function (FN) then
                     raise SData_Core.Script_Error with
                       "unknown function '" & FN & "'";
                  end if;
                  --  Function_Arity raises on an unregistered name, so it is
                  --  gated behind the Is_Known_Function check above.
                  declare
                     A : constant Arity_Spec := Function_Arity (FN);
                     N : constant Natural := Arg_Count (E.Arguments);
                  begin
                     if N < A.Min_Args or else N > A.Max_Args then
                        raise SData_Core.Script_Error with
                          "function '" & FN & "' expects "
                          & (if A.Min_Args = A.Max_Args
                             then A.Min_Args'Image & " argument(s)"
                             else "between" & A.Min_Args'Image & " and"
                                  & A.Max_Args'Image & " arguments")
                          & ", got" & N'Image;
                     end if;
                  end;
               end if;
               --  Recurse into arguments regardless.  For identifier-ref
               --  functions (LAG/NEXT/OBS) the first argument is a bare
               --  Expr_Variable naming a column; Check_Expr's Expr_Variable arm
               --  validates it as a defined name, which is correct -- LAG of an
               --  undefined column is itself an error, and a real column is
               --  recognised via Has_Column.
               --
               --  EXCEPTION: MISSING(<varname>) is documented to test whether a
               --  referenced variable is missing, and a never-defined name is,
               --  by definition, missing (MISSING returns 1).  Probing a
               --  possibly-undefined name is its purpose, so a direct
               --  Expr_Variable argument to MISSING is NOT subject to the
               --  undefined-variable check.  Nested/compound arguments are still
               --  validated normally.
               declare
                  C          : Expression_List := E.Arguments;
                  Is_Missing : constant Boolean := U (FN) = "MISSING";
               begin
                  while C /= null loop
                     if not (Is_Missing
                             and then C.Expr /= null
                             and then C.Expr.Kind = Expr_Variable)
                     then
                        Check_Expr (C.Expr, Check_Undefined);
                     end if;
                     if C.Is_Range then
                        Check_Expr (C.Expr_End, Check_Undefined);
                     end if;
                     C := C.Next;
                  end loop;
               end;
            end;
         when Expr_Variable =>
            --  Task C4: a bare identifier must name something defined — a
            --  table column, session variable, array, reserved pseudo-name, a
            --  live BY-group flag, or a name introduced anywhere in this
            --  deferred block (forward references are legal under whole-block
            --  scope).  The check fires only when Check_Undefined is True
            --  (Analyze_Deferred path); on the entry path (Analyze_One,
            --  Check_Undefined => False) this arm is a no-op because a name
            --  introduced by a LATER, not-yet-entered statement would be a
            --  false positive.
            if Check_Undefined
              and then not Is_Defined (E.Var_Name (1 .. E.Var_Len))
            then
               raise SData_Core.Script_Error with
                 "undefined variable """ & E.Var_Name (1 .. E.Var_Len) & """";
            end if;
         when others =>
            null;   --  literals, missing: nothing to check here
      end case;
   end Check_Expr;

   --  Validate every expression in a list.
   procedure Check_Expr_List (L : Expression_List; Check_Undefined : Boolean) is
      C : Expression_List := L;
   begin
      while C /= null loop
         Check_Expr (C.Expr, Check_Undefined);
         if C.Is_Range then
            Check_Expr (C.Expr_End, Check_Undefined);
         end if;
         C := C.Next;
      end loop;
   end Check_Expr_List;

   --  Validate every expression field of one statement, then recurse into any
   --  nested statement bodies.  Mirrors the field layout in sdata-ast.ads.
   procedure Check_Statement (S : Statement_Access; Check_Undefined : Boolean) is
   begin
      --  Fields present on every statement (non-variant part).
      Check_Expr (S.Expr,          Check_Undefined);
      Check_Expr (S.Arr_Idx,       Check_Undefined);
      Check_Expr_List (S.Arr_Idx_List, Check_Undefined);

      case S.Kind is
         when Stmt_PRINT | Stmt_NOTE =>
            --  ADR-062: NOTE shares Print_Args with PRINT at the AST level
            --  (ADR-059) but was never added here, so even calling
            --  Check_Statement on a NOTE statement wouldn't check its
            --  arguments without this arm covering it too.
            Check_Expr_List (S.Print_Args, Check_Undefined);
         when Stmt_IF =>
            Check_Expr (S.Condition, Check_Undefined);
            Check_Body (S.Then_Branch, Check_Undefined);
            Check_Body (S.Else_Branch, Check_Undefined);
         when Stmt_FOR =>
            Check_Expr (S.For_Start, Check_Undefined);
            Check_Expr (S.For_End,   Check_Undefined);
            Check_Expr (S.For_Step,  Check_Undefined);
            Check_Body (S.For_Body,  Check_Undefined);
         when Stmt_WHILE =>
            Check_Expr (S.While_Cond, Check_Undefined);
            Check_Body (S.While_Body, Check_Undefined);
         when Stmt_LOOP_DO =>
            Check_Body (S.Do_Body, Check_Undefined);
            Check_Expr (S.Until_Cond,  Check_Undefined);
         when Stmt_RSEED =>
            Check_Expr (S.Seed_Expr, Check_Undefined);
         when Stmt_SELECT =>
            Check_Expr (S.Selector, Check_Undefined);
            declare
               Br : Case_Branch := S.Branches;
            begin
               while Br /= null loop
                  Check_Expr_List (Br.Conditions, Check_Undefined);
                  Check_Body (Br.Branch_Body, Check_Undefined);
                  Br := Br.Next;
               end loop;
            end;
            Check_Body (S.Otherwise_Part, Check_Undefined);
         when Stmt_KEEP | Stmt_DROP | Stmt_HOLD | Stmt_UNHOLD | Stmt_UNSET
            | Stmt_ARRAY | Stmt_DIM =>
            Check_Expr (S.Arr_Start_Expr, Check_Undefined);
            Check_Expr (S.Arr_End_Expr,   Check_Undefined);
         when others =>
            null;
      end case;

      --  Scalar assignment type-mismatch check (Task C3).
      --  Reject ONLY the string<->numeric boundary; within the numeric family
      --  (Val_Numeric/Val_Integer) the runtime Coerce_For_Scalar promotes or
      --  truncates freely, so those are NOT rejected here.
      --  Soundness guards — defer to runtime when:
      --    • RHS kind is indeterminate (Val_Missing).
      --    • The RHS expression contains an IF call (IF is polymorphic —
      --      Static_Result_Kind returns the wrong kind for it because IF has no
      --      $/%suffix; deferring is the only sound choice).
      --  The check fires for ALL scalar LET/SET targets, including existing
      --  table columns — catching a mismatch before any record is processed.
      if (S.Kind = Stmt_LET or else S.Kind = Stmt_SET)
         and then not S.Is_Array and then S.Expr /= null
      then
         declare
            Target   : constant String := S.Var_Name (1 .. S.Var_Len);
            Expected : constant Value_Kind := Get_Expected_Kind (Target);
            RHS      : constant Value_Kind := Static_Result_Kind (S.Expr);
         begin
            if RHS /= Val_Missing
               and then not Expr_Contains_Special_Call (S.Expr)
               and then (Expected = Val_String) /= (RHS = Val_String)
            then
               raise SData_Core.Script_Error with
                 "Type mismatch for variable """ & Target
                 & """: cannot assign " & Kind_Name (RHS)
                 & " to " & Kind_Name (Expected) & " variable";
            end if;
         end;
      end if;
   end Check_Statement;

   --  Static semantic analyzer over a deferred-statement block [Start, Boundary).
   --  Pass 1 collects names introduced by the block; Pass 2 runs semantic checks
   --  (checks added in Tasks C2-C5).  No-op when Start = null or Start = Boundary.
   procedure Analyze_Deferred (Start, Boundary : Statement_Access) is separate;

   --  Entry-time fast-feedback checker (Task C5).  Runs the subset of semantic
   --  checks that are sound at the moment a single deferred statement is entered
   --  at the REPL: unknown-function + arity (C2) and type-mismatch (C3).  The
   --  undefined-variable check (C4) is intentionally OMITTED here — forward
   --  references to names introduced by a later statement are only resolvable
   --  at the whole-block level in Analyze_Deferred.  Raises
   --  SData_Core.Script_Error on any detected violation.
   procedure Analyze_One (Stmt : Statement_Access) is separate;

   --  AGGREGATE (immediate).  Converts the AST spec vector into the core spec
   --  type and delegates the heavy lifting to
   --  SData_Core.Commands.Execute_AGGREGATE.  Issue #70 / ADR-055: a pending
   --  program is no longer rejected here -- Execute's own loop performs an
   --  implicit RUN before dispatching to this procedure at all, so by the
   --  time we get here there is nothing pending.
   procedure Execute_Aggregate (Stmt : Statement_Access) is
      Core_Specs : SData_Core.Commands.Aggregate_Spec_Vectors.Vector;
   begin
      for I in Stmt.Agg_List.First_Index .. Stmt.Agg_List.Last_Index loop
         declare
            A : constant SData.AST.Aggregate_Spec_Access := Stmt.Agg_List (I);
            C : SData_Core.Commands.Aggregate_Spec;
         begin
            C.Outvar      := To_Unbounded_String (A.Outvar (1 .. A.Outvar_Len));
            C.Fn_Name     := To_Unbounded_String (A.Fn_Name (1 .. A.Fn_Name_Len));
            C.Invar_Name  :=
              To_Unbounded_String (A.Invar_Name (1 .. A.Invar_Name_Len));
            C.Invar_Index    := A.Invar_Index;
            C.Has_Pctl_Value := A.Has_Pctl_Value;
            C.Pctl_Value     := A.Pctl_Value;
            case A.Invar_Kind is
               when Invar_Empty         =>
                  C.Invar_Kind := SData_Core.Commands.Invar_Empty;
               when Invar_Scalar        =>
                  C.Invar_Kind := SData_Core.Commands.Invar_Scalar;
               when Invar_Array_Element =>
                  C.Invar_Kind := SData_Core.Commands.Invar_Array_Element;
               when Invar_Array_Name    =>
                  C.Invar_Kind := SData_Core.Commands.Invar_Array_Name;
            end case;
            Core_Specs.Append (C);
         end;
      end loop;

      SData_Core.Commands.Execute_AGGREGATE (Core_Specs);

      declare
         RC : constant String := Natural'Image (SData_Core.Table.Row_Count);
         VC : constant String := Natural'Image (SData_Core.Table.Column_Count);
      begin
         Put_Line ("AGGREGATE complete. " &
                   RC (RC'First + 1 .. RC'Last) & " records and " &
                   VC (VC'First + 1 .. VC'Last) & " variables processed.");
      end;
   end Execute_Aggregate;

   --  TRANSPOSE (immediate).  Converts the AST fields into the core
   --  Transpose_Options type and delegates the heavy lifting to
   --  SData_Core.Commands.Execute_TRANSPOSE.  Issue #70 / ADR-055: a pending
   --  program is no longer rejected here -- see Execute_Aggregate's comment.
   procedure Execute_Transpose (Stmt : Statement_Access) is
      Opts : SData_Core.Commands.Transpose_Options;
   begin
      --  Convert Keep_Vars Variable_List → Keep_List Name_Vectors.Vector.
      Opts.Keep_List := Expand_Var_List (Stmt.Keep_Vars);

      --  Convert Drop_Vars Variable_List → Drop_List Name_Vectors.Vector.
      Opts.Drop_List := Expand_Var_List (Stmt.Drop_Vars);

      --  Fixed-string fields → Unbounded_String.  Pass empty strings as-is;
      --  Execute_TRANSPOSE applies the defaults (_NAME_$ and _X_).
      Opts.Name_Col   :=
        To_Unbounded_String (Stmt.Name_Col (1 .. Stmt.Name_Col_Len));
      Opts.Id_Col     :=
        To_Unbounded_String (Stmt.Id_Col (1 .. Stmt.Id_Col_Len));
      Opts.Array_Name :=
        To_Unbounded_String (Stmt.Array_Col (1 .. Stmt.Array_Col_Len));
      Opts.Has_Id    := Stmt.Has_Id;
      Opts.Has_Array := Stmt.Has_Array;

      SData_Core.Commands.Execute_TRANSPOSE (Opts);

      declare
         RC : constant String := Natural'Image (SData_Core.Table.Row_Count);
         VC : constant String := Natural'Image (SData_Core.Table.Column_Count);
      begin
         Put_Line ("TRANSPOSE complete. " &
                   RC (RC'First + 1 .. RC'Last) & " records and " &
                   VC (VC'First + 1 .. VC'Last) & " variables processed.");
      end;
   end Execute_Transpose;

   --  STATS (immediate).  Converts the AST lists into the core Stats_Options,
   --  delegates to SData_Core.Commands.Execute_STATS, then prints the result
   --  table via Display_Stats_Table (ADR-068) unless /NOPRINT was given.
   --  Issue #70 / ADR-055: a pending program is no longer rejected here --
   --  see Execute_Aggregate's comment.
   procedure Execute_Stats (Stmt : Statement_Access) is
      Opts : SData_Core.Commands.Stats_Options;
   begin

      Opts.Var_List := Expand_Var_List (Stmt.Stats_Vars);

      declare
         Curr : Stat_Request_List := Stmt.Stats_Stats;
      begin
         while Curr /= null loop
            Opts.Stat_List.Append
              (SData_Core.Commands.Stat_Request'
                 (Name           => To_Unbounded_String
                                       (Curr.Stat.Name (1 .. Curr.Stat.Name_Len)),
                  Has_Pctl_Value => Curr.Stat.Has_Pctl_Value,
                  Pctl_Value     => Curr.Stat.Pctl_Value));
            Curr := Curr.Next;
         end loop;
      end;

      SData_Core.Commands.Execute_STATS (Opts);

      if not Stmt.Stats_No_Print then
         Display_Stats_Table;
      end if;

      declare
         RC : constant String := Natural'Image (SData_Core.Table.Row_Count);
         VC : constant String := Natural'Image (SData_Core.Table.Column_Count);
      begin
         Put_Line ("STATS complete. " &
                   RC (RC'First + 1 .. RC'Last) & " records and " &
                   VC (VC'First + 1 .. VC'Last) & " variables processed.");
      end;
   end Execute_Stats;

   procedure Execute_Statement (Stmt : Statement_Access; Ctx : in out Step_Context) is

   begin
      if Stmt = null then return; end if;

      --  ADR-056: a Declarative statement -- one that configures interpreter
      --  state once rather than per record -- inside a FOR/WHILE/DO-UNTIL
      --  loop is not a syntax error, but is confusing: it takes effect
      --  once, not scoped to that iteration. Warn (not reject), once per
      --  source occurrence regardless of how many times the loop actually
      --  iterates. The set below is design.md §7.1's Commands table Type
      --  column (already correct for every row below before this change)
      --  plus USE/RENAME/HOLD/UNHOLD, added in a later pass: all four
      --  "execute immediately... and shape the data step that follows"
      --  exactly like their siblings, so they get the same loop-placement
      --  warning.
      --  sdata-help.adb's Execution lines were updated to match (were the
      --  stale side of the disagreement, not design.md). RSEED was added in
      --  the same follow-up: design.md §7.1 had said "Deferred Execution"
      --  since the original odt->md conversion (predates this repo's git
      --  history), while CLAUDE.md's tier table and this file's own header
      --  comment already treated it as Declarative -- and it was never in
      --  Process_One_Record's per-record whitelist to begin with, so
      --  aligning the label to match shipped behavior carries none of
      --  HOLD/UNHOLD's or DIGITS/ECHO's per-record-dependency risk.
      if Ctx.Loop_Depth > 0 and then not Stmt.Warned_In_Loop
         and then Stmt.Kind in Stmt_ARRAY | Stmt_BY | Stmt_DIM | Stmt_DROP
            | Stmt_FPATH | Stmt_KEEP | Stmt_REPEAT | Stmt_SAVE | Stmt_SELECT_FILTER
            | Stmt_USE | Stmt_RENAME | Stmt_HOLD | Stmt_UNHOLD | Stmt_RSEED
      then
         Stmt.Warned_In_Loop := True;
         declare
            Name : constant String :=
               (case Stmt.Kind is
                   when Stmt_ARRAY         => "ARRAY",
                   when Stmt_BY            => "BY",
                   when Stmt_DIM           => "DIM",
                   when Stmt_DROP          => "DROP",
                   when Stmt_FPATH         => "FPATH",
                   when Stmt_KEEP          => "KEEP",
                   when Stmt_REPEAT        => "REPEAT",
                   when Stmt_SAVE          => "SAVE",
                   when Stmt_SELECT_FILTER => "SELECT",
                   when Stmt_USE           => "USE",
                   when Stmt_RENAME        => "RENAME",
                   when Stmt_HOLD          => "HOLD",
                   when Stmt_UNHOLD        => "UNHOLD",
                   when Stmt_RSEED         => "RSEED",
                   when others             => "?");
         begin
            Put_Line_Error
              ("Warning: " & Name & " is a Declarative statement; it takes"
               & " effect once, not scoped to each loop iteration, inside a"
               & " FOR/WHILE/DO-UNTIL loop.");
         end;
      end if;

      case Stmt.Kind is
         when Stmt_HELP =>
            SData.Help.Print_Help (Stmt.Var_Name (1 .. Stmt.Var_Len));
         when Stmt_RUN =>
            Run_Active_Program;
         when Stmt_QUIT | Stmt_END =>
            null;  --  Handled by loop termination in Execute.
         when Stmt_DELETE =>
            Ctx.Deleted := True;
            Debug_Trace ("DELETE: record marked", 2);
         when Stmt_BREAK =>
            if Stmt.Expr = null or else Is_True (Evaluate (Stmt.Expr)) then
               raise Break_Triggered;
            end if;
         when Stmt_WRITE =>
            --  Route to named SAVE targets (multi-target path) or fall back
            --  to legacy single-output flush (no Registered_Saves).
            --
            --  Helper: look up a target by alias (first) then file path
            --  (second), case-insensitive.  Returns null when not found.
            declare
               function Find_Target (Name : String) return Save_Target_Access is
                  U : constant String := To_Upper (Name);
               begin
                  for T of Registered_Saves loop
                     if Length (T.Alias) > 0
                        and then To_Upper (To_String (T.Alias)) = U
                     then
                        return T;
                     end if;
                  end loop;
                  for T of Registered_Saves loop
                     if To_Upper (To_String (T.File_Path)) = U then
                        return T;
                     end if;
                  end loop;
                  return null;
               end Find_Target;

               --  Helper: enqueue T for the end-of-record writer.
               procedure Note_Target_Write (T : Save_Target_Access) is
               begin
                  Pending_Writes_This_Iter.Append (T);
               end Note_Target_Write;

            begin
               if Natural (Registered_Saves.Length) = 0 then
                  --  Legacy single-SAVE path — unchanged behaviour.
                  SData_Core.Variables.Flush_PDV_To_Output;
               else
                  --  Multi-target path.
                  if Stmt.Write_Targets = null then
                     --  Bare WRITE: write to every registered target that
                     --  passes its IF= filter.
                     for T of Registered_Saves loop
                        if Should_Write (T) then
                           Note_Target_Write (T);
                        end if;
                     end loop;
                  else
                     --  Named targets: WRITE target1 [, target2 ...].
                     declare
                        Cur : Variable_List := Stmt.Write_Targets;
                     begin
                        while Cur /= null loop
                           declare
                              Name : constant String :=
                                 Cur.Var.Start_Name (1 .. Cur.Var.Start_Len);
                              T    : constant Save_Target_Access :=
                                 Find_Target (Name);
                           begin
                              if T = null then
                                 raise SData_Core.Script_Error
                                    with "WRITE: target not registered: " & Name;
                              end if;
                              if Should_Write (T) then
                                 Note_Target_Write (T);
                              end if;
                           end;
                           Cur := Cur.Next;
                        end loop;
                     end;
                  end if;
               end if;

               Write_Fired_This_Iter := True;
               SData_Core.Table.Set_Record_Explicitly_Written (True);
            end;
         when Stmt_ECHO =>
            SData_Core.IO.Set_Local_Echo (Stmt.Echo_State);
         when Stmt_LET | Stmt_SET =>
            Execute_Assignment (Stmt);
         when Stmt_PRINT =>
            Execute_Print (Stmt);
         when Stmt_NOTE =>
            Execute_Note (Stmt);
         when Stmt_IF | Stmt_WHILE | Stmt_FOR | Stmt_LOOP_DO | Stmt_SELECT =>
            Execute_Control_Flow (Stmt, Ctx);
         when Stmt_KEEP | Stmt_DROP | Stmt_HOLD | Stmt_UNHOLD | Stmt_UNSET
            | Stmt_RENAME | Stmt_ARRAY | Stmt_DIM | Stmt_NAMES | Stmt_LIST | Stmt_DISPLAY =>
            Execute_Metadata (Stmt);
         when Stmt_PROGRAM_REMOVE =>
            Execute_Program_Remove (Stmt);
         when Stmt_PROGRAM_INSERT =>
            Execute_Program_Insert (Stmt);
         when Stmt_AGGREGATE =>
            Execute_Aggregate (Stmt);
         when Stmt_TRANSPOSE =>
            Execute_Transpose (Stmt);
         when Stmt_STATS =>
            Execute_Stats (Stmt);
         when Stmt_TABLES =>
            Execute_Tables (Stmt);
         when Stmt_SORT =>
            Execute_Declarative (Stmt);
         when Stmt_USE | Stmt_SAVE | Stmt_BY | Stmt_REPEAT
            | Stmt_SELECT_FILTER | Stmt_DIGITS | Stmt_RSEED | Stmt_NEW
            | Stmt_OPTIONS =>
            Execute_Declarative (Stmt);
         when Stmt_SUBMIT | Stmt_SYSTEM | Stmt_OUTPUT | Stmt_FPATH =>
            Execute_IO (Stmt, Ctx.Loop_Depth);
         pragma Warnings (Off, "choice is redundant");
         when others => null;
         pragma Warnings (On, "choice is redundant");
      end case;
   end Execute_Statement;

   procedure Execute_List (List : Statement_Access; Ctx : in out Step_Context; Boundary : Statement_Access := null) is
      Curr : Statement_Access := List;
   begin
      if List = null then return; end if;
      while Curr /= null and then Curr /= Boundary loop
         Execute_Statement (Curr, Ctx);
         exit when Ctx.Deleted;
         Curr := Curr.Next;
      end loop;
   end Execute_List;

   --  Is_First/Last_In_Group operate in logical space when a filter is active:
   --  Logical_Idx is a 1-based position into the filtered view, and
   --  Logical_To_Physical maps it to the actual table row for value comparisons.
   --  When unfiltered, logical == physical.
   --  Group_Flags — compute BOG and EOG for one logical row.
   --
   --  Accepts the BY variable list as an explicit parameter so the function
   --  reads no global interpreter state; its result is fully determined by
   --  its arguments and the current table contents.  This is the seam that
   --  makes BY-group logic independently inspectable and testable.
   function Group_Flags (Logical_I     : Positive;
                         Logical_Count : Natural)
                         return Group_Flags_Result
   is
      Phys_Curr : constant Positive := SData_Core.Table.Logical_To_Physical (Logical_I);
   begin
      --  During REPEAT the input table is empty; BY variables have no data to
      --  compare, so all generated records form one implicit group.
      if SData_Core.Table.Row_Count = 0 then
         return (BOG => Logical_I = 1, EOG => Logical_I = Logical_Count);
      end if;
      return
        (BOG => (Logical_I = 1) or else
                not SData_Core.Table.In_Same_Group
                      (Phys_Curr, SData_Core.Table.Logical_To_Physical (Logical_I - 1)),
         EOG => (Logical_I = Logical_Count) or else
                not SData_Core.Table.In_Same_Group
                      (Phys_Curr, SData_Core.Table.Logical_To_Physical (Logical_I + 1)));
   end Group_Flags;

   --  Process_One_Record — runs one record through the data step body:
   --  sets BOG/EOG flags and FIRST./LAST. temporaries, loads the PDV,
   --  executes the deferred statement list, and auto-flushes if needed.
   procedure Process_One_Record (Logical_I        : Positive;
                                  Logical_Count    : Natural;
                                  Start            : Statement_Access;
                                  Boundary         : Statement_Access;
                                  Global_Has_Write : Boolean;
                                  Ctx              : in out Step_Context;
                                  Pause_After      : Boolean := False;
                                  Action           : out Step_Action) is separate;

   --  Convert_Variable_List — helper used by both Execute_Declarative (USE
   --  multi-dataset) and Commit_Step (SAVE projection).  Converts an AST
   --  Variable_List linked list to a Transient_Table Name_Vectors.Vector.
   procedure Convert_Variable_List
     (V    : SData.AST.Variable_List;
      Outv : in out SData.Transient_Table.Name_Vectors.Vector)
   is
      Cur : SData.AST.Variable_List := V;
   begin
      while Cur /= null loop
         if Cur.Var.Is_Range and then Cur.Var.Is_Colon_Range then
            --  F36: X1:X3 names every numbered variable in the range.
            declare
               Names : constant Name_Vectors.Vector :=
                  Expand_Colon_Names
                    (To_Upper (Cur.Var.Start_Name (1 .. Cur.Var.Start_Len)),
                     To_Upper (Cur.Var.End_Name (1 .. Cur.Var.End_Len)));
            begin
               if Names.Is_Empty then
                  raise Script_Error with "invalid range "
                     & Cur.Var.Start_Name (1 .. Cur.Var.Start_Len) & ":"
                     & Cur.Var.End_Name (1 .. Cur.Var.End_Len);
               end if;
               for N of Names loop Outv.Append (N); end loop;
            end;
         elsif Cur.Var.Is_Range then
            raise Script_Error with
               "a dash range is not supported here; use the colon form (X1:X3)";
         else
            Outv.Append
              (To_Unbounded_String
                 (Cur.Var.Start_Name (1 .. Cur.Var.Start_Len)));
         end if;
         Cur := Cur.Next;
      end loop;
   end Convert_Variable_List;

   --  Convert_Rename_List — convert an AST Rename_List linked list to a
   --  Transient_Table Rename_Map_Vectors.Vector.
   procedure Convert_Rename_List
     (R    : SData.AST.Rename_List;
      Outv : in out SData.Transient_Table.Rename_Map_Vectors.Vector)
   is
      Cur : SData.AST.Rename_List := R;
   begin
      while Cur /= null loop
         Outv.Append
           ((Old_Name => To_Unbounded_String
                           (Cur.Old_Name (1 .. Cur.Old_Len)),
             New_Name => To_Unbounded_String
                           (Cur.New_Name (1 .. Cur.New_Len))));
         Cur := Cur.Next;
      end loop;
   end Convert_Rename_List;

   --  Commit_Step — finalizes a completed data step: commits the output table,
   --  resets filter/repeat state, applies pending column modifications, and
   --  writes to disk if a SAVE was deferred until after RUN.
   procedure Commit_Step is
   begin
      SData_Core.Table.Set_Logical_Record_Index (0);
      SData_Core.Table.Commit_Output_Table;
      --  The committed table is a new physical row set; clear the stale map
      --  so it is rebuilt fresh at the start of the next RUN.
      SData_Core.Table.Clear_Index_Map;
      --  REPEAT generates records for exactly one RUN.  Subsequent RUNs
      --  must iterate the committed table, not re-use Repeat_Count.
      SData_Core.Config.Runtime.End_Repeat;
      Set_Current_Record_Index (0);
      Apply_Pending_Mods;
      --  Delegate the end-of-step shared work (filter rebuild against the
      --  newly committed table, plus pending-SAVE flush) to sdata-core so
      --  the same semantics are available to other front ends. Issue #70 /
      --  ADR-055: an implicit RUN suppresses this one commit's SAVE flush
      --  (Suppress_Next_Save_Flush, set by Ensure_Pending_Flushed) so the
      --  one-shot pending SAVE survives for the triggering command's own
      --  save-flush instead of being consumed here.
      SData_Core.Commands.Execute_Commit_Step
        (Flush_Save => not Suppress_Next_Save_Flush);
      Suppress_Next_Save_Flush := False;

      --  Multi-target SAVE flush (Follow-on C): per-record routing.
      --  Each target's buffer was filled during the data step by
      --  Process_One_Record.  Here we write each buffer to disk, applying
      --  per-target KEEP/DROP/RENAME projection (Follow-on B), then restore
      --  the global table to the committed baseline.
      --
      --  Per spec §5: targets with empty (or uninitialized) buffers still
      --  produce a header-only file.  For an uninitialized buffer (no schema
      --  captured because no record was routed there), we fall back to the
      --  committed table's schema with zero data rows.
      if Natural (Registered_Saves.Length) > 0 then
         declare
            --  Committed table snapshot; used to restore the global table
            --  after the write loop.
            Baseline : constant SData.Transient_Table.Table :=
                          SData.Transient_Table.Snapshot_From_Current;

            --  Build a zero-row table that mirrors the committed table's
            --  schema.  Used as fallback for targets whose IF= condition was
            --  never satisfied (buffer uninitialized) so that the output
            --  file receives a header-only file rather than all rows.
            Empty_Schema : SData.Transient_Table.Table;
         begin
            for I in 1 .. SData_Core.Table.Column_Count loop
               declare
                  CName : constant String := SData_Core.Table.Column_Name (I);
               begin
                  Empty_Schema.Add_Column
                    (CName, SData_Core.Table.Get_Column_Type (CName));
               end;
            end loop;

            for B of Target_Buffers loop
               declare
                  T          : constant Save_Target_Access := B.Target;
                  Raw_Path   : constant String := To_String (T.File_Path);
                  Full       : constant String := Full_Path (Raw_Path, "SAVE");
                  Eff_Fmt    : constant SData_Core.Config.Format_Type :=
                     (if T.Opts.Format_Specified
                      then T.Opts.Fmt_Override
                      else SData_Core.Config.Output_Format);
                  Eff_DLM    : constant String :=
                     (if T.Opts.DLM_Len > 0
                      then T.Opts.DLM_Val (1 .. T.Opts.DLM_Len)
                      else SData_Core.Config.Runtime.Options_CSVDLM
                              (1 .. SData_Core.Config.Runtime.Options_CSVDLM_Len));
                  Eff_Header : constant Boolean :=
                     (if T.Opts.Header_Specified
                      then T.Opts.Header_Val
                      else SData_Core.Config.Runtime.Options_Header);
                  Eff_Charset : constant String :=
                     (if T.Opts.Charset_Len > 0
                      then T.Opts.Charset_Val (1 .. T.Opts.Charset_Len)
                      else SData_Core.Config.Runtime.Options_CHARSET
                              (1 .. SData_Core.Config.Runtime.Options_CHARSET_Len));
                  Sheet      : constant String :=
                     T.Opts.Sheet_Name (1 .. T.Opts.Sheet_Name_Len);
                  Eff_Decimals : constant Integer :=
                     (if T.Opts.Decimals_Specified then T.Opts.Decimals_Val
                      else -1);
                  Eff_Missing : constant String :=
                     T.Opts.Missing_Val (1 .. T.Opts.Missing_Len);
                  --  Use the per-target accumulator buffer as the output
                  --  source.  Fall back to Empty_Schema (header-only) when
                  --  the buffer was never initialized (no records routed).
                  Projected  : SData.Transient_Table.Table :=
                     (if B.Initialized then B.Buffer else Empty_Schema);
               begin
                  --  KEEP and DROP are mutually exclusive; guard is redundant
                  --  with validation at SAVE-parse time but enforced here too.
                  if T.Opts.Keep_Vars /= null
                     and then T.Opts.Drop_Vars /= null
                  then
                     raise SData_Core.Script_Error
                       with "KEEP and DROP cannot both be specified on SAVE";
                  end if;

                  --  Apply RENAME → KEEP → DROP on the buffer copy.
                  if T.Opts.Rename_Pairs /= null then
                     declare
                        Pairs : SData.Transient_Table.Rename_Map_Vectors.Vector;
                     begin
                        Convert_Rename_List (T.Opts.Rename_Pairs, Pairs);
                        Projected.Apply_Rename (Pairs);
                     end;
                  end if;

                  if T.Opts.Keep_Vars /= null then
                     declare
                        Names : SData.Transient_Table.Name_Vectors.Vector;
                     begin
                        Convert_Variable_List (T.Opts.Keep_Vars, Names);
                        Projected.Apply_Keep (Names);
                     end;
                  end if;

                  if T.Opts.Drop_Vars /= null then
                     declare
                        Names : SData.Transient_Table.Name_Vectors.Vector;
                     begin
                        Convert_Variable_List (T.Opts.Drop_Vars, Names);
                        Projected.Apply_Drop (Names);
                     end;
                  end if;

                  --  Install the projected buffer as the active table, write,
                  --  then restore baseline before the next iteration.
                  SData.Transient_Table.Install_To_Current (Projected);
                  begin
                     SData_Core.File_IO.Open_Output
                       (File_Name       => Full,
                        Fmt             => Eff_Fmt,
                        Sheet_Name      => Sheet,
                        Delimiter       => Eff_DLM,
                        Write_Header    => Eff_Header,
                        Allow_Overwrite => SData_Core.Config.Runtime.Options_SAVEOVERWRT,
                        Charset         => Eff_Charset,
                        Decimals        => Eff_Decimals,
                        Missing_Token   => Eff_Missing,
                        Honor_Extension => not T.Opts.Format_Specified);
                     Put_Line ("Dataset saved: " & Full);
                  exception
                     when SData_Core.File_IO.Save_Refused => null;
                  end;
                  SData.Transient_Table.Install_To_Current (Baseline);
               end;
            end loop;
         end;
         Clear_Target_Buffers;
         Clear_Registered_Saves;
      end if;

      Write_Fired_This_Iter    := False;
      Pending_Writes_This_Iter.Clear;
   end Commit_Step;

   --  Resolve_Expr_Indices — walk every Expr_Variable node reachable from the
   --  statement list and cache its PDV slot index.  Called once per RUN after
   --  Initialize_PDV has built the PDV_Index map, so the cache is valid for
   --  the entire data step without any per-row hash lookup.
   procedure Resolve_Expr_Indices (Start, Boundary : Statement_Access) is separate;

   --  Run_One_Step — executes the deferred statement list once per record.
   --  Start..Boundary is the slice of the statement list belonging to this RUN.
   procedure Run_One_Step (Start, Boundary : Statement_Access) is
      Global_Has_Write : constant Boolean := Has_Output_Statement (Start, Boundary);
      Num_Records      : constant Natural :=
         (if SData_Core.Config.Runtime.Repeat_Active then SData_Core.Config.Runtime.Repeat_Count
          else (if Row_Count = 0 and then Input_File_Columns.Is_Empty
                then 1 else Row_Count));
      Step_Mode : Boolean :=
         SData_Core.Config.Debug_Level > 0 and then SData_Core.IO.Is_Interactive;
      Act       : Step_Action := Action_Continue;
      Ctx       : Step_Context;
   begin
      Initialize_PDV;
      Resolve_Expr_Indices (Start, Boundary);
      SData_Core.Table.Initialize_Output_Table;
      SData_Core.Commands.Execute_Rebuild_Filter;
      --  If multi-target SAVE is active, allocate per-target accumulator
      --  buffers.  Records are routed into these during Process_One_Record;
      --  Commit_Step writes each buffer to disk and then clears them.
      if Natural (Registered_Saves.Length) > 0 then
         Initialize_Target_Buffers;
      end if;
      declare
         Logical_Count : constant Natural :=
            (if SData_Core.Table.Is_Filtered then SData_Core.Table.Logical_Row_Count
             else Num_Records);
      begin
         for Logical_I in 1 .. Logical_Count loop
            SData_Core.Signals.Check_Interrupt;   --  F44: Ctrl-C cancels a RUN
            Process_One_Record (Logical_I, Logical_Count, Start, Boundary,
                                Global_Has_Write, Ctx,
                                Pause_After => Step_Mode,
                                Action      => Act);
            if Act = Action_Run then
               Step_Mode := False;
            end if;
            SData_Core.IO.Show_Progress ("RUN", Logical_I);
         end loop;
         SData_Core.IO.Show_Progress ("RUN", Logical_Count, Final => True);
      end;
      Commit_Step;
   end Run_One_Step;

   --  Execute — walk the statement list, partitioning it into data steps.
   --  A Stmt_RUN node acts as a step boundary: everything between two RUN
   --  markers is a deferred body executed by Run_One_Step.  Declarative and
   --  immediate statements are executed directly here, outside any data step.
   procedure Execute (Prog : Statement_Access; Base_Loop_Depth : Natural := 0) is
      Step_Start : Statement_Access := Prog;
      Current    : Statement_Access;

      --  Prints the same "RUN complete. N records and M variables processed."
      --  message an explicit RUN prints, shared by the Stmt_RUN branch below
      --  and Ensure_Pending_Flushed (issue #70 / ADR-055) so the two stay
      --  byte-identical.
      procedure Print_Run_Complete is
         RC : constant String := Natural'Image (SData_Core.Table.Row_Count);
         VC : constant String := Natural'Image (SData_Core.Table.Column_Count);
      begin
         Finish_Print_Line;
         Debug_Trace ("RUN complete: "
                      & RC (RC'First + 1 .. RC'Last)
                      & " records, "
                      & VC (VC'First + 1 .. VC'Last)
                      & " variables", 1);
         Put_Line ("RUN complete. " &
                   RC (RC'First + 1 .. RC'Last) & " records and " &
                   VC (VC'First + 1 .. VC'Last) & " variables processed.");
      end Print_Run_Complete;

      --  Issue #70 / ADR-055: SORT/AGGREGATE/TRANSPOSE/STATS used to reject
      --  outright (ADR-051) when a program was pending (Pending_Deferred > 0)
      --  or a REPEAT n body was still open (Repeat_Active). They now perform
      --  the equivalent of RUN first -- announcing itself exactly like an
      --  explicit RUN -- then proceed with the original command. Batch mode
      --  and REPL represent "the pending program" via two different
      --  mechanisms: Active_Program_Vec (REPL, populated only by
      --  Add_To_Active_Program -- batch never touches it) vs. the
      --  Step_Start..Current slice of THIS call's own list walk (batch's
      --  whole-file walk, and also REPL's own singleton-statement calls into
      --  this same Execute, since Run_REPL dispatches Immediate-tier
      --  statements through it too). The trigger condition is already
      --  unified (Pending_Deferred is incremented by both mechanisms), but
      --  the flush action is not: a batch-style flush of an empty
      --  (Step_Start = Current) slice would silently skip real pending REPL
      --  statements sitting in Active_Program_Vec, so which flush runs must
      --  be chosen by Active_Program_Vec.Is_Empty, not assumed.
      procedure Ensure_Pending_Flushed is
      begin
         --  Issue #70 / ADR-055: a registered SAVE is one-shot (consumed by
         --  whichever commit reaches it first), so this implicit RUN must not
         --  steal the write meant for the triggering command's own result --
         --  Commit_Step consumes this flag on the very next commit, whichever
         --  path below reaches it (the direct Run_One_Step call, or the one
         --  inside Run_Active_Program's own nested Execute call).
         Suppress_Next_Save_Flush := True;
         if not Active_Program_Vec.Is_Empty then
            Run_Active_Program;
         else
            Analyze_Deferred (Step_Start, Current);
            Run_One_Step (Step_Start, Current);
            Print_Run_Complete;
            Pending_Deferred := 0;
         end if;
         --  Current (the triggering command) still needs its own
         --  Execute_Statement dispatch by the caller below -- unlike the
         --  Stmt_RUN branch, do not advance Step_Start past Current.
         Step_Start := Current;
      end Ensure_Pending_Flushed;
   begin
      if Prog = null then
         Run_One_Step (null, null);
         return;
      end if;

      Current := Prog;
      while Current /= null loop
         if Current.Kind = Stmt_RUN then
            --  Entry-time semantic checks over the just-completed deferred
            --  body (both batch and interactive, via Run_Active_Program's
            --  synthetic RUN cap).  A rejection raises SData_Core.Script_Error
            --  before any record is processed.
            Analyze_Deferred (Step_Start, Current);
            Run_One_Step (Step_Start, Current);
            Print_Run_Complete;
            --  Deferred body just ran; nothing pending until more is queued.
            Pending_Deferred := 0;
            Step_Start := Current.Next;
         elsif Current.Kind /= Stmt_LET and then Current.Kind /= Stmt_SET
            and then Current.Kind /= Stmt_PRINT  and then Current.Kind /= Stmt_IF
            and then Current.Kind /= Stmt_FOR     and then Current.Kind /= Stmt_WHILE
            and then Current.Kind /= Stmt_LOOP_DO and then Current.Kind /= Stmt_SELECT
            and then Current.Kind /= Stmt_DELETE  and then Current.Kind /= Stmt_WRITE
            and then Current.Kind /= Stmt_BREAK
         then
            if Current.Kind in Stmt_SORT | Stmt_AGGREGATE | Stmt_TRANSPOSE | Stmt_STATS
               and then (Pending_Deferred > 0
                         or else SData_Core.Config.Runtime.Repeat_Active)
            then
               Ensure_Pending_Flushed;
            end if;
            declare
               Outer_Ctx : Step_Context := (Loop_Depth => Base_Loop_Depth, others => <>);
            begin
               Execute_Statement (Current, Outer_Ctx);
               --  A new input source cancels any deferred statements queued
               --  before it (design.md's USE/REPEAT rows): advance the
               --  deferred-block start past this statement and drop the
               --  pending count so the next RUN's data step excludes them.
               --  Stmt_NEW belongs here too -- design.md's own NEW row says
               --  it clears "the queued program", but this branch omitted it
               --  (2026-08-15, found while designing NEW /PROGRAM): a
               --  statement queued before a bare NEW in batch mode was
               --  silently surviving to the next RUN, contradicting that
               --  documented promise and diverging from the REPL, where
               --  Clear_Active_Program already discards it correctly. Fixed
               --  here rather than filed separately since NEW /PROGRAM needs
               --  this exact reset regardless.
               if Current.Kind = Stmt_USE or else Current.Kind = Stmt_REPEAT
                  or else Current.Kind = Stmt_NEW
               then
                  Step_Start := Current.Next;
                  Pending_Deferred := 0;
               end if;
            exception
               when E : Script_Error | SData_Core.Script_Error =>
                  if SData_Core.Config.Continue_On_Error then
                     Put_Line_Error ("Error: " & Ada.Exceptions.Exception_Message (E));
                     SData_Core.Commands.Execute_Record_Error
                        (1, SData_Core.Table.Get_Current_Record_Index);
                  else raise; end if;
               when SData_Core.Interrupted =>
                  raise;   --  F44: Ctrl-C is not a record error
               when E : others =>
                  if SData_Core.Config.Continue_On_Error then
                     Put_Line_Error ("Error: " & Friendly_Message (E));
                     SData_Core.Commands.Execute_Record_Error
                        (1, SData_Core.Table.Get_Current_Record_Index);
                  else raise Script_Error with Friendly_Message (E); end if;
            end;
         else
            --  A deferred statement (LET/SET/PRINT/IF/...) skipped by this
            --  walker: it runs later at the next RUN.  Until then it is pending,
            --  which AGGREGATE's #10 guard observes.
            Pending_Deferred := Pending_Deferred + 1;
         end if;
         Current := Current.Next;
      end loop;
   end Execute;

end SData.Interpreter;