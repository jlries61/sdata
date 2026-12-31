--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

--  C4.5 / C5.0 reader fuzz driver.
--
--  A C5 dataset is two files, but a fuzzer mutates one input, so stdin
--  holds both: the names file, then a line that is exactly "%%DATA%%", then
--  the data file.  With no such line the whole input is the names file and
--  the data file is empty.  Bytes are read raw, so CRs, a missing final
--  newline and very long lines reach the reader unchanged.
--
--  The driver exercises, in order:
--    1. C5_Syntax.Parse_Names on the names part;
--    2. C5_Syntax.Split_Data_Line on every line of the data part;
--    3. C5.Parse_C5 on both parts written to temporary files in $TMPDIR (the
--       full load: schema, field counts, types, MISSING tokens).
--
--  Expected exceptions (Script_Error for any malformed input) are caught
--  and silenced.  Unexpected exceptions (Constraint_Error, Program_Error,
--  Storage_Error) propagate uncaught, after the temporary files are
--  deleted, so that AFL++ or a crash-regression harness can detect them.
--
--  AFL++ usage:
--    afl-fuzz -i tests/fuzz_corpus/c5 -o fuzz_out/c5 -- ./bin/c5_fuzz_driver
--
--  Corpus regression (no AFL++ required):
--    make fuzz-corpus

with Ada.Environment_Variables;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with GNAT.OS_Lib;
with SData_Core.IO;
with SData_Core.Table;
with SData_Core.File_IO.C5;
with SData_Core.File_IO.C5_Syntax;

