# C4.5 / C5.0 Input Format — Design

**Date:** 2026-12-28
**Status:** Approved 2026-12-28
**Crates touched:** sdata-core (reader, dispatch, enum), sdata (parser, CLI, HELP, man, design.md, ADR), data-vandal (must still build and pass; no feature work)

## 1. Intent

Let `USE` read datasets stored in Quinlan's C4.5 / C5.0 (See5) format: a `.names` file
that declares the attributes, paired with a `.data` (or `.test` / `.cases`) file of
comma-separated rows.

**Why now:** the user has the KDD Cup 2000 (Gazelle.com) data in `/projects/KDD-2000/data`
and wants to analyse it in sdata: summaries, crosstabs and derived fields. That data
exists only in C5.0 form. It is the motivating and acceptance corpus. **It is
NDA-confidential, so none of it may be copied into either repository, including test
fixtures. Tests use small synthetic files.**

### What the corpus actually uses (surveyed 2026-12-28)

There are 13 `.names` files: 5 loose and 8 inside the password-protected zips. Data files
are up to 304 MB (`question1agg.data`: 234,954 rows × 296 columns).

| Feature | Present? |
|---|---|
| `\|` comments, blank lines | yes |
| First line names the target attribute (`Session Continues.`) | yes, in all 13 |
| `continuous`, discrete value lists, `[ordered]` lists | yes |
| `ignore`, `date`, `time` | yes |
| Backslash escapes `\.` `\:` `\|` in names, values and data | yes |
| Attribute names with spaces and `& * / . \ _` | yes |
| `?` as unknown | yes |
| `NULL` as a declared discrete value (e.g. `NULL,True,False`) | yes, and it is data, not missing |
| A discrete attribute whose values are all numeric | **no** |
| `timestamp`, `label`, `discrete N`, `:=` computed attributes, class-value-list first line | **no** |
| `"` characters inside data values (browser strings) | yes (12 in `question1agg.data`) |
| Every declaration on one line, ending in `.` | yes (but the format permits otherwise) |

## 2. Goals, non-goals, anti-goals

**Goals**
- `USE "question1agg.data"` loads the full KDD files with the declared columns and types.
- Every attribute becomes a column, `ignore` attributes included. They are still useful
  for analysis and for building derived fields. *(User decision.)*
- The existing per-dataset machinery works unchanged on C5 input: `/TYPES=`, `/MISSING=`,
  `/SKIP=`, `/MAXROWS=`, `/CHARSET=`, multi-file merge, `IF=` / `KEEP=` / `DROP=` /
  `RENAME=` / `IN=`.
- Accept the rest of the published C5.0 `.names` grammar without crashing, even where
  the KDD files don't use it (§4.3).

**Non-goals**
- **Writing** C5 files. The format is read-only: `SAVE /FMT=C5` is an error.
- **Automatic type detection** for numeric-looking discrete attributes. This is deferred
  by user decision, and none exist in the corpus. The remedy is `/TYPES=`
  (`USE "x.data" /TYPES="VISITS%"` turns a discrete column into an integer column).
- Evaluating C5 computed attributes (`A := expr`).
- Date and time types. sdata has none, so these columns load as text.
- Using `[ordered]`. The declared order is not kept; sorting such a column is lexical.
- Reading straight from the zip files.
- A `/NAMES=` option to pair a data file with a differently named `.names` file. This is
  deferred; copy or rename the file instead.

**Anti-goals** (failure even if it "works")
- Splitting a row on a `"` the way the CSV reader would. C5 has no quoting.
- Treating `NULL` as missing.
- Silently losing or shifting columns. A row with the wrong field count must be reported.
- Making the KDD corpus, or any part of it, a repository artifact.

## 3. Approaches considered

1. **A dedicated C5 reader in sdata-core** (`SData_Core.File_IO.C5`) — **chosen.** It
   parses the `.names` file, then streams the data file through its own tokenizer, and
   reuses the existing helpers (declared types, missing tokens, number parsing,
   duplicate-name warnings, charset loading). It is the most new code, but every C5 rule
   lives in one place and nothing in the CSV reader changes.
2. **Translate `.names` into `/TYPES=` + `/MISSING="?"` and call `Parse_CSV`
   `HEADER=NO`.** Rejected. The CSV reader's quote handling would split the KDD rows that
   contain `"`, and it does not understand backslash escapes. Fixing that means a C5 mode
   inside a 1,300-line reader.
3. **Convert to a temporary CSV, then load it.** Rejected. It doubles the I/O on 300 MB
   files and still needs the same escape handling.

## 4. Design

