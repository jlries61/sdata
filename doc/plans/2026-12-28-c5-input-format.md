# C4.5 / C5.0 Input Format Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `USE` reads Quinlan C4.5/C5.0 datasets (a `.names` file paired with a `.data`, `.test` or `.cases` file) into the sdata table, read-only.

**Architecture:** A pure, unit-tested syntax package (`SData_Core.File_IO.C5_Syntax`)
parses `.names` text and splits data lines. A reader (`SData_Core.File_IO.C5`) loads
both files through a small shared text loader and builds the table with the existing
`Table` / `Helpers` machinery. `Open_Input` gains the C5 extension rule and an
explicit-format flag; sdata's parser and command line gain `/FMT=C5` and `--infmt=c5`.

**Tech Stack:** Ada 2012 / GNAT via Alire. sdata-core library plus its in-crate Ada test
drivers; sdata `.cmd` integration tests with expected output.

**Spec:** `doc/specs/2026-12-28-c5-input-format-design.md` (approved 2026-12-28).
Read it before every task.

## Global Constraints

- **No KDD data in either repository.** `/projects/KDD-2000` is NDA-confidential. All
  fixtures are synthetic, under `sdata/tests/data/c5/`.
- **Two-repo gate on every sdata-core change:** `cd ~/Develop/sdata-core && alr build &&
  tests/run-tests.sh`, then `cd ~/Develop/sdata && make check`, then
  `cd ~/Develop/data-vandal && make check`. All must be green before each commit that
  touches sdata-core.
- **Read `~/Develop/sdata-core/CLAUDE.md` in full before the first sdata-core edit.** Add
  an entry to `~/Develop/sdata-core/.ssd/current.yml` and `~/Develop/sdata/.ssd/current.yml`
  (check `grep -c "^archived:"` = 1 first, per the duplicate-key lesson).
- **Defaulted parameters only.** Every new parameter on an existing public subprogram
  (`Open_Input`, `Execute_USE`) has a default, so data-vandal compiles unchanged.
- **Complexity:** sdata subprograms must stay under `MAX_CYCLOMATIC=85`
  (`make complexity-check`). Keep `Parse_C5`'s per-field logic in helpers.
- Character missing is the empty string, as elsewhere in sdata.
- **Name limit:** `Max_Name_Len = 64`, and the `$` suffix counts toward it.
- **Branch and review:** work happens on `feat/c5-input-format` in sdata and a branch of
  the same name in sdata-core. Changes reach `main` only by PR.
- **Exact message text** (tests pin these):
  - `C5: names file not found for "<data>" (tried "<cand1>", "<cand2>")`
  - `C5: "<names>", line <N>: <detail>`
  - `Target attribute: <final column name>`
  - `Note: "<names>": computed attribute(s) not evaluated, no column created: <A>, <B>`
  - `Warning: "<names>": "attributes included/excluded" ignored -- all attributes are loaded`
  - `Warning: "<data>", case <N>, column "<col>": value "<v>" is not declared in the names file -- kept`
    (at most 10), then `Warning: "<data>": <K> undeclared value(s) in total` if K > 10
  - `Warning: "<data>", case <N>: <K> of <M> expected fields -- missing columns set to missing`
    and `Warning: "<data>", case <N>: <K> fields, expected <M> -- extra fields ignored`
    (at most 10 combined), then `Warning: "<data>": <K> case(s) with the wrong field count in total` if K > 10
  - `C5 format is read-only (USE only)` (parser: `... at line <N>`)
  - `Note: /NSCAN= does not apply to C5 input (types come from the names file)`

### Decisions this plan adds (not in the spec; flagged for the user)

1. **Mistyped target:** a class line that is a single token with no comma, naming no
   declared attribute, is an **error** (`C5: "<names>", line 1: target attribute "<x>"
   is not declared`). It is not treated as a one-value class list, which would silently
   add a `CLASS$` column and shift every field.