procedure C5_Fuzz_Driver is
   use GNAT.OS_Lib;

   Marker : constant String := "%%DATA%%";
   LF     : constant Character := ASCII.LF;

   --  The whole of stdin, on the heap: a fuzzer input can be many MB, more
   --  than the stack holds, so it is never copied into a stack object --
   --  only slices of it (passed by reference) reach the reader.
   function Read_Stdin return GNAT.OS_Lib.String_Access is
      Buf   : GNAT.OS_Lib.String_Access := new String (1 .. 65_536);
      Used  : Natural := 0;
      N     : Integer;
   begin
      loop
         if Used = Buf'Length then
            declare
               Bigger : constant GNAT.OS_Lib.String_Access :=
                 new String (1 .. 2 * Buf'Length);
            begin
               Bigger (1 .. Used) := Buf (1 .. Used);
               Free (Buf);
               Buf := Bigger;
            end;
         end if;
         N := Read (Standin, Buf (Used + 1)'Address, Buf'Length - Used);
         exit when N <= 0;
         Used := Used + N;
      end loop;
      declare
         Result : constant GNAT.OS_Lib.String_Access := new String (1 .. Used);
      begin
         Result.all := Buf (1 .. Used);
         Free (Buf);
         return Result;
      end;
   end Read_Stdin;

   procedure Remove (Name : String) is
      Ok : Boolean;
   begin
      if Name'Length > 0 then
         Delete_File (Name, Ok);
      end if;
   end Remove;

   --  Writes S to "c5_fuzz_<pid>.<Ext>" in $TMPDIR (default /tmp) and
   --  returns the name.  GNAT's Create_Temp_File would use the current
   --  directory, i.e. the source tree under "make fuzz-corpus".  The pid
   --  keeps parallel fuzzer instances apart; Create_New_File refuses an
   --  existing file, so one left by a crashed run with the same pid is
   --  removed first.
   function Write_Temp (S : String; Ext : String) return String is
      Dir  : constant String :=
        (if Ada.Environment_Variables.Exists ("TMPDIR")
           and then Ada.Environment_Variables.Value ("TMPDIR") /= ""
         then Ada.Environment_Variables.Value ("TMPDIR") else "/tmp");
      Pid  : constant String :=
        Ada.Strings.Fixed.Trim
          (Integer'Image (Pid_To_Integer (Current_Process_Id)),
           Ada.Strings.Both);
      Name : constant String := Dir & "/c5_fuzz_" & Pid & "." & Ext;
      FD   : File_Descriptor := Create_New_File (Name, Binary);
      N    : Integer;
   begin
      if FD = Invalid_FD then
         Remove (Name);
         FD := Create_New_File (Name, Binary);
      end if;
      if FD = Invalid_FD then
         raise Program_Error with "c5_fuzz_driver: cannot create " & Name;
      end if;
      if S'Length > 0 then
         N := Write (FD, S'Address, S'Length);
         if N /= S'Length then
            Close (FD);
            raise Program_Error with "c5_fuzz_driver: short write to " & Name;
         end if;
      end if;
      Close (FD);
      return Name;
   end Write_Temp;

   Input : constant GNAT.OS_Lib.String_Access := Read_Stdin;

   --  Where the marker line starts, or 0 when there is none.
   function Marker_Start return Natural is
      I : Natural;
   begin
      if Input'Length >= Marker'Length
        and then Input (Input'First .. Input'First + Marker'Length - 1) = Marker
        and then (Input'Length = Marker'Length
                  or else Input (Input'First + Marker'Length) = LF)
      then
         return Input'First;
      end if;
      I := Ada.Strings.Fixed.Index (Input.all, LF & Marker);
      while I /= 0 loop
         declare
            After : constant Natural := I + 1 + Marker'Length;
         begin
            if After > Input'Last or else Input (After) = LF then
               return I + 1;
            end if;
         end;
         I := Ada.Strings.Fixed.Index (Input.all, LF & Marker, I + 1);
      end loop;
      return 0;
   end Marker_Start;

   M : constant Natural := Marker_Start;

   --  Bounds of the two parts within Input (an empty part has Hi < Lo).
   Names_Lo : constant Positive := Input'First;
   Names_Hi : constant Natural  := (if M = 0 then Input'Last else M - 1);
   Data_Lo  : constant Positive :=
     (if M = 0 then Input'Last + 1 else M + Marker'Length + 1);
   Data_Hi  : constant Natural  := Input'Last;

   Names_File : Unbounded_String;
   Data_File  : Unbounded_String;
begin
   SData_Core.IO.Set_Local_Echo (False);
   SData_Core.Table.Clear;

   --  1. The names grammar on its own.
   declare
      Schema : SData_Core.File_IO.C5_Syntax.Names_Schema;
      pragma Unreferenced (Schema);
   begin
      Schema := SData_Core.File_IO.C5_Syntax.Parse_Names
                  (Input (Names_Lo .. Names_Hi), "fuzz.names");
   exception
      when SData_Core.Script_Error => null;
   end;

   --  2. The data-line splitter on every line (no exception is expected).
   declare
      Fields : SData_Core.File_IO.C5_Syntax.String_Vecs.Vector;
      First  : Positive := Data_Lo;
   begin
      for I in Data_Lo .. Data_Hi loop
         if Input (I) = LF or else I = Data_Hi then
            SData_Core.File_IO.C5_Syntax.Split_Data_Line
              (Input (First .. (if Input (I) = LF then I - 1 else I)), Fields);
            First := I + 1;
         end if;
      end loop;
   end;

   --  3. The full load, from temporary files.
   Names_File := To_Unbounded_String (Write_Temp (Input (Names_Lo .. Names_Hi), "names"));
   Data_File  := To_Unbounded_String (Write_Temp (Input (Data_Lo .. Data_Hi), "data"));
   begin
      SData_Core.File_IO.C5.Parse_C5
        (Data_File      => To_String (Data_File),
         Names_File     => To_String (Names_File),
         Missing_Tokens => "?,NA");
   exception
      when SData_Core.Script_Error => null;
   end;
   Remove (To_String (Names_File));
   Remove (To_String (Data_File));
exception
   when others =>
      Remove (To_String (Names_File));
      Remove (To_String (Data_File));
      raise;
end C5_Fuzz_Driver;