### 4.1 Selecting the format and pairing the files

- **Partner file:** the names file is the data file's path with its extension replaced by
  `.names`. If the data file's extension is all uppercase, try `.NAMES` first, then
  `.names`; otherwise the reverse.
- **Extension rule (user decision, option 1).** For `.data`, `.test` and `.cases`,
  compared case-insensitively:
  1. An **explicit** format (`/FMT=` on this `USE` or dataset spec, or `--infmt=`) always
     decides. `/FMT=CSV` reads the file as CSV even if a `.names` partner exists. This is
     how you read a UCI pair whose `.names` is prose.
  2. Otherwise, the file is read as **C5 if a partner `.names` file exists**, and as
     **CSV** (exactly as today) if it doesn't.

  **Why:** existing `.data` files with no `.names` must keep loading as CSV. Examples
  include `/home/datasets/{ARCENE,DEXTER,DOROTHEA,GISETTE}/*_train.data`, and a CSV saved
  as `x.data` by sdata itself, since `SAVE` does not write C5. There is no fallback: if a
  `.names` partner exists but won't parse, that is a C5 error naming the file and line,
  not a silent switch to CSV.

  **Implementation consequence:** `Open_Input` today lets a recognised extension
  override `Fmt` and cannot tell an explicit format from the `Input_Format` default.
  It needs a way to know the format was explicit, for example a `Fmt_Specified` /
  `Honor_Extension` parameter mirroring `Open_Output`'s existing `Honor_Extension`,
  passed through `Commands.Execute_USE`. This precedence applies **only to the three C5
  extensions**. The existing `.csv` / `.ods` / `.xlsx` precedence is unchanged.
- **Case of other extensions:** the existing switch compares lowercase only, while
  design.md §4.4 lists `.xlsx`/`.XLSX`. Whether to make the existing checks
  case-insensitive too is left to the builder; the C5 check must be case-insensitive.
- **Explicit format spelling:** `/FMT=C5` on `USE`, including the per-dataset form (alias
  `/FMT=C45`), and `--infmt=c5` / `--infmt c5` on the command line. `-u` takes a file
  name, per design.md §7 (not a format), so `-u question1agg.data` follows the
  extension rule above. With `/FMT=C5` on a bare unquoted name, the default extension is
  `.DATA`, mirroring how `SAVE /FMT=ODF` picks `.ODS`.
- **Missing partner under an explicit C5:** with `/FMT=C5` or `--infmt=c5` and no
  partner, the error names both candidates tried, for example
  `C5: names file not found for "q.data" (tried "q.names", "q.NAMES")`.
- **Read-only:** `SAVE /FMT=C5`, `TABLES /SAVE /FMT=C5` and `--outfmt=c5` are rejected:
  parse errors where the parser sees them, otherwise a runtime error from `Open_Output`.
  `SAVE "x.data"` keeps writing CSV, as today.

### 4.2 `Format_Type`

Add `C5` to `SData_Core.Config.Format_Type` (`CSV, ODF, OOXML, C5`). This is one enum
shared by input and output, so every `case` on it must gain a branch:

- `File_IO.Open_Output`: C5 raises an error ("C5 format is read-only").
- `Commands` `Default_Ext` (the SAVE path): C5 → "" (unreachable after the parse error,
  but needed for exhaustiveness).

data-vandal has no exhaustive `case` on the enum (checked 2026-12-28), so it should
compile unchanged. It gains C5 reading through the extension switch for free. Adding C5
to data-vandal's own format-name parser and help is **out of scope** and noted as a
follow-up.

### 4.3 Parsing the `.names` file

The file is tokenized as a stream, not line by line:

- `|` starts a comment that runs to end of line. Whitespace, including newlines,
  separates tokens.
- A backslash makes the next character literal. This is how names and values contain
  `, : . |`.
- An **unescaped `.`** ends a declaration when it is followed by whitespace, a `|`, or
  end of file. A `.` inside a token such as `1.5` does not end a declaration. Declarations
  may span lines.
- Names and values are trimmed of surrounding whitespace, and escapes are removed.

**First declaration (the class).** One of two forms:

- (a) **A single name** that matches a later attribute. That attribute is the
  **target**. It needs no extra column, and the `USE` summary reports
  `Target attribute: <column name>`.
- (b) **A comma-separated list of class values** (classic C4.5). The class is the
  **last** field of each data row and becomes an extra final character column named
  `CLASS$`, validated against the list. If an attribute already uses that name, follow
  the usual duplicate-name rule.

Form (a) is assumed when the declaration is a single token with no comma and an
attribute of that name exists; otherwise it is form (b).