2. **Trailing period on a case:** a single trailing **unescaped** `.` at the end of a
   data line is stripped. C4.5 allows a case to end with a period, as UCI `adult.test`
   does. A number such as `3.` loses nothing; a discrete value with a period is escaped.
3. **Ignored options:** only `/NSCAN=` gets the ignored-option note. `Open_Input` cannot
   tell an explicit `/HEADER=` or `/DLM=` from the `OPTIONS` default, so those two are
   ignored silently.

## Review Focus

1. **CRLF line endings** in `.names` and `.data` (files from Windows): no `\r` may end up
   in a last field, a value list or a class value. *Tested in Task 1 (names), Task 2
   (lines) and Task 3 (fixture `crlf`).*
2. **A data case ending in `.`** (C4.5 style): the class value must not carry the
   period. *Tested in Task 2 (`Split_Data_Line`) and Task 3 (fixture `classic`).*
3. **A `.data` file with zero cases:** the columns are created, there are 0 rows, and
   nothing crashes. *Tested in Task 3 (fixture `empty`).*
4. **Last line without a trailing newline:** that case is still loaded. *Tested in
   Task 3 (fixture `basic` is written without a final newline).*
5. **Mistyped target name on the class line:** an error, not a silent `CLASS$`.
   *Tested in Task 1.*

---

### Task 0: Preconditions

- [ ] **Step 1:** Confirm with the user that their uncommitted 0.37.34 work in sdata
  (version bump and `charset_utf16_be_mark` test) is committed or released on its own
  branch. The C5 branch must not carry it. Rebase `feat/c5-input-format` onto the
  resulting `main`.
- [ ] **Step 2:** Read `~/Develop/sdata-core/CLAUDE.md`. Create branch
  `feat/c5-input-format` in sdata-core. Add the two `.ssd/current.yml` entries
  ("C5 input format", with links to the spec and this plan).
- [ ] **Step 3:** Baseline: run the two-repo gate. Expected: all green before any change.

### Task 1: `.names` parser (sdata-core, pure)

**Files:**
- Create: `~/Develop/sdata-core/src/sdata_core-file_io-c5_syntax.ads`, `.adb`
- Create: `~/Develop/sdata-core/tests/c5_syntax_tests.adb`
- Modify: `~/Develop/sdata-core/tests/run-tests.sh` (add the driver to the loop),
  `tests/sdata_core_tests.gpr` (add the main), `tests/README.md` (add a driver table row)

**Interfaces — Produces** (public, non-private child package):

```ada
package SData_Core.File_IO.C5_Syntax is
   package String_Vecs is new Ada.Containers.Vectors (Positive, Unbounded_String);
   type Attr_Kind is (Attr_Continuous, Attr_Value_List, Attr_Discrete_N, Attr_Ignore,
                      Attr_Date, Attr_Time, Attr_Timestamp, Attr_Label, Attr_Computed);
   type Attribute is record
      Name   : Unbounded_String;      --  escapes removed, trimmed, original case
      Kind   : Attr_Kind;
      Values : String_Vecs.Vector;    --  Attr_Value_List only; escapes removed
   end record;
   package Attribute_Vecs is new Ada.Containers.Vectors (Positive, Attribute);
   type Class_Form is (Class_Target_Attribute, Class_Value_List);
   type Names_Schema is record
      Attributes         : Attribute_Vecs.Vector;
      Form               : Class_Form;
      Target_Name        : Unbounded_String;    --  Form = Class_Target_Attribute
      Class_Values       : String_Vecs.Vector;  --  Form = Class_Value_List
      Has_Include_Exclude : Boolean := False;
   end record;
   --  Raises SData_Core.Script_Error "C5: ""<Source>"", line N: <detail>".
   function Parse_Names (Text : String; Source : String) return Names_Schema;
   --  Fields one data case consumes: non-computed attributes, + 1 for Class_Value_List.
   function Expected_Fields (Schema : Names_Schema) return Natural;
end SData_Core.File_IO.C5_Syntax;
```

