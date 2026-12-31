--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling; use Ada.Characters.Handling;
with SData_Core.IO;                use SData_Core.IO;

package body SData.Help is

   -- ==========================================================================
   --  Index (bare HELP)
   -- ==========================================================================

   procedure Help_Index is
   begin
      Put_Line ("Available Commands:");
      Put_Line ("  Data:        USE, SAVE, RUN, NEW, NAMES, WRITE, DELETE, INSERT, REMOVE,");
      Put_Line ("               LIST, DISPLAY");
      Put_Line ("  Variables:   LET, SET, UNSET, HOLD, UNHOLD, KEEP, DROP, RENAME");
      Put_Line ("  Arrays:      ARRAY, DIM");
      Put_Line ("  Control:     IF, SELECT CASE, FOR, WHILE, DO/UNTIL, BREAK");
      Put_Line ("  Data step:   SELECT (filter), SELECT /ALL, BY, SORT, AGGREGATE, TRANSPOSE,");
      Put_Line ("               STATS, TABLES, REPEAT");
      Put_Line ("  Output:      PRINT, NOTE, OUTPUT, ECHO, DIGITS");
      Put_Line ("  Files/paths: FPATH");
      Put_Line ("  Session:     RSEED, SYSTEM, SUBMIT, HELP, OPTIONS, QUIT, END");
      Put_Line ("  Debugger:    BREAK, BREAK WHEN  (see also: HELP DEBUGGER for --debug mode)");
      New_Line;
      Put_Line ("Available Functions:");
      Put_Line ("  Math:        ABS, SQRT/SQR, LOG/LN/LOGE, LOG2, LOG10/CLG/LGT, EXP,");
      Put_Line ("               ROUND, CEIL, FLOOR, INT, FIX/IP, FP/FRAC, MOD, SGN,");
      Put_Line ("               TRUNCATE, PI, LTW");
      Put_Line ("  Trig (rad):  SIN, COS, TAN, ATN/ARCTAN, ATAN2, ARCSIN, ARCCOS,");
      Put_Line ("               COT, CSC, SEC, SINH/HSN, COSH/HCS, TANH/HTN, DEG/DEGREE,");
      Put_Line ("               RAD/RADIAN");
      Put_Line ("  Trig (deg):  SIND, COSD, TAND, ATND, ATAN2D");
      Put_Line ("  String:      LEN, LEFT$, RIGHT$, MID$, SEG$, TRIM$, LTRIM$, RTRIM$,");
      Put_Line ("               UCASE$/UPPER$, LCASE$/LOWER$, POS, INSTR, INDEX, MATCH,");
      Put_Line ("               CHR$, ASCII/ASC, STR$, VAL, NUM$, MAXLEN");
      Put_Line ("  Conversion:  NUM, HEX, HEX$, OCT$, BIN$");
      Put_Line ("  Arrays:      LBOUND, UBOUND, HBOUND");
      Put_Line ("  Record:      RECNO, BOF, EOF, BOG, EOG, LAG, LAGC$, NEXT, NEXTC$, OBS, OBSC$");
      Put_Line ("  Special:     MISSING, INF, NMISS, RAN/RANDOM/RND, DATE$, TIME$, TIMER, SHELL,");
      Put_Line ("               FALSE, TRUE, ERR, ERL,");
      Put_Line ("               MAXINT, MININT, MAXNUM, MINNUM, MAXLVL");
      Put_Line ("  Aggregate:   SUM, MEAN, GMEAN, HMEAN, STD, VAR, MIN, MAX, MEDIAN, N, NMISS,");
      Put_Line ("               NDISTINCT");
      Put_Line ("  Stat PDF:    ZDF, NDF, UDF, EDF, BDF, PDF, GDF, XDF, TDF, FDF,");
      Put_Line ("               MDF, WDF, LDF");
      Put_Line ("  Stat CDF:    ZCF, NCF, UCF, ECF, BCF, PCF, GCF, XCF, TCF, FCF,");
      Put_Line ("               MCF, WCF, LCF");
      Put_Line ("  Stat IDF:    ZIF, NIF, UIF, EIF, BIF, GIF, XIF, TIF, FIF, WIF,");
      Put_Line ("               LIF, PIF");
      Put_Line ("  Stat RN:     ZRN, NRN, URN, ERN, PRN, GRN, MRN, XRN, TRN,");
      Put_Line ("               FRN, WRN, LRN, RAN, RANDOM");
      Put_Line ("  (Use HELP DISTRIBUTIONS for an overview of naming conventions.)");
      New_Line;
      Put_Line ("Use HELP <name> for details.  Use HELP /ALL for the full reference.");
      Put_Line ("Use HELP EXECUTION for an explanation of the three execution tiers.");
      Put_Line ("Use HELP SYNTAX for how statements end and how a trailing comma continues a line.");
      Put_Line ("Use HELP CONCEPTS for an introduction to the PDV, LET/SET, BY groups, and quoted identifiers.");
   end Help_Index;

   -- ==========================================================================
   --  Commands
   -- ==========================================================================

   procedure Help_USE is
   begin
      Put_Line ("Command: USE [MOCK | ""filename[sheet]""] [/FMT=format] [/NSCAN=n] [/MISSING=list]");
      Put_Line ("     [/TYPES=collist] [/PREFIX=name]");
      Put_Line ("Loads a dataset from CSV, ODF, OOXML, or C4.5/C5.0 files into the");
      Put_Line ("Data Table.");
      Put_Line ("USE MOCK generates synthetic test data.");
      Put_Line ("Sheet selection (ODF/OOXML only):");
      Put_Line ("  Append the sheet name in brackets inside the filename string.");
      Put_Line ("  The name is case-sensitive and must match the tab label exactly.");
      Put_Line ("  If omitted or not found, the first sheet is used.");
      Put_Line ("  Example:  USE ""sales.xlsx[Q2]""");
      Put_Line ("Options:");
      Put_Line ("  /FMT=format  Specifies the file format (CSV, ODF, OOXML, C5).");
      Put_Line ("               Default is auto-detected from file extension.");
      Put_Line ("               C45 is an alias of C5.  C5 is accepted on USE only.");
      Put_Line ("               XLSX and MSEXCEL are aliases of OOXML, ODS of ODF.");
      Put_Line ("  /NSCAN=n     Number of rows to scan for type detection (default: 20).");
      Put_Line ("  /MISSING=""tok[,tok...]""  Literal strings treated as missing, in");
      Put_Line ("               addition to the built-in """" and ""."" (never replaced).");
      Put_Line ("               NUMERIC COLUMNS ONLY: in a character column ($ suffix,");
      Put_Line ("               or settled to character by the scan) a matching field");
      Put_Line ("               stays ordinary text, so declaring a sentinel for one");
      Put_Line ("               column cannot discard a real string value elsewhere.");
      Put_Line ("               Applies during the NSCAN-row scan too, so a declared");
      Put_Line ("               token never forces a column to character and never");
      Put_Line ("               triggers the ""non-numeric value"" warning -- it's");
      Put_Line ("               expected, not an anomaly.  A quoted token may itself");
      Put_Line ("               contain a comma, e.g. ""NA,""""a,b"""""".  Applies to");
      Put_Line ("               CSV, ODF, OOXML and C5 alike; ODF/OOXML have no scan");
      Put_Line ("               window, but row 1 gets the same non-disqualifying treatment.");
      Put_Line ("               Also legal per-dataset (in parentheses, like NSCAN=).");
      Put_Line ("  /TYPES=""col[,col...]""  Declare column types explicitly, opting those");
      Put_Line ("               columns out of type detection.  Use when detection");
      Put_Line ("               guesses wrong: pin the one awkward column instead of");
      Put_Line ("               raising NSCAN for every column in the file.");
      Put_Line ("               Two equivalent spellings:");
      Put_Line ("                 /TYPES=""AMOUNT,CODE$,QTY%""    (header suffixes)");
      Put_Line ("                 /TYPES=(AMOUNT=NUM CODE=CHAR QTY=INT)");
      Put_Line ("               $ = character, % = integer, no suffix = floating point.");
      Put_Line ("               A value that cannot be represented in the declared type");
      Put_Line ("               becomes missing, warned up to 10 times per file -- the");
      Put_Line ("               same rule and message for CSV, ODF and OOXML alike.");
      Put_Line ("               An unknown column name, or one declared twice, is an error.");
      Put_Line ("               NOTE: declaring a column character RENAMES it (CODE ->");
      Put_Line ("               CODE$), so a RENAME=/KEEP=/DROP= in the same USE must use");
      Put_Line ("               the new name.  RENAME= ignores a name it cannot find");
      Put_Line ("               rather than reporting it, so a stale reference there");
      Put_Line ("               fails silently.  Run NAMES after USE to see the result.");
      Put_Line ("               Also legal per-dataset (in parentheses, like NSCAN=).");
      Put_Line ("  /PREFIX=name Names a column that has no usable header name: every");
      Put_Line ("               column of a CSV read with /HEADER=NO, and a header cell");
      Put_Line ("               that is blank or gives no usable name (e.g. a number in");
      Put_Line ("               an OOXML header).  Such a column is the");
      Put_Line ("               prefix plus its 1-based position: COL1, COL2, ... by");
      Put_Line ("               default; /PREFIX=X gives X1, X2, ...  The name is a letter");
      Put_Line ("               or _ followed by letters, digits or _ (at most 32).");
      Put_Line ("               Also legal per-dataset, so merged headerless files need");
      Put_Line ("               not collide: (HEADER=NO PREFIX=A), (HEADER=NO PREFIX=B).");
      Put_Line ("With several datasets, the slash options above (and /HEADER=, /DLM=,");
      Put_Line ("/CHARSET=, /SHEET=, /SKIP=, /MAXROWS=) apply to every dataset; a");
      Put_Line ("dataset's own option in parentheses overrides them:");
      Put_Line ("  USE ""a.csv"", ""b.csv"" (HEADER=YES) /HEADER=NO");
      Put_Line ("Per-dataset options (in parentheses after a filename):");
      Put_Line ("  (IF=expr)                Include a row from this input only when expr");
      Put_Line ("                           is true, tested as the row comes off this");
      Put_Line ("                           input (SAS WHERE=-style) -- against this");
      Put_Line ("                           input's ORIGINAL column names, before this");
      Put_Line ("                           spec's own RENAME=/KEEP=/DROP=/IN= and before");
      Put_Line ("                           the row reaches any merge (/BY=, /INTERLEAVE,");
      Put_Line ("                           /JOIN, /APPEND, positional). A non-matching row");
      Put_Line ("                           behaves as if never present in that input.");
      Put_Line ("  (KEEP=name ...)          Keep only the named columns.");
      Put_Line ("  (DROP=name ...)          Drop the named columns.");
      Put_Line ("  (RENAME=(old=new ...))   Rename columns (applied before KEEP/DROP);");
      Put_Line ("                           all pairs apply against the original names.");
      Put_Line ("                           If the new name's type suffix differs, the");
      Put_Line ("                           column is retyped: float<->integer converts");
      Put_Line ("                           values (float to integer truncates toward");
      Put_Line ("                           zero); a numeric<->character change ($ added");
      Put_Line ("                           or removed) is rejected and the whole RENAME");
      Put_Line ("                           is aborted -- sdata does not parse a character");
      Put_Line ("                           column's values as numbers (or format numeric");
      Put_Line ("                           values as text) on rename, it only checks the");
      Put_Line ("                           name suffix.");
      Put_Line ("Merge (two or more comma-separated datasets):");
      Put_Line ("  USE a, b                 Positional merge (combine rows by position).");
      Put_Line ("  USE a, b /BY=var ...     Match merge (full outer; auto-sorted by BY).");
      Put_Line ("  ... /INTERLEAVE          Interleave all rows in BY-sorted order.");
      Put_Line ("  ... /JOIN                Cartesian inner join within each BY group.");
      Put_Line ("  USE a, b /APPEND         Stack rows vertically (union of columns).");
      Put_Line ("  IN=name marks a temporary 0/1 provenance variable, e.g.");
      Put_Line ("    USE a(IN=ina), b(IN=inb) -- usable in LET/IF during the RUN that");
      Put_Line ("    follows, auto-dropped afterward; KEEP it explicitly to make it a");
      Put_Line ("    permanent variable instead.");
      Put_Line ("C4.5/C5.0 files (read-only; SAVE /FMT=C5 is an error):");
      Put_Line ("  A .names file declares the attributes; a .data, .test or .cases");
      Put_Line ("  file holds the cases.  Such a file is read as C5 when its .names");
      Put_Line ("  file exists (x.data -> x.names; .NAMES first for an all-uppercase");
      Put_Line ("  extension), and as CSV when it does not.  An explicit /FMT= or");
      Put_Line ("  --infmt always decides: USE ""x.data"" /FMT=CSV reads a CSV even");
      Put_Line ("  if x.names exists.  With an explicit C5 format (/FMT=C5 or");
      Put_Line ("  --infmt c5), a bare name gets .DATA.");
      Put_Line ("  Every attribute becomes a column, ignore attributes included:");
      Put_Line ("  continuous -> numeric; value lists, discrete N, ignore, date,");
      Put_Line ("  time, timestamp, label -> character ($ appended).  Computed");
      Put_Line ("  attributes (:=) are not evaluated and get no column; [ordered]");
      Put_Line ("  is not used; there is no date type.  A first line naming an");
      Put_Line ("  attribute marks the target (it must be declared); a first line");
      Put_Line ("  listing class values adds a final CLASS$ column from the last");
      Put_Line ("  field of each case.");
      Put_Line ("  Data: fields split on unescaped commas; no quote processing; one");
      Put_Line ("  trailing unescaped '.' is dropped.  ?, empty and N/A are missing;");
      Put_Line ("  NULL and all declared values load as text.  An undeclared value");
      Put_Line ("  is kept; a case with too few or too many fields is padded or");
      Put_Line ("  truncated; both warn (capped) citing the line number.");
      Put_Line ("  Names over 64 characters are cut (a collision gets _2, _3, ...).");
      Put_Line ("  Discrete columns load as character; use /TYPES= (matching the");
      Put_Line ("  final names) to make one integer or numeric, e.g. /TYPES=""VISITS%"".");
      Put_Line ("  /HEADER= and /DLM= are ignored; /NSCAN= is ignored with a note.");
      Put_Line ("Formula cells (ODF/OOXML):");
      Put_Line ("  sdata has no built-in formula evaluator.");
      Put_Line ("  If LibreOffice (soffice) is on PATH, it is invoked to recalculate");
      Put_Line ("  formulas before import.  Otherwise cached values from the last save");
      Put_Line ("  are used -- correct for normally-saved files, but potentially stale");
      Put_Line ("  for volatile functions (TODAY, NOW, RAND) or manual-recalc files.");
      Put_Line ("Execution: Declarative -- loads the dataset at once.");
   end Help_USE;

   procedure Help_SAVE is
   begin
      Put_Line ("Command: SAVE ""filename[sheet]"" [/FMT=format] [/HEADER=YES|NO] [/DECIMALS=N]");
      Put_Line ("     [/MISSING=""token""]");
      Put_Line ("Queues the current Data Table to be saved after the next RUN command.");
      Put_Line ("Sheet selection (ODF/OOXML only):");
      Put_Line ("  Append the sheet name in brackets inside the filename string.");
      Put_Line ("  Default sheet name: ""Sheet1"".");
      Put_Line ("  Example:  SAVE ""results.xlsx[Summary]""");
      Put_Line ("Options:");
      Put_Line ("  /FMT=format  Specifies the output format (CSV, ODF, OOXML).");
      Put_Line ("               Default is auto-detected from file extension.");
      Put_Line ("               XLSX and MSEXCEL are aliases of OOXML, ODS of ODF.");
      Put_Line ("               C5 is read-only (USE only): /FMT=C5 is an error, and");
      Put_Line ("               SAVE ""x.data"" writes CSV.");
      Put_Line ("  /HEADER=val  Whether to write a header row (YES or NO). Default: YES.");
      Put_Line ("  /DECIMALS=N  Round floating-point output to N decimal places");
      Put_Line ("               (N >= 0).  CSV: rounds the stored value and trims");
      Put_Line ("               trailing zeros.  ODF/OOXML: keeps full precision and");
      Put_Line ("               applies a fixed N-decimal display format.");
      Put_Line ("  /MISSING=""tok""  Write this literal string for a missing cell instead");
      Put_Line ("               of leaving it blank.  A single string, not a list --");
      Put_Line ("               unlike USE's /MISSING=, SAVE writes exactly one canonical");
      Put_Line ("               representation.  Default (omitted): blank, unchanged.");
      Put_Line ("               Overridable per-target, like /DECIMALS=.");
      Put_Line ("Multiple targets (comma-separated) with per-target options:");
      Put_Line ("  SAVE ""a"" (KEEP=ID), ""b"" (DROP=ID), ""c"" (RENAME=(X=Y))");
      Put_Line ("  (KEEP=name ...)          Keep only the named columns in this target.");
      Put_Line ("  (DROP=name ...)          Drop the named columns from this target.");
      Put_Line ("  (RENAME=(old=new ...))   Rename columns in the output (before KEEP/");
      Put_Line ("                           DROP).  A suffix change retypes the column:");
      Put_Line ("                           float<->integer converts values (float to");
      Put_Line ("                           integer truncates toward zero); a");
      Put_Line ("                           numeric<->character change is rejected -- no");
      Put_Line ("                           value parsing/formatting is attempted, only");
      Put_Line ("                           the name suffix is checked.");
      Put_Line ("  (IF=expr)                Write a record to this target only when expr");
      Put_Line ("                           is true (use with WRITE for per-record routing).");
      Put_Line ("                           USE has a per-dataset IF= too (HELP USE) -- same");
      Put_Line ("                           grammar, but it tests a row arriving from an");
      Put_Line ("                           external input, not one already in the table.");
      Put_Line ("  These options also apply to a single-target SAVE.");
      Put_Line ("Execution: Declarative -- the file is written at the end of the next RUN.");
   end Help_SAVE;

   procedure Help_WRITE is
   begin
      Put_Line ("Command: WRITE");
      Put_Line ("Explicitly writes the current PDV record to the output table.");
      Put_Line ("Suppresses the automatic end-of-step write for that record.");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_WRITE;

   procedure Help_SUBMIT is
   begin
      Put_Line ("Command: SUBMIT ""filename""");
      Put_Line ("Executes commands from an external script file. Default extension: .CMD.");
      Put_Line ("Provides cycle detection to prevent recursive submission.");
      Put_Line ("Disabled by --nosubmit flag.");
      Put_Line ("Execution: Immediate -- the script is run at once.");
   end Help_SUBMIT;

   procedure Help_SYSTEM is
   begin
      Put_Line ("Command: SYSTEM ""command""");
      Put_Line ("Executes an external shell command. Disabled by --noshell.");
      Put_Line ("Uses /bin/sh on POSIX systems to avoid profile script side-effects.");
      Put_Line ("A timeout is applied when OPTIONS SHELLTIMEOUT > 0 (requires timeout(1) on PATH).");
      Put_Line ("If the command exceeds the timeout, Script_Error is raised.");
      Put_Line ("Default timeout: 300 s in batch mode, 0 (unlimited) in interactive mode.");
      Put_Line ("Override at startup with --shell-timeout=N; override at runtime with OPTIONS SHELLTIMEOUT N.");
      Put_Line ("Execution: Immediate -- the shell command is launched at once.");
   end Help_SYSTEM;

   procedure Help_PRINT is
   begin
      Put_Line ("Command: PRINT [expr [[,] | [;] expr] ...] [;]");
      Put_Line ("Outputs values to the console. A space or comma between values prints one");
      Put_Line ("space; a semicolon prints them adjacent, as in Bywater BASIC, so");
      Put_Line ("PRINT ""a""; ""b"" prints ab. Numbers are not padded: PRINT 1; 2 prints 12.");
      Put_Line ("A semicolon ending the statement suppresses the newline (the next output");
      Put_Line ("continues on the same line); PRINT ; prints nothing.");
      Put_Line ("(A semicolon does not separate statements; use a colon.)");
      Put_Line ("No arguments: Prints all permanent variables for the current record.");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_PRINT;

   procedure Help_NOTE is
   begin
      Put_Line ("Command: NOTE <expr> [<expr> ...]");
      Put_Line ("Outputs values to the console, separated by spaces -- the Immediate");
      Put_Line ("counterpart to PRINT. Requires at least one argument (no bare form).");
      Put_Line ("Arguments must be temporary (SET) variables, or expressions built from");
      Put_Line ("them -- a permanent (table-column) variable is rejected wherever it");
      Put_Line ("appears in an argument, since it has no single value outside a");
      Put_Line ("per-record data-step pass, which NOTE never has.");
      Put_Line ("Execution: Immediate -- fires once, at its position in program order,");
      Put_Line ("before any not-yet-run deferred statement (LET/SET awaiting RUN); never");
      Put_Line ("replayed per record inside a loop body, unlike ECHO/DIGITS.");
   end Help_NOTE;

   procedure Help_RUN is
   begin
      Put_Line ("Command: RUN");
      Put_Line ("Triggers the execution of the Data Step and any deferred SAVE operations.");
      Put_Line ("Before the data step runs, queued statements are validated: assignment type");
      Put_Line ("mismatches, unknown functions, arity errors, and undefined variables are");
      Put_Line ("all reported as hard errors before any record is processed.");
      Put_Line ("Execution: Immediate -- triggers the data step at once.");
   end Help_RUN;

   procedure Help_LET is
   begin
      Put_Line ("Command: LET variable = expression");
      Put_Line ("Creates a permanent column in the table or updates an existing one.");
      Put_Line ("LET on an existing temporary (SET) variable is an error; use SET to");
      Put_Line ("recompute it, or UNSET it first to redefine it as permanent.");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_LET;

   procedure Help_SET is
   begin
      Put_Line ("Command: SET variable = expression");
      Put_Line ("Creates a session variable not written to the output table.");
      Put_Line ("SET variables are not reset between records and persist across RUN calls.");
      Put_Line ("They are removed by UNSET or NEW, or when the session ends.");
      Put_Line ("SET on an existing permanent (table) variable is an error; use LET to");
      Put_Line ("recompute it, or DROP it first (effective after the next RUN) to");
      Put_Line ("redefine it as temporary.");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_SET;

   procedure Help_UNSET is
   begin
      Put_Line ("Command: UNSET variable(s) | UNSET /ALL");
      Put_Line ("Removes one or more session variables from memory.");
      Put_Line ("/ALL removes every temporary (SET) variable currently");
      Put_Line ("defined; a variable held by HOLD is left alone.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_UNSET;

   procedure Help_ARRAY is
   begin
      Put_Line ("Command: ARRAY array_name variable(s)");
      Put_Line ("Creates a virtual array providing indexed access to existing variables.");
      Put_Line ("Execution: Declarative -- takes effect at once.");
   end Help_ARRAY;

   procedure Help_DIM is
   begin
      Put_Line ("Command: DIM <arrayname> (<lower> [TO <upper>]) [/TEMP]");
      Put_Line ("Creates a permanent or temporary array (real variables).");
      Put_Line ("Elements are initialized to missing. /TEMP makes it temporary.");
      Put_Line ("A DIM statement that references an existing variable or array shall fail.");
      Put_Line ("Execution: Declarative -- takes effect at once.");
   end Help_DIM;

   procedure Help_BY is
   begin
      Put_Line ("Command: BY variable(s)  |  BY");
      Put_Line ("Groups data by the named variables for the next RUN.");
      Put_Line ("Sets BOG/EOG indicators and makes BY-group boundaries visible to");
      Put_Line ("LAG, NEXT, and BOG/EOG functions.");
      Put_Line ("Bare BY (no variables) cancels the active grouping.");
      Put_Line ("Each named variable must be an existing table column; an undefined name");
      Put_Line ("(e.g. a dropped type suffix) is rejected.");
      Put_Line ("Execution: Declarative -- grouping is active for all subsequent RUNs.");
   end Help_BY;

   procedure Help_SORT is
   begin
      Put_Line ("Command: SORT variable(s)");
      Put_Line ("Reorders the Data Table based on the specified variables.");
      Put_Line ("Each named variable must be an existing table column; an undefined name");
      Put_Line ("(e.g. a dropped type suffix) is rejected.");
      Put_Line ("A pending SAVE is written after sorting.");
      Put_Line ("If un-run deferred statements are pending, or a REPEAT n body is");
      Put_Line ("still open, performs an implicit RUN first (announcing itself like");
      Put_Line ("an explicit RUN); a pending SAVE is associated with SORT's own");
      Put_Line ("result, not written by the implicit RUN.");
      Put_Line ("Execution: Immediate -- re-orders the table at once.");
   end Help_SORT;

   procedure Help_AGGREGATE is
   begin
      Put_Line ("Command: AGGREGATE outvar=fn(invar) [outvar=fn(invar) ...]");
      Put_Line ("Collapses the Data Table to one row per active BY group, computing");
      Put_Line ("aggregate functions over the chosen input columns. With no active BY,");
      Put_Line ("the whole (SELECT-filtered) table is one group.");
      Put_Line ("Functions: SUM, MEAN, STD, VAR, MIN, MAX, N, NMISS, NDISTINCT, GMEAN, HMEAN,");
      Put_Line ("           MEDIAN, PCTL.");
      Put_Line ("  N() with no argument yields the group row count.");
      Put_Line ("  PCTL(invar, p) computes the p-th percentile (p an integer 0..100,");
      Put_Line ("    literal only) via linear interpolation between order statistics --");
      Put_Line ("    the same rule MEDIAN uses, generalized: PCTL(x, 50) = MEDIAN(x).");
      Put_Line ("Input may be a scalar column, a whole array (applied element-wise), or");
      Put_Line ("an array element such as x(1). The active SELECT filter is respected; a");
      Put_Line ("pending SAVE is written; the active SELECT and BY are then cleared.");
      Put_Line ("If un-run deferred statements are pending, or a REPEAT n body is");
      Put_Line ("still open, performs an implicit RUN first (announcing itself like");
      Put_Line ("an explicit RUN); a pending SAVE is associated with this command's");
      Put_Line ("own result, not written by the implicit RUN.");
      Put_Line ("Execution: Immediate -- rebuilds the table at once. See man page sdata(1).");
   end Help_AGGREGATE;

   procedure Help_TRANSPOSE is
   begin
      Put_Line ("Command: TRANSPOSE [/KEEP=varlist] [/DROP=varlist] [/NAME=var$]" &
                " [/ID=var] [/ARRAY=var]");
      Put_Line ("Reshapes the Data Table so that each transposed column becomes a row.");
      Put_Line ("  /KEEP, /DROP: select which columns to transpose (default: all non-BY");
      Put_Line ("                columns); the effective set is KEEP minus DROP.");
      Put_Line ("  /NAME:  character column that receives the source column name");
      Put_Line ("          in each output row (default: _NAME_$).");
      Put_Line ("  /ID:    column whose values become output column names (wide form);");
      Put_Line ("          mutually exclusive with /ARRAY.");
      Put_Line ("  /ARRAY: base name of the array of transposed values in each output");
      Put_Line ("          row (long form, default: _X_); used when /ID is absent.");
      Put_Line ("Respects the active SELECT filter; transposes each BY block separately.");
      Put_Line ("Flushes a pending SAVE; clears the active SELECT and BY afterward.");
      Put_Line ("If un-run deferred statements are pending, or a REPEAT n body is");
      Put_Line ("still open, performs an implicit RUN first (announcing itself like");
      Put_Line ("an explicit RUN); a pending SAVE is associated with this command's");
      Put_Line ("own result, not written by the implicit RUN.");
      Put_Line ("Execution: Immediate -- rebuilds the table at once. See man page sdata(1).");
   end Help_TRANSPOSE;

   procedure Help_STATS is
   begin
      Put_Line ("Command: STATS [var ...] [/STATS=stat ...] [/NOPRINT]");
      Put_Line ("Computes summary statistics for the chosen variables (default: all");
      Put_Line ("numeric columns except active BY variables), one row per active BY");
      Put_Line ("group per variable, with one column per statistic. The result");
      Put_Line ("replaces the Data Table.");
      Put_Line ("  var ...   analysis variables; omit for all numeric columns. A whole");
      Put_Line ("            array name expands to its elements.");
      Put_Line ("  /STATS=   statistics to compute (default: N MIN MEAN MAX STD).");
      Put_Line ("            Any registered aggregate: SUM MEAN STD VAR MIN MAX N NMISS");
      Put_Line ("            NDISTINCT GMEAN HMEAN MEDIAN PCTL. Only N/NMISS/NDISTINCT");
      Put_Line ("            apply to character vars.");
      Put_Line ("            PCTL(p) computes the p-th percentile (integer 0..100, e.g.");
      Put_Line ("            /STATS=N MIN PCTL(25) MEDIAN PCTL(75) MAX); the output column");
      Put_Line ("            is named PCTLp (e.g. PCTL25), and two entries requesting the");
      Put_Line ("            same p are rejected as a duplicate statistic.");
      Put_Line ("  /NOPRINT  replace the table (and write a pending SAVE) without");
      Put_Line ("            printing the result.");
      Put_Line ("Respects the active SELECT filter; flushes a pending SAVE; clears the");
      Put_Line ("active SELECT and BY afterward.");
      Put_Line ("If un-run deferred statements are pending, or a REPEAT n body is");
      Put_Line ("still open, performs an implicit RUN first (announcing itself like");
      Put_Line ("an explicit RUN); a pending SAVE is associated with this command's");
      Put_Line ("own result, not written by the implicit RUN.");
      Put_Line ("Execution: Immediate -- rebuilds the table at once. See man page sdata(1).");
   end Help_STATS;

   procedure Help_TABLES is
   begin
      Put_Line ("Command: TABLES request [request ...] [/CHISQ] [/MISSING] [/LIST]");
      Put_Line ("                [/ORDER=FREQ] [/NOCUM] [/NOPERCENT]");
      Put_Line ("                [/SAVE=filename [/FMT=fmt] [/CHARSET=cs] [/HEADER=y|n]");
      Put_Line ("                 [/DLM=dlm] [/DECIMALS=n] [/CHISQFILE=filename]]");
      Put_Line ("Print frequency and crosstabulation reports (SAS PROC FREQ analogue).");
      Put_Line ("A request is one variable (one-way table) or variables joined by '*'");
      Put_Line ("(A*B two-way; A*B*C multiway). Any variable may be an array name or a");
      Put_Line ("range (A-C or X1:X3): alone, one one-way table per variable; crossed,");
      Put_Line ("one table per combination, leftmost varying slowest (ARR*Y with ARR =");
      Put_Line ("A B is A*Y B*Y). An array element X(2) or element range X(2:3) names");
      Put_Line ("those elements. A group in parentheses stands for its members in order:");
      Put_Line ("A*(B C) is A*B A*C, and (A B)*(C D) is four tables. A group may hold");
      Put_Line ("names, ranges, arrays and elements, but not another group or '*'.");
      Put_Line ("Multiple requests per statement are allowed; options apply to all");
      Put_Line ("requests. Print-only: the data table, SELECT, and BY are left");
      Put_Line ("unchanged.");
      Put_Line ("  /CHISQ      chi-square family (Pearson, likelihood-ratio, Mantel-");
      Put_Line ("              Haenszel, continuity-adjusted for 2x2) plus phi,");
      Put_Line ("              contingency coefficient, Cramer's V. One-way: equal-");
      Put_Line ("              proportions goodness-of-fit. Not computed for 3+ way.");
      Put_Line ("  /MISSING    treat missing as a valid category (default: excluded,");
      Put_Line ("              reported as 'Frequency Missing = N').");
      Put_Line ("  /ORDER=FREQ order levels by descending frequency (default: by value).");
      Put_Line ("  /LIST       render a two-way table in list form (default for 3+ way).");
      Put_Line ("  /NOCUM      suppress cumulative columns (one-way / list).");
      Put_Line ("  /NOPERCENT  suppress the overall cell percent.");
      Put_Line ("  /SAVE=file  write the crosstab to an external dataset -- a direct,");
      Put_Line ("              one-shot write unrelated to the SAVE command; does not");
      Put_Line ("              touch the internal table. Requires exactly one table:");
      Put_Line ("              one request, which must not expand to more.");
      Put_Line ("              One row per observed combination: BY vars (if any),");
      Put_Line ("              the request's variable(s), Frequency, Percent, Cum_Freq,");
      Put_Line ("              Cum_Percent (/NOCUM//NOPERCENT drop the same columns");
      Put_Line ("              here as in the printed report).");
      Put_Line ("  /FMT= /CHARSET= /HEADER= /DLM= /DECIMALS=  same as SAVE's own");
      Put_Line ("              options; require /SAVE.");
      Put_Line ("  /CHISQFILE=file  with /SAVE and /CHISQ (1-way/2-way only), also");
      Put_Line ("              write the chi-square statistics to this file (default:");
      Put_Line ("              <filename>_chisq.<ext>).");
      Put_Line ("A BY or crossing variable sharing its name with a computed /SAVE column");
      Put_Line ("(Frequency, Percent, Cum_Freq, Cum_Percent, or, for the /CHISQ file,");
      Put_Line ("Statistic$/DF/Value/Prob) is a runtime error -- rename it, or drop the");
      Put_Line ("option that would add the colliding column.");
      Put_Line ("Honors the active SELECT filter and produces one table set per active");
      Put_Line ("BY group. Refuses to run while un-run deferred statements are pending.");
      Put_Line ("Execution: Immediate (print-only, except for the direct /SAVE write).");
      Put_Line ("See man page sdata(1).");
   end Help_TABLES;

   procedure Help_NEW is
   begin
      Put_Line ("Command: NEW | NEW /PROGRAM");
      Put_Line ("Clears the Data Table, all variables, and the queued program.");
      Put_Line ("Also resets the active SELECT record filter and BY grouping.");
      Put_Line ("/PROGRAM clears only the queued program, leaving the Data");
      Put_Line ("Table, all variables, SELECT, and BY untouched.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_NEW;

   procedure Help_LIST is
   begin
      Put_Line ("Command: LIST");
      Put_Line ("Execution: Immediate");
      Put_Line ("Displays the numbered contents of the program buffer (deferred statements");
      Put_Line ("queued for the next RUN).  If the buffer is empty, reports that fact.");
      Put_Line ("See also: DISPLAY to show Data Table records.");
      Put_Line ("          REMOVE n[-m] to remove program buffer entries.");
      Put_Line ("          INSERT [n|$] to set where new statements are inserted.");
   end Help_LIST;

   procedure Help_DISPLAY is
   begin
      Put_Line ("Command: DISPLAY [variable(s)] [/FIRST=n] [/LAST=n] [/BY=varlist]");
      Put_Line ("Execution: Immediate");
      Put_Line ("Displays the current Data Table as a formatted table.");
      Put_Line ("  DISPLAY         -- show all columns.");
      Put_Line ("  DISPLAY varlist -- show only the named columns.");
      Put_Line ("Respects any active SELECT filter (only visible records are shown).");
      Put_Line ("Column ranges are supported:  DISPLAY A-Z");
      Put_Line ("  /FIRST=n  print only the first n records (n a non-negative integer;");
      Put_Line ("            larger than the row count clamps rather than errors).");
      Put_Line ("  /LAST=n   print only the last n records. /FIRST and /LAST may both");
      Put_Line ("            be given: the result is the union of the first n and last");
      Put_Line ("            n records (deduplicated if they overlap); each option may");
      Put_Line ("            still be given only once.");
      Put_Line ("  /BY=varlist  sort the printed order by one or more variables");
      Put_Line ("            (ascending only; need not be among the printed columns).");
      Put_Line ("            Applied before /FIRST=/LAST=. Print-time only -- does not");
      Put_Line ("            touch the Data Table, SELECT, or any subsequent command.");
      Put_Line ("            The Obs column always shows each row's real logical");
      Put_Line ("            position, never a renumbering of the display order.");
   end Help_DISPLAY;

   procedure Help_NAMES is
   begin
      Put_Line ("Command: NAMES");
      Put_Line ("Lists currently defined permanent and temporary variables.");
      Put_Line ("A name that could not be typed bare (spaces or other punctuation,");
      Put_Line ("a leading digit, a reserved keyword) is shown in backticks, e.g.");
      Put_Line ("`REGISTRATION GENDER$`, so the list can be pasted back as input.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_NAMES;

   procedure Help_DELETE is
   begin
      Put_Line ("Command: DELETE");
      Put_Line ("Discard the current record; no output is produced for it.");
      Put_Line ("Execution: Deferred -- executed per record in the data step.");
      Put_Line ("To remove program buffer entries, see REMOVE n[-m] instead --");
      Put_Line ("DELETE and REMOVE used to share this keyword (DELETE n[-m]) until");
      Put_Line ("issue #63 / ADR-054 split them to resolve the resulting ambiguity.");
   end Help_DELETE;

   procedure Help_REMOVE is
   begin
      Put_Line ("Command: REMOVE n[-m]");
      Put_Line ("Remove program buffer entries n through m (1-based).");
      Put_Line ("A single number removes one entry; n-m removes a range.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
      Put_Line ("Only meaningful in interactive (REPL) mode.");
      Put_Line ("(Renamed from DELETE n[-m] by issue #63 / ADR-054, to resolve the");
      Put_Line ("keyword overload with the DELETE record-delete statement above.)");
      Put_Line ("See also: LIST, INSERT.");
   end Help_REMOVE;

   procedure Help_INSERT is
   begin
      Put_Line ("Command: INSERT");
      Put_Line ("Execution: Immediate -- takes effect at once.");
      Put_Line ("Sets the program-buffer insertion point so that subsequently");
      Put_Line ("entered deferred statements are inserted there instead of appended.");
      Put_Line ("  INSERT 0    Insert before the first line (start of program).");
      Put_Line ("  INSERT n    Insert after existing line n (1-based).");
      Put_Line ("  INSERT $    Insert at the end (append).  This is the default.");
      Put_Line ("  INSERT      Bare form; same as INSERT $.");
      Put_Line ("The cursor is sticky: it persists across RUN and advances as lines");
      Put_Line ("are inserted.  NEW or another INSERT resets it.  n past the end");
      Put_Line ("warns and clamps to the end; a negative n is rejected (no-op).");
      Put_Line ("Only meaningful in interactive (REPL) mode.");
      Put_Line ("See LIST (shows the marker) and REMOVE.");
   end Help_INSERT;

   procedure Help_BREAK is
   begin
      Put_Line ("Command: BREAK  |  BREAK WHEN <boolean-expr>");
      Put_Line ("Pauses execution and enters the debug inspection prompt.");
      Put_Line ("Valid only inside a data step (deferred context); ignored in immediate mode.");
      Put_Line ("BREAK always pauses. BREAK WHEN <expr> pauses only when the condition is true.");
      Put_Line ("Examples:");
      Put_Line ("  BREAK                   -- pause on every record");
      Put_Line ("  BREAK WHEN RECNO() = 5  -- pause on record 5 only");
      Put_Line ("  BREAK WHEN SALARY > 100000");
      New_Line;
      Put_Line ("When paused, the inspection prompt accepts:");
      Put_Line ("  PRINT <expr>   Evaluate and display any SData expression");
      Put_Line ("  RECORD N       Load record N into the inspection view");
      Put_Line ("  RECORD +N      Advance N records from current inspection position");
      Put_Line ("  RECORD -N      Go back N records from current inspection position");
      Put_Line ("  CONTINUE / C   Resume execution from the paused point");
      Put_Line ("  STEP / S       Resume to the next record, then pause again");
      Put_Line ("  RUN            Resume to completion with no further automatic pausing");
      New_Line;
      Put_Line ("In non-interactive mode (stdin not a TTY), BREAK emits a trace line to");
      Put_Line ("stderr and continues automatically without waiting for input.");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_BREAK;

   procedure Help_DEBUGGER is
   begin
      Put_Line ("Debug mode: --debug[=N] flag  (N = 1, 2, or 3; default 3)");
      Put_Line ("Enables trace output to stderr and interactive step mode.");
      New_Line;
      Put_Line ("Verbosity levels:");
      Put_Line ("  1  sparse   I/O transitions only");
      Put_Line ("  2  normal   Level 1 + per-record header + control-flow outcomes");
      Put_Line ("  3  verbose  Level 2 + every LET/SET assignment");
      New_Line;
      Put_Line ("Level 1 trace events:");
      Put_Line ("  [debug] USE: opened file.csv (N records, M variables)");
      Put_Line ("  [debug] SUBMIT: entering script.sdata");
      Put_Line ("  [debug] RUN complete: N records, M variables");
      New_Line;
      Put_Line ("Level 2 adds:");
      Put_Line ("  [debug] -- record N (physical P)  [BY GROUP ...]");
      Put_Line ("  [debug] IF -> TRUE / FALSE");
      Put_Line ("  [debug] ELSE -> taken");
      Put_Line ("  [debug] FOR I = 3");
      Put_Line ("  [debug] SELECT -> KEPT / DROPPED");
      Put_Line ("  [debug] SELECT -> N of M records kept");
      Put_Line ("  [debug] DELETE: record marked");
      New_Line;
      Put_Line ("Level 3 adds:");
      Put_Line ("  [debug] LET X = 5.00000         each scalar or array assignment");
      Put_Line ("  [debug] SET X = 5.00000");
      New_Line;
      Put_Line ("Runtime control:  OPTIONS DEBUG N  (0 disables tracing)");
      New_Line;
      Put_Line ("Step mode (--debug[=N] + interactive stdin):");
      Put_Line ("  After each record header, execution pauses at the inspection prompt.");
      Put_Line ("  CONTINUE/C processes the current record and advances to the next.");
      Put_Line ("  STEP/S is equivalent to CONTINUE in step mode.");
      Put_Line ("  RUN at the prompt disables step mode and runs to completion.");
      New_Line;
      Put_Line ("The inspection prompt ([debug:record N]>) accepts the same commands as");
      Put_Line ("BREAK: PRINT, RECORD, CONTINUE, STEP, RUN.  Record navigation at the");
      Put_Line ("prompt does not affect which record is processed when execution resumes.");
      New_Line;
      Put_Line ("See also: HELP BREAK for the BREAK / BREAK WHEN deferred statement.");
   end Help_DEBUGGER;

   procedure Help_HOLD is
   begin
      Put_Line ("Command: HOLD [variable(s)]");
      Put_Line ("Retains the listed permanent variables across records.");
      Put_Line ("Execution: Declarative -- takes effect at once.");
   end Help_HOLD;

   procedure Help_UNHOLD is
   begin
      Put_Line ("Command: UNHOLD [variable(s)]");
      Put_Line ("Cancels a previous HOLD. No args = unhold all.");
      Put_Line ("Execution: Declarative -- takes effect at once.");
   end Help_UNHOLD;

   procedure Help_KEEP is
   begin
      Put_Line ("Command: KEEP variable(s)");
      Put_Line ("Drops all permanent variables NOT listed after the next RUN.");
      Put_Line ("Execution: Declarative -- columns are removed at the end of the next RUN.");
   end Help_KEEP;

   procedure Help_DROP is
   begin
      Put_Line ("Command: DROP variable(s)");
      Put_Line ("Drops the listed permanent variables after the next RUN.");
      Put_Line ("Execution: Declarative -- columns are removed at the end of the next RUN.");
   end Help_DROP;

   procedure Help_RENAME is
   begin
      Put_Line ("Command: RENAME old=new [, old=new ...]");
      Put_Line ("Renames columns in the Data Table.");
      Put_Line ("Execution: Declarative -- takes effect at once.");
   end Help_RENAME;

   procedure Help_IF is
   begin
      Put_Line ("Command: IF condition THEN stmt [ELSEIF cond THEN stmt] [ELSE stmt]");
      Put_Line ("Conditional execution. Supports single-line and multi-line block forms.");
      Put_Line ("In a script file (run directly or via SUBMIT), ELSEIF/ELSE reaches");
      Put_Line ("across a following physical line automatically, since the whole file");
      Put_Line ("is one continuous token stream. In the interactive REPL, a single-line");
      Put_Line ("THEN-clause is submitted and executed as soon as it's typed, so a");
      Put_Line ("following ELSEIF/ELSE is instead parsed as a new, unrelated statement");
      Put_Line ("and rejected -- unless the THEN-clause's line ends with a trailing");
      Put_Line ("comma, a general REPL line-continuation marker that buffers it");
      Put_Line ("together with the next line first, restoring the same chaining a");
      Put_Line ("script file gets for free. Only the block form (THEN left bare,");
      Put_Line ("nothing else on that line) is REPL-friendly by construction -- it");
      Put_Line ("always waits for ELSEIF/ELSE/END IF, in every execution mode:");
      Put_Line ("Example:");
      Put_Line ("  IF AGE < 18 THEN");
      Put_Line ("    LET STATUS$ = ""MINOR""");
      Put_Line ("  ELSEIF AGE < 65 THEN");
      Put_Line ("    LET STATUS$ = ""ADULT""");
      Put_Line ("  ELSE");
      Put_Line ("    LET STATUS$ = ""SENIOR""");
      Put_Line ("  END IF");
      New_Line;
      Put_Line ("Also usable as a function: IF(condition, true_value, false_value)");
      Put_Line ("Returns true_value when condition is non-zero/non-empty, else false_value.");
      Put_Line ("Example: LET STATUS$ = IF(AGE < 18, ""MINOR"", ""ADULT"")");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_IF;

   procedure Help_SELECT is
   begin
      Put_Line ("-- Record filter form ----------------------------------------");
      Put_Line ("Command: SELECT expression  |  SELECT /ALL");
      Put_Line ("Activates a virtual record filter for subsequent RUNs.");
      Put_Line ("Only records for which <expression> is true are visible;");
      Put_Line ("RECNO, BOF, EOF, BOG, EOG, LAG, and NEXT all operate within");
      Put_Line ("the filtered (logical) view.  The filter is rebuilt automatically");
      Put_Line ("at the start of every RUN against the current table.");
      Put_Line ("SELECT /ALL cancels the active filter and restores all records.");
      Put_Line ("The filter persists until SELECT /ALL or NEW is executed.");
      Put_Line ("Example:");
      Put_Line ("  select score > 70   -- keep only high scorers");
      Put_Line ("  run");
      Put_Line ("  select /all         -- cancel filter");
      Put_Line ("Execution: Declarative -- filter is active for all subsequent RUNs.");
      New_Line;
      Put_Line ("-- Multi-way branch form --------------------------------------");
      Put_Line ("Command: SELECT [CASE] [expression]   (the CASE keyword is optional)");
      Put_Line ("  CASE value : statement");
      Put_Line ("  WHEN condition : statement");
      Put_Line ("  OTHERWISE : statement");
      Put_Line ("END SELECT");
      Put_Line ("Example:");
      Put_Line ("  SELECT GRADE$");
      Put_Line ("    CASE ""A"" : PRINT ""EXCELLENT""");
      Put_Line ("    CASE ""B"" : PRINT ""GOOD""");
      Put_Line ("    OTHERWISE : PRINT ""SEE ME""");
      Put_Line ("  END SELECT");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_SELECT;

   procedure Help_FOR is
   begin
      Put_Line ("Command: FOR var = start TO end [STEP s] ... NEXT");
      Put_Line ("Counter-controlled loop.");
      Put_Line ("Example:");
      Put_Line ("  FOR I = 1 TO 10 STEP 2");
      Put_Line ("    PRINT I");
      Put_Line ("  NEXT I");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_FOR;

   procedure Help_WHILE is
   begin
      Put_Line ("Command: WHILE condition ... WEND");
      Put_Line ("Condition-controlled loop; executes while condition is true.");
      Put_Line ("Example:");
      Put_Line ("  SET I = 1");
      Put_Line ("  WHILE I <= 10");
      Put_Line ("    PRINT I");
      Put_Line ("    SET I = I + 1");
      Put_Line ("  WEND");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
   end Help_WHILE;

   procedure Help_REPEAT is
   begin
      Put_Line ("Command (data step): REPEAT n  (creates n records; REPEAT 0 creates none)");
      Put_Line ("REPEAT n also cancels any queued deferred statements (LET, SET, etc.).");
      Put_Line ("Enter setup statements AFTER the REPEAT command, not before it.");
      Put_Line ("SORT, AGGREGATE, TRANSPOSE, and STATS are rejected between REPEAT n and");
      Put_Line ("its matching RUN -- the table being generated does not exist yet.");
      Put_Line ("Execution: Declarative -- the n-record mode is active for the next RUN.");
      Put_Line ("For the REPEAT/UNTIL post-test loop, see HELP DO -- issue #63 / ADR-054");
      Put_Line ("renamed it to DO/UNTIL to resolve the ambiguity with REPEAT n above.");
   end Help_REPEAT;

   procedure Help_DO is
   begin
      Put_Line ("Command (loop): DO ... UNTIL condition");
      Put_Line ("Post-test loop; always executes the body at least once.");
      Put_Line ("Example:");
      Put_Line ("  SET I = 1");
      Put_Line ("  DO");
      Put_Line ("    PRINT I");
      Put_Line ("    SET I = I + 1");
      Put_Line ("  UNTIL I > 10");
      Put_Line ("Execution: Deferred -- executed once per record inside the data step.");
      Put_Line ("(Renamed from REPEAT/UNTIL by issue #63 / ADR-054, to resolve the");
      Put_Line ("keyword overload with the REPEAT n data-step command; see HELP REPEAT.)");
   end Help_DO;

   procedure Help_OUTPUT is
   begin
      Put_Line ("Command: OUTPUT [""filename""] [/CHARSET=...] [/FMT=...]");
      Put_Line ("Redirects all console output to a file (written to file AND stdout).");
      Put_Line ("No arguments: Closes the current output file.");
      Put_Line ("Options:");
      Put_Line ("  /CHARSET=cs  Character set of the file: UTF-8, UTF-16 (LE, with BOM),");
      Put_Line ("               UTF-16BE, ASCII, or any name the system's iconv knows (iconv -l),");
      Put_Line ("               e.g. LATIN1, WINDOWS-1252. A character the set lacks is an error.");
      Put_Line ("  /FMT=eol     Line ending of the file: LF, CRLF, CR or AUTO.");
      Put_Line ("Both also set the matching OPTIONS (CHARSET, TXTFMT) defaults.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_OUTPUT;

   procedure Help_ECHO is
   begin
      Put_Line ("Command: ECHO ON | OFF");
      Put_Line ("Enables or disables writing console output to stdout.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_ECHO;

   procedure Help_DIGITS is
   begin
      Put_Line ("Command: DIGITS n");
      Put_Line ("Sets decimal places for floating-point output (default 5).");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_DIGITS;

   procedure Help_FPATH is
   begin
      Put_Line ("Command: FPATH [path] [/ USE | SAVE | SUBMIT | OUTPUT]");
      Put_Line ("Sets the default directory for the specified command(s).");
      Put_Line ("Execution: Declarative -- applies to all subsequent file commands.");
   end Help_FPATH;

   procedure Help_RSEED is
   begin
      Put_Line ("Command: RSEED n");
      Put_Line ("Seeds the random number generator with integer n.");
      Put_Line ("Execution: Declarative -- takes effect at once.");
   end Help_RSEED;

   procedure Help_HELP is
   begin
      Put_Line ("Command: HELP [topic | /ALL]");
      Put_Line ("Displays help. HELP /ALL prints the full reference.");
      Put_Line ("Execution: Immediate -- takes effect at once.");
   end Help_HELP;

   procedure Help_QUIT is
   begin
      Put_Line ("Command: QUIT | END");
      Put_Line ("Exits the interpreter.");
      Put_Line ("Execution: Immediate -- exits at once.");
      New_Line;
      Put_Line ("Ctrl-D on a line by itself also exits (on a Windows console, follow it with");
      Put_Line ("Enter). In an interactive session Ctrl-C does not exit: at the prompt it");
      Put_Line ("prints a hint; during a RUN it cancels the step (""Interrupted."") and keeps");
      Put_Line ("the data table. A second Ctrl-C before the first takes effect exits (130).");
   end Help_QUIT;

   procedure Help_OPTIONS is
   begin
      Put_Line ("Command: OPTIONS [key value]");
      Put_Line ("Sets a runtime option. Execution: Immediate -- takes effect at once.");
      Put_Line ("With no arguments, OPTIONS lists all current option values.");
      Put_Line ("");
      Put_Line ("  OPTIONS MAXINTAB n         : Max in-memory table cells (rows*cols; 0 = unlimited)");
      Put_Line ("  OPTIONS MAXTEMPMEM n       : Max temporary variables (0 = unlimited)");
      Put_Line ("  OPTIONS CSVDLM "",""|""\t""|"";""|""|""  : CSV field delimiter (default: comma)");
      Put_Line ("  OPTIONS HEADER YES|NO      : CSV files have a header row (default: YES)");
      Put_Line ("  OPTIONS SAVEOVERWRT YES|NO : Overwrite existing files on SAVE (default: YES)");
      Put_Line ("  OPTIONS TXTFMT AUTO|LF|CRLF|CR  : Line ending for CSV output (default: AUTO)");
      Put_Line ("  OPTIONS CHARSET name       : Output character set: AUTO, or any name iconv knows (iconv -l); USE auto-detects");
      Put_Line ("  OPTIONS IEEE_DIVIDE YES|NO : Float /0 -> +/-Inf instead of error (default: NO)");
      Put_Line ("                               0.0/0.0 always raises an error. Cleared by NEW.");
      Put_Line ("  OPTIONS SHELLTIMEOUT n     : SYSTEM/SHELL timeout in seconds (0 = unlimited). Cleared by NEW.");
      Put_Line ("  OPTIONS PROGRESS YES|NO    : Emit record-count progress on stderr for long USE/RUN/SORT runs (default: NO)");
      Put_Line ("  OPTIONS WARNRESERVED YES|NO: Warn when a loaded column matches a reserved keyword (default: YES)");
      Put_Line ("A value outside the ones listed (e.g. HEADER MAYBE) is an error.");
      Put_Line ("");
      Put_Line ("CLI flags (set at startup, not runtime):");
      Put_Line ("  --shell-timeout=N    : SYSTEM/SHELL timeout in seconds (0 = unlimited; default 300 in batch)");
      Put_Line ("  --noshell            : Disable SYSTEM/SHELL; also disables -p");
      Put_Line ("  --nosubmit           : Disable SUBMIT");
      Put_Line ("  --ignore-math-errors : Domain errors return MISSING");
      Put_Line ("  --progress           : Same as OPTIONS PROGRESS YES, enabled from startup");
      Put_Line ("  --clen <n>           : Set max character variable length (default 256)");
      Put_Line ("  -m <n>               : Set max in-memory table cells (rows*cols; 0 = unlimited)");
      Put_Line ("  -t <n>               : Set max temporary variables");
      Put_Line ("  -k                   : Continue execution after statement error");
      Put_Line ("  -p <pager>           : External pager for interactive output");
      Put_Line ("  -q                   : Quiet mode (suppress console output)");
      Put_Line ("  -o <file>            : Redirect console output to file");
      Put_Line ("  -u <file>            : Open <file> as the input dataset (like USE)");
      Put_Line ("  -s <file>            : Register <file> as the output dataset (like SAVE)");
      Put_Line ("  --infmt=<fmt>        : Input format csv|ods|odf|xlsx|ooxml|c5; explicit,");
      Put_Line ("                         so it beats the .names rule for .data/.test/.cases");
      Put_Line ("  --outfmt=<fmt>       : Output format csv|ods|odf|xlsx|ooxml (c5 is an error)");
   end Help_OPTIONS;

   procedure Help_EXECUTION is
   begin
      Put_Line ("Execution Tiers");
      Put_Line ("sdata commands fall into three execution tiers:");
      New_Line;
      Put_Line ("  Declarative -- configure state for the next RUN.");
      Put_Line ("    These commands take effect immediately but their primary");
      Put_Line ("    action occurs when RUN is executed. A Declarative statement");
      Put_Line ("    may appear inside a FOR/WHILE/DO-UNTIL loop, but doing so is");
      Put_Line ("    discouraged and prints a one-time warning: it still takes");
      Put_Line ("    effect only once, not per iteration.");
      Put_Line ("    Commands: ARRAY, SAVE, BY, SELECT (filter), SELECT /ALL,");
      Put_Line ("              REPEAT n, KEEP, DROP, DIM, FPATH, USE, RENAME,");
      Put_Line ("              HOLD, UNHOLD, RSEED");
      New_Line;
      Put_Line ("  Immediate -- execute at once, outside any data step.");
      Put_Line ("    Commands: RUN, SORT, NEW, NAMES, LIST, DISPLAY, UNSET,");
      Put_Line ("              SYSTEM, SUBMIT, ECHO, DIGITS, OUTPUT,");
      Put_Line ("              HELP, REMOVE n[-m], INSERT [n|$], QUIT, END");
      New_Line;
      Put_Line ("  Deferred -- queued between RUN markers; executed once per");
      Put_Line ("    record during the data step.");
      Put_Line ("    Commands: LET, SET, PRINT, IF, FOR, WHILE, DO/UNTIL,");
      Put_Line ("              SELECT/CASE, DELETE, WRITE, BREAK");
      New_Line;
      Put_Line ("Note: SELECT has two forms with different tiers:");
      Put_Line ("  SELECT <expr> / SELECT /ALL  -- Declarative (row filter)");
      Put_Line ("  SELECT CASE ... END SELECT   -- Deferred (multi-way branch)");
      New_Line;
      Put_Line ("The HELP entry for each command includes an ""Execution:"" line");
      Put_Line ("identifying which tier it belongs to.");
   end Help_EXECUTION;

   procedure Help_SYNTAX is
   begin
      Put_Line ("Statement Separation and Line Continuation");
      New_Line;
      Put_Line ("A statement ends at the end of its line, at a colon (:), or at the");
      Put_Line ("end of input. Several statements may share a line only if a colon");
      Put_Line ("separates them:");
      Put_Line ("  LET X = 1 : PRINT X");
      Put_Line ("Anything else after a complete statement on the same line is a syntax");
      Put_Line ("error, e.g. ""PRINT 1 RUN"" or ""LET X = 1 PRINT X"".");
      New_Line;
      Put_Line ("A comma that ENDS a line continues the statement onto the next line.");
      Put_Line ("Only spaces and at most one -- comment may follow it on that line:");
      Put_Line ("  KEEP ID,     -- the key");
      Put_Line ("       SCORE");
      Put_Line ("Comment-only lines after it are ignored. A BLANK line ends the");
      Put_Line ("statement, so a forgotten comma cannot swallow the next statement.");
      Put_Line ("The lines are simply joined: ""PRINT 1,"" then ""RUN"" is ""PRINT 1 RUN"",");
      Put_Line ("which is a syntax error -- and so is ""LET X = 1,"" then ""PRINT X"", even");
      Put_Line ("though the LET was complete. A comma in the middle of a line never");
      Put_Line ("separates statements. A comma before a blank line or the end of the");
      Put_Line ("input joins nothing and is harmless.");
      New_Line;
      Put_Line ("Where a comma is a separator -- function arguments, KEEP/DROP/RENAME/BY");
      Put_Line ("lists, USE dataset lists, PRINT/NOTE arguments, SELECT filter");
      Put_Line ("conditions -- it may appear anywhere in the line.");
      Put_Line ("Where the grammar has no comma -- the /option loops of USE, SAVE,");
      Put_Line ("TRANSPOSE, STATS, TABLES and DISPLAY, the TABLES request list, and the");
      Put_Line ("AGGREGATE outvar=fn(invar) list -- a comma may ONLY end a line; one in");
      Put_Line ("the middle of a line is a syntax error:");
      Put_Line ("  DISPLAY ID, /FIRST=2       -- error");
      Put_Line ("  DISPLAY ID,                -- fine: the comma ends the line");
      Put_Line ("          /FIRST=2");
      New_Line;
      Put_Line ("A character that is not part of any token (for example @ # ! ? ~ [ ])");
      Put_Line ("is a syntax error, never silently skipped: ""unexpected character");
      Put_Line ("""@"" at line N"". Only $ and % are name suffixes, so I# is an error.");
      New_Line;
      Put_Line ("In the interactive REPL a line ending in a comma prompts ""..> "" for");
      Put_Line ("the rest; a blank line at that prompt ends the statement.");
   end Help_SYNTAX;

   procedure Help_CONCEPTS is
   begin
      Put_Line ("Concepts: PDV, LET vs SET, and BY Groups");
      New_Line;
      Put_Line ("--- Program Data Vector (PDV) ---");
      Put_Line ("A data step processes the table one record at a time.  For each record");
      Put_Line ("sdata loads the source row into the PDV (Program Data Vector), executes");
      Put_Line ("all deferred statements (LET, SET, IF, PRINT, ...), then writes the");
      Put_Line ("result to the output table.");
      New_Line;
      Put_Line ("Each permanent variable (LET column) is reset to MISSING at the start of");
      Put_Line ("every record before the source row is loaded.  HOLD retains a value");
      Put_Line ("across records:");
      Put_Line ("  HOLD RUNNING_TOT   -- carry RUNNING_TOT forward from the previous record");
      New_Line;
      Put_Line ("--- LET vs SET ---");
      Put_Line ("Both assign values inside the data step, but their persistence differs:");
      New_Line;
      Put_Line ("  LET var = expr   Permanent column.  Written to the output table;");
      Put_Line ("                   visible after RUN in DISPLAY, NAMES, and SAVE.");
      Put_Line ("                   Reset to MISSING at the start of each record");
      Put_Line ("                   unless retained by HOLD.");
      New_Line;
      Put_Line ("  SET var = expr   Session variable.  NOT written to the output table.");
      Put_Line ("                   NOT reset between records or between RUN calls.");
      Put_Line ("                   Persists until UNSET, NEW, or the session ends.");
      Put_Line ("                   Use SET for counters and values that should not");
      Put_Line ("                   appear as output columns.");
      New_Line;
      Put_Line ("A common mistake: using LET for a counter that should not appear as an");
      Put_Line ("output column.  Use SET instead.");
      New_Line;
      Put_Line ("--- BY Groups ---");
      Put_Line ("BY variable(s) partitions records into groups whose members share the same");
      Put_Line ("values for the listed variables.  Records must already be in group order;");
      Put_Line ("use SORT first if needed.  Bare BY (no variables) cancels grouping.");
      New_Line;
      Put_Line ("  BOG()   1 at the first record of each group, 0 otherwise");
      Put_Line ("  EOG()   1 at the last record of each group, 0 otherwise");
      New_Line;
      Put_Line ("LAG and NEXT respect group boundaries: they return MISSING rather than");
      Put_Line ("reading into an adjacent group.");
      New_Line;
      Put_Line ("Example -- subtotal SALARY by DEPT:");
      Put_Line ("  SORT DEPT$");
      Put_Line ("  BY DEPT$");
      Put_Line ("  HOLD DEPT_TOT");
      Put_Line ("  IF BOG() THEN SET DEPT_TOT = 0");
      Put_Line ("  SET DEPT_TOT = DEPT_TOT + SALARY");
      Put_Line ("  IF EOG() THEN PRINT DEPT$, DEPT_TOT");
      Put_Line ("  RUN");
      New_Line;
      Put_Line ("See also: HELP LET  HELP SET  HELP BY  HELP HOLD  HELP EXECUTION");
      New_Line;
      Put_Line ("--- Names ---");
      Put_Line ("A name may start with a letter or an underscore (e.g. _TYPE_, _NAME_$) but not a digit.");
      New_Line;
      Put_Line ("--- Quoted Identifiers ---");
      Put_Line ("A column or variable whose name collides with a reserved keyword, or");
      Put_Line ("contains spaces or dots, can be referenced by enclosing it in backticks:");
      Put_Line ("  `AS`             -- column named AS (a reserved keyword)");
      Put_Line ("  `col with spaces`  -- column with embedded spaces");
      Put_Line ("The backtick form is accepted wherever a bare identifier is accepted");
      Put_Line ("(LET/SET, PRINT, KEEP/DROP, RENAME, BY, ARRAY/DIM, SORT, etc.).");
      Put_Line ("Empty backticks (``) and unterminated backticks are lexical errors.");
      Put_Line ("NAMES output and error messages show the bare name without backticks;");
      Put_Line ("the backtick form is an input notation only.");
      Put_Line ("Use OPTIONS WARNRESERVED NO to suppress the advisory warning that");
      Put_Line ("USE emits when a loaded column matches a reserved keyword.");
   end Help_CONCEPTS;

   -- ==========================================================================
   --  Math functions
   -- ==========================================================================

   procedure Help_ABS   is begin Put_Line ("Function: ABS(x)  ->  |x|"); end Help_ABS;
   procedure Help_SQRT  is begin Put_Line ("Function: SQRT(x) / SQR(x)  ->  square root of x (x >= 0)"); end Help_SQRT;
   procedure Help_SGN   is begin Put_Line ("Function: SGN(x)  ->  sign of x: -1, 0, or 1"); end Help_SGN;
   procedure Help_LOG   is begin Put_Line ("Function: LOG(x)  ->  natural logarithm (x > 0)"); end Help_LOG;
   procedure Help_LOG10 is begin Put_Line ("Function: LOG10(x)  ->  base-10 logarithm (x > 0)"); end Help_LOG10;
   procedure Help_EXP   is begin Put_Line ("Function: EXP(x)  ->  e raised to the power x"); end Help_EXP;
   procedure Help_ROUND is begin Put_Line ("Function: ROUND(x [, n])  ->  x rounded to n decimal places (default 0)"); end Help_ROUND;
   procedure Help_CEIL  is begin Put_Line ("Function: CEIL(x)  ->  smallest integer >= x"); end Help_CEIL;
   procedure Help_FLOOR is begin Put_Line ("Function: FLOOR(x)  ->  largest integer <= x"); end Help_FLOOR;
   procedure Help_INT   is begin Put_Line ("Function: INT(x)  ->  largest integer <= x (floor; rounds toward -infinity)"); end Help_INT;
   procedure Help_FIX   is begin Put_Line ("Function: FIX(x) / IP(x)  ->  integer part, truncated toward zero"); end Help_FIX;
   procedure Help_FP    is begin Put_Line ("Function: FP(x)  ->  fractional part: x - FIX(x)"); end Help_FP;
   procedure Help_LOG2  is begin Put_Line ("Function: LOG2(x)  ->  base-2 logarithm (x > 0)"); end Help_LOG2;
   procedure Help_LN    is begin Put_Line ("Function: LN(x) / LOGE(x)  ->  natural logarithm (aliases for LOG; x > 0)"); end Help_LN;
   procedure Help_CLG   is begin Put_Line ("Function: CLG(x) / LGT(x)  ->  common (base-10) logarithm (aliases for LOG10; x > 0)"); end Help_CLG;
   procedure Help_MOD   is begin Put_Line ("Function: MOD(x, y)  ->  x mod y (floor division remainder)"); end Help_MOD;

   -- ==========================================================================
   --  Trig functions (radians)
   -- ==========================================================================

   procedure Help_SIN   is begin Put_Line ("Function: SIN(x)  ->  sine of x (radians)"); end Help_SIN;
   procedure Help_COS   is begin Put_Line ("Function: COS(x)  ->  cosine of x (radians)"); end Help_COS;
   procedure Help_TAN   is begin Put_Line ("Function: TAN(x)  ->  tangent of x (radians)"); end Help_TAN;
   procedure Help_ATN   is begin Put_Line ("Function: ATN(x)  ->  arctangent of x (radians)"); end Help_ATN;
   procedure Help_ATAN2 is begin Put_Line ("Function: ATAN2(y, x)  ->  arctangent of y/x (radians)"); end Help_ATAN2;
   procedure Help_SINH   is begin Put_Line ("Function: SINH(x) / HSN(x)  ->  hyperbolic sine"); end Help_SINH;
   procedure Help_COSH   is begin Put_Line ("Function: COSH(x) / HCS(x)  ->  hyperbolic cosine"); end Help_COSH;
   procedure Help_TANH   is begin Put_Line ("Function: TANH(x) / HTN(x)  ->  hyperbolic tangent"); end Help_TANH;
   procedure Help_ARCSIN is begin Put_Line ("Function: ARCSIN(x)  ->  arcsine of x in radians (-1 <= x <= 1)"); end Help_ARCSIN;
   procedure Help_ARCCOS is begin Put_Line ("Function: ARCCOS(x)  ->  arccosine of x in radians (-1 <= x <= 1)"); end Help_ARCCOS;
   procedure Help_ARCTAN is begin Put_Line ("Function: ARCTAN(x) / ATN(x)  ->  arctangent of x in radians"); end Help_ARCTAN;
   procedure Help_COT    is begin Put_Line ("Function: COT(x)  ->  cotangent of x (radians); cos(x)/sin(x)"); end Help_COT;
   procedure Help_CSC    is begin Put_Line ("Function: CSC(x)  ->  cosecant of x (radians); 1/sin(x)"); end Help_CSC;
   procedure Help_SEC    is begin Put_Line ("Function: SEC(x)  ->  secant of x (radians); 1/cos(x)"); end Help_SEC;
   procedure Help_DEG    is begin Put_Line ("Function: DEG(x) / DEGREE(x)  ->  convert x from radians to degrees"); end Help_DEG;

   -- ==========================================================================
   --  Trig functions (degrees)
   -- ==========================================================================

   procedure Help_SIND   is begin Put_Line ("Function: SIND(x)    ->  sine of x (degrees)"); end Help_SIND;
   procedure Help_COSD   is begin Put_Line ("Function: COSD(x)    ->  cosine of x (degrees)"); end Help_COSD;
   procedure Help_TAND   is begin Put_Line ("Function: TAND(x)    ->  tangent of x (degrees)"); end Help_TAND;
   procedure Help_ATND   is begin Put_Line ("Function: ATND(x)    ->  arctangent of x (degrees)"); end Help_ATND;
   procedure Help_ATAN2D is begin Put_Line ("Function: ATAN2D(y,x) ->  arctangent of y/x (degrees)"); end Help_ATAN2D;

   -- ==========================================================================
   --  String functions
   -- ==========================================================================

   procedure Help_LEN    is begin Put_Line ("Function: LEN(s$)  ->  length of string s$ in characters (UTF-8)"); end Help_LEN;
   procedure Help_LEFTS  is begin Put_Line ("Function: LEFT$(s$, n)  ->  leftmost n characters"); end Help_LEFTS;
   procedure Help_RIGHTS is begin Put_Line ("Function: RIGHT$(s$, n)  ->  rightmost n characters"); end Help_RIGHTS;
   procedure Help_MIDS   is begin Put_Line ("Function: MID$(s$, start [, len])  ->  substring"); end Help_MIDS;
   procedure Help_SEGS   is begin Put_Line ("Function: SEG$(s$, start, len)  ->  substring (start 0=1; len > 0 required)"); end Help_SEGS;
   procedure Help_FRAC   is begin Put_Line ("Function: FRAC(x)  ->  fractional part of x (alias for FP)"); end Help_FRAC;
   procedure Help_TRIMS  is begin Put_Line ("Function: TRIM$(s$)  ->  strip leading and trailing spaces"); end Help_TRIMS;
   procedure Help_LTRIMS is begin Put_Line ("Function: LTRIM$(s$)  ->  strip leading spaces"); end Help_LTRIMS;
   procedure Help_RTRIMS is begin Put_Line ("Function: RTRIM$(s$)  ->  strip trailing spaces"); end Help_RTRIMS;
   procedure Help_UCASES is begin Put_Line ("Function: UCASE$(s$) / UPPER$(s$)  ->  convert to upper case"); end Help_UCASES;
   procedure Help_LCASES is begin Put_Line ("Function: LCASE$(s$) / LOWER$(s$)  ->  convert to lower case"); end Help_LCASES;
   procedure Help_POS    is begin Put_Line ("Function: POS(needle$, haystack$)  ->  1-based position, 0=not found"); end Help_POS;
   procedure Help_INSTR  is begin Put_Line ("Function: INSTR(haystack$, needle$)  ->  1-based position, 0=not found (BW BASIC argument order)"); end Help_INSTR;
   procedure Help_CHRS   is begin Put_Line ("Function: CHR$(n)  ->  character with ASCII code n"); end Help_CHRS;
   procedure Help_ASCII  is begin Put_Line ("Function: ASCII(s$) / ASC(s$)  ->  ASCII code of first character of s$"); end Help_ASCII;
   procedure Help_STRS   is begin Put_Line ("Function: STR$(x)  ->  numeric x formatted as string"); end Help_STRS;
   procedure Help_VAL    is begin Put_Line ("Function: VAL(s$)  ->  parse string s$ as a number"); end Help_VAL;
   procedure Help_NUMS   is begin Put_Line ("Function: NUM$(x)  ->  numeric x formatted as string (alias for STR$)"); end Help_NUMS;
   procedure Help_NUM    is begin Put_Line ("Function: NUM(x)  ->  convert string or integer x to float"); end Help_NUM;

   -- ==========================================================================
   --  Base conversion
   -- ==========================================================================

   procedure Help_HEXS is begin Put_Line ("Function: HEX$(n [, width])  ->  hexadecimal string for integer n, zero-padded to width digits"); end Help_HEXS;
   procedure Help_HEX  is begin Put_Line ("Function: HEX(s$)  ->  integer value of hexadecimal string s$"); end Help_HEX;
   procedure Help_OCTS is begin Put_Line ("Function: OCT$(n [, width])  ->  octal string for integer n, zero-padded to width digits"); end Help_OCTS;
   procedure Help_BINS is begin Put_Line ("Function: BIN$(n [, width])  ->  binary string for integer n, zero-padded to width digits"); end Help_BINS;

   -- ==========================================================================
   --  Record navigation
   -- ==========================================================================

   procedure Help_RECNO is
   begin
      Put_Line ("Function: RECNO()  ->  current logical record number (1-based)");
      Put_Line ("  When a SELECT filter is active, RECNO counts only visible records.");
   end Help_RECNO;

   procedure Help_BOF is
   begin
      Put_Line ("Function: BOF()  ->  1 if this is the first visible record, else 0");
      Put_Line ("  Respects any active SELECT filter (logical first record).");
   end Help_BOF;

   procedure Help_EOF is
   begin
      Put_Line ("Function: EOF()  ->  1 if this is the last visible record, else 0");
      Put_Line ("  Respects any active SELECT filter (logical last record).");
   end Help_EOF;

   procedure Help_BOG is
   begin
      Put_Line ("Function: BOG()  ->  1 at the start of a BY group, else 0");
      Put_Line ("  Operates in logical space; filtered-out records are invisible.");
   end Help_BOG;

   procedure Help_EOG is
   begin
      Put_Line ("Function: EOG()  ->  1 at the end of a BY group, else 0");
      Put_Line ("  Operates in logical space; filtered-out records are invisible.");
   end Help_EOG;

   procedure Help_LAG is
   begin
      Put_Line ("Function: LAG(""varname"" [, n]) / LAGC$(""varname"" [, n])");
      Put_Line ("Returns the value of the named variable n records back (default n=1).");
      Put_Line ("Returns missing at the start of the dataset or at a BY-group boundary.");
      Put_Line ("When a SELECT filter is active, only visible (logical) records are counted;");
      Put_Line ("filtered-out rows are completely invisible to LAG.");
      Put_Line ("The variable name may be given unquoted: LAG(X) is equivalent to LAG(""X"").");
      Put_Line ("LAG returns a numeric value; LAGC$ returns a string value.");
   end Help_LAG;

   procedure Help_NEXT is
   begin
      Put_Line ("Function: NEXT(""varname"" [, n]) / NEXTC$(""varname"" [, n])");
      Put_Line ("Returns the value of the named variable n records ahead (default n=1).");
      Put_Line ("Returns missing at the end of the dataset or at a BY-group boundary.");
      Put_Line ("When a SELECT filter is active, only visible (logical) records are counted;");
      Put_Line ("filtered-out rows are completely invisible to NEXT.");
      Put_Line ("The variable name may be given unquoted: NEXT(X) is equivalent to NEXT(""X"").");
      Put_Line ("NEXT returns a numeric value; NEXTC$ returns a string value.");
   end Help_NEXT;

   procedure Help_OBS is
   begin
      Put_Line ("Function: OBS(""varname"", row) / OBSC$(""varname"", row)");
      Put_Line ("Returns the value of the named variable from the specified physical row.");
      Put_Line ("row: 1-based row index in the Data Table, counting all rows regardless of");
      Put_Line ("any active SELECT filter (i.e. OBS ignores the logical/filtered view).");
      Put_Line ("Returns missing if row < 1 or row > total row count.");
      Put_Line ("The variable name may be given unquoted: OBS(X, 3) is equivalent to OBS(""X"", 3).");
      Put_Line ("OBS returns a numeric value; OBSC$ returns a string value.");
   end Help_OBS;

   -- ==========================================================================
   --  Array functions
   -- ==========================================================================

   procedure Help_LBOUND is
   begin
      Put_Line ("Function: LBOUND(arrayname)");
      Put_Line ("Returns the lower bound (first valid subscript) of the named array.");
      Put_Line ("Works for both virtual arrays (ARRAY) and real arrays (DIM).");
      Put_Line ("Returns missing if the array does not exist.");
      Put_Line ("The array name may be given unquoted: LBOUND(A) is equivalent to LBOUND(""A"").");
      Put_Line ("See also: UBOUND, HBOUND");
   end Help_LBOUND;

   procedure Help_UBOUND is
   begin
      Put_Line ("Function: UBOUND(arrayname) / HBOUND(arrayname)");
      Put_Line ("Returns the upper bound (last valid subscript) of the named array.");
      Put_Line ("HBOUND is the SAS-compatible spelling; UBOUND is retained for compatibility.");
      Put_Line ("Works for both virtual arrays (ARRAY) and real arrays (DIM).");
      Put_Line ("Returns missing if the array does not exist.");
      Put_Line ("The array name may be given unquoted: UBOUND(A) is equivalent to UBOUND(""A"").");
      Put_Line ("See also: LBOUND");
   end Help_UBOUND;

   -- ==========================================================================
   --  Special functions
   -- ==========================================================================

   procedure Help_MISSING is begin Put_Line ("Function: MISSING(x)  ->  1 if x is missing, else 0"); end Help_MISSING;

   procedure Help_INF is
   begin
      Put_Line ("Function: INF(x)  ->  1 if x is +Inf or -Inf, else 0");
      Put_Line ("  Returns 0 for finite numeric values, missing values, strings, and NaN.");
      Put_Line ("");
      Put_Line ("  To test for positive infinity:  INF(x) AND x > 0");
      Put_Line ("  To test for negative infinity:  INF(x) AND x < 0");
      Put_Line ("  NOT INF(x) serves the role of FINITE() for non-missing, non-NaN values.");
      Put_Line ("");
      Put_Line ("  Inf arises from arithmetic overflow (MAXNUM() * 2.0), from float");
      Put_Line ("  division by zero when OPTIONS IEEE_DIVIDE YES is set, or from the");
      Put_Line ("  .i / -.i typed literal. NaN is constructed with the .n typed");
      Put_Line ("  literal (either case: .I, .N); a .n value may be stored, printed");
      Put_Line ("  (as NaN), and compared (.n = .n is false, per IEEE 754), but using");
      Put_Line ("  it in an arithmetic operation still raises the same domain error");
      Put_Line ("  0/0 does.");
      Put_Line ("  See also: MISSING, OPTIONS IEEE_DIVIDE");
   end Help_INF;

   procedure Help_RAN is
   begin
      Put_Line ("Function: RAN() / RANDOM() / RND()  ->  uniform random number in [0, 1)");
      Put_Line ("  Use RSEED n before calling to get a reproducible sequence.");
   end Help_RAN;

   procedure Help_DATES is begin Put_Line ("Function: DATE$()  ->  current date as ""YYYY-MM-DD"""); end Help_DATES;
   procedure Help_TIMES is begin Put_Line ("Function: TIME$()  ->  current time as ""HH:MM:SS"""); end Help_TIMES;

   procedure Help_SHELL is
   begin
      Put_Line ("Function: SHELL(""command"")  ->  0 on success, 1 on failure");
      Put_Line ("  Disabled by --noshell flag.");
   end Help_SHELL;

   procedure Help_FALSE is begin Put_Line ("Function: FALSE  ->  0 (numeric false constant)"); end Help_FALSE;
   procedure Help_TRUE  is begin Put_Line ("Function: TRUE   ->  1 (numeric true constant)"); end Help_TRUE;

   procedure Help_ERR is
   begin
      Put_Line ("Function: ERR()  ->  last error code (0 = no error, 1 = error caught)");
      Put_Line ("  Set when an error is caught by -k (--continue-on-error).");
      Put_Line ("  Not set by --ignore-math-errors domain warnings.");
      Put_Line ("  Reset to 0 by the NEW command.");
   end Help_ERR;

   procedure Help_ERL is
   begin
      Put_Line ("Function: ERL()  ->  record number where the last caught error occurred");
      Put_Line ("  Returns 0 if no error has been caught in the current session.");
      Put_Line ("  Set alongside ERR() when -k catches a runtime error.");
      Put_Line ("  Reset to 0 by the NEW command.");
   end Help_ERL;

   -- ==========================================================================
   --  Aggregate functions
   -- ==========================================================================

   procedure Help_SUM is
   begin
      Put_Line ("Function: SUM(v1 [, v2, ...])");
      Put_Line ("Returns the sum of non-missing values across the arguments.");
      Put_Line ("Missing values are skipped; SUM of all-missing arguments returns 0.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_SUM;

   procedure Help_MEAN is
   begin
      Put_Line ("Function: MEAN(v1 [, v2, ...])");
      Put_Line ("Returns the arithmetic mean of non-missing values across the arguments.");
      Put_Line ("Missing values are excluded; the divisor is the non-missing count.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_MEAN;

   procedure Help_STD is
   begin
      Put_Line ("Function: STD(v1 [, v2, ...])");
      Put_Line ("Returns the sample standard deviation (n-1 denominator) of non-missing values.");
      Put_Line ("Returns missing when fewer than 2 non-missing values are supplied.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_STD;

   procedure Help_VAR is
   begin
      Put_Line ("Function: VAR(v1 [, v2, ...])");
      Put_Line ("Returns the sample variance (n-1 denominator) of non-missing values.");
      Put_Line ("Returns missing when fewer than 2 non-missing values are supplied.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_VAR;

   procedure Help_MIN is
   begin
      Put_Line ("Function: MIN(v1 [, v2, ...])");
      Put_Line ("Returns the smallest non-missing value across the arguments.");
      Put_Line ("Returns missing if all arguments are missing.");
   end Help_MIN;

   procedure Help_MAX is
   begin
      Put_Line ("Function: MAX(v1 [, v2, ...])");
      Put_Line ("Returns the largest non-missing value across the arguments.");
      Put_Line ("Returns missing if all arguments are missing.");
   end Help_MAX;

   procedure Help_MEDIAN is
   begin
      Put_Line ("Function: MEDIAN(v1 [, v2, ...])");
      Put_Line ("Returns the median of non-missing values across the arguments.");
      Put_Line ("Values are sorted internally; missing values are excluded.");
      Put_Line ("Returns missing if all arguments are missing.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_MEDIAN;

   procedure Help_GMEAN is
   begin
      Put_Line ("Function: GMEAN(v1 [, v2, ...])");
      Put_Line ("Returns the geometric mean of non-missing values across the arguments.");
      Put_Line ("Returns missing if any argument is <= 0 or all arguments are missing.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_GMEAN;

   procedure Help_HMEAN is
   begin
      Put_Line ("Function: HMEAN(v1 [, v2, ...])");
      Put_Line ("Returns the harmonic mean of non-missing values across the arguments.");
      Put_Line ("Returns missing if any argument is zero or all arguments are missing.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_HMEAN;

   procedure Help_N is
   begin
      Put_Line ("Function: N(v1 [, v2, ...])");
      Put_Line ("Returns the count of non-missing values across the supplied arguments.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_N;

   procedure Help_NMISS is
   begin
      Put_Line ("Function: NMISS(v1 [, v2, ...])");
      Put_Line ("Returns the count of missing values across the supplied arguments.");
      Put_Line ("Arguments may be individual values or array names (expanded automatically).");
   end Help_NMISS;

   procedure Help_NDISTINCT is
   begin
      Put_Line ("Function: NDISTINCT(v1 [, v2, ...])");
      Put_Line ("Returns the number of distinct non-missing values across the arguments.");
      Put_Line ("Missing values and empty strings are not counted; 1 and 1.0 are the same");
      Put_Line ("value; strings compare case-sensitively. Also an AGGREGATE function and a");
      Put_Line ("STATS statistic (/STATS=NDISTINCT), and allowed for character variables.");
   end Help_NDISTINCT;

   -- ==========================================================================
   --  Statistical distributions
   -- ==========================================================================

   procedure Help_DISTRIBUTIONS is
   begin
      Put_Line ("Statistical distribution functions follow a uniform naming convention.");
      New_Line;
      Put_Line ("Function suffix meanings:");
      Put_Line ("  DF   Probability density function (PDF) or probability mass (PMF)");
      Put_Line ("  CF   Cumulative distribution function: P(X <= x)");
      Put_Line ("  IF   Inverse CDF (quantile): value x such that P(X <= x) = p  (0 < p < 1)");
      Put_Line ("  RN   Generate a random variate from the distribution");
      New_Line;
      Put_Line ("Common argument names:");
      Put_Line ("  x      Continuous variate value");
      Put_Line ("  k      Discrete variate value (non-negative integer)");
      Put_Line ("  p      Probability for inverse CDF  (0 < p < 1)");
      New_Line;
      Put_Line ("Distribution prefixes:");
      Put_Line ("  Z  Standard Normal (fixed mu=0, sigma=1)");
      Put_Line ("  N  Binomial  (n trials, prob success probability)");
      Put_Line ("  U  Uniform on [lo, hi]");
      Put_Line ("  E  Exponential with rate parameter");
      Put_Line ("  B  Beta  (shape parameters a, b)");
      Put_Line ("  P  Poisson  (mean lambda)");
      Put_Line ("  G  Gamma  (shape, rate)");
      Put_Line ("  X  Chi-square  (df degrees of freedom)");
      Put_Line ("  T  Student's t  (df degrees of freedom)");
      Put_Line ("  F  F distribution  (df1, df2 degrees of freedom)");
      Put_Line ("  M  Binomial  (n trials, prob success probability)");
      Put_Line ("  W  Weibull  (scale, shape)");
      Put_Line ("  L  Laplace / double-exponential  (loc, scale)");
      New_Line;
      Put_Line ("Use HELP <prefix>DF for full details on each family.");
   end Help_DISTRIBUTIONS;

   procedure Help_ZDF is
   begin
      Put_Line ("Normal distribution (mu and sigma are optional; default mu=0, sigma=1):");
      Put_Line ("  ZDF(x [, mu, sigma])   probability density at x");
      Put_Line ("  ZCF(x [, mu, sigma])   cumulative probability P(X <= x)");
      Put_Line ("  ZIF(p [, mu, sigma])   quantile: x such that P(X <= x) = p  (0 < p < 1)");
      Put_Line ("  ZRN([mu, sigma])       random variate");
   end Help_ZDF;

   procedure Help_NDF is
   begin
      Put_Line ("Binomial distribution (discrete):");
      Put_Line ("  NDF(k, n, prob)   probability mass P(X = k)  (k = 0, 1, ..., n)");
      Put_Line ("  NCF(k, n, prob)   cumulative probability P(X <= k)");
      Put_Line ("  NIF(p, n, prob)   quantile  (0 < p < 1)");
      Put_Line ("  NRN(n, prob)      random variate");
      Put_Line ("  n: number of trials (positive integer)");
      Put_Line ("  prob: success probability per trial (0 <= prob <= 1)");
      Put_Line ("See also: MDF/MCF/MIF/MRN (identical functions, alternative prefix).");
   end Help_NDF;

   procedure Help_UDF is
   begin
      Put_Line ("Uniform distribution on [lo, hi]:");
      Put_Line ("  UDF(x, lo, hi)   probability density (1/(hi-lo) for lo <= x <= hi)");
      Put_Line ("  UCF(x, lo, hi)   cumulative probability P(X <= x)");
      Put_Line ("  UIF(p, lo, hi)   quantile  (0 < p < 1)");
      Put_Line ("  URN(lo, hi)      random variate on [lo, hi]");
      Put_Line ("  URN()            random variate on [0, 1] (default bounds)");
      Put_Line ("  lo, hi: interval bounds (lo < hi)");
   end Help_UDF;

   procedure Help_EDF is
   begin
      Put_Line ("Exponential distribution:");
      Put_Line ("  EDF(x, rate)   probability density (rate*exp(-rate*x), x >= 0)");
      Put_Line ("  ECF(x, rate)   cumulative probability P(X <= x)");
      Put_Line ("  EIF(p, rate)   quantile  (0 < p < 1)");
      Put_Line ("  ERN(rate)      random variate");
      Put_Line ("  rate: rate parameter lambda (rate > 0); mean = 1/rate");
   end Help_EDF;

   procedure Help_BDF is
   begin
      Put_Line ("Beta distribution on [0, 1]:");
      Put_Line ("  BDF(x, a, b)   probability density");
      Put_Line ("  BCF(x, a, b)   cumulative probability P(X <= x)");
      Put_Line ("  BIF(p, a, b)   quantile  (0 < p < 1)");
      Put_Line ("  BRN(a, b)      random variate");
      Put_Line ("  a, b: shape parameters (both > 0)");
   end Help_BDF;

   procedure Help_PDF is
   begin
      Put_Line ("Poisson distribution (discrete):");
      Put_Line ("  PDF(k, lambda)   probability mass P(X = k)  (k non-negative integer)");
      Put_Line ("  PCF(k, lambda)   cumulative probability P(X <= k)");
      Put_Line ("  PIF(p, lambda)   quantile  (0 < p < 1)");
      Put_Line ("  PRN(lambda)      random variate");
      Put_Line ("  lambda: mean arrival rate (lambda > 0)");
   end Help_PDF;

   procedure Help_GDF is
   begin
      Put_Line ("Gamma distribution:");
      Put_Line ("  GDF(x, shape, rate)   probability density (x >= 0)");
      Put_Line ("  GCF(x, shape, rate)   cumulative probability P(X <= x)");
      Put_Line ("  GIF(p, shape, rate)   quantile  (0 < p < 1)");
      Put_Line ("  GRN(shape, rate)      random variate");
      Put_Line ("  shape: shape parameter k (> 0); rate: rate parameter (> 0)");
      Put_Line ("  mean = shape/rate;  variance = shape/rate^2");
   end Help_GDF;

   procedure Help_XDF is
   begin
      Put_Line ("Chi-square distribution:");
      Put_Line ("  XDF(x, df)   probability density (x >= 0)");
      Put_Line ("  XCF(x, df)   cumulative probability P(X <= x)");
      Put_Line ("  XIF(p, df)   quantile  (0 < p < 1)");
      Put_Line ("  XRN(df)      random variate");
      Put_Line ("  df: degrees of freedom (positive integer)");
      Put_Line ("  mean = df;  variance = 2*df");
   end Help_XDF;

   procedure Help_TDF is
   begin
      Put_Line ("Student's t distribution:");
      Put_Line ("  TDF(x, df)   probability density");
      Put_Line ("  TCF(x, df)   cumulative probability P(T <= x)");
      Put_Line ("  TIF(p, df)   quantile  (0 < p < 1)");
      Put_Line ("  TRN(df)      random variate");
      Put_Line ("  df: degrees of freedom (df > 0; need not be an integer)");
   end Help_TDF;

   procedure Help_FDF is
   begin
      Put_Line ("F distribution:");
      Put_Line ("  FDF(x, df1, df2)   probability density (x >= 0)");
      Put_Line ("  FCF(x, df1, df2)   cumulative probability P(F <= x)");
      Put_Line ("  FIF(p, df1, df2)   quantile  (0 < p < 1)");
      Put_Line ("  FRN(df1, df2)      random variate");
      Put_Line ("  df1: numerator degrees of freedom; df2: denominator degrees of freedom");
      Put_Line ("  (both > 0; need not be integers)");
   end Help_FDF;

   procedure Help_MDF is
   begin
      Put_Line ("Binomial distribution (discrete):");
      Put_Line ("  MDF(k, n, prob)   probability mass P(X = k)  (k = 0, 1, ..., n)");
      Put_Line ("  MCF(k, n, prob)   cumulative probability P(X <= k)");
      Put_Line ("  MIF(p, n, prob)   quantile  (0 < p < 1)");
      Put_Line ("  MRN(n, prob)      random variate");
      Put_Line ("  n: number of trials (positive integer)");
      Put_Line ("  prob: success probability per trial (0 <= prob <= 1)");
      Put_Line ("See also: NDF/NCF/NIF/NRN (identical functions, alternative prefix).");
   end Help_MDF;

   procedure Help_WDF is
   begin
      Put_Line ("Weibull distribution:");
      Put_Line ("  WDF(x, scale, shape)   probability density (x >= 0)");
      Put_Line ("  WCF(x, scale, shape)   cumulative probability P(X <= x)");
      Put_Line ("  WIF(p, scale, shape)   quantile  (0 < p < 1)");
      Put_Line ("  WRN(scale, shape)      random variate");
      Put_Line ("  scale: scale parameter lambda (> 0); shape: shape parameter k (> 0)");
      Put_Line ("  Exponential is the special case shape = 1.");
   end Help_WDF;

   procedure Help_LDF is
   begin
      Put_Line ("Logistic distribution (standard, location=0, scale=1):");
      Put_Line ("  LDF(x)   probability density at x");
      Put_Line ("  LCF(x)   cumulative probability P(X <= x)");
      Put_Line ("  LIF(p)   quantile / inverse CDF  (0 < p < 1)");
      Put_Line ("  LRN      random variate");
   end Help_LDF;

   -- ==========================================================================
   --  Dispatch table
   -- ==========================================================================

   --  Each entry maps one lookup key to a handler procedure.
   --  Aliases (e.g. QUIT/END, LAG/LAGC$) share the same handler.
   --  In_Cmd / In_Func control which section the topic appears in for HELP /ALL.

   type Help_Proc is access procedure;

   type Help_Entry is record
      Key     : access constant String;
      Handler : Help_Proc;
      In_Cmd  : Boolean;   --  include in COMMAND REFERENCE section of /ALL
      In_Func : Boolean;   --  include in FUNCTION REFERENCE section of /ALL
   end record;

   --  Key constants (aliased so 'Access can be taken)
   K_USE          : aliased constant String := "USE";
   K_SAVE         : aliased constant String := "SAVE";
   K_WRITE        : aliased constant String := "WRITE";
   K_SUBMIT       : aliased constant String := "SUBMIT";
   K_SYSTEM       : aliased constant String := "SYSTEM";
   K_PRINT        : aliased constant String := "PRINT";
   K_NOTE         : aliased constant String := "NOTE";
   K_RUN          : aliased constant String := "RUN";
   K_LET          : aliased constant String := "LET";
   K_SET          : aliased constant String := "SET";
   K_UNSET        : aliased constant String := "UNSET";
   K_ARRAY        : aliased constant String := "ARRAY";
   K_DIM          : aliased constant String := "DIM";
   K_BY           : aliased constant String := "BY";
   K_SORT         : aliased constant String := "SORT";
   K_AGGREGATE    : aliased constant String := "AGGREGATE";
   K_TRANSPOSE    : aliased constant String := "TRANSPOSE";
   K_STATS        : aliased constant String := "STATS";
   K_TABLES       : aliased constant String := "TABLES";
   K_NEW          : aliased constant String := "NEW";
   K_LIST         : aliased constant String := "LIST";
   K_DISPLAY      : aliased constant String := "DISPLAY";
   K_NAMES        : aliased constant String := "NAMES";
   K_DELETE       : aliased constant String := "DELETE";
   K_REMOVE       : aliased constant String := "REMOVE";
   K_INSERT       : aliased constant String := "INSERT";
   K_HOLD         : aliased constant String := "HOLD";
   K_UNHOLD       : aliased constant String := "UNHOLD";
   K_KEEP         : aliased constant String := "KEEP";
   K_DROP         : aliased constant String := "DROP";
   K_RENAME       : aliased constant String := "RENAME";
   K_IF           : aliased constant String := "IF";
   K_ELSEIF       : aliased constant String := "ELSEIF";
   K_SELECT       : aliased constant String := "SELECT";
   K_FOR          : aliased constant String := "FOR";
   K_WHILE        : aliased constant String := "WHILE";
   K_REPEAT       : aliased constant String := "REPEAT";
   K_DO           : aliased constant String := "DO";
   K_OUTPUT       : aliased constant String := "OUTPUT";
   K_ECHO         : aliased constant String := "ECHO";
   K_DIGITS       : aliased constant String := "DIGITS";
   K_FPATH        : aliased constant String := "FPATH";
   K_RSEED        : aliased constant String := "RSEED";
   K_HELP         : aliased constant String := "HELP";
   K_QUIT         : aliased constant String := "QUIT";
   K_END          : aliased constant String := "END";
   K_OPTIONS      : aliased constant String := "OPTIONS";
   K_EXECUTION    : aliased constant String := "EXECUTION";
   K_CONCEPTS     : aliased constant String := "CONCEPTS";
   K_SYNTAX       : aliased constant String := "SYNTAX";
   K_BREAK        : aliased constant String := "BREAK";
   K_DEBUGGER     : aliased constant String := "DEBUGGER";
   K_DEBUG        : aliased constant String := "DEBUG";
   K_ABS          : aliased constant String := "ABS";
   K_SQRT         : aliased constant String := "SQRT";
   K_LOG          : aliased constant String := "LOG";
   K_LOG10        : aliased constant String := "LOG10";
   K_EXP          : aliased constant String := "EXP";
   K_ROUND        : aliased constant String := "ROUND";
   K_CEIL         : aliased constant String := "CEIL";
   K_FLOOR        : aliased constant String := "FLOOR";
   K_INT          : aliased constant String := "INT";
   K_FIX          : aliased constant String := "FIX";
   K_IP           : aliased constant String := "IP";
   K_FP           : aliased constant String := "FP";
   K_LN           : aliased constant String := "LN";
   K_LOGE         : aliased constant String := "LOGE";
   K_LOG2         : aliased constant String := "LOG2";
   K_CLG          : aliased constant String := "CLG";
   K_LGT          : aliased constant String := "LGT";
   K_MOD          : aliased constant String := "MOD";
   K_SQR          : aliased constant String := "SQR";
   K_SGN          : aliased constant String := "SGN";
   K_SIN          : aliased constant String := "SIN";
   K_COS          : aliased constant String := "COS";
   K_TAN          : aliased constant String := "TAN";
   K_ATN          : aliased constant String := "ATN";
   K_ATAN2        : aliased constant String := "ATAN2";
   K_ARCSIN       : aliased constant String := "ARCSIN";
   K_ARCCOS       : aliased constant String := "ARCCOS";
   K_ARCTAN       : aliased constant String := "ARCTAN";
   K_COT          : aliased constant String := "COT";
   K_CSC          : aliased constant String := "CSC";
   K_SEC          : aliased constant String := "SEC";
   K_SINH         : aliased constant String := "SINH";
   K_HSN          : aliased constant String := "HSN";
   K_COSH         : aliased constant String := "COSH";
   K_HCS          : aliased constant String := "HCS";
   K_TANH         : aliased constant String := "TANH";
   K_HTN          : aliased constant String := "HTN";
   K_DEG          : aliased constant String := "DEG";
   K_DEGREE       : aliased constant String := "DEGREE";
   K_SIND         : aliased constant String := "SIND";
   K_COSD         : aliased constant String := "COSD";
   K_TAND         : aliased constant String := "TAND";
   K_ATND         : aliased constant String := "ATND";
   K_ATAN2D       : aliased constant String := "ATAN2D";
   K_LEN          : aliased constant String := "LEN";
   K_LEFTS        : aliased constant String := "LEFT$";
   K_RIGHTS       : aliased constant String := "RIGHT$";
   K_MIDS         : aliased constant String := "MID$";
   K_SEGS         : aliased constant String := "SEG$";
   K_FRAC         : aliased constant String := "FRAC";
   K_TRIMS        : aliased constant String := "TRIM$";
   K_LTRIMS       : aliased constant String := "LTRIM$";
   K_RTRIMS       : aliased constant String := "RTRIM$";
   K_UCASES       : aliased constant String := "UCASE$";
   K_UPPERS       : aliased constant String := "UPPER$";
   K_LCASES       : aliased constant String := "LCASE$";
   K_LOWERS       : aliased constant String := "LOWER$";
   K_POS          : aliased constant String := "POS";
   K_INSTR        : aliased constant String := "INSTR";
   K_CHRS         : aliased constant String := "CHR$";
   K_ASCII        : aliased constant String := "ASCII";
   K_ASC          : aliased constant String := "ASC";
   K_STRS         : aliased constant String := "STR$";
   K_VAL          : aliased constant String := "VAL";
   K_NUMS         : aliased constant String := "NUM$";
   K_NUM          : aliased constant String := "NUM";
   K_HEXS         : aliased constant String := "HEX$";
   K_HEX          : aliased constant String := "HEX";
   K_OCTS         : aliased constant String := "OCT$";
   K_BINS         : aliased constant String := "BIN$";
   K_RECNO        : aliased constant String := "RECNO";
   K_BOF          : aliased constant String := "BOF";
   K_EOF          : aliased constant String := "EOF";
   K_BOG          : aliased constant String := "BOG";
   K_EOG          : aliased constant String := "EOG";
   K_LAG          : aliased constant String := "LAG";
   K_LAGCS        : aliased constant String := "LAGC$";
   K_NEXT         : aliased constant String := "NEXT";
   K_NEXTCS       : aliased constant String := "NEXTC$";
   K_OBS          : aliased constant String := "OBS";
   K_OBSCS        : aliased constant String := "OBSC$";
   K_MISSING      : aliased constant String := "MISSING";
   K_INF          : aliased constant String := "INF";
   K_RAN          : aliased constant String := "RAN";
   K_RANDOM       : aliased constant String := "RANDOM";
   K_RND          : aliased constant String := "RND";
   K_DATES        : aliased constant String := "DATE$";
   K_TIMES        : aliased constant String := "TIME$";
   K_SHELL        : aliased constant String := "SHELL";
   K_FALSE        : aliased constant String := "FALSE";
   K_TRUE         : aliased constant String := "TRUE";
   K_ERR          : aliased constant String := "ERR";
   K_ERL          : aliased constant String := "ERL";
   K_SUM          : aliased constant String := "SUM";
   K_MEAN         : aliased constant String := "MEAN";
   K_GMEAN        : aliased constant String := "GMEAN";
   K_HMEAN        : aliased constant String := "HMEAN";
   K_STD          : aliased constant String := "STD";
   K_VAR          : aliased constant String := "VAR";
   K_MIN          : aliased constant String := "MIN";
   K_MAX          : aliased constant String := "MAX";
   K_MEDIAN       : aliased constant String := "MEDIAN";
   K_N            : aliased constant String := "N";
   K_NMISS        : aliased constant String := "NMISS";
   K_NDISTINCT    : aliased constant String := "NDISTINCT";
   K_DISTRIBUTIONS : aliased constant String := "DISTRIBUTIONS";
   K_DIST         : aliased constant String := "DIST";
   K_ZDF          : aliased constant String := "ZDF";
   K_ZCF          : aliased constant String := "ZCF";
   K_ZIF          : aliased constant String := "ZIF";
   K_ZRN          : aliased constant String := "ZRN";
   K_NDF          : aliased constant String := "NDF";
   K_NCF          : aliased constant String := "NCF";
   K_NIF          : aliased constant String := "NIF";
   K_NRN          : aliased constant String := "NRN";
   K_UDF          : aliased constant String := "UDF";
   K_UCF          : aliased constant String := "UCF";
   K_UIF          : aliased constant String := "UIF";
   K_URN          : aliased constant String := "URN";
   K_EDF          : aliased constant String := "EDF";
   K_ECF          : aliased constant String := "ECF";
   K_EIF          : aliased constant String := "EIF";
   K_ERN          : aliased constant String := "ERN";
   K_BDF          : aliased constant String := "BDF";
   K_BCF          : aliased constant String := "BCF";
   K_BIF          : aliased constant String := "BIF";
   K_PDF          : aliased constant String := "PDF";
   K_PCF          : aliased constant String := "PCF";
   K_PIF          : aliased constant String := "PIF";
   K_PRN          : aliased constant String := "PRN";
   K_GDF          : aliased constant String := "GDF";
   K_GCF          : aliased constant String := "GCF";
   K_GIF          : aliased constant String := "GIF";
   K_GRN          : aliased constant String := "GRN";
   K_XDF          : aliased constant String := "XDF";
   K_XCF          : aliased constant String := "XCF";
   K_XIF          : aliased constant String := "XIF";
   K_XRN          : aliased constant String := "XRN";
   K_TDF          : aliased constant String := "TDF";
   K_TCF          : aliased constant String := "TCF";
   K_TIF          : aliased constant String := "TIF";
   K_TRN          : aliased constant String := "TRN";
   K_FDF          : aliased constant String := "FDF";
   K_FCF          : aliased constant String := "FCF";
   K_FIF          : aliased constant String := "FIF";
   K_FRN          : aliased constant String := "FRN";
   K_MDF          : aliased constant String := "MDF";
   K_MCF          : aliased constant String := "MCF";
   K_MIF          : aliased constant String := "MIF";
   K_WDF          : aliased constant String := "WDF";
   K_WCF          : aliased constant String := "WCF";
   K_WIF          : aliased constant String := "WIF";
   K_WRN          : aliased constant String := "WRN";
   K_LDF          : aliased constant String := "LDF";
   K_LCF          : aliased constant String := "LCF";
   K_LIF          : aliased constant String := "LIF";
   K_LRN          : aliased constant String := "LRN";
   K_LBOUND  : aliased constant String := "LBOUND";
   K_UBOUND  : aliased constant String := "UBOUND";
   K_HBOUND  : aliased constant String := "HBOUND";

   --  C = appears in COMMAND REFERENCE for /ALL
   --  F = appears in FUNCTION REFERENCE for /ALL
   --  Aliases have In_Cmd/In_Func = False to avoid duplicate output in /ALL.
   C : constant Boolean := True;
   F : constant Boolean := True;
   N : constant Boolean := False;

   Help_Table : constant array (Positive range <>) of Help_Entry := (
      --  Commands
      (K_USE'Access,      Help_USE'Access,      C, N),
      (K_SAVE'Access,     Help_SAVE'Access,     C, N),
      (K_WRITE'Access,    Help_WRITE'Access,    C, N),
      (K_SUBMIT'Access,   Help_SUBMIT'Access,   C, N),
      (K_SYSTEM'Access,   Help_SYSTEM'Access,   C, N),
      (K_PRINT'Access,    Help_PRINT'Access,    C, N),
      (K_NOTE'Access,     Help_NOTE'Access,     C, N),
      (K_RUN'Access,      Help_RUN'Access,      C, N),
      (K_LET'Access,      Help_LET'Access,      C, N),
      (K_SET'Access,      Help_SET'Access,      C, N),
      (K_UNSET'Access,    Help_UNSET'Access,    C, N),
      (K_ARRAY'Access,    Help_ARRAY'Access,    C, N),
      (K_DIM'Access,      Help_DIM'Access,      C, N),
      (K_BY'Access,       Help_BY'Access,       C, N),
      (K_SORT'Access,     Help_SORT'Access,     C, N),
      (K_AGGREGATE'Access,  Help_AGGREGATE'Access,  C, N),
      (K_TRANSPOSE'Access,  Help_TRANSPOSE'Access,  C, N),
      (K_STATS'Access,      Help_STATS'Access,      C, N),
      (K_TABLES'Access,     Help_TABLES'Access,     C, N),
      (K_NEW'Access,      Help_NEW'Access,      C, N),
      (K_LIST'Access,     Help_LIST'Access,     C, N),
      (K_DISPLAY'Access,  Help_DISPLAY'Access,  C, N),
      (K_NAMES'Access,    Help_NAMES'Access,    C, N),
      (K_DELETE'Access,   Help_DELETE'Access,   C, N),
      (K_REMOVE'Access,   Help_REMOVE'Access,   C, N),
      (K_INSERT'Access,   Help_INSERT'Access,   C, N),
      (K_BREAK'Access,    Help_BREAK'Access,    C, N),
      (K_HOLD'Access,     Help_HOLD'Access,     C, N),
      (K_UNHOLD'Access,   Help_UNHOLD'Access,   C, N),
      (K_KEEP'Access,     Help_KEEP'Access,     C, N),
      (K_DROP'Access,     Help_DROP'Access,     C, N),
      (K_RENAME'Access,   Help_RENAME'Access,   C, N),
      (K_IF'Access,       Help_IF'Access,       C, N),
      (K_ELSEIF'Access,   Help_IF'Access,       N, N),   --  alias
      (K_SELECT'Access,   Help_SELECT'Access,   C, N),
      (K_FOR'Access,      Help_FOR'Access,      C, N),
      (K_WHILE'Access,    Help_WHILE'Access,    C, N),
      (K_REPEAT'Access,   Help_REPEAT'Access,   C, N),
      (K_DO'Access,       Help_DO'Access,       C, N),
      (K_OUTPUT'Access,   Help_OUTPUT'Access,   C, N),
      (K_ECHO'Access,     Help_ECHO'Access,     C, N),
      (K_DIGITS'Access,   Help_DIGITS'Access,   C, N),
      (K_FPATH'Access,    Help_FPATH'Access,    C, N),
      (K_RSEED'Access,    Help_RSEED'Access,    C, N),
      (K_HELP'Access,     Help_HELP'Access,     C, N),
      (K_QUIT'Access,     Help_QUIT'Access,     C, N),
      (K_END'Access,      Help_QUIT'Access,     N, N),   --  alias
      (K_OPTIONS'Access,  Help_OPTIONS'Access,  C, N),
      (K_EXECUTION'Access, Help_EXECUTION'Access, C, N),
      (K_CONCEPTS'Access,  Help_CONCEPTS'Access,  C, N),
      (K_SYNTAX'Access,    Help_SYNTAX'Access,    C, N),
      (K_DEBUGGER'Access, Help_DEBUGGER'Access,  C, N),
      (K_DEBUG'Access,    Help_DEBUGGER'Access,  N, N),   --  alias
      --  Math functions
      (K_ABS'Access,      Help_ABS'Access,      N, F),
      (K_SQRT'Access,     Help_SQRT'Access,     N, F),
      (K_SQR'Access,      Help_SQRT'Access,     N, N),   --  BW BASIC alias
      (K_SGN'Access,      Help_SGN'Access,      N, F),
      (K_LOG'Access,      Help_LOG'Access,      N, F),
      (K_LOG10'Access,    Help_LOG10'Access,    N, F),
      (K_EXP'Access,      Help_EXP'Access,      N, F),
      (K_ROUND'Access,    Help_ROUND'Access,    N, F),
      (K_CEIL'Access,     Help_CEIL'Access,     N, F),
      (K_FLOOR'Access,    Help_FLOOR'Access,    N, F),
      (K_INT'Access,      Help_INT'Access,      N, F),
      (K_FIX'Access,      Help_FIX'Access,      N, F),
      (K_IP'Access,       Help_FIX'Access,      N, N),   --  alias
      (K_FP'Access,       Help_FP'Access,       N, F),
      (K_FRAC'Access,     Help_FRAC'Access,     N, N),   --  alias
      (K_LN'Access,       Help_LN'Access,       N, F),
      (K_LOGE'Access,     Help_LN'Access,       N, N),   --  alias
      (K_LOG2'Access,     Help_LOG2'Access,     N, F),
      (K_CLG'Access,      Help_CLG'Access,      N, F),
      (K_LGT'Access,      Help_CLG'Access,      N, N),   --  alias
      (K_MOD'Access,      Help_MOD'Access,      N, F),
      --  Trig (radians)
      (K_SIN'Access,      Help_SIN'Access,      N, F),
      (K_COS'Access,      Help_COS'Access,      N, F),
      (K_TAN'Access,      Help_TAN'Access,      N, F),
      (K_ATN'Access,      Help_ATN'Access,      N, F),
      (K_ATAN2'Access,    Help_ATAN2'Access,    N, F),
      (K_ARCSIN'Access,   Help_ARCSIN'Access,   N, F),
      (K_ARCCOS'Access,   Help_ARCCOS'Access,   N, F),
      (K_ARCTAN'Access,   Help_ARCTAN'Access,   N, F),
      (K_COT'Access,      Help_COT'Access,      N, F),
      (K_CSC'Access,      Help_CSC'Access,      N, F),
      (K_SEC'Access,      Help_SEC'Access,      N, F),
      (K_SINH'Access,     Help_SINH'Access,     N, F),
      (K_HSN'Access,      Help_SINH'Access,     N, N),   --  alias
      (K_COSH'Access,     Help_COSH'Access,     N, F),
      (K_HCS'Access,      Help_COSH'Access,     N, N),   --  alias
      (K_TANH'Access,     Help_TANH'Access,     N, F),
      (K_HTN'Access,      Help_TANH'Access,     N, N),   --  alias
      (K_DEG'Access,      Help_DEG'Access,      N, F),
      (K_DEGREE'Access,   Help_DEG'Access,      N, N),   --  alias
      --  Trig (degrees)
      (K_SIND'Access,     Help_SIND'Access,     N, F),
      (K_COSD'Access,     Help_COSD'Access,     N, F),
      (K_TAND'Access,     Help_TAND'Access,     N, F),
      (K_ATND'Access,     Help_ATND'Access,     N, F),
      (K_ATAN2D'Access,   Help_ATAN2D'Access,   N, F),
      --  String functions
      (K_LEN'Access,      Help_LEN'Access,      N, F),
      (K_LEFTS'Access,    Help_LEFTS'Access,    N, F),
      (K_RIGHTS'Access,   Help_RIGHTS'Access,   N, F),
      (K_MIDS'Access,     Help_MIDS'Access,     N, F),
      (K_SEGS'Access,     Help_SEGS'Access,     N, F),
      (K_TRIMS'Access,    Help_TRIMS'Access,    N, F),
      (K_LTRIMS'Access,   Help_LTRIMS'Access,   N, F),
      (K_RTRIMS'Access,   Help_RTRIMS'Access,   N, F),
      (K_UCASES'Access,   Help_UCASES'Access,   N, F),
      (K_UPPERS'Access,   Help_UCASES'Access,   N, N),   --  alias
      (K_LCASES'Access,   Help_LCASES'Access,   N, F),
      (K_LOWERS'Access,   Help_LCASES'Access,   N, N),   --  alias
      (K_POS'Access,      Help_POS'Access,      N, F),
      (K_INSTR'Access,    Help_INSTR'Access,    N, F),
      (K_CHRS'Access,     Help_CHRS'Access,     N, F),
      (K_ASCII'Access,    Help_ASCII'Access,    N, F),
      (K_ASC'Access,      Help_ASCII'Access,    N, N),   --  BW BASIC alias
      (K_STRS'Access,     Help_STRS'Access,     N, F),
      (K_VAL'Access,      Help_VAL'Access,      N, F),
      (K_NUMS'Access,     Help_NUMS'Access,     N, F),
      (K_NUM'Access,      Help_NUM'Access,      N, F),
      --  Base conversion
      (K_HEXS'Access,     Help_HEXS'Access,     N, F),
      (K_HEX'Access,      Help_HEX'Access,      N, F),
      (K_OCTS'Access,     Help_OCTS'Access,     N, F),
      (K_BINS'Access,     Help_BINS'Access,     N, F),
      --  Record navigation
      (K_RECNO'Access,    Help_RECNO'Access,    N, F),
      (K_BOF'Access,      Help_BOF'Access,      N, F),
      (K_EOF'Access,      Help_EOF'Access,      N, F),
      (K_BOG'Access,      Help_BOG'Access,      N, F),
      (K_EOG'Access,      Help_EOG'Access,      N, F),
      (K_LAG'Access,      Help_LAG'Access,      N, F),
      (K_LAGCS'Access,    Help_LAG'Access,      N, N),   --  alias
      (K_NEXT'Access,     Help_NEXT'Access,     N, F),
      (K_NEXTCS'Access,   Help_NEXT'Access,     N, N),   --  alias
      (K_OBS'Access,      Help_OBS'Access,      N, F),
      (K_OBSCS'Access,    Help_OBS'Access,      N, N),   --  alias
      --  Array functions
      (K_LBOUND'Access,   Help_LBOUND'Access,   N, F),
      (K_UBOUND'Access,   Help_UBOUND'Access,   N, F),
      (K_HBOUND'Access,   Help_UBOUND'Access,   N, N),   --  SAS alias
      --  Special functions
      (K_MISSING'Access,  Help_MISSING'Access,  N, F),
      (K_INF'Access,      Help_INF'Access,      N, F),
      (K_RAN'Access,      Help_RAN'Access,      N, F),
      (K_RANDOM'Access,   Help_RAN'Access,      N, N),   --  alias
      (K_RND'Access,      Help_RAN'Access,      N, N),   --  BW BASIC alias
      (K_DATES'Access,    Help_DATES'Access,    N, F),
      (K_TIMES'Access,    Help_TIMES'Access,    N, F),
      (K_SHELL'Access,    Help_SHELL'Access,    N, F),
      (K_FALSE'Access,    Help_FALSE'Access,    N, F),
      (K_TRUE'Access,     Help_TRUE'Access,     N, F),
      (K_ERR'Access,      Help_ERR'Access,      N, F),
      (K_ERL'Access,      Help_ERL'Access,      N, F),
      --  Aggregate functions
      (K_SUM'Access,      Help_SUM'Access,      N, F),
      (K_MEAN'Access,     Help_MEAN'Access,     N, F),
      (K_GMEAN'Access,    Help_GMEAN'Access,    N, F),
      (K_HMEAN'Access,    Help_HMEAN'Access,    N, F),
      (K_STD'Access,      Help_STD'Access,      N, F),
      (K_VAR'Access,      Help_VAR'Access,      N, F),
      (K_MIN'Access,      Help_MIN'Access,      N, F),
      (K_MAX'Access,      Help_MAX'Access,      N, F),
      (K_MEDIAN'Access,   Help_MEDIAN'Access,   N, F),
      (K_N'Access,        Help_N'Access,        N, F),
      (K_NMISS'Access,    Help_NMISS'Access,    N, F),
      (K_NDISTINCT'Access, Help_NDISTINCT'Access, N, F),
      --  Statistical distributions
      (K_DISTRIBUTIONS'Access, Help_DISTRIBUTIONS'Access, N, F),
      (K_DIST'Access,     Help_DISTRIBUTIONS'Access, N, N),   --  alias
      (K_ZDF'Access,      Help_ZDF'Access,      N, F),
      (K_ZCF'Access,      Help_ZDF'Access,      N, N),
      (K_ZIF'Access,      Help_ZDF'Access,      N, N),
      (K_ZRN'Access,      Help_ZDF'Access,      N, N),
      (K_NDF'Access,      Help_NDF'Access,      N, F),
      (K_NCF'Access,      Help_NDF'Access,      N, N),
      (K_NIF'Access,      Help_NDF'Access,      N, N),
      (K_NRN'Access,      Help_NDF'Access,      N, N),
      (K_UDF'Access,      Help_UDF'Access,      N, F),
      (K_UCF'Access,      Help_UDF'Access,      N, N),
      (K_UIF'Access,      Help_UDF'Access,      N, N),
      (K_URN'Access,      Help_UDF'Access,      N, N),
      (K_EDF'Access,      Help_EDF'Access,      N, F),
      (K_ECF'Access,      Help_EDF'Access,      N, N),
      (K_EIF'Access,      Help_EDF'Access,      N, N),
      (K_ERN'Access,      Help_EDF'Access,      N, N),
      (K_BDF'Access,      Help_BDF'Access,      N, F),
      (K_BCF'Access,      Help_BDF'Access,      N, N),
      (K_BIF'Access,      Help_BDF'Access,      N, N),
      (K_PDF'Access,      Help_PDF'Access,      N, F),
      (K_PCF'Access,      Help_PDF'Access,      N, N),
      (K_PIF'Access,      Help_PDF'Access,      N, N),
      (K_PRN'Access,      Help_PDF'Access,      N, N),
      (K_GDF'Access,      Help_GDF'Access,      N, F),
      (K_GCF'Access,      Help_GDF'Access,      N, N),
      (K_GIF'Access,      Help_GDF'Access,      N, N),
      (K_GRN'Access,      Help_GDF'Access,      N, N),
      (K_XDF'Access,      Help_XDF'Access,      N, F),
      (K_XCF'Access,      Help_XDF'Access,      N, N),
      (K_XIF'Access,      Help_XDF'Access,      N, N),
      (K_XRN'Access,      Help_XDF'Access,      N, N),
      (K_TDF'Access,      Help_TDF'Access,      N, F),
      (K_TCF'Access,      Help_TDF'Access,      N, N),
      (K_TIF'Access,      Help_TDF'Access,      N, N),
      (K_TRN'Access,      Help_TDF'Access,      N, N),
      (K_FDF'Access,      Help_FDF'Access,      N, F),
      (K_FCF'Access,      Help_FDF'Access,      N, N),
      (K_FIF'Access,      Help_FDF'Access,      N, N),
      (K_FRN'Access,      Help_FDF'Access,      N, N),
      (K_MDF'Access,      Help_MDF'Access,      N, F),
      (K_MCF'Access,      Help_MDF'Access,      N, N),
      (K_MIF'Access,      Help_MDF'Access,      N, N),
      (K_WDF'Access,      Help_WDF'Access,      N, F),
      (K_WCF'Access,      Help_WDF'Access,      N, N),
      (K_WIF'Access,      Help_WDF'Access,      N, N),
      (K_WRN'Access,      Help_WDF'Access,      N, N),
      (K_LDF'Access,      Help_LDF'Access,      N, F),
      (K_LCF'Access,      Help_LDF'Access,      N, N),
      (K_LIF'Access,      Help_LDF'Access,      N, N),
      (K_LRN'Access,      Help_LDF'Access,      N, N)
   );

   -- ==========================================================================
   --  Dispatcher
   -- ==========================================================================

   procedure Print_Help (Topic : String) is
      T : constant String := To_Upper (Topic);
   begin
      if T = "" then
         Help_Index;
         return;
      end if;

      if T = "/ALL" then
         Put_Line ("=== COMMAND REFERENCE ===");
         for E of Help_Table loop
            if E.In_Cmd then
               E.Handler.all;
               New_Line;
            end if;
         end loop;
         Put_Line ("=== FUNCTION REFERENCE ===");
         for E of Help_Table loop
            if E.In_Func then
               E.Handler.all;
               New_Line;
            end if;
         end loop;
         return;
      end if;

      for E of Help_Table loop
         if E.Key.all = T then
            E.Handler.all;
            return;
         end if;
      end loop;

      Put_Line ("Help topic not found: " & T);
      Put_Line ("Type HELP for a list of commands and functions.");
   end Print_Help;

end SData.Help;