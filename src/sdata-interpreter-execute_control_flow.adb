--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

separate (SData.Interpreter)
procedure Execute_Control_Flow (Stmt : Statement_Access; Ctx : in out Step_Context) is
begin
   case Stmt.Kind is
      when Stmt_IF =>
         declare
            Cond_Val : constant Boolean := Is_True (Evaluate (Stmt.Condition));
         begin
            if Cond_Val then
               Debug_Trace ("IF → TRUE", 2);
               Execute_List (Stmt.Then_Branch, Ctx);
            else
               if Stmt.Else_Branch /= null then
                  Debug_Trace ("IF → FALSE", 2);
                  Debug_Trace ("ELSE → taken", 2);
                  Execute_List (Stmt.Else_Branch, Ctx);
               else
                  Debug_Trace ("IF → FALSE (skipping)", 2);
               end if;
            end if;
         end;
      when Stmt_WHILE =>
         --  P15: Loop_Depth brackets the body so Execute_Statement can warn
         --  on a Declarative statement dispatched from inside a loop; kept
         --  exception-safe (e.g. BREAK) so it never leaks incremented.
         Ctx.Loop_Depth := Ctx.Loop_Depth + 1;
         begin
            while Is_True (Evaluate (Stmt.While_Cond)) loop
               SData_Core.Signals.Check_Interrupt;   --  F44
               Execute_List (Stmt.While_Body, Ctx);
            end loop;
         exception
            when others => Ctx.Loop_Depth := Ctx.Loop_Depth - 1; raise;
         end;
         Ctx.Loop_Depth := Ctx.Loop_Depth - 1;
      when Stmt_FOR =>
         declare Start_Val : constant Value := Evaluate (Stmt.For_Start);
                 End_Val   : constant Value := Evaluate (Stmt.For_End);
                 Step_Val  : Value := (Kind => Val_Numeric, Num_Val => 1.0);
                 Current_I : Real;
         begin
            if Stmt.For_Step /= null then Step_Val := Evaluate (Stmt.For_Step); end if;
            declare
               S  : constant Real := Convert_To_Real (Start_Val);
               E  : constant Real := Convert_To_Real (End_Val);
               ST : constant Real := Convert_To_Real (Step_Val);
            begin
               Current_I := S;
               Ctx.Loop_Depth := Ctx.Loop_Depth + 1;
               begin
                  while (ST > 0.0 and then Current_I <= E) or else (ST < 0.0 and then Current_I >= E) loop
                     SData_Core.Signals.Check_Interrupt;   --  F44
                     declare
                        Loop_Val : constant Value := (Kind => Val_Numeric, Num_Val => Current_I);
                        For_Var_Name : constant String := Stmt.For_Var (1 .. Stmt.For_Var_Len);
                     begin
                        Set_Permanent (For_Var_Name, Loop_Val);
                        Debug_Trace ("FOR " & For_Var_Name & " = " & Debug_Value (Loop_Val), 2);
                        Execute_List (Stmt.For_Body, Ctx);
                     end;
                     Current_I := Current_I + ST;
                  end loop;
                  --  design.md 7.1: the variable keeps the first out-of-range value.
                  Set_Permanent (Stmt.For_Var (1 .. Stmt.For_Var_Len),
                                 (Kind => Val_Numeric, Num_Val => Current_I));
               exception
                  when others => Ctx.Loop_Depth := Ctx.Loop_Depth - 1; raise;
               end;
               Ctx.Loop_Depth := Ctx.Loop_Depth - 1;
            end;
         end;
      when Stmt_LOOP_DO =>
         Ctx.Loop_Depth := Ctx.Loop_Depth + 1;
         begin
            loop
               SData_Core.Signals.Check_Interrupt;   --  F44
               Execute_List (Stmt.Do_Body, Ctx);
               exit when Is_True (Evaluate (Stmt.Until_Cond));
            end loop;
         exception
            when others => Ctx.Loop_Depth := Ctx.Loop_Depth - 1; raise;
         end;
         Ctx.Loop_Depth := Ctx.Loop_Depth - 1;
      when Stmt_SELECT =>
         declare
            Val     : constant Value := (if Stmt.Selector /= null then Evaluate (Stmt.Selector) else (Kind => Val_Missing));
            Branch  : Case_Branch := Stmt.Branches;
            Matched : Boolean := False;
         begin
            while Branch /= null loop
               if Stmt.Selector = null then
                  declare Cond : Expression_List := Branch.Conditions;
                  begin
                     while Cond /= null loop
                        if Is_True (Evaluate (Cond.Expr)) then
                           Execute_List (Branch.Branch_Body, Ctx); Matched := True; exit;
                        end if;
                        Cond := Cond.Next;
                     end loop;
                  end;
               else
                  declare Cond : Expression_List := Branch.Conditions;
                  begin
                     while Cond /= null loop
                        if Evaluate (Cond.Expr) = Val then
                           Execute_List (Branch.Branch_Body, Ctx); Matched := True; exit;
                        end if;
                        Cond := Cond.Next;
                     end loop;
                  end;
               end if;
               exit when Matched;
               Branch := Branch.Next;
            end loop;
            if not Matched and then Stmt.Otherwise_Part /= null then
               Execute_List (Stmt.Otherwise_Part, Ctx);
            end if;
         end;
      when others => null;
   end case;
end Execute_Control_Flow;