Grammar to implement, from spec §4.3:
- `|` starts a comment that runs to end of line. Backslash makes the next character
  literal. CR is whitespace.
- An unescaped `.` followed by whitespace, `|` or end of input ends a declaration.
- `name: type.`, where the type is one of `continuous`, `discrete N`, `ignore`, `date`,
  `time`, `timestamp`, `label`, or a value list with an optional `[ordered]` prefix.
  `name := expr.` is `Attr_Computed`, and the expression is not kept.
- `attributes included: …` / `attributes excluded: …` set `Has_Include_Exclude` and
  create no attribute.
- Type keywords are matched case-insensitively. Names and values keep their case.

- [ ] **Step 1: Write failing tests** in `c5_syntax_tests.adb` using `Test_Support.Assert`.
  Each bullet below is one or more assertions:
  - **Target form:** `"Out.  | c" & LF & "Age: continuous." & LF & "Out: yes,no."`.
    Expect `Form = Class_Target_Attribute`, `Target_Name = "Out"`, 2 attributes,
    attribute 2's values `("yes","no")`, and `Expected_Fields = 2`.
  - **Classic form:** `"a, b, c." & LF & "X: continuous."`. Expect
    `Form = Class_Value_List`, 3 class values, and `Expected_Fields = 2`.
  - **Escapes:** `"T." & LF & "Dr\. Who\: x: a\,b, c\|d." & LF & "T: y,n."`. Expect
    attribute 1 named `"Dr. Who: x"` with values `("a,b","c|d")`.
  - **Ordered list:** `"S: [ordered] low, high."` gives values `("low","high")`.
  - **Multi-line declaration:** `"C: red," & LF & "  green," & LF & "  blue."` gives
    3 values.
  - **CRLF:** the target-form text with `CR & LF` gives identical results, and no
    value contains CR.
  - **Each type keyword** maps to its `Attr_Kind`. `"Discrete 5"` (mixed case) gives
    `Attr_Discrete_N`.
  - **Computed attribute:** `"R := A / B."` gives `Attr_Computed`, and
    `Expected_Fields` excludes it.
  - **Include/exclude:** `"attributes excluded: A, B."` gives `Has_Include_Exclude`
    and no attribute.
  - **Decimal in a value:** `"V: 1.5, 2.5."` gives values `("1.5","2.5")`. A `.` not
    followed by whitespace does not end the declaration.
  - **Errors** (each raises `Script_Error`, and the message contains the line number):
    - a missing `:` → `"line 2"`;
    - an empty value list → `"empty"`;
    - an unterminated final declaration → `"line"`;
    - a mistyped target `"Outt." & LF & "Out: y,n."` → message contains
      `target attribute "Outt" is not declared`.
- [ ] **Step 2:** `tests/run-tests.sh`. Expected: the build fails because
  `C5_Syntax` does not exist yet.
- [ ] **Step 3:** Implement `Parse_Names` and `Expected_Fields`. Use a single character
  scanner producing (token text, was-escaped, line number) and a declaration splitter
  on top. Decide the class-line form only after all attributes have been read: form (a)
  if the line is a single unescaped token with no comma and an attribute of that name
  exists; error if it is a single token naming nothing; otherwise form (b).
- [ ] **Step 4:** `tests/run-tests.sh`. Expected: `c5_syntax_tests` all PASS, and the
  other drivers are unchanged.
- [ ] **Step 5:** Commit in sdata-core:
  `feat(c5): .names parser (C5_Syntax.Parse_Names)`.

### Task 2: Data-line splitter (sdata-core, pure)

**Files:**
- Modify: `sdata_core-file_io-c5_syntax.ads/.adb`
- Modify: `tests/c5_syntax_tests.adb`

**Interfaces — Produces:**

```ada
--  Splits one physical data line into trimmed, unescaped fields.
--  Unescaped ',' separates; '\' escapes; unescaped '|' starts a comment to end of line;
--  a trailing CR is dropped; one trailing unescaped '.' at the end of the line is dropped.
--  '"' is an ordinary character. A blank or comment-only line yields an empty vector.
procedure Split_Data_Line (Line : String; Fields : out String_Vecs.Vector);
```