**Attribute declarations**, `name: type.`, mapped as follows:

| C5 type | sdata column | Data field consumed? |
|---|---|---|
| `continuous` | numeric (Real), name unchanged | yes |
| list of values (optionally `[ordered]`) | character, `$` appended; values validated (§4.4) | yes |
| `discrete N` | character, `$` appended; no validation | yes |
| `ignore` | character, `$` appended | yes |
| `date`, `time`, `timestamp` | character, `$` appended; text kept as written | yes |
| `label` | character, `$` appended | yes |
| `name := expression` | **no column**; one note per file listing skipped computed attributes | **no** |

- Name suffixes: if a C5 name already ends in `$` or `%`, the usual suffix rules apply,
  the same as for a CSV header. Column names otherwise keep spaces and punctuation and
  are referenced with backticks, which already works.
- **Long names (my call).** sdata caps names at `Max_Name_Len = 64`, and the appended
  `$` counts. `question3agg.names` has 16 attribute names over the limit; the longest is
  78 characters. They are cut with the existing `Safe_Name` warning. If two cut names
  collide, the later one gets a numeric tail (`…_2`, `…_3`, still within 64, keeping the
  `$`) and a warning, so no column is dropped (anti-goal §2). In the corpus, the 16 cut
  names are all distinct, so the tail rule never fires there.
- C5 also accepts `attributes included:` / `attributes excluded:` lines. Accept them
  without acting on them, with one warning that they are ignored. All columns are loaded
  anyway, consistent with loading `ignore` attributes.
- A `.names` syntax error stops the `USE` with a message giving the names file, line
  number and offending text. Nothing is loaded.

`/TYPES=` is applied **after** this mapping, against the final names (for example
`/TYPES="NUMBER OF ADULTS%"`), with the existing rule: the declared type wins, and values
that can't be represented become missing with the capped warning.

### 4.4 Reading the data file

- One case per line. Fields are separated by **unescaped** commas; backslash escapes are
  removed; fields are trimmed. **There is no quote processing:** `"` is an ordinary
  character. A `|` comment runs to end of line. Blank lines are skipped. (C5 lets a case
  wrap lines; the corpus never does. The builder may support line-wrapped cases or reject
  them with a clear error, but must not misparse them silently.)
- **Missing:** `?` and an empty field are missing in every column. C5's `N/A` (not
  applicable) is also loaded as missing. `/MISSING=` adds tokens with its existing
  numeric-columns-only rule.
- **`NULL` and every other declared discrete value are stored as text.**
- **Discrete value not in the declared list:** the value is kept and a warning is printed,
  at most 10 per file with a final count. This follows sdata's existing warn-and-continue
  practice and C5's own "bad value" reporting.
- **Non-numeric value in a continuous column:** becomes missing, with the existing capped
  warning and message.
- **Wrong field count:** a row with fewer fields than expected is padded with missing
  values; a row with more is truncated. Both print a capped warning that includes the
  line number. The expected count is the number of field-consuming attributes, plus one
  for form (b).
- `/SKIP=` and `/MAXROWS=` count data cases. `/HEADER=`, `/DLM=` and `/NSCAN=` do not
  apply to C5: they are accepted and ignored, with one note per file if given explicitly.
- `/CHARSET=` applies to **both** files, with the same AUTO detection and iconv path as
  CSV.

### 4.5 Scale