- [ ] **Step 1: Write failing tests:**
  - `"1,abc, 2.5 "` gives `("1","abc","2.5")`.
  - `"a\,b,c\:d,e\.f"` gives `("a,b","c:d","e.f")`.
  - `"Mozilla/4\.0 (x; \"y\"),z"`, which has a literal `"` in the Ada string, gives
    2 fields; the first is `Mozilla/4.0 (x; "y")`.
  - `"1,2,<=50K."` gives a last field of `"<=50K"`. `"1,2,3."` gives a last field of
    `"3"`. `"1,a\."` gives a last field of `"a."` (escaped, so kept).
  - `"1,?,NULL" & CR` gives `("1","?","NULL")`.
  - `"1,2 | comment"` gives `("1","2")`. `"   "` and `"| only"` give an empty vector.
  - `"a,,b"` gives `("a","","b")`. `"a,"` gives `("a","")`.
- [ ] **Step 2:** `tests/run-tests.sh`. Expected: the build fails because
  `Split_Data_Line` is undefined.
- [ ] **Step 3:** Implement `Split_Data_Line`. Do a single pass with an
  `Unbounded_String` accumulator, and allocate nothing per character beyond the field
  buffers. It runs 235 K times per KDD file.
- [ ] **Step 4:** `tests/run-tests.sh`. Expected: PASS.
- [ ] **Step 5:** Commit: `feat(c5): data-line splitter`.

### Task 3: C5 reader, extension rule, text loader (sdata-core + sdata tests)

**Files:**
- Create: `~/Develop/sdata-core/src/sdata_core-file_io-text_load.ads/.adb` (private child)
- Create: `~/Develop/sdata-core/src/sdata_core-file_io-c5.ads/.adb` (public child)
- Modify: `~/Develop/sdata-core/src/sdata_core-config.ads:13`: `Format_Type` becomes
  `(CSV, ODF, OOXML, C5)`; also add `Input_Format_Specified : Boolean := False;`
  after `Input_Format`.
- Modify: `~/Develop/sdata-core/src/sdata_core-file_io.ads/.adb`: add
  `Fmt_Specified : Boolean := False` as the **last** parameter of `Open_Input`; add the
  extension rule; add `when C5 =>` to both `case` statements.
- Modify: `~/Develop/sdata-core/src/sdata_core-file_io-csv.adb`: move `Read_Whole_File`
  and `Read_Head` out to `Text_Load`. This is a pure move; csv.adb then calls
  `Text_Load.*`.
- Modify: `~/Develop/sdata-core/src/sdata_core-commands.adb:501`: add `when C5 => ""`
  to `Default_Ext`.
- Create: sdata `tests/data/c5/` fixtures and `tests/c5_*.cmd` + `tests/expected/c5_*.out`.

**Interfaces:**
- Consumes: `C5_Syntax.Parse_Names`, `Expected_Fields`, `Split_Data_Line` (Tasks 1–2);
  `Helpers.Parse_Declared_Types`, `Apply_Declared_Types`, `Final_Column_Name`,
  `Parse_Missing_Tokens`, `Is_Declared_Missing`, `Warn_If_Duplicate_Name`;
  `SData_Core.CSV.Try_Fast_Float`; `Table.Clear`, `Add_Column`, `Add_Row`,
  `Set_Value_By_Col`, `Column_Count`; `SData_Core.Charset`.
- Produces:

```ada
private package SData_Core.File_IO.Text_Load is
   function Read_Whole_File (File_Name : String) return GNAT.Strings.String_Access;
   function Read_Head (File_Name : String; Max : Positive) return String;
   --  Whole file as UTF-8, UTF-8 BOM stripped. Charset "" / "AUTO": a UTF-32/16 BOM
   --  selects iconv; otherwise a NUL in the first 4096 bytes raises the same
   --  Script_Error text CSV's Detect_And_Load uses; otherwise the bytes as-is.
   --  A named charset always goes through SData_Core.Charset.To_UTF8. Caller frees.
   function Load_UTF8 (File_Name, Charset : String) return GNAT.Strings.String_Access;
end SData_Core.File_IO.Text_Load;

package SData_Core.File_IO.C5 is
   function Is_C5_Extension (File_Name : String) return Boolean;  --  .data/.test/.cases, any case
   --  Partner candidates in try order (spec §4.1: an uppercase extension tries .NAMES first).
   procedure Names_Candidates (Data_File : String; First, Second : out Unbounded_String);
   function Find_Names_Partner (Data_File : String) return String;  --  "" if neither exists
   procedure Parse_C5 (Data_File      : String;
                       Names_File     : String;
                       Charset        : String  := "";
                       Skip_Rows      : Natural := 0;
                       Max_Rows       : Natural := 0;
                       Nscan_Rows     : Natural := 0;   --  only to emit the NSCAN note
                       Missing_Tokens : String  := "";
                       Declared_Types : String  := "");
end SData_Core.File_IO.C5;
```

**Extension rule in `Open_Input`**, before the existing extension switch:
- If `Is_C5_Extension (File_Name)` and `Fmt_Specified`, use `Fmt`.
- If `Is_C5_Extension (File_Name)` and not `Fmt_Specified`, use `C5` when
  `Find_Names_Partner /= ""`, else `Fmt` (unchanged from today).
- If the result is `C5` and there is no partner, raise the names-not-found error with
  both candidates.
- The `.csv` / `.ods` / `.xlsx` precedence is untouched.

**`Open_Output`:** `when C5 => raise Script_Error with "C5 format is read-only (USE only)"`.

**Naming in `Parse_C5`:** the base name is the attribute name; the suffix is `""` for
continuous and `"$"` otherwise; then `/TYPES=` is applied (it may change the type and,
through `Final_Column_Name`, the suffix). Fit the result to 64 characters with a local
`Fit_Name (Base, Suffix : String; Seen : in out Name_Sets.Set) return String`:
- If the name is too long, cut the base at a UTF-8 boundary so that base & suffix is
  64 characters, and print the `Safe_Name`-style warning.
- If the upper-cased result is already in `Seen`, replace the end of the base with
  `_2`, `_3`, … (still within 64, keeping the suffix) and warn.

The class-list column is `CLASS$`. After loading, print `Target attribute: <final name>`
for form (a).

**Values:**
- `?`, an empty field and `N/A` are missing in every column.
- A `/MISSING=` token is missing in numeric columns only.
- Continuous columns go through `Try_Fast_Float`; failure becomes missing, with the
  existing capped warning text "non-numeric value … in numeric column -- stored as
  missing".
- Integer columns (via `/TYPES=`) follow CSV's integer handling.
- Value-list columns are checked against a hashed set per attribute, with the capped
  undeclared-value warning.

- [ ] **Step 1: Write fixtures** under `tests/data/c5/`. All are synthetic, each a few
  rows:
  - **`basic.names`/`.data`:** target form (`Outcome.`); attributes
    `Outcome: yes,no.`, `Age: continuous.`, `Plan Type: basic, premium\.plus, NULL.`,
    `Size: [ordered] small, medium, large.`, `City: ignore.`, `Signup Date: date.`,
    `Signup Time: time.`, `Agent: discrete 20.`.
    - Data includes `?`, `NULL`, `premium\.plus`, `10\:05\:00`, an `Agent` value
      containing `"`, and an `N/A`.
    - Write it **without a final newline**.
  - **`classic.names`/`.data`:** first line `good, bad.`, two continuous attributes,
    and cases ending in `,good.`
  - **`grammar.names`/`.data`:** a multi-line value list, `Ratio := A / B.`,
    `Tag: label.`, `When: timestamp.`, `Code: discrete 4.`, and
    `attributes excluded: Tag.`
  - **`bad.names`/`.data`:**
    - 12 cases with an undeclared discrete value (enough to show the cap and the total
      line);
    - one non-numeric continuous value;
    - one short case and one long case.
  - **`crlf.names`/`.data`:** `basic`'s content with CRLF line endings.
  - **`empty.names`/`.data`:** a valid names file and a 0-byte data file.
  - **`long.names`/`.data`:** two attribute names of 70 characters that share their
    first 66 characters.
  - **`upper.DATA`/`upper.NAMES`:** uppercase pairing.
  - **`synerr.names`/`.data`:** a missing `:` on line 3.
  - **`nopartner.data`:** a headered CSV, `A,B` / `1,2`, with no `.names`.