The data must be read in a streaming fashion, or at least never needing more than one
extra copy of the file in memory, so that the 304 MB / 69.5 M-cell file loads through
the existing table and spill path. **Acceptance:** load time for `question1agg.data` is
within about 1.5× of loading the same rows exported as CSV (measured locally, not in CI,
because the corpus can't be committed).

## 5. User-facing surface (sdata)

All three references must be updated in the same change (CLAUDE.md rule):

- **design.md:** a new "C4.5 / C5.0 Files" subsection in §4.1; extensions in §4.4; the
  `USE` row (pairing, read-only, and `/TYPES=` as the override for discrete columns);
  `/FMT=` value lists for `USE`/`SAVE`; `--infmt`/`--outfmt` in §7; and an update to the
  §8.5 "additional formats" line.
- **HELP** (`src/sdata-help.adb`): the USE topic, the `-u`/`-s` CLI lines, and
  `/FMT=` lists. Regenerate `tests/expected/help_all.out`.
- **Man page:** `/FMT=`, the file-formats text, and CLI options.
- **Parser** (`src/parser/sdata-parser.adb`): accept `C5`/`C45` for `USE /FMT=`, including
  the per-dataset form; reject them for `SAVE` and `TABLES /SAVE` with "C5 format is
  read-only". Update the "must be CSV, ODF, or OOXML" messages.
- **CLI** (`src/sdata_main-parse_command_line.adb`): `c5` for `--infmt`, rejected for
  `--outfmt`; `-u`/`-s` stay file arguments, and `-u x.data` follows the §4.1 extension rule.
  *(Separate pre-existing discrepancy: the man page describes `-u`/`-s` as aliases of
  `--infmt`/`--outfmt`, contradicting design.md §7. Report it, but fix it separately.)*
- **ADR:** sdata ADR-085, "C4.5/C5.0 read-only input format", and an sdata-core ADR in
  `docs/decisions/` for the new reader and enum value.

## 6. Testing

Synthetic fixtures only, under `tests/data/`. Each item below gets an integration `.cmd`
test with expected output:

- **Target-name form:** continuous, list, `[ordered]`, `ignore`, `date`, `time`,
  escaped names and values, a `NULL` value, `?` missing, and a `"` inside a value.
- **Classic C4.5 form:** a class-value list as the first line, with `CLASS$` as the last
  column.
- **Remaining grammar:** a multi-line declaration, a `:=` attribute (skipped, note
  printed), and `label` / `timestamp` / `discrete N`.
- **Warnings:** an undeclared discrete value, non-numeric text in a continuous column,
  and short and long rows (each capped warning).
- **Error cases:** a missing `.names` file (both candidates named), a `.names` syntax
  error, and `SAVE /FMT=C5` (parse error).
- **Interaction with existing options:** `/TYPES=` turning a discrete column into an
  integer column, plus `/MISSING=`, `/SKIP=`, `/MAXROWS=`, and a multi-file merge
  combining a C5 dataset with a CSV.
- **Extension rule:** `.data` with a partner is read as C5; `.data` without one is read
  as CSV (regression guard); `/FMT=CSV` beats an existing partner; `/FMT=C5` with no
  partner gives an error.
- **Long names:** a name over 64 characters is cut with a warning, and two names that
  cut to the same prefix get distinct tails.
- **CLI:** `-u file.data` (extension rule) and `--infmt=c5`.

Gate: sdata-core `alr build` and `tests/run-tests.sh`; `make check` in sdata **and**
data-vandal; `docs/api/reference.html` regenerated if a public `.ads` changes (the new
`File_IO.C5` spec counts if it is public-contract). The 1.5× load check in §4.5 runs
locally against the corpus.

## 7. Process notes

- SSD tracking: add an entry to **both** `sdata/.ssd/current.yml` and
  `sdata-core/.ssd/current.yml` (sdata-core ADR-0009).
- Versions: a minor bump of sdata-core under its own conventions; update
  `sdata_core = "^X.Y.Z"` in both consumers' `alire.toml`; bump sdata via
  `scripts/bump-version.sh`; and bump the `ref:` in sdata-core's `consumer-tests.yml` after
  the sdata release.
- Changes go through a PR to `main` in each repository (rulesets enforce this).

## 8. Left to the builder

- The internal structure of `File_IO.C5`, and whether its spec is part of the public
  reference.
- Whether to make the existing CSV/ODS/XLSX extension checks case-insensitive while
  touching that switch.
- Whether to support line-wrapped data cases or reject them with an error.
- Exact warning and note wording, as long as it follows the existing message styles.

## 9. Related follow-ups (out of scope, found while designing)

- **`COLn` names undocumented:** the `COLn` / `COLn$` names that headerless CSV and blank
  spreadsheet header cells receive are documented nowhere (design.md, the man page and
  HELP). The user wants this documented. Possibly also add a `USE /PREFIX=` option to
  replace the hard-coded `COL`, which appears in the CSV, ODF and OOXML readers.
- **Merge rejects `/HEADER=`:** a multi-file `USE` rejects `/HEADER=`, so a headerless
  pair such as NIPS-2003 `x_train.data` + `x_train.labels` needs `OPTIONS HEADER NO` /
  `OPTIONS CSVDLM " "` instead.
- **Slow wide merge:** a positional merge of a wide file with a narrow one is
  pathologically slow. ARCENE: 100 × 10,000 data + 100 × 1 labels ran for more than 3
  minutes, against 4 s for the data file alone.
- **Man page `-u`/`-s`:** the man page describes `-u`/`-s` as `--infmt`/`--outfmt` aliases,
  contradicting design.md §7.
- **Label files are not C5:** `.labels` companion files (NIPS-2003 format) are not part
  of C5. Read them separately as needed (user decision).