- [ ] **Step 2: Write integration tests**, each a `.cmd` file. Run them now; expected:
  they fail, because `.data` loads as CSV today.
  - **`c5_basic.cmd`:** `USE "tests/data/c5/basic.data"` then `NAMES` and `DISPLAY`.
    The output must show:
    - columns `OUTCOME$ AGE PLAN TYPE$ SIZE$ CITY$ SIGNUP DATE$ SIGNUP TIME$ AGENT$`;
    - `NULL` as text and `?` / `N/A` as missing;
    - `premium.plus`, `10:05:00`, and the `"` intact;
    - the last case present;
    - `Target attribute: OUTCOME$`.
  - **`c5_classic.cmd`:** a `CLASS$` final column with values `good` / `bad` and no
    trailing period.
  - **`c5_grammar.cmd`:** no `RATIO` column; the computed-attribute note; the
    include/exclude warning; `TAG$`, `WHEN$` and `CODE$` present.
  - **`c5_bad.cmd`:** exactly 10 undeclared-value warnings, then the total line (12);
    the non-numeric warning; one short-case and one long-case warning.
  - **`c5_crlf.cmd`:** `DISPLAY` output identical to `c5_basic`'s.
  - **`c5_empty.cmd`:** `NAMES` lists all columns, and 0 records are reported.
  - **`c5_long.cmd`:** two truncation warnings; two distinct 64-character columns, the
    second ending `_2$` or `_2` according to its type.
  - **`c5_upper.cmd`:** loads through the uppercase partner.
  - **`c5_synerr.cmd`:** `C5: "tests/data/c5/synerr.names", line 3: …`, with
    `tests/c5_synerr.exitcode` if the run is batch-fatal (match the existing
    error-test convention).
  - **`c5_nopartner.cmd`:** loads as CSV with columns `A B`. This is the regression
    guard for the extension rule.
- [ ] **Step 3: Implement** in this order, building after each:
  1. `Text_Load`, with csv.adb switched over to it. Run `make check` (sdata): unchanged.
  2. The enum value and the `when C5` branches.
  3. The `C5` package.
  4. The `Open_Input` extension rule.
- [ ] **Step 4:** Generate the expected outputs: run each `.cmd`, then **review every line
  against the assertions in Step 2** before saving it to `tests/expected/`. Then run the
  two-repo gate. Expected: all green, and data-vandal compiles with no source change.
- [ ] **Step 5:** Commit sdata-core (`feat(c5): C5 reader and .data/.test/.cases
  extension rule`) and sdata (`test(c5): C5 reader integration tests`).

### Task 4: Explicit format, read-only rejections, command line, user docs

**Files:**
- Modify: `~/Develop/sdata-core/src/sdata_core-commands.ads/.adb`: add
  `Fmt_Specified : Boolean := False` (last) to `Execute_USE`, pass it to `Open_Input`,
  and when `Fmt_Specified and Fmt = C5` and the name has no extension, use
  `File_Name & ".DATA"` before `Full_Path`.
- Modify: sdata `src/sdata-interpreter-execute_use.adb` (lines ~138 and ~365): pass
  `Fmt_Specified => <Format_Specified> or else SData_Core.Config.Input_Format_Specified`.
- Modify: sdata `src/parser/sdata-parser.adb` at `Parse_Spec_Options` (~1199),
  `Apply_Legacy_Slash_Option` (~1401) and TABLES `/FMT=` (~2950):
  - accept `C5` / `C45` when `Allow_USE_Only`;
  - otherwise raise `"C5 format is read-only (USE only) at line N"`;
  - TABLES always raises it;
  - change the "must be CSV, ODF, or OOXML" texts to "must be CSV, ODF, OOXML, or C5
    (USE only)".
  - Leave the SUBMIT/SYSTEM/FPATH flag loop (~3466) untouched.
- Modify: sdata `src/sdata_main-parse_command_line.adb`:
  - `--infmt c5` / `--infmt=c5` set `Input_Format := C5`;
  - **every** recognised `--infmt` value also sets `Input_Format_Specified := True`;
  - `--outfmt c5` prints `Error: C5 format is read-only (USE only)` and exits with
    Failure.
- Docs, in the same commit as the syntax (CLAUDE.md rule; `make check-syntax-doc-sync`):
  - `doc/design.md`: new §4.1 subsection "C4.5 / C5.0 Files" (spec §4.1, §4.3, §4.4
    condensed); §4.4 extensions and the extension rule; the `USE` row; the `/FMT=`
    lists; `--infmt`/`--outfmt` in §7; the §8.5 line.
  - `src/sdata-help.adb`: the USE topic (`/FMT=` list, a C5 paragraph); the SAVE
    `/FMT=` list (note C5 read-only); the CLI lines. Regenerate
    `tests/expected/help_all.out` and any `*options*` expected output that lists
    `/FMT=` values.
  - `man/man1/sdata.1`: the same three places.
  - `doc/adrs.md`: **ADR-085** "C4.5/C5.0 is a read-only input format, selected by a
    `.names` partner unless `/FMT=` says otherwise", plus its table row. Run
    `python3 scripts/check-adr-table.py`.
  - sdata-core `docs/decisions/ADR-0031-c5-reader-and-explicit-format-flag.md`;
    regenerate `docs/api/reference.html` (`scripts/gen-reference.sh`).

- [ ] **Step 1: Write failing tests:**
  - **`c5_fmt_override.cmd`:** with a `prose.names` fixture (free text, UCI style) and
    a headered-CSV `prose.data`:
    - `USE "tests/data/c5/prose.data"` gives the C5 syntax error;
    - `USE "tests/data/c5/prose.data" /FMT=CSV` loads as CSV.
  - **`c5_fmt_explicit.cmd`:**
    - `USE "tests/data/c5/nopartner.data" /FMT=C5` gives
      `C5: names file not found for ".../nopartner.data" (tried ".../nopartner.names",
      ".../nopartner.NAMES")`;
    - `FPATH "tests/data/c5"` then `USE basic /FMT=C5`. The unquoted name is
      upper-cased to `BASIC.DATA`, so add `BASIC.DATA`/`BASIC.NAMES` fixture copies
      and expect a successful load.
  - **`c5_readonly.cmd`:** `SAVE "x.data" /FMT=C5` and
    `TABLES A /SAVE="t.csv" /FMT=C5` each give the read-only parse error.
    `SAVE "tests/out/c5_roundtrip.data"` after loading `basic.data` writes CSV (no
    error).
  - **`c5_cli_infmt.cmd`** with `tests/c5_cli_infmt.flags` = `--infmt=c5 -u
    tests/data/c5/basic.data`: `NAMES` shows the C5 columns.
  - **`c5_cli_u.cmd`** with `.flags` = `-u tests/data/c5/basic.data`: the same, via the
    extension rule.
  - **`c5_cli_outfmt`:** `.flags` = `--outfmt=c5`; output is the read-only error; add
    `.exitcode` = 1.
- [ ] **Step 2:** `make check`. Expected: the new tests FAIL (unknown format, or wrong
  precedence).
- [ ] **Step 3:** Implement the code changes above, then the docs.
- [ ] **Step 4:** Run the two-repo gate, `make check-syntax-doc-sync`,
  `python3 scripts/check-adr-table.py` and `make complexity-check`. Expected: all green.
- [ ] **Step 5:** Commit sdata-core (`feat(c5): explicit-format flag through
  Execute_USE; ADR-0031`) and sdata (`feat: /FMT=C5 and --infmt=c5; docs; ADR-085`).

### Task 5: Option interactions and charset

**Files:**
- Create: fixtures `tests/data/c5/latin1.names` and `latin1.data` (ISO-8859-1 bytes,
  e.g. `Café`).
- Create: `tests/c5_options.cmd`, `tests/c5_charset.cmd`, `tests/c5_merge.cmd`, plus
  their expected outputs.
- Modify: `sdata_core-file_io-c5.adb` only as the tests require.

- [ ] **Step 1: Write failing or pinning tests:**
  - **`c5_options.cmd`** on `basic.data`:
    - `/TYPES="AGENT%"` gives an integer `AGENT%` column; non-integers become missing
      with a warning.
    - `/TYPES="AGE%"` gives an integer `AGE%`.
    - `/MISSING="-1"` turns a `-1` age into missing, prints the "matched a declared
      MISSING token" note, and leaves a `-1` in a character column as text.
    - `/SKIP=1 /MAXROWS=2` gives cases 2–3 only.
    - `/NSCAN=5` gives the NSCAN note.
    - `/HEADER=NO /DLM=";"` changes nothing.
  - **`c5_charset.cmd`:** `USE "tests/data/c5/latin1.data" /CHARSET=LATIN1` shows
    `Café` in both a column name and a value. Without `/CHARSET`, the output matches
    the CSV reader's behaviour for invalid UTF-8 under AUTO (pin whatever that is
    today; it is not an error).
  - **`c5_merge.cmd`:** `USE "tests/data/c5/basic.data", "tests/data/c5/extra.csv"
    /BY=AGE` (a new `extra.csv` keyed by `AGE`) merges. `(KEEP=AGE OUTCOME$
    RENAME=(OUTCOME$=Y$))` on the C5 spec is honoured.
- [ ] **Step 2:** `make check`. Expected: these pass, or fail only where the reader
  ignores a parameter.
- [ ] **Step 3:** Fix whatever fails, inside `Parse_C5`.
- [ ] **Step 4:** Run the two-repo gate. Expected: green.
- [ ] **Step 5:** Commit: `test(c5): option, charset and merge interactions`.

### Task 6: Scale check, versions, release prep

- [ ] **Step 1: Performance (local only, nothing committed from the corpus):**
  - Run `time sdata` on a script that does `USE "/projects/KDD-2000/data/question1agg.data"`
    then `NAMES`. Expected: 296 columns, 234,954 cases, `Target attribute: SESSION
    CONTINUES$`, and no wrong-field-count warnings.
  - Then `SAVE` it to a scratch CSV and time `USE` of that CSV.
  - Expected: the C5 load time is at most 1.5× the CSV load time.
  - Repeat the column, case and warning checks for `question1test.data` and
    `question3.data` (extract the latter from `orders.zip` into the scratchpad with the
    user-supplied password).
  - If the ratio fails, profile `Split_Data_Line` and the value-set lookups before
    anything else.
- [ ] **Step 2:** Bump sdata-core to **0.17.0** under its own conventions (sdata-core
  CLAUDE.md §Versioning). Set `sdata_core = "^0.17.0"` in both `sdata/alire.toml` and
  `data-vandal/alire.toml`.
- [ ] **Step 3:** In sdata, run `scripts/bump-version.sh 0.38.0 "C4.5/C5.0 input format
  (USE reads .names + .data/.test/.cases)"`.
- [ ] **Step 4:** Run the two-repo gate one last time. Expected: green.
- [ ] **Step 5:** Commit, push the branches, and open PRs in sdata-core, then sdata, then
  data-vandal (for the constraint bump only). After the sdata release is tagged, bump
  sdata-core `consumer-tests.yml` `ref:` to `v0.38.0`. Update both `.ssd/current.yml`
  entries.
