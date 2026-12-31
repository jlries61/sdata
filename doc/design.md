# Data Command Interpreter Specification

## 1. INTRODUCTION

### 1.1 Overview

This document specifies a command interpreter modeled on Systat BASIC that operates on a two-dimensional table residing either in memory or an external file. The interpreter shall be written in Ada and compilable with any recent version of GNU GNAT on any platform upon which it runs. The language shall be entirely case insensitive.

Key Requirements:

- No hard memory or dimensional constraints.
- Nesting of *FOR* loops, other block structures and parentheses is limited to 250 levels by default (*--max-nesting*; far beyond real scripts, and safely inside the default 8 MB stack). Deeper input is rejected at parse time with `Error: expression or block nested too deeply (limit 250 levels)` (`expression nested too deeply` for a *SELECT* filter); an interactive session discards the line and continues. Should the stack still be exhausted by some other path, the script stops with `Error: expression or block nested too deeply (out of stack space)`.
- Can run as stand-alone text-based application or embedded in a larger system.
- External libraries must be freely available and compatible with proprietary software.
- Code must be modular, readable, maintainable, and well-documented.
- No copyrighted code may be copied into the generated code base.

### 1.2 BW BASIC Compatibility

Unless otherwise specified, the commands and functions listed shall be implemented as specified in the documentation for Bywater BASIC 3.20, but deviations are allowed when necessary. Bywater commands and functions not listed in this document shall not be supported.

## 2. DATA MODEL

### 2.1 The Internal Table

The interpreter operates on a two-dimensional table containing any number of rows (records) and columns (variables). The table may reside in memory if small enough, or in an external file with an in-memory cache.

Memory Management:

- Maximum in-memory table size, measured in cells (rows × columns): set by *-m* command line option or *OPTIONS MAXINTAB* (default 20,000,000 cells, roughly 1.1 GB; larger tables spill to disk).
- External file storage: used when the table exceeds the maximum in-memory cell count.
- Cache size: derived from the same cell-count limit, but never less than a single row.
- Implementation details: format and properties of external file and cache are implementation-defined.

**Column Ordering:** Permanent variables (including arrays) shall appear as columns in the internal table in the order in which they were created.

### 2.2 Data Types

Three data types shall be supported:

#### Floating Point Numeric

IEEE 754 double precision (64-bit) on all platforms.

#### Integer

64-bit signed integer (range -9,223,372,036,854,775,808 to
9,223,372,036,854,775,807).

#### Character

- Variable-length character strings.
- Maximum length: specifiable via *–clen* command line argument (default: 256 characters).
- Truncation: If a string exceeds maximum length, a warning shall be issued and the string truncated from the right, keeping only the leftmost characters that fit.

### 2.3 Type Conversion and Mixed Mode Arithmetic

Conversion Rules:

- If an operation uses both floating point and integer values, integer values shall first be converted to their floating point equivalents. This conversion is exact for integers up to 2^53 in magnitude; integers of larger magnitude may lose low-order digits when combined with floating-point values.
- If an integer value is written to a floating point variable, it shall be converted to its floating point equivalent.
- If a floating point value is written to an integer variable, the fractional part shall be truncated (rounded toward zero).
- Arithmetic operations involving character values shall be unsupported.

### 2.4 Overflow Handling

**Integer Overflow:** Operations producing values outside the range -9,223,372,036,854,775,808 to 9,223,372,036,854,775,807 shall fail with an error message. Integer division by zero also fails with an error message; on success, integer division always produces a floating point result, never a truncated integer.

**Floating Point Overflow:** Arithmetic overflow (addition, subtraction, multiplication, exponentiation — e.g. *MAXNUM() \* 2*) does not fail; it silently produces IEEE 754 ±Infinity, regardless of the *IEEE_DIVIDE* option. Float division by zero (including *0 \*\* negative*) fails with an error message unless *OPTIONS IEEE_DIVIDE YES* is in effect, in which case it instead produces ±Infinity (or, for *0/0*, an internal NaN result that is never exposed as a value: it is converted to an error message, or — if *--ignore-math-errors* is set — a warning and a missing value). *INF(x)* tests whether *x* is ±Infinity.

**Overflow and underflow on CSV load:** A numeric CSV field whose text is finite but whose value overflows to ±Infinity (e.g. *1e309*), or has a nonzero mantissa yet underflows to 0 (e.g. *1e-400*), is stored as that IEEE value, with a warning naming the file, row, column and value. Literal *inf* / *infinity* tokens, denormal values and true zeros (*0e5*, *0.000*) do not warn.

**Typed literals:** A script may also construct these values directly, rather than only reaching them as an arithmetic result, via the typed literal forms *.i* (positive Infinity), *-.i* (negative Infinity — the ordinary unary minus operator applied to *.i*), and *.n* (NaN), either case (*.I*, *.N*). These are disambiguated from the bare missing-value literal (*.*) and from ordinary leading-dot decimals (*.5*) by requiring the *i*/*n* to immediately follow the dot with no intervening space and to be followed by a word boundary — *.info*, for instance, is unaffected and still lexes as the missing-value literal followed by a separate identifier. A *.n* literal may be assigned, stored, printed (as *NaN*), and compared (per IEEE 754, *.n = .n* is false), but using it in any arithmetic operation (+, -, \*, /, \*\*) still raises the same domain error *0/0* does — the literal is a way to *construct* NaN as a sentinel, not a way to make NaN survive computation (see ADR-057).

### 2.5 Missing Values

Representation:

- Numeric missing value: unquoted period (*.*).
- Character missing value: empty string (*""*).

Propagation Rules:

- Operations on missing values shall result in missing values.
- An empty (zero-length) character value **is** the character missing value; there is no distinct "empty string." Empty character values therefore propagate as missing through all string operations (e.g. *LEN("")* and *"" + "x"* are missing), consistent with the rule above that operations on missing values yield missing values.
- If no non-missing arguments are passed to an aggregate function, a missing value shall be returned.
- Aggregate functions shall ignore missing values when making computations.
- A missing value may be assigned to a variable or column of any type. Missing represents the absence of a value rather than a value of a conflicting type, so recoding an existing numeric column to missing in place (e.g. a sentinel such as *999* → *.*) succeeds, exactly as assigning missing to a new column does. This is distinct from a type mismatch: assigning a string to a numeric column (or vice versa) is still rejected.

Error Conditions (not missing values):

- Division by zero shall terminate the current running program with an error message.
- Attempted operations that reference non-existent array elements shall fail with an error message.
- Mathematical functions receiving invalid arguments (e.g., non-positive argument to *LOG*) shall fail with an error message.

## 3. VARIABLES AND ARRAYS

### 3.1 Variable Types

Two categories of variables are supported:

#### Permanent Variables

- Stored as columns in the internal table.
- Written to output datasets when *SAVE* command is executed.
- Unless a *HOLD* statement is in effect, permanent variables not appearing in the input dataset shall be reset to missing each time a new record is read (if *USE* statement in effect) or created (if *REPEAT* statement in effect).
- If *HOLD* statement is in effect, affected variables not in the input dataset retain their values until explicitly changed.
- If *KEEP* statement is executed, all permanent variables not listed in it shall be deleted at the last step of the next *RUN* statement.

#### Temporary Variables

- Single values (numeric or character) not saved when internal table is written to external file.
- Retained for the duration of the session until explicitly deleted (*DROP* statement) or implicitly deleted (*NEW* statement).
- Always retain their values until/unless explicitly changed.
- Maximum temporary variable count: set via command line *-t* option or *OPTIONS MAXTEMPMEM.*
- If maximum would be exceeded by creating a new variable/array or increasing array size, the statement shall fail with an error message.

### 3.2 Variable Names and Syntax

Base Variable Names:

- 1 to 64 characters.
- May contain: uppercase letters, numerals, underscores.
- May start with a letter or an underscore (e.g. *_TYPE_*, *_FREQ_*, and the *_NAME_$* column *STATS* and *TRANSPOSE* emit), but not with a numeral.
- Case insensitive.

Type Indicators:

- Character variables: base name + *\$* suffix.
- Integer variables: base name + *%* suffix.
- Floating point variables: base name only (no suffix).

Array Elements:

- Format: *arrayname(subscript).*
- Example: *TEMP(5)*, *NAME\$(3)*

Examples:

- *LENGTH* - Scalar numeric variable.
- *NAME\$* - Scalar character variable.
- *COUNT%* - Scalar integer variable.
- *FINGER_LEN(1)* - Member of a numeric array.
- *ALIAS\$(2)* - Member of a character array.

Type Compatibility:

- The type indicated by a name's suffix is fixed: a *\$* name is always character, a *%* name is always integer, and an unsuffixed name is always floating point.
- Numeric kinds interconvert on assignment (an integer value assigned to a floating-point name is promoted; a floating-point value assigned to a *%* name is truncated), but character and numeric values never interconvert.
- Assigning a character value to a numeric name (or a numeric value to a *\$* name) is therefore always an error. For example, *SET NAME = "foo"* fails because *NAME* is numeric; the character form is *SET NAME\$ = "foo"*.
- When the right-hand side of a *LET* or *SET* is a literal, this conflict is detected immediately, as the statement is entered, rather than being deferred to the next *RUN*. (When the right-hand side is a variable or expression, whose kind is not known until the data step executes, the check remains deferred to *RUN*.)

Quoted Identifiers (Backtick Form):

- A column or variable whose name collides with a reserved keyword, or contains spaces or dots, can be referenced by enclosing it in backticks (`` ` ``).
- The backtick form is accepted wherever a bare identifier is accepted (expressions, *LET*/*SET*, *PRINT*, *KEEP*/*DROP*, *RENAME*, *BY*, *ARRAY*/*DIM*, *SORT*, per-dataset *KEEP=*/*DROP=*/*RENAME=*/*IN=*).
- The identifier between backticks is taken verbatim and upper-cased on lookup, exactly like a bare identifier.
- Examples: `` `AS` `` (column named AS), `` `col with spaces` `` (column with embedded spaces).
- Empty backticks (` `` `) and unterminated or newline-containing backtick sequences are lexical errors.
- *NAMES* shows a name in backticks when it could not be typed bare, so its listing can be pasted back into a script (ADR-086): a bare name is an ASCII letter or *\_* followed by ASCII letters, digits, *\_*, *\$*, *%* or *.*, and is not a reserved keyword; an array element column *base(n)* stays bare only when a bare subscript *base(n)* reaches it (*base* is a registered array, *n* is in range and has no leading zeros), and is quoted otherwise. A name containing a backtick or a line break cannot be quoted and is shown as it is. Error messages and the headings of command output (*TABLES*, *STATS*, *DISPLAY*) show the bare name.
- When *USE* loads a dataset with column names matching reserved keywords, an advisory warning is emitted showing the backtick form to use. This warning is controlled by *OPTIONS WARNRESERVED* (default: YES).

### 3.3 Arrays

Three types of arrays are supported:

#### Permanent Arrays

- Elements are columns in the internal table
- Written to output datasets via *SAVE* command
- When written, one column created per element in consecutive columns
- Column names: array name + subscript in parentheses (e.g., *DATA(1)*, *DATA(2)*)
- Columns appear in numeric order of subscripts

#### Temporary Arrays

- Elements not written to output datasets
- Remain in memory until deleted or redefined
- Subject to the maximum temporary variable count (*-t* / *OPTIONS MAXTEMPMEM*)

#### Virtual Arrays

- Consist of one or more existing scalar variables
- Constituent variables ordered as specified in *ARRAY* statement
- All elements must be same type as specified by array name
- When creating a virtual array with *ARRAY* command, all constituent variables must already exist; otherwise statement fails with error
- May consist of permanent variables, temporary variables, or both
- Element names are aliases for constituent variable names

Array Subscripting:

- **Default:** 1-based (first element = subscript 1, second = subscript 2, etc.) .
- **Custom subscripts:** Supported for *DIM* arrays only (e.g., *DIM MONTH(0 TO 11)*, *DIM YEAR(2000 TO 2030)*).
- **Virtual arrays:** Custom subscripts not supported

Multiple Element Reference:

- Comma-delimited list of subscripts: *ARRAY(1,3,5).*
- Subscript ranges: *ARRAY(2:5).*
- Elements must already exist.

Interchangeability: Except as specified elsewhere, arrays of the three types shall be fully interchangeable in all operations.

**Error Condition:** References to non-existent array elements cause the current program to fail with an error message.

### 3.4 Variable Lifecycle

#### Creation

Variables and arrays may be created by:

- **USE command:**

  - Columns of input dataset added as permanent variables/arrays.
  - If variables/arrays with same names already exist, they are replaced.
  - If names match existing virtual arrays, those virtual arrays are undefined.

- **LET command:** Creates permanent scalar variables.

- **SET command:** Creates temporary scalar variables.

- DIM command:

  - Creates permanent or temporary arrays.
  - Elements initially filled with missing values.
  - May be modified by subsequent *LET* or *SET* statements.
  - Appending */TEMP* to *DIM* statement creates temporary array.

- **ARRAY command:** Creates virtual arrays from existing variables.

- **Function return values:** Some functions return arrays when referenced in *LET* or *SET* statements.

#### Initialization

Permanent Variables:

- Unless *HOLD* statement is in effect, reset to missing each time new record is read or created.
- If *HOLD* statement is in effect, variables not in input dataset retain values until explicitly changed.
- Variables appearing in input dataset are set to new values as each record is read (*HOLD* has no effect on these).

**Temporary Variables:** - Always retain values until/unless explicitly changed.

#### Deletion

Variables and arrays may be deleted by:

- DROP command:

  - Explicitly deletes specified variables/arrays.
  - If *DROP* lists a variable also in *KEEP* statement, variable is deleted nevertheless (modifies *KEEP* statement).
  - Individual array elements cannot be deleted.

- KEEP statement:

  - When executed, all permanent variables/arrays NOT listed are deleted at last step of next *RUN* statement.
  - If virtual array mentioned in *KEEP*, all constituent variables are retained.
  - If virtual array mentioned in *DROP*, all constituent variables are deleted along with virtual array definition.

- **Virtual array operations:** May be redefined or deleted without affecting constituent variables using *ARRAY* statement.

### 3.5 Variable Modification

#### Redefinition Rules

- Existing scalar variables and array elements may be redefined by *LET* or *SET* statements.
- **No implicit cross-class redefinition:** *LET* may not redefine an existing temporary variable, and *SET* may not redefine an existing permanent variable/column; either is an error. Recompute a variable with the verb that already owns it. To convert a name's storage class deliberately: *DROP* it (effective after the next *RUN*), then *SET* it to create a temporary variable of the same name; or *UNSET* a temporary variable, then *LET* it to create a permanent variable of the same name.
- **Temporary → Permanent via KEEP:** Listing temporary variable/array in *KEEP* statement makes it permanent.
- Existing arrays may not be redefined as scalar variables unless first deleted.
- Existing scalar variables may not be redefined as arrays unless first deleted.

#### Array Modification Restrictions

- *LET* statement may not modify individual elements of temporary array.
- *SET* statement may not modify individual elements of virtual or permanent array.
- Virtual array may be redefined by new *ARRAY* statement (no effect on constituent variables).
- Virtual array may be replaced by permanent/temporary array using *DIM* (no effect on former constituent variables).

#### Array Resizing

Arrays with numbered elements may be resized with new *DIM* statement:

- **Contraction:** Elements outside new range are deleted.
- **Expansion:** New elements filled with missing values.
- **Mixed (expand one end, contract other):** Both above rules apply.

#### Array Redefinition

Existing array may be redefined by *LET* or *SET* statement that would otherwise create new array. If array is virtual, constituent scalar variables are not modified.

### 3.6 Ranges and Literals

#### Range Notation

Two kinds of range notation are supported:

- Dash Range (table order):

  - Format: *VAR1-VAR5*
  - Includes: Named variables and any between them in the internal table, in table order.
  - Example: *CRIM-LSTAT* (*CRIM* through *LSTAT* in current internal table).

- Colon Range (numeric order):

  - Format: *VAR1:VAR10*
  - Includes: Variables between named ones in numeric order
  - Variable names must end with one or more numerals (excluding *\$*, *%*, subscript).
  - Non-existent variables are created if applicable (not needed for *DROP* statement).
  - Example: *MONTHPAY1:MONTHPAY60* (*MONTHPAY1* through *MONTHPAY60* in numeric order).

Ranges are accepted wherever a variable list is: *KEEP*, *DROP*, *ARRAY*, *DISPLAY*, *SORT*, *BY*, *STATS*, and *TRANSPOSE*'s */KEEP* and */DROP*; also in a *TABLES* request, alone, crossed or inside a parenthesised group (ADR-089, ADR-090, ADR-092); a colon range is also accepted as a function argument, e.g. *SUM(X1:X3)* (the dash form is subtraction there). A range whose ends cannot be resolved (different prefixes, no trailing number, or an undefined dash-range end) is an error.

Array Element Ranges:

- Format: *ARRAY(start:end).*
- Example: *FINGER_LEN(2:3)* (second and third members).
- Also accepted in a *TABLES* request, with integer-literal subscripts (ADR-092).

Usage with LET/SET:

- Ranges may be used to redefine array subsets.
- Size of array defined by expression must equal size of array subset being written.

#### Literals

- Numeric Literals:

  - Base ten only (may change in future versions; tracked in §8.5).
  - May be integers, floating point numbers, or E notation. An E-notation literal is always floating point (`1e3` is 1000.0, so `1e10 * 1e10` does not overflow integer arithmetic), and its mantissa may start with a decimal point (`.5e3`).
  - Missing numeric value: unquoted period (*.*).

- Character Literals:

  - Surrounded by single or double quotes.
  - The character missing value is the empty string (*""*); an empty character literal denotes missing.
  - Single-line only: a closing quote must appear before the end of the line or end of source. An unterminated string literal is a lexical error.
  - An expression may contain a literal of up to 1,048,576 characters; the value is then stored subject to the usual string-length limit (*--clen*). Where only short text fits (file names, option values, SYSTEM commands), a literal longer than 1,024 characters is an error.
  - A UTF-8 byte-order mark at the very start of a script file is ignored.

## 4. FILE I/O

### 4.1 Supported File Formats

Four file formats are supported: CSV, ODF and OOXML for both input and output, and C4.5 / C5.0 for input only.

#### CSV Files

- Character Sets:

  - Supported: ASCII, UTF-8, UTF-16, plus any other character sets supported by host system.
  - Portable guarantee: Only ASCII, UTF-8, and UTF-16 guaranteed portable between systems.

- Input (USE command):

  - Character set auto-detected by default.
  - Override with *CHARSET* option to correct wrong guesses.
  - Invalid characters for detected/specified charset: operation fails with error message.
  - Any character set the system's iconv knows is accepted by name (*iconv -l* lists them), for example *LATIN1* or *WINDOWS-1252*; input is converted to UTF-8, the encoding used internally. An unknown name is an error. *AUTO* (the default) detects a UTF-16 byte-order mark and otherwise treats the file as UTF-8 without checking it, except that a NUL byte among the first 4096 bytes is an error (the usual cause is UTF-16 saved without a byte-order mark; name it with */CHARSET=UTF-16LE* or */CHARSET=UTF-16BE*); an explicit *UTF-8* rejects malformed text. An explicit *UTF-16* takes the byte order from a byte-order mark and reads little-endian when there is none.

- Output (SAVE command):

  - Character set specified by *CHARSET* option.
  - Default: session locale, unless changed with *OPTIONS CHARSET.*
  - Characters not representable in output charset: operation fails with error message.

- Delimiters:

  - Determined by *DLM* flag on *USE* and *SAVE* commands.
  - Default: comma, unless changed by *OPTIONS CSVDLM.*
  - May be more than one character long.

- Quote Handling:

  - Embedded quotes: handled by doubling.
  - Single quotes inside double-quoted string: taken literally.
  - Double quotes inside single-quoted string: taken literally.

- Headers:

  - Governed by *HEADER* option on *USE* and *SAVE* commands (values: *YES* or *NO*).
  - Default: *YES*, unless changed by *OPTIONS HEADER.*
  - Affects spreadsheets same way as CSV.

- Line Endings:

  - Default: standard for operating system.
  - Changed via *OPTIONS TXTFMT*.

- Input (USE):

  - Attempts auto-detection if *OPTIONS TXTFMT = AUTO* (default).

- **Output (SAVE):**

  - Uses current TXTFMT setting.

- Overwrite Behavior:

  - Governed by *OPTIONS SAVEOVERWRT.*
  - Default: overwriting permitted.

#### ODF Spreadsheets

- Input (USE):

  - Multiple sheets: First sheet read unless different sheet specified in brackets after filename.
  - Example: *"multibook.ods\[sheet2\]"* - Empty rows and columns: Completely empty ones are skipped.

- Output (SAVE):

  - If sheet not specified and workbook doesn’t exist: Created with single sheet named “Sheet1”.

  - If workbook exists with single sheet: That sheet overwritten (unless overwriting disabled).

  - If specific sheet specified:

    - Sheet exists: Overwritten (unless disabled).
    - Sheet doesn’t exist: Created.

- Formulas:

  - Evaluated during read process.

  - Computed values used.

  - If formula cannot be evaluated (errors or unsupported functions):

    - Cell treated as missing value.
    - Formulas not supported for internal calculations or output (enhanced formula evaluation is tracked in §8.5).

- Merged Cells:

  - Unsupported.
  - Attempt to read spreadsheet with merged cells: fails with error message.

- Overwrite Behavior: Same as for CSV.

#### OOXML Spreadsheets

Same behavior as ODF spreadsheets (see above).

#### C4.5 / C5.0 Files

Quinlan's C4.5 / C5.0 (See5) format is **read-only**: *USE* reads it, nothing writes it. *SAVE /FMT=C5*, *TABLES /SAVE= /FMT=C5* and *--outfmt c5* are errors (ADR-085). A dataset is two files: a *names file* that declares the attributes, and a data file (*.data*, *.test* or *.cases*) of comma-separated cases.

- Selecting the format and pairing the files:

  - The names file is the data file's path with its extension replaced by *.names*. If the data file's extension is all uppercase, *.NAMES* is tried first, then *.names*; otherwise the reverse.
  - For a *.data*, *.test* or *.cases* file (extension compared case-insensitively), an **explicit** format always decides: */FMT=* on the *USE* statement or in a dataset's parenthesized options, or *--infmt* on the command line. *USE "x.data" /FMT=CSV* reads *x.data* as CSV even when *x.names* exists, which is how to read a UCI dataset whose *.names* file is a prose description.
  - Otherwise the file is read as C4.5 / C5.0 **if its names file exists**, and as CSV, exactly as for any other extension, if it doesn't. There is no fallback: a names file that does not parse is an error giving the names file, the line number and the offending text (the declaration being read, cut to about 40 characters), and nothing is loaded.
  - With an explicit C5 format and no names file, the error names both candidates tried, e.g. *C5: names file not found for "q.data" (tried "q.names", "q.NAMES")*.
  - The format is named *C5* (*/FMT=C5*, or its alias */FMT=C45*; *--infmt c5* on the command line). With an explicit C5 format (*/FMT=C5* or *--infmt c5*), an unquoted file name with no extension gets *.DATA* rather than *.CSV*.

- The names file:

  - *|* starts a comment that runs to the end of the line. Whitespace, including line breaks, separates tokens, so a declaration may span lines.
  - A backslash makes the next character literal; this is how names and values contain *, : . |*. Names and values are trimmed of surrounding whitespace and the escapes are removed.
  - An unescaped *.* ends a declaration when it is followed by whitespace, *|* or the end of the file; a *.* inside a token such as *1.5* does not.
  - The first declaration names the class, in one of two forms:
    - (a) a single name that is declared later as an attribute. That attribute is the **target**; it needs no extra column, and *USE* prints *Target attribute:* followed by its column name. A single name that matches no declared attribute is an error (it is not taken as a one-value class list).
    - (b) a comma-separated list of class values (classic C4.5). The class is the last field of each case and becomes an extra, final character column named *CLASS$*, whose values are checked against the list. If an attribute already has that name, the usual duplicate-name rule applies: the later column, the class, gets a numeric tail (the attribute is *CLASS$* and the class column *CLASS_2$*), with a warning.
  - Each attribute declaration has the form *name*: *type*. and becomes a column as follows:

    | C4.5 / C5.0 type | Column |
    |---|---|
    | *continuous* | floating point; name unchanged |
    | a list of values, optionally *[ordered]* | character, “$” appended; values checked against the list |
    | *discrete N* | character, “$” appended; values not checked |
    | *ignore* | character, “$” appended (the attribute **is** loaded) |
    | *date*, *time*, *timestamp* | character, “$” appended; text kept as written |
    | *label* | character, “$” appended |
    | *name* := *expression* | no column; the data file has no field for it, and one note per file lists the computed attributes that were skipped |

  - Not supported: sdata has no date or time type, so those columns are text. *[ordered]* is accepted but not used: the declared order is not kept, and sorting such a column is lexical. Computed attributes (*:=*) are not evaluated. There is no option to pair a data file with a differently named names file (copy or rename it), and no reading from zip archives.
  - *attributes included:* and *attributes excluded:* declarations are accepted and ignored, with one warning; every attribute is loaded.
  - Column names keep their spaces and punctuation; reference such a column with backticks (§3.2). A name that already ends in “$” or “%” follows the same suffix rules as a CSV header. A name longer than 64 characters, counting the appended “$”, is cut to 64 with a warning; if two cut names collide, the later one gets a numeric tail (*_2*, *_3*, … still within 64 characters and keeping the “$”) and a warning, so no column is lost.
  - A discrete column is always loaded as character. To make one integer or floating point, declare it with */TYPES=* (e.g. */TYPES="VISITS%"*). */TYPES=* names the columns as finally loaded (after any 64-character cut) and follows its usual rule: the declared type wins, and a value that cannot be represented in it becomes missing, with the capped warning.

- The data file:

  - One case per line. Fields are separated by **unescaped** commas; escapes are removed and fields are trimmed. There is **no quote processing**: *"* is an ordinary character. *|* starts a comment that runs to the end of the line, and blank lines are skipped. One trailing unescaped *.* at the end of a line is dropped (C4.5 lets a case end with a period). A case wrapped over several lines is not supported; it is reported by the field-count warnings below.
  - *?*, an empty field and *N/A* are missing in every column. *NULL* and every other declared value are stored as text. */MISSING=* adds tokens, with its usual numeric-columns-only rule.
  - A value missing from a column's declared list is kept, with a warning: at most 10 per file, then a count of all of them.
  - A non-numeric value in a continuous column becomes missing, with the usual capped warning.
  - A case with fewer fields than expected is padded with missing values, and a case with more is truncated. Each is reported by a capped warning that gives the line number. The expected count is the number of attributes that are not computed, plus one for form (b).
  - */SKIP=* and */MAXROWS=* count cases. */CHARSET=* applies to both files, with the same detection as for CSV. */HEADER=* and */DLM=* do not apply and are ignored; */NSCAN=* does not apply either (the types come from the names file) and is ignored with a note.

- Both files:

  - A line ends at LF, CRLF or a lone CR (classic Mac text), as in a CSV file; line numbers in messages count physical lines.
  - Each file is read whole into memory before it is parsed, so the limit is the file's size, not a line's: a file of 2 GiB or more is refused before it is read, with *"x.data": too large for the C5 reader (2 GiB limit)*.

**Note:** Support for other formats likely to be added in future versions (tracked in §8.5).

### 4.2 Input Operations

**USE Statement:** Reads dataset into internal table, creating permanent variables from columns.

- Type Detection:

  - First *NSCAN* records examined to determine column types (default *NSCAN* = 20).
  - After type detection, non-numeric values in numeric columns: set to missing value, warning issued.
  - Duplicate column names: Last occurrence wins, warning issued.

- Column names:

  - Taken from the header row. A CSV file read with *HEADER=NO* has none, and a header cell may be blank or give no usable name (such as a number in an OOXML header); such a column is named *COL* followed by its 1-based position (*COL1*, *COL2*, …), or another prefix chosen with *USE*'s */PREFIX=* (ADR-088).

- Error Conditions:

  - Non-existent file: fails with error.
  - File without read permission: fails with error.

### 4.3 Output Operations

**SAVE Statement:** Writes internal table to specified dataset.

- Missing Value Representation:

  - CSV files: Consecutive delimiters.
  - Spreadsheets: Empty cell.

- Error Conditions:

  - File without write permission: fails with error.
  - Non-existent target directory: fails with error.
  - Permission verification: Immediately upon statement execution, before actual write.

- **Overwrite Behavior:** Controlled by *OPTIONS SAVEOVERWRT* (default: permitted).

### 4.4 File Naming Conventions

- Format Detection by Extension:

  - *.xlsx*, *.XLSX*: OOXML Workbook.
  - *.ods*, *.ODS*: ODF Workbook.
  - *.data*, *.test*, *.cases* (any case): C4.5 / C5.0 if a names file is beside it, otherwise CSV (§4.1). Input only.
  - No extension or other extension: CSV.

- Sheet size limit: SAVE to *.xlsx* or *.ods* fails, writing nothing, if the table has more than 16,384 columns or more than 1,048,575 data rows (the Excel / LibreOffice grid is 16,384 × 1,048,576 including the header row). Use CSV for larger tables.

- Control characters: XML 1.0 cannot hold the characters U+0001–U+001F other than TAB, LF and CR, so SAVE to *.xlsx* or *.ods* removes them from text and prints one warning per file with the count.

- Unquoted Filenames:

  - Converted to uppercase.

  - Default extension appended if none present:

    - Data files (*USE*/*SAVE*): *.CSV* (*USE* with an explicit C5 format, */FMT=C5* or *--infmt c5*: *.DATA*)
    - Console output files (*OUTPUT*): *.DAT*
    - Scripts (*SUBMIT*): *.CMD*

- **Explicit Format Specification:** Format may be specified explicitly with *FMT* option on *USE* and *SAVE* commands, overriding extension-based detection. For *.data*, *.test* and *.cases* files, an explicit format (*/FMT=* or *--infmt*) also overrides the names-file rule of §4.1. *C5* is accepted on *USE* only.

### 4.5 Error Handling

- Permission Errors:

  - Attempt to read file without permission: fails with error message.
  - Attempt to write file without permission: fails with error message.

- File System Errors:

  - Non-existent input file: fails with error message.
  - Non-existent target directory for output: fails with error message.
  - Permission verification for *SAVE*/*OUTPUT*: performed immediately when statement executed.

- Character Set Errors:

  - Invalid characters in detected/specified charset (*USE*): fails with error message.
  - Characters not representable in output charset (*SAVE*): fails with error message.

- **Data Integrity:** For *SAVE* and *OUTPUT* statements, interpreter shall immediately verify:

  - Target directory exists - User has permission to create target file OR overwrite existing file.
  - If conditions not met: statement fails with error message.

## 5. EXECUTION MODEL

### 5.1 The Data Step

The interpreter operates in a “data step” model where statements are executed for each record (row) in the internal table.

Record Iteration:

- When *USE* statement is in effect:

  - Statements execute once per record read from input dataset.

- When *REPEAT* statement is in effect:

  - Statements execute n times, creating records.
  - Current record context maintained throughout execution.

Record Processing:

- Each record read or created becomes the “current record”.
- Variable values for current record accessible to all statements.
- Output record written when data step completes for that record.

### 5.2 BY Group Processing

- **Purpose:** *BY* statement divides input into blocks based on variable value combinations.

- Grouping Rules:

  - Blocks defined by consecutive records with same combination of *BY* variable values.
  - New block begins whenever ANY *BY* variable value changes.
  - Blocks with same value combination but not consecutive are treated as separate blocks.
  - Blocks need not be in sorted order.
  - Missing values in *BY* variables treated as distinct values for grouping purposes.

- **Requirements:** - A *USE* statement or an active *REPEAT* must be in effect; otherwise *BY* statement fails with error message (see the *BY* command reference, §7.1, for the exact condition).

- Functions:

  - *BOG()*: True (1) at beginning of *BY* group, false (0) otherwise.
  - *EOG()*: True (1) at end of BY group, false (0) otherwise.
  - If *BY* statement not in effect, *BOG()* behaves like *BOF()*, *EOG()* behaves like *EOF()*.

### 5.3 Control Flow

#### Nesting

- Looping Blocks:

  - *FOR*/*NEXT*, *DO*/*UNTIL*, *WHILE*/*WEND* may be nested inside each other.
  - Limited only by available stack space.
  - Running program fails with error message if it runs out of memory (user responsibility to prevent).

- Conditional Blocks:

  - *IF*/*THEN*/*ELSE* blocks may also be nested.
  - Same stack space limitations apply.

Looping blocks may also be nested inside of conditional blocks and vice versa.

#### Control Structures

- IF/THEN/ELSE:

  - Standard conditional execution.
  - May be nested.
  - *ELSEIF* supported for multi-way branching.

- FOR/NEXT:

  - Counter-controlled iteration.
  - As specified in BW BASIC documentation.

- WHILE/WEND:

  - Condition-controlled iteration.
  - Loop continues while condition is true.

- DO/UNTIL:

  - Condition-controlled iteration.
  - Loop continues until condition becomes true.
  - **Note:** Renamed from *REPEAT*/*UNTIL* (issue #63 / ADR-054) to resolve
    the keyword overload with the *REPEAT n* data-step command below.

- SELECT/CASE:

  - Multi-way branching.
  - Case-based selection.

### 5.4 Declarative, Immediate, and Deferred Statements

Every statement belongs to exactly one of three execution tiers (see ADR-003 in
`doc/adrs.md`): Declarative, Immediate, and Deferred. The command reference table
in &sect;7.1 indicates which tier each command belongs to.

- **Declarative Statements:**

  - Configure interpreter state once, immediately, rather than being scoped to
    a single record or loop iteration.
  - May appear inside *FOR*, *WHILE*, or *DO*/*UNTIL* blocks, but doing so is
    discouraged: the statement still takes effect exactly once — whenever
    execution reaches it — not once per iteration, which is easy to misread as
    per-iteration behavior. This is not a syntax error; the interpreter emits
    a warning (not an error) the first time it happens for a given statement,
    regardless of how many times the loop actually iterates.
  - Examples: *ARRAY*, *BY*, *DIM*, *DROP*, *FPATH*, *HOLD*, *KEEP*, *REPEAT*,
    *RENAME*, *RSEED*, *SAVE*, *SELECT*, *UNHOLD*, *USE*.

- **Immediate Statements:**

  - Execute at once, like Declarative statements, but do not configure state
    that shapes the data step which follows — *RUN* itself is the clearest
    example: it triggers execution of the queued (Deferred) statements rather
    than configuring anything for them to use.
  - May appear inside *FOR*, *WHILE*, or *DO*/*UNTIL* blocks like any other
    statement. Unlike Declarative statements, there is no per-iteration
    ambiguity to warn about here: an Immediate statement never claimed to be
    scoped to the record or loop iteration in the first place, so it is
    unaffected by the loop-placement warning described above.
  - Examples: *AGGREGATE*, *DIGITS*, *ECHO*, *HELP*, *NAMES*, *NEW*, *OUTPUT*,
    *RUN*, *SORT*, *STATS*, *SUBMIT*, *SYSTEM*, *TRANSPOSE*.

- **Deferred Statements:**

  - Queued between two *RUN* markers (or the start of the program and the
    first *RUN*); execute once per record when the data step runs, not when
    the interpreter first reaches them.
  - May appear anywhere, including inside loops — this is in fact the normal
    case, since the control-flow statements themselves (*IF*, *FOR*, *WHILE*,
    *DO*/*UNTIL*) are Deferred.
  - Examples: *LET*, *SET*, *PRINT*, *IF*, *DELETE* (record).

- **Statement Separation and Line Continuation:**
  - A statement ends at the end of its line, at a colon (*:*), or at the end of input. Several statements may share a line only if a colon separates them. Anything else that follows a complete statement on the same line is a syntax error (for example *PRINT 1 RUN*, or *LET X = 1 PRINT X*), except the keywords that close or continue the enclosing block (*ELSE*, *ELSEIF*, *END*, *NEXT*, *WEND*, *UNTIL*, *CASE*, *WHEN*, *OTHERWISE*). The error is *syntax error: unexpected "\<token\>" after statement at line N*.
  - A **continuation comma** is a comma followed, on the same line, only by whitespace and at most one *--* comment before the end of the line. It continues the statement onto the next physical line. Comment-only lines after it are ignored, and a line holding nothing but a comma directly after it is ignored. **A blank (whitespace-only) line ends the statement.** Continuation simply joins the lines: *PRINT 1,* followed by *RUN* is *PRINT 1 RUN*, which is a syntax error.
  - **A comma never separates statements.** A comma in the middle of a line after a complete statement is a syntax error (*unexpected "," after statement*). A comma that ends a line appends the next line to the statement, even after a complete statement and even where it would make more sense not to: *LET X = 1,* followed by *PRINT X* is *LET X = 1 PRINT X*, a syntax error. If nothing follows the comma (a blank line, or the end of the input) nothing is joined, and it is harmless.
  - **Comma-delimited grammars** (function arguments, *KEEP*/*DROP*/*RENAME*/*BY* lists, *USE* dataset lists, *PRINT*/*NOTE* arguments, where the comma is optional, and *SELECT* filter conditions) treat a comma as a separator wherever it appears, whether or not it ends a line.
  - **Comma-free positions** — the */option* loops of *USE*, *SAVE*, *TRANSPOSE*, *STATS*, *TABLES* and *DISPLAY*, the *TABLES* request list, and the *AGGREGATE* *outvar=fn(invar)* list — accept a comma only as a continuation comma. A comma in the middle of a line there is a syntax error: *unexpected "," at line N: a comma here may only end a line (continuation)*. A variable list followed by an option (*DISPLAY ID, /FIRST=2*) is such a position.
  - **Unrecognized characters.** A character that is not part of any token — anything outside identifiers, numbers, string and backtick literals, comments, whitespace, and the operator and punctuation characters — is a syntax error, *unexpected character "@" at line N* (a non-printable one is reported by its code). It is never skipped. Note that only *$* and *%* are name suffixes, so *I#* is an error, not the variable *I*.
  - In the interactive REPL a continuation comma at the end of the input prompts for the next line with *"..\> "*; a blank line at that prompt ends the statement.

### 5.5 USE and REPEAT Compatibility

A *USE* statement and a *REPEAT* statement cannot both be in effect at the same time, and no more than one of either can be in effect at the same time.

Mutual Cancellation:

- *USE* statement cancels any *REPEAT* or *USE* statement currently in effect.

- *REPEAT* statement cancels any *USE* or *REPEAT* statement currently in effect.

  - Either cancels any non-declarative statements currently in effect.

**Note:** This refers to the *REPEAT* command (specify number of records). The
*DO*/*UNTIL* loop (renamed from *REPEAT*/*UNTIL*, issue #63 / ADR-054) is an
unrelated construct and does not interact with *USE* compatibility.

### 5.6 Entry-Time Semantic Checking

Before any record is processed, sdata validates queued deferred statements. The
following checks are performed:

1. **Assignment type mismatch** — assigning a character value to a numeric name or a
   numeric value to a character (*$*) name (e.g., *LET X = "foo"* where *X* is
   numeric). The check is sound and complete when the right-hand side's type is
   statically determinable — literals, suffix-typed variables (e.g., *LET X = NAME$*
   where *NAME$* is a character column), and suffix-typed function calls all qualify.
   When the right-hand side's type is not statically known (e.g., a polymorphic
   *IF(...)* or a *.* missing literal), the check defers to runtime.

2. **Unknown function** — a function name not registered in the evaluator (e.g.,
   *LET Y = TYPO(X)*). Unknown functions formerly returned a missing value silently;
   they now cause a hard error before the data step begins.

3. **Function arity** — passing the wrong number of arguments to a known function
   (e.g., *LET Y = ABS(A, B)* when *ABS* takes exactly one argument).

4. **Undefined variable** — a variable reference that cannot be resolved against the
   current table schema, active session variables, or names introduced anywhere in
   the same deferred block. Forward references within a single deferred block are
   legal (the whole block is scanned before any check runs). References to undefined
   variables formerly returned a missing value silently; they now cause a hard error.

**When checks fire:**

- **Interactive mode:** checks 1–3 run as each deferred statement is entered at the
  prompt (entry-time fast feedback), preventing the statement from being queued.
  Check 4 (undefined variable) is deferred to the whole-block pass at *RUN* time
  because a name introduced by a later, not-yet-entered statement would otherwise
  be a false positive.
- **Batch mode:** all four checks run as a whole-block pass immediately before the
  data step executes. A violation is reported before any record is processed.

**Error severity:** All violations are hard errors; no records are processed when a
check fails.

**Sound-but-incomplete principle:** Cases whose type or existence cannot be
determined statically (e.g., a runtime-computed subscript or a variable whose type
depends on control flow) are not flagged; such cases are left to runtime rather than
risk false rejections.

**Behavior change note:** Checks 2 (unknown function) and 4 (undefined variable)
represent a change from earlier versions, where those conditions silently returned a
missing value. Programs that relied on the silent missing-value behavior for unknown
names must be updated.

**Extension to Declarative/Immediate statements (ADR-062, issue #76):** checks 2
(unknown function) and 3 (arity) also fire for *RSEED*'s seed expression, *NOTE*'s
arguments, *DIM*'s array-bound expressions, and *SAVE*'s per-target *IF=* option —
statements that evaluate a user expression immediately rather than as part of a
deferred block, and so were not covered by this section's whole-block analysis before
ADR-062. Each checks at its own dispatch point (*SAVE*'s *IF=* is checked once, when
the target is registered, not on every record). Check 4 (undefined variable) does
**not** extend to these statements — a variable referenced in, e.g., *SAVE*'s *IF=*
may legitimately be defined by a later statement before the first record is written,
the same forward-reference allowance interactive mode's entry-time check already
makes for Deferred statements.

### 5.7 Implicit RUN Before SORT/AGGREGATE/TRANSPOSE/STATS With a Pending Program

*SORT*, *AGGREGATE*, *TRANSPOSE*, and *STATS* read or replace the data table's
row content. If invoked while a deferred program is pending — either because
un-run deferred statements (*LET*, *SET*, etc.) have been queued since the
last *RUN*, or because a *REPEAT n* body is still open (its matching *RUN*
has not yet executed) — they would otherwise run against a table that program
has not yet populated, silently producing a result that reflects stale or
absent data rather than the records being generated.

Rather than rejecting this (the previous behavior, issue #66 / ADR-051), each
of these four commands now performs the equivalent of *RUN* automatically
first — announcing itself with the same *"RUN complete. N records and M
variables processed."* message an explicit *RUN* prints, immediately before
the triggering command's own output — and then proceeds with the original
command against the now-current table. There is no configuration option to
restore the old reject behavior; issue #70 / ADR-055 replaces it outright.

Both trigger conditions are checked uniformly for all four commands: a
pending deferred statement queued since the last *RUN*, or an open *REPEAT n*
body with nothing yet queued (the very first statement after *REPEAT n* is
one of these four commands). If a *REPEAT n* body is empty when the implicit
*RUN* fires (no *LET*/*SET* ever queued), the generated records have no
columns at all; a command that then references a variable name finds it
undefined (per §5.6's entry-time checking), rather than silently succeeding
against an empty row shape.

**SAVE association:** A registered *SAVE* is one-shot — it is written and
cleared by whichever commit point reaches it first, not re-written at every
subsequent commit. The implicit *RUN* an *SAVE*-with-a-pending-program
triggers does *not* consume a registered *SAVE* itself; the write is
associated with the triggering command's own result instead. For example,
*`REPEAT 4 / LET X = RECNO / SAVE "f.csv" / AGGREGATE TOTAL=SUM(X)`* (no
explicit *RUN*) writes *f.csv* with the aggregated *TOTAL*, not the
pre-aggregate per-record *X* values the implicit *RUN* produced internally.

**Note:** This refers to the *REPEAT* command (specify number of records), not
the *DO*/*UNTIL* loop (renamed from *REPEAT*/*UNTIL*, issue #63 / ADR-054) —
see §5.5's note. All other Immediate-tier commands (*OPTIONS*, *HELP*,
*DIGITS*, *ECHO*, *RSEED*, *SYSTEM*, *NAMES*, *LIST*, *DISPLAY*, *FPATH*,
*KEEP*/*DROP*/*RENAME*, *ARRAY*/*DIM*, *HOLD*/*UNHOLD*, *SUBMIT*, *OUTPUT*)
are unaffected by this section — they never read or replace the table's row
content, so no implicit *RUN* is needed before them, and they remain legal
inside a *REPEAT* body before *RUN* exactly as before.

### 5.8 Script Execution

**SUBMIT Statement:** Reads and executes commands from specified file.

- Restrictions:

  - If *SUBMIT* appears inside *IF*, *FOR*, *WHILE*, or *DO*/*UNTIL* block, a Declarative statement in the submitted file takes effect once, not scoped to each loop iteration, and triggers the same one-time warning a directly inline Declarative statement in a loop would (ADR-058) — permitted, not rejected. The warning fires once per distinct submitted file per session, not once per iteration, since the same file may be submitted many times across a loop.
  - File may contain one or more *SUBMIT* statements.

- Recursion Prevention:

  - *SUBMIT* statement that attempts to submit a file already in the current execution chain fails with error message.
  - This prevents both: - Direct recursion (A → A) - Indirect recursion (A → B → A).

- **Execution Chain:** Sequence of files currently being executed via nested *SUBMIT* statements.

## 6. INPUT/OUTPUT

### 6.1 Console Output

By default, console output is written to standard output. If an *OUTPUT* file is

specified, output is written to **both** the file and standard output, unless the *-q* flag

or *ECHO OFF* is in effect.

- Character Sets:

  - Default: System locale.

  - Override:

    - *CHARSET* option on *OUTPUT* command, or *OPTIONS CHARSET*.
    - *OPTIONS CHARSET* sets default for subsequent *OUTPUT* files but doesn’t affect currently open file.

- Line Endings:

  - Default: Standard for platform.
  - Override: *FMT* option on OUTPUT command, or *OPTIONS TXTFMT.*
  - *OPTIONS TXTFMT* sets default for subsequent *OUTPUT* files but doesn’t affect currently open file.

- Output Control:

  - *ECHO* command:

    - Enables or disables writing console output to standard output.
    - Enabled by default.

### 6.2 The PRINT Command

- **Purpose:** Output values to console.

- Syntax:

  - *PRINT \[\<value\>...\]*: Print specified values. A space or a comma between values prints one space (sdata does not tab to print zones, as Bywater BASIC does for a comma). A **semicolon** between values prints them adjacent, with nothing between them, as in Bywater BASIC; sdata does not pad numbers, so *PRINT 1; 2* prints *12* and any spacing is written explicitly (*PRINT A; " "; B*). A semicolon that ends the statement suppresses the newline, so the next output continues on the same line (Bywater BASIC also does this for a trailing comma; sdata does not); an unfinished line is ended before the *RUN complete* message. *PRINT ;* prints nothing and no newline. A semicolon has no other role in the language: it is not a statement separator (use *:*), and one after a complete statement is a syntax error.
  - *PRINT* (no arguments): Print values of all currently defined permanent variables with their names for current record.

- **Number Formatting:** Floating point values printed with precision specified by most recently issued *DIGITS* statement.

### 6.2a The NOTE Command

- **Purpose:** Output values to console immediately — the Immediate-execution counterpart to *PRINT*.

- Syntax:

  - *NOTE \<value\> [\<value\>...]*: Print specified values, with the same separator rules as *PRINT* (space or comma: one space; semicolon: adjacent; a trailing semicolon suppresses the newline). At least one argument is required — unlike *PRINT*, *NOTE* has no bare (no-argument) form, since it never has a "current record" to print permanent variables of.

- **Argument restriction:** every argument must be built entirely from temporary (*SET*) variables — a permanent (table-column) variable is rejected wherever it appears in an argument's expression, not only as a bare reference, because it has no well-defined single value outside a per-record data-step pass, which *NOTE* never has (see ADR-059 for the full rationale, including why a reducing expression like an aggregate function cannot be used as a workaround).

- **Execution:** Immediate — *NOTE* fires once, at its position in program order, before any not-yet-run deferred statement (*LET*/*SET* awaiting *RUN*). Unlike *ECHO*/*DIGITS*, *NOTE* is **not** replayed once per record when placed inside a *FOR*/*WHILE*/*DO*/*REPEAT* loop body — it always fires exactly once.

- **Number Formatting:** Same as *PRINT* — floating point values printed with precision specified by most recently issued *DIGITS* statement.

### 6.3 Interactive Mode

In interactive mode, declarative commands such as *USE*, *NAMES*, *OUTPUT*, *DIGITS*, and *ECHO* execute immediately upon entry to provide real-time feedback:

- **Prompt:** *"sdata> "* shall be used as the prompt for a new statement, and *"..> "* for a continuation line (a statement ending in a comma continues on the next line; see §5.4, Statement Separation and Line Continuation).
- **Statement Echo:** Statements shall be echoed to screen, even if console output is disabled.
- **Terminal Handling:** Any applicable terminal settings shall be handled appropriately.
- **Paging:** If output text would otherwise scroll off the screen, display a page at a time using: - Pager specified at command line, OR - Sensible default for the operating system
- **Console Control:** Interactive mode provides REPL (Read-Eval-Print-Loop) environment for command entry and immediate execution.
- **Interrupt and end of input:** When standard input is a terminal, *Ctrl-C* does not end the session. At a prompt it prints *"Use QUIT or Ctrl-D to exit."* and shows the prompt again. While a *RUN* (or a *WHILE*, *FOR* or *DO* loop within it) is executing it cancels the step, prints *"Interrupted."*, and returns to the prompt with the Data Table as it was before the *RUN*. A second *Ctrl-C* before the first has taken effect (for example while a long *SORT*, *STATS* or *SYSTEM* command that does not check for interrupts is running) ends the session with exit status 130, as *Ctrl-C* always does in batch mode and in a piped session. *Ctrl-D* on a line by itself ends the session like *QUIT*; a Windows console delivers *Ctrl-D* as a character rather than end-of-file, so there it must be followed by *Enter*.

## 7. LANGUAGE REFERENCE

### 7.1 Commands

Commands control the flow of execution, manage data, and configure the interpreter. The table below lists all supported commands alphabetically. It should be noted that while all declarative commands are to be immediately executed, not all commands to be immediately executed are declarative. Statements that are not to be immediately executed (“deferred execution statements”) become part of the program to be executed when the next RUN statement is executed.

<table>
<tbody>
<tr>
<td>Command</td>
<td>Syntax</td>
<td>Type</td>
<td>Description</td>
</tr>
<tr>
<td><em>AGGREGATE</em></td>
<td><em>AGGREGATE</em> &lt;<em>outvar</em>&gt;=&lt;<em>fn</em>&gt;(&lt;<em>invar</em>&gt;) [&lt;<em>outvar</em>&gt;=&lt;<em>fn</em>&gt;(&lt;<em>invar</em>&gt;)...]</td>
<td>Immediate Execution</td>
<td>Collapse the data table to one row per active <em>BY</em> group, computing an aggregate function for each <em>outvar</em>. With no active <em>BY</em>, the whole table is one group. <em>fn</em> is any registered aggregate function (<em>SUM</em>, <em>MEAN</em>, <em>STD</em>, <em>VAR</em>, <em>MIN</em>, <em>MAX</em>, <em>N</em>, <em>NMISS</em>, <em>NDISTINCT</em>, <em>GMEAN</em>, <em>HMEAN</em>, <em>MEDIAN</em>, <em>PCTL</em>); non-aggregate functions are rejected at parse time. An aggregate function accepts a character input only if its dispatch metadata permits it (currently only <em>N</em>, <em>NMISS</em> and <em>NDISTINCT</em>). <em>invar</em> may be a scalar column, a whole array (the output is an array with the input's bounds, computed element-wise), or an array element such as <em>x(1)</em>. Every function except <em>N</em> requires an argument; <em>N()</em> with no argument yields the integer group row count. <em>PCTL(</em><em>invar</em><em>, </em><em>p</em><em>)</em> takes a second argument, the percentile <em>p</em> as an integer literal from 0 to 100 inclusive (checked at parse time); it computes the <em>p</em>-th percentile of <em>invar</em> using linear interpolation between order statistics (rank = <em>p</em>/100 &#215; (<em>N</em>-1) + 1, interpolating between the values at the adjacent integer ranks) -- the same rule <em>MEDIAN</em> already uses, generalized: <em>PCTL(</em><em>x</em><em>, 50)</em> and <em>MEDIAN(</em><em>x</em><em>)</em> always agree. As with every other aggregate function, a group with no non-missing values yields missing. The output table has the active BY variables (one row per group) followed by the outvar columns in command order. The active <em>SELECT</em> filter is respected during the group scan; if a <em>SAVE</em> is pending the result is written to it; then the active <em>SELECT</em> and <em>BY</em> are cleared. If un-run deferred statements are pending, or an active <em>REPEAT n</em> body has not yet reached its matching <em>RUN</em>, AGGREGATE performs an implicit <em>RUN</em> first (see §5.7), then proceeds. <em>AGGREGATE</em> groups by BY-key value directly (not by scanning for physically consecutive rows), so equal BY-key values are always grouped together even if they were non-adjacent in the input -- this does not depend on <em>BY</em> having sorted the table, and <em>BY</em> does not sort it (see the <em>BY</em> row below and §5.2).</td>
</tr>
<tr>
<td><em>ARRAY</em></td>
<td><em>ARRAY </em>&lt;<em>array name</em>&gt; [&lt;&gt;...]</td>
<td>Declarative</td>
<td>Create a virtual array consisting of the variables specified (comma delimited list). Specifying the array name without the list undefines any virtual arrays by that name (but not any actual arrays). Issuing the command only lists the virtual arrays currently defined. Virtual arrays may be referenced in exactly the same ways as actual arrays created by the <em>DIM</em> command. If an actual array with the name specified already exists then the command shall fail with an error message. If a virtual array with the name specified exists then the new definition shall replace the old one. All variables constituting the new array must exist and must be of the same type.</td>
</tr>
<tr>
<td><em>BREAK</em></td>
<td><em>BREAK</em> | <em>BREAK WHEN</em> &lt;<em>boolean-expr</em>&gt;</td>
<td>Deferred Execution</td>
<td>Pause execution and enter the interactive debug inspection prompt. <em>BREAK</em> always pauses; <em>BREAK WHEN</em> &lt;<em>expr</em>&gt; pauses only when the condition is true. Valid only inside a data step (deferred context); ignored in immediate mode. When paused, the inspection prompt accepts <em>PRINT</em> &lt;<em>expr</em>&gt; (evaluate and display any expression), <em>RECORD n</em>/<em>+n</em>/<em>-n</em> (load or move to a record in the inspection view), <em>CONTINUE</em>/<em>C</em> (resume from the paused point), <em>STEP</em>/<em>S</em> (resume to the next record, then pause again), and <em>RUN</em> (resume to completion with no further automatic pausing). In non-interactive mode (stdin not a TTY), <em>BREAK</em> emits a trace line to stderr and continues automatically without waiting for input.</td>
</tr>
<tr>
<td><em>BY</em></td>
<td><em>BY</em> [&lt;<em>varname</em>&gt;...]</td>
<td>Declarative</td>
<td>Divide the input into blocks defined by the combination of variable values. An empty <em>BY</em> statement cancels any <em>BY</em> statement currently in effect. A new <em>BY</em> statement overrides any <em>BY</em> statement currently in effect. Blocks are defined by consecutive records with the same combination of <em>BY</em> variable values. A new block begins whenever any <em>BY </em>variable value changes, even if a previous block had the same combination of values. The blocks need not be in sorted order. Missing values in the named variables shall be treated as distinct values for grouping purposes. Each named variable must be an existing column; an undefined name (for example, a dropped type suffix) is rejected with an <em>undefined variable</em> error rather than establishing a spurious single group. If no <em>USE</em> statement is in effect and no <em>REPEAT</em> is active then a <em>BY</em> statement shall fail with an error message.</td>
</tr>
<tr>
<td><em>DELETE</em></td>
<td><em>DELETE</em></td>
<td>Deferred Execution</td>
<td>Delete the current record and start processing the next record.</td>
</tr>
<tr>
<td><em>DIGITS</em></td>
<td><em>DIGITS n</em></td>
<td>Declarative</td>
<td><p>Sets the maximum number of decimal places to display (default = 5). This governs <em>PRINT</em>, the <em>LIST</em>/<em>DISPLAY</em>/<em>NAMES</em>/<em>STATS</em>/<em>TABLES</em> output, and the <em>STR$</em>/<em>NUM$</em> conversion functions. It does not affect values written by <em>SAVE</em> or <em>OUTPUT</em>, which are governed independently by the <em>DECIMALS=</em> option (see <em>OUTPUT</em>) or, when that option is omitted, by round-trip precision. <em>n</em> must be a non-negative integer; there is no explicit upper bound enforced.</p></td>
</tr>
<tr>
<td><em>DIM</em></td>
<td><em>DIM</em> &lt;<em>arrayname</em>&gt; <em>([</em>&lt;<em>lower</em>&gt; <em>TO ] </em>&lt;<em>upper&gt;)</em> [<em>/TEMP</em>]</td>
<td>Declarative</td>
<td>Declares a real array, saved to the output dataset as a set of subscripted variables unless <em>/TEMP</em> is appended, in which case it is a temporary array not written to output datasets. Omitting <em>lower</em> defaults it to <em>1</em>; a reversed range (<em>lower</em> greater than <em>upper</em>) fails with an error message. Re-issuing <em>DIM</em> against a name that already names a <em>real</em> array of matching temporary/permanent status resizes it in place: elements still within the new bounds keep their existing data, and elements that fall outside the new bounds are dropped. A <em>DIM</em> that would change an existing real array's temporary status fails with an error message, as does a <em>DIM</em> naming an existing virtual array (see <em>ARRAY</em>). A <em>DIM</em> whose generated element names collide with a pre-existing plain scalar variable is not separately checked.</td>
</tr>
<tr>
<td><em>DISPLAY</em></td>
<td><em>DISPLAY</em> [&lt;<em>varname</em>&gt;...] [<em>/</em> [<em>FIRST=</em>&lt;<em>n</em>&gt;] [<em>LAST=</em>&lt;<em>n</em>&gt;] [<em>BY=</em>&lt;<em>varname</em>&gt;...]]</td>
<td>Immediate Execution</td>
<td>Show the current Data Table as a boxed, one-row-per-record table (SAS PROC PRINT-style: an <em>Obs</em> column plus one right-justified column per numeric/integer variable and one left-justified column per character variable, with header and rule lines). With no arguments all columns are shown; with a variable list only those columns appear. Column ranges are supported (e.g. <em>DISPLAY A-Z</em>). Respects any active <em>SELECT</em> filter. <strong><em>/FIRST=&lt;n&gt;</em></strong> prints only the first <em>n</em> records; <strong><em>/LAST=&lt;n&gt;</em></strong> prints only the last <em>n</em>; the two may be combined in one statement, in which case the printed rows are the <strong>union</strong> of "the first <em>n</em>" and "the last <em>n</em>" (deduplicated when the two ranges overlap or together cover the whole table, with no separator between the two blocks) — each option may still only be given once, and a repeated <em>/FIRST=</em> or <em>/LAST=</em> is a parse-time error. <em>n</em> larger than the actual row count clamps to however many rows exist rather than raising an error. <strong><em>/BY=&lt;varname&gt;...</em></strong> sorts the printed order by one or more variables, which need not be among the columns actually displayed — ascending only, ties broken by original row order for a deterministic result; a named variable that doesn't exist is a runtime error. <em>/BY=</em> is applied before <em>/FIRST=</em>/<em>/LAST=</em> (sort, then truncate). None of these options touch the Data Table, the active <em>SELECT</em> filter, or any subsequent command — they affect only what this one <em>DISPLAY</em> prints. The <em>Obs</em> column always shows each printed row's real logical position (its place in the active <em>SELECT</em>-filtered order), never a renumbering of the sorted/truncated display order. A name that is not a column of the table is an error.</td>
</tr>
<tr>
<td><em>DO</em>/<em>UNTIL</em></td>
<td></td>
<td>Deferred Execution</td>
<td>Post-test loop, as specified in the BW BASIC documentation (there spelled <em>REPEAT</em>/<em>UNTIL</em>; renamed here by issue #63 / ADR-054 to resolve the keyword overload with the <em>REPEAT n</em> data-step command above).</td>
</tr>
<tr>
<td><em>DROP</em></td>
<td><em>DROP</em> &lt;&gt;...</td>
<td>Declarative</td>
<td>Prevent one or more permanent variables from being retained after the next <em>RUN</em> statement is executed. The affected variables may not be referenced after they given in a <em>DROP</em> statement, but may be redefined with a <em>LET</em> or <em>SET</em> statement. Individual array elements cannot be deleted. Once given, a <em>DROP</em> statement may only be canceled by deleting it. A <em>DROP</em> statement that lists a variable that does not exist as a permanent (table column) variable — including a temporary (<em>SET</em>) variable, which <em>DROP</em> cannot remove; use <em>UNSET</em> instead — shall fail with an error message.</td>
</tr>
<tr>
<td><em>ECHO</em></td>
<td><em>ECHO</em> &lt;<em>ON</em> | <em>OFF</em>&gt;</td>
<td>Immediate Execution</td>
<td>Enable or disable the writing of console output to standard output. Enabled by default.</td>
</tr>
<tr>
<td><em>FOR</em>/<em>NEXT</em></td>
<td><em>FOR</em> &lt;<em>var</em>&gt; <em>=</em> &lt;<em>start</em>&gt; [<em>TO</em>] &lt;<em>end</em>&gt; [<em>STEP</em> &lt;<em>step</em>&gt;] ... <em>NEXT</em> [&lt;<em>var</em>&gt;]</td>
<td>Deferred execution</td>
<td><em>start</em>, <em>end</em>, and <em>step</em> are each evaluated exactly once, at loop entry; changing a variable referenced in <em>end</em> or <em>step</em> from inside the loop body has no effect on the already-computed bounds. The <em>TO</em> keyword is optional and has no effect on parsing either way. <em>step</em> defaults to <em>1</em> if <em>STEP</em> is omitted; a negative <em>step</em> counts down. A <em>step</em> of <em>0</em> causes the loop to execute zero times (it does not loop forever). The loop is pre-tested like <em>WHILE</em>, not execute-at-least-once: if <em>start</em> already fails the entry condition (e.g. <em>FOR I = 10 TO 1</em> with the default <em>STEP 1</em>), the body executes zero times. The optional variable name after <em>NEXT</em> is not checked against the loop's control variable; it may name a different variable, or be omitted, with no error either way. The control variable is always a numeric (floating point) permanent variable, even when <em>start</em>/<em>end</em>/<em>step</em> are integer literals, and after the loop ends it retains the first out-of-range value rather than being reset.</td>
</tr>
<tr>
<td><em>FPATH</em></td>
<td><em>FPATH</em> [&lt;<em>path</em>&gt;] <em>/ </em>[<em>OUTPUT</em> | <em>SAVE</em> | <em>SUBMIT</em> | <em>USE</em>]</td>
<td>Declarative</td>
<td>Set the default directory for input/output commands. <em>FPATH</em> without argument or flags resets all default directories to the current working directory. <em>&lt;path&gt;</em> is the relative or absolute path to the new default directory. If quoted, then it shall be taken literally. Otherwise, it will be taken as an expression signifying the path name to be used. The flags specify the command for which the default directory is to be set or unset. If <em>&lt;path&gt;</em> is not specified, then the existing relevant default directories shall be reset to the current working directory. Multiple commands may be specified with a comma-delimited list. If no flag is specified, then the default directory is set or unset for all commands.</td>
</tr>
<tr>
<td><em>HELP</em></td>
<td><em>HELP</em> [<em>command <em>| </em>/ALL</em>]</td>
<td>Immediate Execution</td>
<td>Display online help for the given command. If no command is given, then list the supported commands together with instructions on how to get help for individual commands and functions. <em>HELP /ALL</em> prints <em>HELP</em> for all commands and functions. </td>
</tr>
<tr>
<td><em>HOLD</em></td>
<td><em>HOLD </em>[&lt;<em>varname</em>&gt; ... ]</td>
<td>Declarative</td>
<td>By default, permanent variables are initialized to missing immediately before a new record is read in. This command disables this behavior for the variables named; or for all permanent variables if none are listed. A new <em>HOLD</em> statement cancels any previously issued.</td>
</tr>
<tr>
<td><em>IF</em>/<em>THEN</em>/<em>ELSE</em>/<em>ELSEIF</em>/<em>END IF</em></td>
<td></td>
<td>Deferred Execution</td>
<td>Standard conditional execution, extending Bywater BASIC's single-line <em>IF value THEN line1 [ELSE line2]</em> form with a multi-line block form terminated by <em>END IF</em> and multi-way branching via <em>ELSEIF</em>. May be nested. Also usable as a three-argument function, <em>IF(condition, true_value, false_value)</em>, returning <em>true_value</em> when <em>condition</em> is non-zero/non-empty, else <em>false_value</em>. <strong>Whether a single-line <em>THEN</em>-clause's <em>ELSEIF</em>/<em>ELSE</em> may reach across a following physical line depends on execution mode</strong>: a script file (run directly or via <em>SUBMIT</em>) is parsed as one continuous token stream from the start, so <em>ELSEIF</em>/<em>ELSE</em> on the next line chains normally with no special marking. The interactive REPL instead submits and executes each line as soon as it is typed, so once a single-line <em>THEN</em>-clause is entered it is already a complete statement — a following <em>ELSEIF</em>/<em>ELSE</em> is parsed as a new, unrelated statement and (having no meaning outside an open block) is rejected — <em>unless</em> the <em>THEN</em>-clause's own line ends with a continuation comma (&sect;5.4; ADR-072), which tells the REPL to buffer the next line together with it before parsing, restoring the same chaining a script file gets for free. Only the block form — <em>THEN</em> left bare, with nothing else on that line — is REPL-friendly by construction: it always signals an incomplete statement awaiting <em>ELSEIF</em>/<em>ELSE</em>/<em>END IF</em> and is what the interactive REPL's continuation prompt keys on, regardless of execution mode. Use the block form whenever <em>ELSEIF</em> or <em>ELSE</em> is needed and REPL-friendliness matters:<pre>IF AGE &lt; 18 THEN
  LET STATUS$ = "MINOR"
ELSEIF AGE &lt; 65 THEN
  LET STATUS$ = "ADULT"
ELSE
  LET STATUS$ = "SENIOR"
END IF</pre></td>
</tr>
<tr>
<td><em>INSERT</em></td>
<td><em>INSERT</em> [ &lt;<em>line</em>&gt; | <em>$</em> ]</td>
<td>Immediate Execution</td>
<td>Set the program-buffer insertion point so subsequently entered deferred statements are inserted there instead of appended. <em>INSERT 0</em> inserts before the first line; <em>INSERT n</em> inserts after existing line <em>n</em>; <em>INSERT $</em> (or bare <em>INSERT</em>) appends at the end (the default). The cursor is sticky: it persists across <em>RUN</em> and advances as lines are inserted; <em>NEW</em> or another <em>INSERT</em> resets it. A line number past the end warns and clamps to the end; a negative line number is rejected with a warning. Only meaningful in interactive (REPL) mode.</td>
</tr>
<tr>
<td><em>KEEP</em></td>
<td><em>KEEP</em> [&lt;<em>varname</em>&gt;...]</td>
<td>Declarative</td>
<td>Specifies which variables will be retained after the next <em>RUN</em> statement is executed. If no variables are specified, then any <em>KEEP</em> statement currently in effect will be canceled and all permanent variables not already deleted shall be retained. Individual array elements may not appear in a <em>KEEP</em> statement. A <em>KEEP</em> statement that lists variables that either do not exist or have been deleted with a <em>DROP</em> statement shall fail with an error message.</td>
</tr>
<tr>
<td><em>LET</em></td>
<td></td>
<td>Deferred Execution</td>
<td><p>Assign the value of <em>expression</em> to <em>variable</em>, creating a permanent column in the table if it does not already exist. Unlike Bywater BASIC, the <em>LET</em> keyword is mandatory (it may not be omitted) and only a single variable may be assigned per statement.</p>
<p>Defines permanent variables (those in the internal table) only. A <em>LET</em> statement that writes to an existing temporary variable shall fail with an error message; use <em>SET</em> to recompute it, or <em>UNSET</em> it first to redefine it as permanent under the same name.</p></td>
</tr>
<tr>
<td><em>LIST</em></td>
<td></td>
<td>Immediate Execution</td>
<td>Display the numbered contents of the program buffer (deferred statements queued for the next <em>RUN</em>); unlike Bywater BASIC's <em>LIST line1 [- line2]</em>, <em>LIST</em> takes no arguments and always shows the whole buffer. If the buffer is empty, reports that fact. See also <em>DISPLAY</em> to show Data Table records, <em>REMOVE n[-m]</em> to remove program buffer entries, and <em>INSERT [n|$]</em> to set where new statements are inserted.</td>
</tr>
<tr>
<td><em>NAMES</em></td>
<td><em>NAMES</em></td>
<td>Immediate Execution</td>
<td>Display the names of the currently defined variables, listing permanent and temporary variables separately. A name that could not be typed bare in a script (one containing spaces, a reserved keyword, a name starting with a digit) is shown in backticks, e.g. <code>`REGISTRATION GENDER$`</code>, so the listing can be pasted back as input (see Quoted Identifiers, &sect;3.2; ADR-086).</td>
</tr>
<tr>
<td><em>NEW</em></td>
<td><em>NEW</em> [<em>/ PROGRAM</em>]</td>
<td>Immediate Execution</td>
<td>Clear the Data Table, all variables, and the queued program; also reset the active <em>SELECT</em> record filter and <em>BY</em> grouping. In addition, any declarative statements in effect, except for <em>OUTPUT</em>, are canceled. The <em>/PROGRAM</em> option clears only the queued program, leaving the Data Table, all variables, the active <em>SELECT</em> filter, and <em>BY</em> grouping untouched — useful for discarding not-yet-run statements without losing the current dataset or session state. In interactive (REPL) mode this also resets the <em>INSERT</em> cursor, matching bare <em>NEW</em>'s existing effect on it. See &sect;5.7 for how "the queued program" differs between batch and interactive mode.</td>
</tr>
<tr>
<td><em>OPTIONS</em></td>
<td><em>OPTIONS</em> [<em>key value</em>]</td>
<td>Immediate Execution</td>
<td>Set or display runtime options. With no arguments, lists all current option values. Notable keys: <em>MAXINTAB n</em> (max in-memory table cells; 0 = unlimited), <em>MAXTEMPMEM n</em> (max temporary variables; 0 = unlimited), <em>CSVDLM delim</em> (CSV field delimiter), <em>HEADER YES|NO</em> (CSV header row; default YES), <em>SAVEOVERWRT YES|NO</em> (overwrite on SAVE; default YES), <em>TXTFMT AUTO|LF|CRLF|CR</em> (CSV line ending; default AUTO), <em>CHARSET name</em> (default character set for output — <em>SAVE</em> and <em>OUTPUT</em>: AUTO, or any name the system's iconv knows — see <em>iconv -l</em>; an unknown name is an error; <em>USE</em> does not inherit it and auto-detects unless given its own <em>/CHARSET=</em>), <em>IEEE_DIVIDE YES|NO</em> (float /0 → ±Inf; default NO), <em>SHELLTIMEOUT n</em> (SYSTEM/SHELL timeout in seconds; 0 = unlimited; reset by NEW), <em>PROGRESS YES|NO</em> (emit record-count progress on stderr for long USE/RUN/SORT runs; default NO), <em>JOIN_WARN_THRESHOLD n</em> (Cartesian product warning threshold for /JOIN merges; default 1,000,000; 0 = disable), <em>WARNRESERVED YES|NO</em> (warn when a loaded column name matches a reserved keyword; default YES), <em>DEBUG n</em> (verbosity level for --debug mode, 0 to 3; 0 = off). A value outside those listed (for example <em>HEADER MAYBE</em>, <em>TXTFMT XYZ</em>, <em>DEBUG 99</em>, or an empty <em>CSVDLM</em>) is an error and leaves the option unchanged; it is never silently treated as a default. The same holds for the <em>/FMT=</em>, <em>/HEADER=</em>, <em>/DLM=</em> and <em>/CHARSET=</em> flags of <em>USE</em>, <em>SAVE</em>, <em>OUTPUT</em> and <em>TABLES /SAVE</em>, and an unknown <em>OUTPUT</em> flag is an error.</td>
</tr>
<tr>
<td><em>OUTPUT</em></td>
<td><em>OUTPUT</em> [<em>filename</em>] [<em>/ [CHARSET =</em> &lt;<em>AUTO </em>| <em>UTF-8</em> |<em> UTF-16</em> |<em> ASCII&gt;</em>] | [<em>FMT =</em> &lt;<em>AUTO</em> | <em>LF</em> | <em>CRLF</em> | <em>CR</em>&gt;] ...]</td>
<td>Immediate Execution</td>
<td>Redirect console output to a file, or cancel an existing redirection. File names shall be interpreted in the same manner as by the <em>USE</em> command, except that the file format shall be text, regardless of the extension; and the default extension shall be “.DAT”. If no file name is specified, then any <em>OUTPUT</em> statement in effect shall be canceled and console output shall be written to standard output only. The <em>CHARSET</em> option shall specify the character set to be used to write the console output (<em>AUTO </em>specifies the default character set for the session locale and is the default unless changed by <em>OPTIONS CHARSET</em>). The <em>FMT</em> option shall determine the text line ending (<em>AUTO</em> shall specify the system default and is the default).</td>
</tr>
<tr>
<td><em>PRINT</em></td>
<td><em>PRINT</em> [&lt;<em>value</em>&gt;...]</td>
<td>Deferred Execution</td>
<td>Print one or more values separated by spaces. If no arguments are given, then print the values all currently defined permanent variables with their names for the current record. Floating point values shall be printed with the precision specified by the most recently issued <em>DIGITS</em> statement.</td>
</tr>
<tr>
<td><em>NOTE</em></td>
<td><em>NOTE</em> &lt;<em>value</em>&gt;[, &lt;<em>value</em>&gt;...]</td>
<td>Immediate Execution</td>
<td>Immediate-execution counterpart to <em>PRINT</em>: print one or more values separated by spaces. At least one argument is required. Every argument shall be built entirely from temporary (<em>SET</em>) variables — a permanent (table-column) variable is rejected wherever it appears, since it has no single value outside a per-record data-step pass. Fires once, at its position in program order; unlike <em>ECHO</em>/<em>DIGITS</em>, not replayed once per record when placed inside a loop body. Floating point values shall be printed with the precision specified by the most recently issued <em>DIGITS</em> statement.</td>
</tr>
<tr>
<td><em>QUIT</em>|<em>END</em></td>
<td></td>
<td>Immediate Execution</td>
<td>Exit the interpreter immediately. Unlike Bywater BASIC — where <em>QUIT</em> exits to the operating system but <em>END</em> only terminates the running program and returns to the BASIC prompt — <em>END</em> is initially an alias for <em>QUIT</em> here: both exit the interpreter.</td>
</tr>
<tr>
<td><em>REM</em></td>
<td></td>
<td>Immediate Execution</td>
<td>Remark: the remainder of the line is a comment and has no effect.</td>
</tr>
<tr>
<td><em>REMOVE</em></td>
<td><em>REMOVE</em> &lt;<em>line</em>&gt; [<em>-</em> &lt;<em>line</em>&gt;]</td>
<td>Immediate Execution</td>
<td>Delete an inclusive range of lines from the program buffer (a single <em>line</em> deletes just that line). If the buffer is empty, or if either line number is out of range, or the range is reversed (first line greater than the second), the command prints a warning and does nothing — no partial deletion occurs. Deleting lines also adjusts the <em>INSERT</em> cursor: a cursor at or after the deleted range shifts back by the number of lines removed, a cursor inside the deleted range snaps to just before it, and a cursor before the deleted range is unaffected. Only meaningful in interactive (REPL) mode. (Renamed from <em>DELETE</em> &lt;<em>line</em>&gt; [<em>-</em> &lt;<em>line</em>&gt;] by issue #63 / ADR-054, to resolve the keyword overload with the <em>DELETE</em> record-delete statement below.)</td>
</tr>
<tr>
<td><em>RENAME</em></td>
<td><em>RENAME </em>&lt;<em>oldname = newname, …&gt;</em></td>
<td>Declarative</td>
<td><p>Rename one or more variables. A renamed variable may not assigned the name of an existing variable unless it has been <em>DROP</em>ped. If the variable is permanent then it will take the new name in the output dataset if there is one.</p>
<p>Any statements following a <em>RENAME</em> statement must reference the affected variables under their new names. A numeric variable may not be assigned a character variable name and vice versa.</p></td>
</tr>
<tr>
<td><em>REPEAT</em></td>
<td><em>REPEAT</em> &lt;<em>n</em>&gt;</td>
<td>Declarative</td>
<td>Specify the number of records to be written to the internal table or output dataset; <em>REPEAT 0</em> writes none. A data step over a table that has columns but no rows (a header-only file, an empty join) likewise processes zero records. This command will cancel any <em>USE</em> statement currently in effect, and also cancels any queued deferred statements (<em>LET</em>, <em>SET</em>, etc.). Consequently, setup statements that should govern the <em>REPEAT</em> data step must be entered <em>after</em> the <em>REPEAT</em> command (the setup-after-REPEAT idiom).</td>
</tr>
<tr>
<td><em>RSEED</em></td>
<td><em>RSEED</em> &lt;<em>n</em>&gt;</td>
<td>Declarative</td>
<td>Set the random number seed to the specified value (must be a literal integer). Persists until changed. At the beginning of each session, the random number seed is set from the system time.</td>
</tr>
<tr>
<td><em>RUN</em></td>
<td></td>
<td>Immediate Execution</td>
<td>Trigger execution of the Data Step. Unlike Bywater BASIC's <em>RUN</em> (which starts or resumes execution of a stored program, optionally from a given line or file), <em>RUN</em> here takes no arguments: queued statements are validated first (assignment type mismatches, unknown functions, arity errors, and undefined variables are all reported as hard errors before any record is processed), then executed once per record. Following the execution of any statements then in effect, the internal table is written to the output dataset specified by the <em>SAVE</em> command (if there is one).  If a variable appears in both the current <em>KEEP</em> statement and a subsequent <em>DROP </em>statement, then the latter shall take precedence. Once the program is run, the numbers of records and variables are displayed. <strong>The queued program's lifetime differs between modes.</strong> In batch (script) mode, each <em>RUN</em> executes only the statements queued since the previous <em>RUN</em> (or since <em>USE</em>/<em>REPEAT</em>/<em>NEW</em>); once executed, they are consumed and will not run again. In interactive (REPL) mode, the queued program persists across <em>RUN</em> — every deferred statement entered since the last <em>NEW</em>, <em>USE</em>, <em>REPEAT</em>, or explicit <em>REMOVE</em> remains queued and is re-executed on <em>every</em> subsequent <em>RUN</em>, including statements from earlier RUNs that already executed once. This lets an interactive session incrementally build up a data step and re-run the whole thing as new statements are added, but it also means a variable set earlier in the session can reappear on a later <em>RUN</em> even after being explicitly <em>UNSET</em> in between, if the statement that (re)creates it is still queued. Use <em>NEW /PROGRAM</em> to discard the queued program (in either mode) without losing the Data Table or session variables; see <em>REMOVE</em> to discard specific queued lines instead of the whole program.</td>
</tr>
<tr>
<td><em>SAVE</em></td>
<td><em>SAVE</em> [ &lt;<em>spec</em>&gt;[<em>, </em>&lt;<em>spec</em>&gt;...]] [<em>/</em> [<em>FMT =</em> &lt;<em>CSV</em> | <em>ODF</em>|<em> OOXML</em> | <em>MSEXCEL</em>&gt;] | [<em> CHARSET =</em> &lt;<em>ASCII </em>| <em>UTF-8</em> | <em>UTF-16</em> | <em>AUTO</em> | <em>csname</em>&gt;&gt; ] | [ <em>HEADER = </em>&lt;<em>YES</em> | <em>NO</em>&gt;] [<em>DLM = </em>&lt;<em>dlmstr</em>&gt;] [<em>DECIMALS = </em>&lt;<em>N</em>&gt;]...]</td>
<td>Declarative</td>
<td>Specify the file to which the table produced by the <em>RUN</em> command will be written. The file name shall be interpreted in the same way as by the <em>USE</em> command. The column names shall be as stored in the internal table. If no file name is specified, then any <em>SAVE</em> statement in effect shall be canceled. The <em>FMT</em> option governs the output file format (<em>OOXML</em>, <em>XLSX</em> and <em>MSEXCEL</em> are equivalent, as are <em>ODF</em> and <em>ODS</em>; ADR-087). C4.5 / C5.0 is read-only: <em>FMT=C5</em> is a parse error, <em>C5 format is read-only (USE only)</em>, and <em>SAVE "x.data"</em> writes CSV. The <em>HEADER</em> option determines whether a header is written to the output file or spreadsheet. The <em>DLM</em> option sets the field delimiter on CSV files (string must be quoted). The <em>DECIMALS=N</em> option (<em>N</em> a non-negative integer; a negative or non-integer value is a parse error, <code>/DECIMALS= requires a non-negative integer</code>) controls floating-point output precision, with deliberately different mechanics per format: in <em>CSV</em>, the stored value is rounded to <em>N</em> decimal places and trailing zeros (and a bare trailing <code>.</code>) are stripped, so width varies and the file genuinely loses precision beyond <em>N</em> places; in <em>ODF</em>/<em>OOXML</em>, the full round-trip-precise value is retained in the cell (<code>office:value</code> / <code>&lt;v&gt;</code>) and a fixed <em>N</em>-decimal display number-format is attached instead, so cells always <em>show</em> exactly <em>N</em> decimals (e.g. <code>0.50</code>) with no data loss. This CSV-trims-vs-spreadsheet-fixed asymmetry is intentional: the CSV cell text <em>is</em> the data (trailing zeros are pure redundancy worth trimming), whereas a spreadsheet's stored value is untouched, so the display format's only goal is consistent, aligned presentation. <em>DECIMALS=</em> affects only finite floating-point cells; integer, character, missing, and <em>Inf</em>/<em>-Inf</em> cells are unaffected in all three formats. When <em>DECIMALS=</em> is omitted, all three writers render finite floating-point values at round-trip precision for the current numeric type (double precision per the current data model — see &sect;2.2 — up to 17 significant digits, trailing zeros trimmed); this supersedes the earlier single-precision (9-significant-digit) rendering, itself a change from the original 6-significant-digit <em>Float'Image</em> output. Variables shall be written in the order in which they appear in the internal table.<p><strong>Multi-target output:</strong> when two or more comma-separated <em>spec</em>s are given (each of the form &lt;<em>file</em>&gt;[<em>[</em>&lt;<em>sheet</em>&gt;<em>]</em>] [<em>AS</em> &lt;<em>alias</em>&gt;] [<em>(</em>&lt;<em>per-target options</em>&gt;<em>)</em>]), <em>SAVE</em> registers one output target per spec, all written at the end of the next <em>RUN</em>. The <em>AS</em> <em>alias</em> clause gives a target a short name usable with <em>WRITE</em> <em>target</em> for per-record routing; aliases must be unique within the statement, and two targets may not write the same filename. A subsequent <em>SAVE</em> replaces the current registration list; a bare <em>SAVE</em> (no arguments) cancels all pending registrations. Single-target <em>SAVE</em> retains the semantics described above; a single spec may also carry the same per-target options.</p><p><strong>Per-target options</strong> (in parentheses after a spec): <em>KEEP=</em>&lt;<em>name</em> ...&gt; writes only the named columns to this target; <em>DROP=</em>&lt;<em>name</em> ...&gt; excludes them (<em>KEEP</em> and <em>DROP</em> may not both appear for the same target); <em>RENAME=(</em>&lt;<em>old=new</em>&gt;<em> ...)</em> renames columns in this target's output projection (the in-memory table is not modified), before <em>KEEP</em>/<em>DROP</em> — the same suffix-determines-type retype rule as <em>USE</em>'s <em>RENAME=</em> applies (a change within the numeric family converts the values; a change crossing the numeric/character boundary is rejected and the entire <em>RENAME=</em> is aborted, since this is a name-suffix check only, not value parsing/formatting); <em>IF=</em>&lt;<em>expr</em>&gt; writes a record to this target only when <em>expr</em> is true (absent <em>IF=</em> means always write) — pairs naturally with <em>WRITE</em> for per-record routing to different targets; <em>USE</em> also has a per-dataset <em>IF=</em> (&sect;<em>USE</em> above) with the same expression grammar, but it tests a row as it arrives from an external input rather than a row already loaded into the internal table. Per-target <em>FMT=</em>, <em>CHARSET=</em>, <em>HEADER=</em>, and <em>DECIMALS=</em> override the statement-level option of the same name for this target only, with identical semantics (there is no per-target <em>DLM=</em>).</p></td>
</tr>
<tr>
<td><em>SELECT</em></td>
<td><em>SELECT</em> &lt;<em>expr</em>&gt;...</td>
<td><p>Declarative</p></td>
<td>Process only the subset of the data described by the comma-delimited set of boolean expressions.</td>
</tr>
<tr>
<td><em>SELECT CASE</em>/<em>CASE</em>/<em>END SELECT</em></td>
<td></td>
<td>Deferred Execution</td>
<td>Multi-way branch: evaluate <em>expression</em> once (the <em>CASE</em> keyword after <em>SELECT</em> is optional: <em>SELECT CASE expr</em> and <em>SELECT expr</em> followed by <em>CASE</em> clauses are the same statement), then execute the statement(s) under the first matching <em>CASE</em> value (or the <em>OTHERWISE</em> clause, if present and no <em>CASE</em> matches), terminated by <em>END SELECT</em>. Note the closing keyword is <em>END SELECT</em>, not <em>CASE END</em>.</td>
</tr>
<tr>
<td><em>SET</em></td>
<td><em>SET</em> &lt;<em>varname</em>&gt; <em>=</em> &lt; <em>expr</em>&gt;</td>
<td>Deferred Execution</td>
<td>Write the output of the expression to a temporary variable, which will disappear after the next <em>RUN</em> statement is executed. A <em>SET</em> statement that attempts to write to an existing permanent variable/column shall fail with an error message; use <em>LET</em> to recompute it, or <em>DROP</em> it first (effective after the next <em>RUN</em>) to redefine it as temporary under the same name.</td>
</tr>
<tr>
<td><em>SORT</em></td>
<td><em>SORT</em> &lt; <em>varname</em>&gt;...</td>
<td>Immediate Execution</td>
<td>Sort the output dataset by the variables named. Each named variable must be an existing column; naming one that does not exist (for example, a dropped type suffix such as <em>SORT N</em> for column <em>N%</em>) is rejected with an <em>undefined variable</em> error rather than silently leaving the data unsorted. If un-run deferred statements are pending, or an active <em>REPEAT n</em> body has not yet reached its matching <em>RUN</em>, SORT performs an implicit <em>RUN</em> first (see §5.7), then proceeds.</td>
</tr>
<tr>
<td><em>STATS</em></td>
<td><em>STATS</em> [<em>var</em> ...] [/<em>STATS</em>=<em>stat</em> ...] [/<em>NOPRINT</em>]</td>
<td>Immediate Execution</td>
<td>Compute summary statistics for the chosen <em>var</em> list (default: all numeric columns of the table, excluding the active <em>BY</em> variables), producing one output row per active <em>BY</em> group per variable. With no active <em>BY</em>, the whole (<em>SELECT</em>-filtered) table is one group. The output schema is: the active BY variables, then a name column <em>_NAME_$</em> holding each analysis variable's name, then one column per requested statistic. <em>/STATS=</em> lists the statistics (default <em>N MIN MEAN MAX STD</em>); any registered aggregate function is allowed (<em>SUM</em>, <em>MEAN</em>, <em>STD</em>, <em>VAR</em>, <em>MIN</em>, <em>MAX</em>, <em>N</em>, <em>NMISS</em>, <em>NDISTINCT</em>, <em>GMEAN</em>, <em>HMEAN</em>, <em>MEDIAN</em>, <em>PCTL</em>); a non-aggregate name is rejected. <em>PCTL</em> is written as <em>PCTL(</em><em>p</em><em>)</em> in the <em>/STATS=</em> list (the analysis variable is whatever the surrounding <em>var</em> list already names, one output row each, exactly like every other statistic -- <em>PCTL</em> just additionally takes the percentile <em>p</em>, an integer literal from 0 to 100, as its own argument), and the list may contain more than one <em>PCTL(</em><em>p</em><em>)</em> entry with different percentiles (e.g. <em>/STATS=N MIN PCTL(25) MEDIAN PCTL(75) MAX</em> for a five-number summary); two entries requesting the <strong>same</strong> percentile are rejected as a duplicate statistic. The output column for a <em>PCTL(</em><em>p</em><em>)</em> entry is named <em>PCTL</em><em>p</em> (e.g. <em>PCTL25</em>) rather than the bare function name, since the bare name alone would collide across multiple percentile requests; see <em>AGGREGATE</em>'s row for <em>PCTL</em>'s interpolation rule, which <em>STATS</em>'s <em>PCTL</em> shares exactly. A character variable is permitted only when every requested statistic accepts character input (currently only <em>N</em>, <em>NMISS</em> and <em>NDISTINCT</em>). A whole-array name expands to one row per element. <em>N</em> and <em>NMISS</em> columns are integer; the rest are float. The result replaces the in-memory table via build-and-swap; unless <em>/NOPRINT</em> is given, the table is printed as a boxed, one-row-per-variable summary (SAS PROC MEANS-style: a <em>Variable</em> column plus one right-justified column per requested statistic, in <em>/STATS=</em> order, with a plain <em>KEY = value</em> label line above each active <em>BY</em> group's own box) rather than the generic DISPLAY row dump. The active <em>SELECT</em> filter is respected during the scan; if a <em>SAVE</em> is pending the result is written to it; then the active <em>SELECT</em> and <em>BY</em> are cleared. If un-run deferred statements are pending, or an active <em>REPEAT n</em> body has not yet reached its matching <em>RUN</em>, STATS performs an implicit <em>RUN</em> first (see §5.7), then proceeds. Groups by BY-key value directly, not by physical row adjacency (see <em>AGGREGATE</em>'s row and §5.2). See also <em>AGGREGATE</em>.</td>
</tr>
<tr>
<td><em>SUBMIT</em></td>
<td><em>SUBMIT</em> &lt;<em>filename</em> &gt;</td>
<td>Immediate Execution</td>
<td>Read and execute the commands contained in the specified file.  If the statement appears inside an <em>IF</em>, <em>FOR</em>, <em>WHILE</em>, or <em>DO</em>/<em>UNTIL</em> block then a Declarative statement in that file is permitted but triggers the same one-time loop-nesting warning an inline Declarative statement would (&sect;5.8, ADR-058), fired once per distinct submitted file per session rather than once per iteration. The file to be executed may contain one or more <em>SUBMIT</em> statements, but a <em>SUBMIT</em> statement that attempts to submit a file that is already in the current execution chain will fail with an error message.</td>
</tr>
<tr>
<td><em>SYSTEM</em></td>
<td><em>SYSTEM</em> [<em>&lt;cmd&gt;</em>]</td>
<td>Immediate Execution</td>
<td>Execute the specified system command. If no command is given, then spawn a shell and resume the program when the shell exits. If the command is quoted, then it will be taken literally. Otherwise, it will be taken as the name of a variable or expression. Either way the result must be a character value (a non-character value, or an empty one, is an error). The command is run by the system shell (<em>/bin/sh -c</em>), so shell builtins such as <em>cd</em> and command lists (<em>a; b</em>) work; when <em>SHELLTIMEOUT</em> expires, the whole command is stopped. If execution of a system command inside of a program is desired, then use the <em>SHELL</em> function.</td>
</tr>
<tr>
<td><em>TABLES</em></td>
<td><em>TABLES</em> <em>request</em> [<em>request</em> ...] [/<em>CHISQ</em>] [/<em>MISSING</em>] [/<em>ORDER</em>=<em>FREQ</em>] [/<em>LIST</em>] [/<em>NOCUM</em>] [/<em>NOPERCENT</em>] [/<em>SAVE</em>=&lt;<em>filename</em>&gt; [/<em>FMT</em>=&lt;<em>CSV</em>|<em>ODF</em>|<em>OOXML</em>&gt;] [/<em>CHARSET</em>=&lt;<em>ASCII</em>|<em>UTF-8</em>|<em>UTF-16</em>|&lt;<em>csname</em>&gt;&gt;] [/<em>HEADER</em>=&lt;<em>YES</em>|<em>NO</em>&gt;] [/<em>DLM</em>=&lt;<em>dlmstr</em>&gt;] [/<em>DECIMALS</em>=&lt;<em>N</em>&gt;] [/<em>CHISQFILE</em>=&lt;<em>filename</em>&gt;]]</td>
<td>Immediate Execution</td>
<td>Print frequency and crosstabulation reports (SAS PROC FREQ analogue). A <em>request</em> is a single variable name (one-way table) or two or more variable names joined by <em>*</em> (crossing: <em>A*B</em> two-way; <em>A*B*C</em> multiway). Any variable in a request may also be an array name or a range (<em>A-C</em> or <em>X1:X3</em>), which stands for its variables in array order or the range's order, resolved when <em>TABLES</em> runs (ADR-089): one standing alone gives one one-way table per variable, and in a crossing the request gives one table for every combination, the leftmost factor varying slowest (with array <em>ARR</em> = <em>A B</em>, <em>ARR*X1:X2</em> is <em>A*X1 A*X2 B*X1 B*X2</em>; ADR-090). An array element <em>X(2)</em> or element range <em>X(2:3)</em> (integer literals, in the array's own subscripts) names those elements, resolved when <em>TABLES</em> runs. A group of items in parentheses stands for their variables in order: <em>A*(B C)</em> is <em>A*B A*C</em>, and <em>(A B)*(C D)</em> is <em>A*C A*D B*C B*D</em>; a group may hold names, ranges, array names and elements, but not another group or <em>*</em>, and may not be empty. After a name, <em>(</em> followed by a number is a subscript and <em>(</em> followed by a name starts a group, so <em>TABLES X (A B)*C</em> is two requests (ADR-092). Multiple requests per statement are allowed; all options apply to every request. <em>TABLES</em> is <strong>print-only</strong>: it never replaces the table, alters the PDV, flushes a pending <em>SAVE</em>, or clears <em>SELECT</em>/<em>BY</em>. The active <em>SELECT</em> filter is honored; one table set is produced per active <em>BY</em> group, grouped by BY-key value directly rather than by physical row adjacency (with no active BY the whole table is one implicit group; see <em>AGGREGATE</em>'s row and §5.2); <em>BY</em> and <em>SELECT</em> are left intact afterward. Options: <em>/CHISQ</em> requests chi-square-family statistics (see below); <em>/MISSING</em> treats missing as a valid category (default: excluded, reported as <em>Frequency Missing = N</em>); <em>/ORDER=FREQ</em> orders levels by descending frequency (default: by value); <em>/LIST</em> forces list format for two-way tables (presentation-only; no effect on statistics); <em>/NOCUM</em> suppresses cumulative columns (one-way and list forms); <em>/NOPERCENT</em> suppresses the overall cell percent. For crossings, an observation is excluded if <em>any</em> crossing variable is missing (SAS behavior), unless <em>/MISSING</em>. Output: one-way — level, Frequency, Percent, Cum Freq, Cum Percent, and a Total row; two-way (grid, default) — stacked cell Frequency/Percent/Row%/Col% plus row, column, and grand totals; multiway or two-way <em>/LIST</em> — list form (one row per observed combination, columns: crossing variables, Frequency, Percent, Cum Freq, Cum Percent). <em>/CHISQ</em> behavior by table dimension: one-way = equal-proportions goodness-of-fit (&#967;&#178; with DF = k&#8722;1); two-way = Pearson, Likelihood-Ratio, Continuity-Adjusted (2&#215;2 only, Yates), and Mantel-Haenszel chi-squares plus Phi, Contingency Coefficient, and Cram&#233;r&#8217;s V (a low-expected-count warning is printed when more than 20% of expected cell counts fall below 5); three-or-more-way = not computed (skipped with a warning). TABLES refuses to run while un-run deferred statements are pending (issue <em>RUN</em> or <em>NEW</em> first). <strong><em>/SAVE=&lt;filename&gt;</em></strong> writes the crosstab to an external dataset without disturbing the internal table — this is a direct, one-shot write, unrelated to and never interacting with the <em>SAVE</em> command or its pending-write registration (ADR-071); it requires exactly one <em>request</em> in the statement (a parse-time error otherwise), and that request must expand to a single table (a runtime error otherwise). The saved dataset has one row per observed combination (the same list-form shape §-described above, regardless of grid or <em>/LIST</em> presentation), columns: the active <em>BY</em> variables (if any), the request's crossing variable(s), then Frequency, Percent, Cum Freq, and Cum Percent — <em>/NOCUM</em>/<em>/NOPERCENT</em> suppress the same columns here as in the printed report. <em>/FMT=</em>, <em>/CHARSET=</em>, <em>/HEADER=</em>, <em>/DLM=</em>, and <em>/DECIMALS=</em> behave exactly as the identically-named <em>SAVE</em> options (so <em>/FMT=C5</em> is a parse error: C4.5 / C5.0 is read-only) and are parse-time errors without <em>/SAVE</em>; the filename is resolved the same way as the <em>SAVE</em> command's filename (relative to the active <em>FPATH</em>). When <em>/CHISQ</em> is combined with <em>/SAVE</em> for a one-way or two-way request, the computed statistics are additionally written to a second file — by default <em>&lt;filename-without-extension&gt;_chisq&lt;.ext&gt;</em>, or the name given by <em>/CHISQFILE=&lt;filename&gt;</em> (a parse-time error without both <em>/SAVE</em> and <em>/CHISQ</em>) — one row per statistic, columns: the active <em>BY</em> variables (if any), <em>Statistic$</em>, <em>DF</em>, <em>Value</em>, and <em>Prob</em> (the last two blank where not applicable, e.g. Phi/Contingency Coefficient/Cramér's V/Sample Size); no file is written for a three-or-more-way request or when chi-square could not be computed. It is a runtime error for a <em>BY</em> or crossing variable to share its name with one of the computed columns <em>/SAVE</em> would add (<em>Frequency</em>, <em>Percent</em>, <em>Cum Freq</em>, <em>Cum Percent</em>, or, for the <em>/CHISQ</em> file, <em>Statistic$</em>/<em>DF</em>/<em>Value</em>/<em>Prob</em>) — rename the variable, or drop the option that would add the colliding column (e.g. <em>/NOCUM</em>, <em>/NOPERCENT</em>). See also <em>STATS</em>, <em>AGGREGATE</em>, <em>SAVE</em>.</td>
</tr>
<tr>
<td><em>TRANSPOSE</em></td>
<td><em>TRANSPOSE</em> [/<em>KEEP</em>=<em>varlist</em>] [/<em>DROP</em>=<em>varlist</em>] [/<em>NAME</em>=<em>var$</em>] [/<em>ID</em>=<em>var</em>] [/<em>ARRAY</em>=<em>var</em>]</td>
<td>Immediate Execution</td>
<td>Reshape the data table: each column in the <em>transposed set</em> becomes one output row; each input row becomes one value column. With an active <em>BY</em>, each BY block is transposed separately into the same output table. The <em>transposed set</em> is determined by <em>/KEEP</em> and <em>/DROP</em> (combined as KEEP∖DROP; default: all non-BY columns). All columns in the transposed set must share a single type (all numeric or all character); a mixed set is an error. The output schema is: BY variables (one value per output row for that block), a name column (default <em>_NAME_$</em>, overridden by <em>/NAME=var$</em>) whose value is the original column name, and then the transposed value columns. <em>/ARRAY</em> and <em>/ID</em> are mutually exclusive; if neither is given, <em>/ARRAY=_X_</em> is implied. <em>/ARRAY=var</em> produces a long-form output: <em>var(1)..var(K)</em> where K is the maximum block row count across all blocks; shorter blocks are padded with missing values. The <em>/ARRAY</em> name's <em>$</em>-suffix must match the transposed-set type. <em>/ID=var</em> produces a wide-form output: the values of <em>var</em> become output column names (in first-encounter order across all blocks), and <em>var</em> is auto-excluded from the transposed set; sparse blocks (missing an ID value) leave that cell missing. The active <em>SELECT</em> filter is respected during the scan; a pending <em>SAVE</em> is written; then the active <em>SELECT</em> and <em>BY</em> are cleared. If un-run deferred statements are pending, or an active <em>REPEAT n</em> body has not yet reached its matching <em>RUN</em>, TRANSPOSE performs an implicit <em>RUN</em> first (see §5.7), then proceeds. Each BY block is grouped by BY-key value directly, not by physical row adjacency (see <em>AGGREGATE</em>'s row and §5.2). See also <em>AGGREGATE</em>.</td>
</tr>
<tr>
<td><em>UNHOLD</em></td>
<td><em>UNHOLD</em></td>
<td>Declarative</td>
<td>Cancel any <em>HOLD</em> statement currently in effect.</td>
</tr>
<tr>
<td><em>UNSET</em></td>
<td><em>UNSET</em> &lt;<em>varname</em>&gt;... <em>| UNSET / ALL</em></td>
<td>Immediate Execution</td>
<td>Remove one or more temporary (<em>SET</em>) variables from memory. A removed name may then be redefined as a permanent variable via <em>LET</em> (see &sect;3.5's redefinition rules) or recreated as a new temporary variable via <em>SET</em>. <em>/ALL</em> removes every currently-defined temporary variable in one statement; a variable currently held by <em>HOLD</em> is left alone, since its <em>Temp_Symbols</em> entry is a carry-over mirror of a permanent variable's value, not a genuine temporary. Because <em>UNSET</em> takes effect immediately, it acts only on variables already defined at the moment it dispatches — a still-queued (not-yet-run) <em>SET</em>/<em>LET</em> for the same name is unaffected and will (re)establish the variable normally when the queued program next runs; see the <em>RUN</em> row above for how "queued" differs between batch and interactive mode, and <em>NEW /PROGRAM</em> for discarding a stale queued program first. Naming a permanent variable (one already assigned with <em>LET</em>) is rejected with an error; use <em>DROP</em> to remove it instead (effective after the next <em>RUN</em>).</td>
</tr>
<tr>
<td><em>USE</em></td>
<td><em>USE</em> [<em>MOCK</em> | &lt;<em>spec</em>&gt;[<em>, </em>&lt;<em>spec</em>&gt;...]] [<em>/BY=</em>&lt;<em>varname</em>&gt;...] [<em>/INTERLEAVE</em> | <em>/JOIN</em> | <em>/APPEND</em>] [<em>/FMT=</em>&lt;<em>CSV</em> | <em>ODF</em> | <em>OOXML</em> | <em>C5</em>&gt;] <em>/ NSCAN =</em> &lt;<em>n</em>&gt; [<em>/MISSING=</em>&lt;<em>tokenlist</em>&gt;] [<em>/TYPES=</em>&lt;<em>collist</em>&gt;] [<em>/PREFIX=</em>&lt;<em>name</em>&gt;]</td>
<td>Declarative</td>
<td>Open a dataset for reading and display the names of the columns and the number of records. The internal table shall be overwritten with the contents of the file. Any column with a name that ends in “$” is assumed to be character. Otherwise, any column with non-numeric values in any of the first <em>n</em> rows (if there are that many) will be taken as character and “$” will be added to the name. If subsequently, a non-numeric value appears in such a column, it will be taken as missing and a warning will be issued (maximum of 10 shall be written). <strong><em>/MISSING="</em>&lt;<em>token</em>&gt;[<em>,</em>&lt;<em>token</em>&gt;...]<em>"</em></strong> declares one or more literal strings (a single quoted, comma-separated list; a token may itself contain a comma if quoted CSV-style, e.g. <em>"NA,""a,b"""</em>) that are treated as missing in place of the two built-in markers <em>""</em> and <em>"."</em>, which stay recognized regardless — <em>/MISSING=</em> only adds tokens, never replaces the built-ins. <strong>Declared tokens apply to numeric columns only.</strong> In a numeric (or integer) column a matching field is missing both during the <em>n</em>-row scan above (so a declared token never forces the column to character, unlike an undeclared anomaly) and on every subsequent row (so it is never mistaken for the "non-numeric value in a numeric column" warning above — that warning, and its 10-row cap, apply only to an <em>undeclared</em> anomaly). In a <strong>character</strong> column — one whose name carries the "$" suffix, or whose type the scan settled to character because of a genuine non-numeric value — a matching field is stored as ordinary text and is <em>not</em> treated as missing: declaring a sentinel for one column's sake must not silently discard a legitimate string value elsewhere in the same file (<em>NA</em> is both a common "no data" marker and Nebraska's postal code). A <em>USE</em> that matches at least one declared token prints one summary line, <em>Note: "&lt;file&gt;": N value(s) matched a declared MISSING token</em>, once per statement. Matching is an exact, case-sensitive comparison against the field's own text (no additional trimming, and no wildcards); the token list itself is split on a literal comma, independent of the input's own field delimiter (<em>/DLM=</em>), and each token is trimmed of surrounding whitespace the same way a header column name already is. <em>/MISSING=</em> is recognized both as a whole-statement option (this paragraph) and, like <em>/NSCAN=</em>/<em>/SKIP=</em>/<em>/MAXROWS=</em>, as a per-dataset option in a multi-file merge's parenthesized options — see below — so each merged input can declare its own token list. Applies to CSV, ODF, OOXML and C4.5 / C5.0 input alike. ODF/OOXML still have no <em>n</em>-row scan window — their type inference looks only at row 1 — but that single row-1 look gets the same non-disqualifying treatment a declared token gets from CSV's scan window: a declared-missing value on row 1 does not force the column to character. Every subsequent row's declared-missing value is recognized in a numeric or integer column exactly as CSV's is, converted to missing with no per-value warning and counted toward the one end-of-load summary line. <strong><em>/TYPES=</em></strong> declares the type of one or more columns explicitly, opting them out of type detection entirely. This is the remedy when detection guesses wrong: <em>NSCAN</em> trades speed against accuracy, and a column whose awkward value falls outside the scanned window (or whose only clue inside it is misleading) can be pinned directly instead of raising <em>NSCAN</em> for every column in the file. Two equivalent spellings are accepted: <em>/TYPES="AMOUNT,CODE$,QTY%"</em> uses the same type suffixes as a header line (&#8220;$&#8221; character, &#8220;%&#8221; integer, no suffix floating point), and <em>/TYPES=(AMOUNT=NUM CODE=CHAR QTY=INT)</em> names the types as keywords; both mean exactly the same thing. The rule for every format is one rule: <em>the column is the declared type, and a value that cannot be represented in it becomes missing, warned up to ten times per file</em> &#8212; the same treatment, and the same message, an undeclared non-numeric value in a numeric column already receives. A declared name the file does not have is an error, as is naming the same column twice. <strong>Declaring a column character renames it</strong>, because a character column&#8217;s name carries the &#8220;$&#8221;: after <em>/TYPES="CODE$"</em> the column is <em>CODE$</em>, and a <em>RENAME=</em>, <em>KEEP=</em> or <em>DROP=</em> in the same <em>USE</em> must use that name &#8212; note particularly that <em>RENAME=</em> ignores a name it cannot find rather than reporting it, so a stale reference there fails silently. Conversely, declaring a <em>$</em>-suffixed column floating point strips the suffix. When a declaration contradicts the file&#8217;s own header suffix the declaration wins and a note says so. <em>/TYPES=</em> may be given as a whole-statement option or inside a single dataset&#8217;s parentheses, like <em>/NSCAN=</em>. <strong><em>/PREFIX=</em></strong> names the columns that have no usable header name: every column of a CSV file read with <em>/HEADER=NO</em>, and a header cell that is blank or gives no usable name (such as a number in an OOXML header) in a CSV, ODF or OOXML file. Such a column is named the prefix followed by its 1-based position in the file: <em>COL1</em>, <em>COL2</em>, &#8230; by default, <em>X1</em>, <em>X2</em>, &#8230; after <em>/PREFIX=X</em>; a character column's name then gains the &#8220;$&#8221; (<em>COL2$</em>). <em>/TYPES=</em> refers to such a column by its generated name. The prefix is an unquoted name or a quoted string that starts with a letter or &#8220;_&#8221; and contains only letters, digits and &#8220;_&#8221;, at most 32 characters, so every generated name can be typed bare; anything else is a parse error. Like every column name it is stored in upper case. A generated name that equals another column's name follows the duplicate-name rule below, and across merged inputs the collision rule of the multi-file merge, so headerless inputs to a merge should each be given their own prefix: <em>USE "a.csv" (HEADER=NO PREFIX=A), "b.csv" (HEADER=NO PREFIX=B)</em> gives <em>A1</em>, <em>A2</em>, &#8230;, <em>B1</em>, <em>B2</em>, &#8230;. <em>/PREFIX=</em> may be given as a whole-statement option or inside a single dataset&#8217;s parentheses, like <em>/TYPES=</em>; it is <em>USE</em> only (<em>SAVE</em> rejects it), and C4.5 / C5.0 files, which always name their attributes, are unaffected (ADR-088). If a column name appears more than once in the file, only the last column with the name will be used and a warning shall be issued. If the file name is unquoted, it is converted to uppercase. If the name is unquoted and has no extension,<em>  </em>“.CSV” is appended to the name. The default directory is the current working directory unless changed by the <em>FPATH</em> command. The format of the file will be assumed based on the file name extension, unless <em>/FMT=</em> names it (<em>CSV</em>, <em>ODF</em> or <em>ODS</em>, <em>OOXML</em> or <em>XLSX</em> or <em>MSEXCEL</em>, <em>C5</em> or <em>C45</em>; ADR-087). <strong>C4.5 / C5.0:</strong> a <em>.data</em>, <em>.test</em> or <em>.cases</em> file is read as C4.5 / C5.0 when a <em>.names</em> file is beside it, and as CSV when there is none; an explicit <em>/FMT=</em> (or <em>--infmt</em>) always decides, so <em>/FMT=CSV</em> reads such a file as CSV. The format is read-only, so <em>C5</em> is accepted on <em>USE</em> only. Discrete C4.5 / C5.0 attributes load as character columns; <em>/TYPES=</em> is the way to make one integer or floating point. See &sect;4.1 for the full rules. Any <em>DROP</em>, <em>KEEP</em>, <em>LET</em>, <em>or</em> <em>REPEAT</em> statements are canceled when a new dataset is read in. <em>USE MOCK</em> generates mock data for testing purposes.<p><strong>Multi-file merge:</strong> when two or more comma-separated <em>spec</em>s are given (each of the form &lt;<em>file</em>&gt;[<em>[</em>&lt;<em>sheet</em>&gt;<em>]</em>] [<em>AS</em> &lt;<em>alias</em>&gt;] [<em>(</em>&lt;<em>per-dataset options</em>&gt;<em>)</em>]; for ODF/OOXML workbooks a sheet name may follow the filename in brackets, e.g. <em>"sales.xlsx[Q1]"</em>, defaulting to the first sheet), <em>USE</em> merges them into a single table instead of loading one file. With no <em>/BY=</em> option, rows are combined positionally (shorter datasets are padded with missing values). With <em>/BY=</em>&lt;<em>varname</em>&gt;<em>...</em> alone, inputs are auto-sorted by the BY variables and corresponding BY-group rows are match-merged (full outer); a warning is emitted for each BY group in which two or more inputs each contribute more than one row. <em>/BY=</em>&lt;<em>varname</em>&gt;<em>... /INTERLEAVE</em> retains all rows from every input, emitted in BY-sorted order. <em>/BY=</em>&lt;<em>varname</em>&gt;<em>... /JOIN</em> produces a Cartesian inner join of every row combination within each BY group, dropping unmatched groups; a warning is emitted if a group's Cartesian product exceeds <em>OPTIONS JOIN_WARN_THRESHOLD</em>. <em>/APPEND</em> vertically stacks all rows of every input in the order the specs are listed, taking the union of the input columns by name — a row carries missing values for any column its source dataset lacks; same-named numeric columns are reconciled (integer and floating-point promote to floating-point); and a character column always keeps its trailing “$” name, so a numeric and a character field of the same base name remain distinct columns. <em>/APPEND</em> requires two or more datasets and may not be combined with <em>/BY=</em>, <em>/INTERLEAVE</em>, or <em>/JOIN</em> (use <em>/INTERLEAVE</em> for BY-sorted stacking).</p><p><strong>Whole-statement options with several specs:</strong> every whole-statement option other than the merge-mode options <em>/BY=</em>, <em>/INTERLEAVE</em>, <em>/JOIN</em> and <em>/APPEND</em> (that is <em>/FMT=</em>, <em>/HEADER=</em>, <em>/DLM=</em>, <em>/CHARSET=</em>, <em>/SHEET=</em>, <em>/NSCAN=</em>, <em>/SKIP=</em>, <em>/MAXROWS=</em>, <em>/MISSING=</em>, <em>/TYPES=</em> and <em>/PREFIX=</em>) is a default for every spec in the statement: it applies to each spec whose own parentheses (or, for <em>/SHEET=</em>, whose bracketed sheet name) do not give that option, and a spec's own value wins. So <em>USE "a.csv", "b.csv" (HEADER=YES) /HEADER=NO</em> reads <em>a.csv</em> without a header and <em>b.csv</em> with one. The same holds for a single spec, which may combine its parentheses with slash options (ADR-091).</p><p><strong>Per-dataset options</strong> (in parentheses after a spec): <em>IF=</em>&lt;<em>expr</em>&gt; includes a row from this input only when <em>expr</em> is true, tested as the row comes off this specific input — modeled on SAS's <em>WHERE=</em> dataset option, not a data-step <em>IF</em>: <em>expr</em> is evaluated against this input's <strong>original</strong> column names, before this spec's own <em>RENAME=</em>/<em>KEEP=</em>/<em>DROP=</em>/<em>IN=</em> and before the row participates in anything else the statement does with that input (positional combine, <em>/BY=</em> match-merge, <em>/INTERLEAVE</em>, <em>/JOIN</em>, or <em>/APPEND</em>) — a non-matching row behaves as though it were never present in that input at all (ADR-074); <em>KEEP=</em>&lt;<em>name</em> ...&gt; keeps only the named columns; <em>DROP=</em>&lt;<em>name</em> ...&gt; drops them (<em>KEEP</em> and <em>DROP</em> may not both appear for the same dataset); <em>RENAME=(</em>&lt;<em>old=new</em>&gt;<em> ...)</em> renames columns in this input, all pairs applied simultaneously against the original names, after <em>IF=</em> and before <em>KEEP</em>/<em>DROP</em>; <em>IN=</em>&lt;<em>varname</em>&gt; creates a temporary integer provenance variable set to 1 for records originating from this input (0 otherwise), for use with <em>/BY=</em>; it is usable in <em>LET</em>/<em>IF</em> during the <em>RUN</em> that immediately follows <em>USE</em> and is automatically removed once that <em>RUN</em> completes — naming it explicitly in a <em>KEEP</em> statement first cancels the removal, promoting it to a permanent variable like any other column (&sect;3.5's "Temporary &#8594; Permanent via KEEP"). If a <em>RENAME=</em> target's type suffix differs from the column's current type, the column is retyped: a change within the numeric family converts the stored values (float to integer truncates toward zero, matching <em>LET</em> coercion). A rename crossing the numeric/character boundary (a “$” added to a numeric column's name, or removed from a character column's name) is rejected and the <em>entire</em> <em>RENAME=</em> is aborted with nothing applied — this is a hard error, not an attempt to parse the column's string values as numbers or format its numeric values as text; sdata does not currently perform that conversion on rename (ADR-044 explicitly defers it). <em>USE</em>'s <em>IF=</em> shares its expression grammar and row-test semantics with <em>SAVE</em>'s per-target <em>IF=</em> (&sect;<em>SAVE</em> below), but differs in timing: <em>SAVE</em>'s <em>IF=</em> tests a row already loaded into the internal table/PDV, while <em>USE</em>'s <em>IF=</em> tests a row as it arrives from an external input, before that input becomes part of the internal table.</p></td>
</tr>
<tr>
<td><em>WHILE</em>/<em>WEND</em></td>
<td></td>
<td>Deferred Execution</td>
<td>Condition-controlled loop: execute the body repeatedly while <em>condition</em> is true, tested before each iteration (pre-tested, like <em>FOR</em>), terminated by <em>WEND</em>.</td>
</tr>
<tr>
<td><em>WRITE</em></td>
<td><em>WRITE</em></td>
<td>Deferred Execution</td>
<td>Explicitly write the current record (PDV) to the data table. Suppresses the default record output at the end of the Data Step.</td>
</tr>
</tbody>
</table>

Deferred Execution Commands are part of the program that is executed with the next *RUN* statement. Statements and blocks are executed in the order in which they were entered. The currently defined program may be listed with the *LIST* command. Statements may be removed with the *REMOVE* command.

**Declarative Commands** are executed immediately. They typically configure the interpreter state or define data structures.

**Line Continuation:** A statement ending with a comma shall be continued to the next line; the complete rules, including where a comma may and may not appear, are in §5.4 (*Statement Separation and Line Continuation*).

### 7.2 Functions

Functions perform computations and return values. Unless otherwise stated:

**Distribution functions at the edges of the support.** A continuous density evaluated exactly on the boundary of its support (*XDF*/*GDF* at *x* = 0, *BDF* at *x* = 0 or 1) returns the limiting value: *+Inf* when the shape parameter is below 1, the rate or other shape parameter when it equals 1, and 0 when it is above 1. A discrete mass function (*NDF*, *PDF*) is 0 at a non-integer argument. *TDF* stays accurate to about 1e-13 for very large degrees of freedom.

<table>
<tbody>
<tr>
<td>Name</td>
<td>Usage</td>
<td>Constraints</td>
<td>Description</td>
</tr>
<tr>
<td><em>ABS</em></td>
<td><em>ABS(<em>x</em>)</em></td>
<td></td>
<td>Return the absolute value of <em>x</em>.</td>
</tr>
<tr>
<td><em>ARCCOS</em></td>
<td><em>ARCCOS(<em>x</em>)</em></td>
<td>-1 ≤ <em><em>x</em></em> ≤ 1</td>
<td>Return the arccosine of <em>x</em>, in radians, in the range 0 to &pi;.</td>
</tr>
<tr>
<td><em>ARCSIN</em></td>
<td><em>ARCSIN(x)</em></td>
<td>-1 ≤ <em><em>x</em></em> ≤ 1</td>
<td>Return the arcsine of <em>x</em>, in radians, in the range -&pi;/2 to &pi;/2.</td>
</tr>
<tr>
<td><em>ARCTAN</em></td>
<td><em>ARCTAN(x)</em></td>
<td></td>
<td>Return the arctangent of <em>x</em>, in radians, in the range -&pi;/2 to &pi;/2.</td>
</tr>
<tr>
<td><em>ASC</em></td>
<td><em>ASC(A$)</em></td>
<td></td>
<td>Synonym for <em>ASCII</em> (the BW BASIC spelling).</td>
</tr>
<tr>
<td><em>ASCII</em></td>
<td><em>ASCII(A$)</em></td>
<td></td>
<td>Return the ASCII code of the first character of <em>A$</em>. <em>ASC</em> is a synonym (the Bywater BASIC spelling).</td>
</tr>
<tr>
<td><em>ATAN2</em></td>
<td><em>ATAN2(y, x)</em></td>
<td></td>
<td>Return the arctangent of <em>y/x</em>, in radians, using the signs of both arguments to determine the correct quadrant.</td>
</tr>
<tr>
<td><em>ATAN2D</em></td>
<td><em>ATAN2D(y, x)</em></td>
<td></td>
<td>Return the arctangent of <em>y/x</em>, in degrees, using the signs of both arguments to determine the correct quadrant.</td>
</tr>
<tr>
<td><em>ATN</em></td>
<td><em>ATN(x)</em></td>
<td></td>
<td>Synonym for <em>ARCTAN</em> (the BW BASIC spelling).</td>
</tr>
<tr>
<td><em>ATND</em></td>
<td><em>ATND(x)</em></td>
<td></td>
<td>Return the arctangent of <em>x</em>, in degrees.</td>
</tr>
<tr>
<td><em>BCF</em></td>
<td><em>BCF(β, p, q)</em></td>
<td><p>0 ≤ <em>β ≤ 1</em></p>
<p><em>p &gt; 0</em></p>
<p><em>q &gt; 0</em></p></td>
<td>Return the value of the cumulative distribution function for the beta distribution, where <em>β </em>is the evaluation point and <em>p </em>and <em>q </em>are the alpha and beta shape parameters.</td>
</tr>
<tr>
<td><em>BDF</em></td>
<td><em>BDF(β, p, q)</em></td>
<td><p>0 ≤ <em>β ≤ 1</em></p>
<p><em>p &gt; 0</em></p>
<p><em>q &gt; 0</em></p></td>
<td>Return the value of the beta density function where <em>β </em>is the evaluation point and <em>p </em>and <em>q </em>are the alpha and beta shape parameters.</td>
</tr>
<tr>
<td><em>BIF</em></td>
<td><em>BIF(ᶲ, p, q)</em></td>
<td><p>0 ≤ <em>ᶲ ≤ 1</em></p>
<p><em>p &gt; 0</em></p>
<p><em>q</em> <em> &gt; 0</em></p></td>
<td>Return the value of the inverse probability density function for the beta distribution, where <em>ᶲ </em> is the probability.<em> </em>and <em>p </em>and <em>q </em>are the alpha and beta shape parameters.</td>
</tr>
<tr>
<td><em>BIN$</em></td>
<td><em>BIN$(X, Y%)</em></td>
<td>0 ≤ <em>Y%</em> ≤ 255</td>
<td>Return the binary (base 2) representation of <em>X</em> as a string, at least <em>Y%</em> digits long (zero-padded on the left if needed).</td>
</tr>
<tr>
<td><em>BOF</em></td>
<td>No arguments</td>
<td></td>
<td>True (1) for the first record of a dataset and false (0) otherwise.</td>
</tr>
<tr>
<td><em>BOG</em></td>
<td>No arguments</td>
<td></td>
<td>True (1) at the beginning of a <em>BY</em> group and false (0) otherwise. Same output as <em>BOF</em> if a <em>BY</em> statement is not in effect.</td>
</tr>
<tr>
<td><em>BRN</em></td>
<td><em>BRN(p, q)</em></td>
<td><p><em>p &gt; 0</em></p>
<p><em>q &gt; 0</em></p></td>
<td>Return a random number from the beta distribution. <em>p</em> and <em>q</em> are the alpha and beta shape parameters. Both must be greater than 0.</td>
</tr>
<tr>
<td><em>CEIL</em></td>
<td><em>CEIL(x)</em></td>
<td></td>
<td>Return the smallest integer greater than or equal to <em>x</em>.</td>
</tr>
<tr>
<td><em>CHR$</em></td>
<td><em>CHR$(n)</em></td>
<td></td>
<td>Return the character with ASCII code <em>n</em>.</td>
</tr>
<tr>
<td><em>CLG</em></td>
<td><em>CLG(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Return the common (base-10) logarithm of <em>X</em>. <em>LGT</em> is a synonym.</td>
</tr>
<tr>
<td><em>COS</em></td>
<td><em>COS(X)</em></td>
<td></td>
<td>Return the cosine of <em>X</em>, in radians.</td>
</tr>
<tr>
<td><em>COSD</em></td>
<td><em>COSD(X)</em></td>
<td></td>
<td>Return the cosine of <em>X</em>, in degrees.</td>
</tr>
<tr>
<td><em>COSH</em></td>
<td><em>COSH(x)</em></td>
<td></td>
<td>Synonym for <em>HCS</em>.</td>
</tr>
<tr>
<td><em>COT</em></td>
<td><em>COT(X)</em></td>
<td></td>
<td>Return the cotangent of <em>X</em> (cos(X)/sin(X)), in radians.</td>
</tr>
<tr>
<td><em>CSC</em></td>
<td><em>CSC(X)</em></td>
<td></td>
<td>Return the cosecant of <em>X</em> (1/sin(X)), in radians.</td>
</tr>
<tr>
<td><em>DATE$</em></td>
<td>No arguments</td>
<td></td>
<td>Return the current date as <em>"YYYY-MM-DD"</em>.</td>
</tr>
<tr>
<td><em>DEG</em>/<em>DEGREE</em></td>
<td><em>DEG(x)</em></td>
<td></td>
<td>Convert <em>x</em> from radians to degrees.</td>
</tr>
<tr>
<td><em>ECF</em></td>
<td><em>ECF(x, rate)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return the value of the cumulative distribution function of the exponential distribution where <em>x</em> is the evaluation point and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>EDF</em></td>
<td><em>EDF(x, rate)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return the value of the probability density function of the exponential distribution where <em>x</em> is the evaluation point and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>EIF</em></td>
<td><em>EIF(ᶲ, rate)</em></td>
<td><p>0 ≤ <em>ᶲ </em>≤ 1</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return the value of the inverse probability density function of the exponential distribution where <em>ᶲ</em> is the probability and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>EOF</em></td>
<td>No arguments</td>
<td></td>
<td>True (1) for the last record of the input dataset and false (0) otherwise.</td>
</tr>
<tr>
<td><em>EOG</em></td>
<td>No arguments</td>
<td></td>
<td>True (1) for the last record of a <em>BY</em> group and false (0) otherwise. Same value as <em>EOF</em> if a <em>BY</em> statement is not in effect.</td>
</tr>
<tr>
<td><em>ERL</em></td>
<td>No arguments</td>
<td></td>
<td>Return the record number where the last caught error occurred (0 if no error has been caught in the current session). Set alongside <em>ERR</em> when the <em>-k</em>/<em>--continue-on-error</em> option catches a runtime error. Reset to 0 by <em>NEW</em>.</td>
</tr>
<tr>
<td><em>ERN</em></td>
<td><em>ERN(rate)</em></td>
<td><em>rate</em> &gt; 0</td>
<td>Return a random number in the exponential distribution where <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>ERR</em></td>
<td>No arguments</td>
<td></td>
<td>Return the last error code (0 = no error, 1 = error caught). Set when an error is caught under <em>-k</em>/<em>--continue-on-error</em>; not set by <em>--ignore-math-errors</em> domain warnings. Reset to 0 by <em>NEW</em>.</td>
</tr>
<tr>
<td><em>EXP</em></td>
<td><em>EXP(X)</em></td>
<td></td>
<td>Return e (the base of natural logarithms) raised to the power <em>X</em>.</td>
</tr>
<tr>
<td><em>FALSE</em></td>
<td>No arguments</td>
<td></td>
<td>Return 0, which is taken as false.</td>
</tr>
<tr>
<td><em>FCF</em></td>
<td><em>FCF(F, df1, df2)</em></td>
<td><p><em>F</em> ≥ 0</p>
<p><em>df1 </em>&gt; 0</p>
<p><em>df2 </em>&gt; 0</p></td>
<td>Return the value of the cumulative distribution function of the F distribution where <em>F</em> is the evaluation point and <em>df1</em> and <em>df2</em> are the set of degrees of freedom.</td>
</tr>
<tr>
<td><em>FDF</em></td>
<td><em>FDF(F, df1, df2)</em></td>
<td><p><em>F</em> ≥ 0</p>
<p><em>df1 </em>&gt; 0</p>
<p><em>df2 </em>&gt; 0</p></td>
<td>Return the value of the probability density function of the F distribution where <em>F</em> is the evaluation point and <em>df1</em> and <em>df2</em> are the set of degrees of freedom.</td>
</tr>
<tr>
<td><em>FIF</em></td>
<td><em>FIF(ᶲ, df1, df2</em>)</td>
<td><p>0 ≤ <em>ᶲ</em> ≤ 1</p>
<p><em>df1 </em>&gt; 0</p>
<p><em>df2 </em>&gt; 0</p></td>
<td>Return the value of the inverse probability density function of the F distribution where <em>ᶲ</em> is the probability and <em>df1</em> and <em>df2</em> are the set of degrees of freedom.</td>
</tr>
<tr>
<td><em>FIX</em></td>
<td><em>FIX(X)</em></td>
<td></td>
<td>Return the integer part of <em>X</em>, truncated toward zero. <em>IP</em> is a synonym. Unlike <em>INT</em>, which rounds toward negative infinity, <em>FIX(-1.3)</em> is <em>-1</em>, not <em>-2</em>.</td>
</tr>
<tr>
<td><em>FLOOR</em></td>
<td><em>FLOOR(x)</em></td>
<td></td>
<td>Return the largest integer less than or equal to <em>x</em>.</td>
</tr>
<tr>
<td><em>FP</em>/<em>FRAC</em></td>
<td><em>FP(X)</em></td>
<td></td>
<td>Return the fractional part of <em>X</em> (<em>X - FIX(X)</em>). <em>FRAC</em> is a synonym.</td>
</tr>
<tr>
<td><em>FRN</em></td>
<td><em>FRN(df1, df2)</em></td>
<td><p><em>df1 </em>&gt; 0</p>
<p><em>df2 </em>&gt; 0</p></td>
<td>Return a random number in the F distribution, where <em>df1</em> and <em>df2</em> are the set of degrees of freedom.</td>
</tr>
<tr>
<td><em>GCF</em></td>
<td><em>GCF(x, shape, rate)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>shape</em> &gt; 0</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return the value of the cumulative distribution function of the gamma distribution where <em>x</em> is the evaluation point, <em>shape</em> is the shape parameter and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>GDF</em></td>
<td><em>GDF(x, shape, rate)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>shape</em> &gt; 0</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return the value of the gamma density function where <em>x</em> is the evaluation point, <em>shape</em> is the shape parameter and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>GIF</em></td>
<td><em>GIF(ᶲ, shape, rate)</em></td>
<td><p>0 ≤ <em>ᶲ</em> ≤ 1</p>
<p><em>shape</em> &gt; 0</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return the value of the inverse probability density function of the gamma distribution where <em>ᶲ </em>  is the probability, <em>shape</em> is the shape parameter and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>GMEAN</em></td>
<td><em>GMEAN(</em>&lt;<em>value</em>...&gt;<em>)</em></td>
<td></td>
<td>Return the geometric mean of the arguments. All elements in any arrays specified shall be used. Missing values shall be ignored.</td>
</tr>
<tr>
<td><em>GRN</em></td>
<td><em>GRN(shape, rate)</em></td>
<td><p><em>shape</em> &gt; 0</p>
<p><em>rate</em> &gt; 0</p></td>
<td>Return a random number in the gamma distribution where <em>shape</em> is the shape parameter and <em>rate</em> is the rate parameter.</td>
</tr>
<tr>
<td><em>HBOUND</em></td>
<td><em>HBOUND(arrayname)</em></td>
<td></td>
<td>Synonym for <em>UBOUND</em> (SAS-style name).</td>
</tr>
<tr>
<td><em>HCS</em></td>
<td><em>HCS(X)</em></td>
<td></td>
<td>Return the hyperbolic cosine of <em>X</em>. Synonym for <em>COSH</em>.</td>
</tr>
<tr>
<td><em>HEX</em></td>
<td><em>HEX(A$)</em></td>
<td></td>
<td>Return the integer value of the hexadecimal string <em>A$</em>.</td>
</tr>
<tr>
<td><em>HEX$</em></td>
<td><em>HEX$(X, Y)</em></td>
<td>0 ≤ <em>Y</em> ≤ 255</td>
<td>Return the hexadecimal (base 16) representation of <em>X</em> as a string. If <em>Y</em> is given, the result is left-padded with zeros to at least <em>Y</em> digits.</td>
</tr>
<tr>
<td><em>HMEAN</em></td>
<td><em>HMEAN(</em>&lt;<em>value</em>&gt;...<em>)</em></td>
<td></td>
<td>Return the harmonic mean of the arguments. If an array is specified, then all elements shall be used. Missing values shall be ignored.</td>
</tr>
<tr>
<td><em>HSN</em></td>
<td><em>HSN(X)</em></td>
<td></td>
<td>Return the hyperbolic sine of <em>X</em>. Synonym for <em>SINH</em>.</td>
</tr>
<tr>
<td><em>HTN</em></td>
<td><em>HTN(X)</em></td>
<td></td>
<td>Return the hyperbolic tangent of <em>X</em>. Synonym for <em>TANH</em>.</td>
</tr>
<tr>
<td><em>INDEX</em></td>
<td><em>INDEX(A$, B$)</em></td>
<td></td>
<td>Return the 1-based position at which <em>B$</em> first occurs in <em>A$</em>, searching from the start of <em>A$</em>; 0 if not found.</td>
</tr>
<tr>
<td><em>INF</em></td>
<td><em>INF(x)</em></td>
<td></td>
<td>Return 1 if <em>x</em> is <em>+Inf</em> or <em>-Inf</em>, else 0 (including for missing values, strings, and NaN). <em>Inf</em> arises from arithmetic overflow, from floating-point division by zero when <em>OPTIONS IEEE_DIVIDE YES</em> is set, or from the <em>.i</em>/<em>-.i</em> typed literal (see §2.4). Combine with a sign test (e.g. <em>INF(x) AND x &gt; 0</em>) to distinguish positive from negative infinity; <em>NOT INF(x)</em> serves the role of a <em>FINITE()</em> test for non-missing, non-NaN values.</td>
</tr>
<tr>
<td><em>INSTR</em></td>
<td>INSTR(<em>X%</em>, <em>A$</em>, <em>B$</em>)</td>
<td></td>
<td>Return the 1-based position at which <em>B$</em> first occurs in <em>A$</em> (haystack first, needle second — the Bywater BASIC argument order); 0 if not found.</td>
</tr>
<tr>
<td><em>INT</em></td>
<td><em>INT(X)</em></td>
<td></td>
<td>Return the largest integer not greater than <em>X</em> (rounds toward negative infinity); e.g. <em>INT(1.3) = 1</em> and <em>INT(-1.3) = -2</em>.</td>
</tr>
<tr>
<td><em>IP</em></td>
<td><em>IP(X)</em></td>
<td></td>
<td>Synonym for <em>FIX</em>.</td>
</tr>
<tr>
<td><em>LAG</em></td>
<td><em>LAG(</em>&lt;<em>varname</em>&gt; [<em>, </em>&lt;<em>n</em>&gt;]<em>)</em></td>
<td><em>n</em> &gt; 0</td>
<td>Return the <em>n</em>th prior value of the specified scalar variable, array, or array subset of any type. If <em>n</em> is unspecified then it will default to 1. If an array or array subset is specified, an array of the same size is returned. If there are fewer than <em>n</em> prior records, then return a missing value or an array of missing values as the case may require. The value returned will always be of the same type as the specified variable. If a <em>BY</em> statement is in effect then the search shall be restricted to records within the current <em>BY</em> group.</td>
</tr>
<tr>
<td><em>LAGC$</em></td>
<td><em>LAGC$(</em>&lt;<em>varname</em>&gt; [<em>, </em>&lt;<em>n</em>&gt;]<em>)</em></td>
<td><em>n</em> &gt; 0</td>
<td>String-returning form of <em>LAG</em>: returns the <em>n</em>th prior value of the named variable as a character value.</td>
</tr>
<tr>
<td><em>LBOUND</em></td>
<td><em>LBOUND(arrayname)</em></td>
<td></td>
<td>Return the lower bound (first valid subscript) of the named array. Works for both virtual (<em>ARRAY</em>) and real (<em>DIM</em>) arrays; returns missing if the array does not exist. The array name may be given unquoted.</td>
</tr>
<tr>
<td><em>LCASE$</em></td>
<td><em>LCASE$(A$)</em></td>
<td></td>
<td>Return <em>A$</em> with every uppercase letter replaced by its lowercase equivalent. <em>LOWER$</em> is a synonym.</td>
</tr>
<tr>
<td><em>LCF</em></td>
<td><em>LCF(x)</em></td>
<td></td>
<td>Return the value of the cumulative distribution function of the logistic distribution where <em>x</em> is the evaluation point.</td>
</tr>
<tr>
<td><em>LDF</em></td>
<td><em>LDF(x)</em></td>
<td></td>
<td>Return the value of the probability density function of the logistic distribution where <em>x</em> is the evaluation point.</td>
</tr>
<tr>
<td><em>LEFT$</em></td>
<td><em>LEFT$(A$, X)</em></td>
<td></td>
<td>Return the leftmost <em>X</em> characters of <em>A$</em>.</td>
</tr>
<tr>
<td><em>LEN</em></td>
<td><em>LEN(A$)</em></td>
<td></td>
<td>Return the length of <em>A$</em> in characters. Strings are treated as UTF-8: a multi-byte character counts as one, and a byte that is not part of a well-formed UTF-8 sequence counts as one character. <em>LEFT$</em>, <em>RIGHT$</em>, <em>MID$</em>, <em>SEG$</em>, <em>INDEX</em>, <em>INSTR</em>, <em>MATCH</em> and <em>POS</em> likewise count and return positions in characters and never split a multi-byte character; <em>UCASE$</em> and <em>LCASE$</em> map non-ASCII letters by Unicode simple case mapping and leave bytes that are not valid UTF-8 unchanged. The <em>--clen</em> limit is a byte limit, but truncation never leaves half a character.</td>
</tr>
<tr>
<td><em>LGT</em></td>
<td><em>LGT(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Synonym for <em>CLG</em>.</td>
</tr>
<tr>
<td><em>LIF</em></td>
<td><em>LIF(p</em>)</td>
<td>0 ≤ <em>p</em> ≤ 1</td>
<td>Return the value of the inverse probability density function of the logistic distribution where <em>p</em> is the probability.</td>
</tr>
<tr>
<td><em>LN</em></td>
<td><em>LN(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Return the natural logarithm of <em>X</em>. <em>LOGE</em> is a synonym.</td>
</tr>
<tr>
<td><em>LOG</em></td>
<td><em>LOG(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Return the natural logarithm of <em>X</em>.</td>
</tr>
<tr>
<td><em>LOG10</em></td>
<td><em>LOG10(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Return the base-10 logarithm of <em>X</em>.</td>
</tr>
<tr>
<td><em>LOG2</em></td>
<td><em>LOG2(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Return the base-2 logarithm of <em>X</em>.</td>
</tr>
<tr>
<td><em>LOGE</em></td>
<td><em>LOGE(X)</em></td>
<td><em>X</em> &gt; 0</td>
<td>Synonym for <em>LN</em>.</td>
</tr>
<tr>
<td><em>LOWER$</em></td>
<td><em>LOWER$(A$)</em></td>
<td></td>
<td>Synonym for <em>LCASE$</em>.</td>
</tr>
<tr>
<td><em>LRN</em></td>
<td><em>LRN</em></td>
<td></td>
<td>Return a random number in the logistic distribution.</td>
</tr>
<tr>
<td><em>LTRIM$</em></td>
<td><em>LTRIM$(A$)</em></td>
<td></td>
<td>Return <em>A$</em> with leading spaces removed.</td>
</tr>
<tr>
<td><em>LTW</em></td>
<td><em>LTW(X)</em></td>
<td><em>X</em> ≥ -1/e</td>
<td>Return the value of the Lambert W function W&#8320;(<em>X</em>), the principal branch.</td>
</tr>
<tr>
<td><em>MATCH</em></td>
<td><em>MATCH(A$, B$, X%)</em></td>
<td></td>
<td>Return the 1-based position, within <em>A$</em>, of the first occurrence of <em>B$</em> at or after position <em>X</em>; 0 if not found.</td>
</tr>
<tr>
<td><em>MAX</em></td>
<td><em>MAX(</em>&lt;<em>value</em>&gt;,...<em>)</em></td>
<td></td>
<td>Return the largest of the given values. Unlike Bywater BASIC's fixed two-argument form, any number of arguments is permitted and all elements of any array argument are compared; unlike Bywater BASIC, which also accepts two strings, only numeric arguments are supported here.</td>
</tr>
<tr>
<td><em>MAXINT</em></td>
<td></td>
<td></td>
<td>Return the largest representable integer value: 9,223,372,036,854,775,807 (see §2.2's 64-bit integer type; not the same value as BW BASIC's own <em>MAXINT</em>).</td>
</tr>
<tr>
<td><em>MAXLEN</em></td>
<td><em>MAXLEN(A$)</em></td>
<td></td>
<td>Return the maximum character variable length in effect for the session (see the <em>--clen</em> command-line option).</td>
</tr>
<tr>
<td><em>MAXLVL</em></td>
<td></td>
<td></td>
<td>Return the maximum stack (nesting) level supported.</td>
</tr>
<tr>
<td><em>MAXNUM</em></td>
<td></td>
<td></td>
<td>Return the largest finite value representable by the floating point type (see §2.2's IEEE 754 double precision type; not the same value as BW BASIC's own <em>MAXNUM</em>).</td>
</tr>
<tr>
<td><em>MCF</em></td>
<td><em>MCF(x,n,p)</em></td>
<td></td>
<td>Synonym for <em>NCF</em> (alternative naming convention for the binomial distribution).</td>
</tr>
<tr>
<td><em>MDF</em></td>
<td><em>MDF(x,n,p)</em></td>
<td></td>
<td>Synonym for <em>NDF</em> (alternative naming convention for the binomial distribution).</td>
</tr>
<tr>
<td><em>MEAN</em></td>
<td><em>MEAN(v1, [v2, ...])</em></td>
<td></td>
<td>Return the arithmetic mean of the arguments. If an array is referenced, then all elements are included. Missing values shall be ignored.</td>
</tr>
<tr>
<td><em>MEDIAN</em></td>
<td><em>MEDIAN(</em>&lt;<em>value</em>&gt;...<em>)</em></td>
<td></td>
<td>Return the median value of the arguments. If an array is referenced, then all elements shall be included. Missing values shall be ignored.</td>
</tr>
<tr>
<td><em>MID$</em></td>
<td><em>MID$(A$, X%, Y%)</em></td>
<td></td>
<td>Return the <em>Y%</em> characters of <em>A$</em> starting at position <em>X%</em>.</td>
</tr>
<tr>
<td><em>MIF</em></td>
<td><em>MIF(p,n,prob)</em></td>
<td></td>
<td>Synonym for <em>NIF</em> (alternative naming convention for the binomial distribution).</td>
</tr>
<tr>
<td><em>MIN</em></td>
<td><em>MIN(</em>&lt;<em>value</em>&gt;...<em>)</em></td>
<td></td>
<td>Return the smallest of the given values. Unlike Bywater BASIC's fixed two-argument form, any number of arguments is permitted and all elements of any array argument are compared; unlike Bywater BASIC, which also accepts two strings, only numeric arguments are supported here.</td>
</tr>
<tr>
<td><em>MININT</em></td>
<td></td>
<td></td>
<td>Return the smallest representable integer value: -9,223,372,036,854,775,808 (see §2.2's 64-bit integer type; not the same value as BW BASIC's own <em>MININT</em>).</td>
</tr>
<tr>
<td><em>MINNUM</em></td>
<td></td>
<td></td>
<td>Return the smallest positive value representable by the floating point type (nearest to zero, not the most negative finite value — see §2.2's IEEE 754 double precision type; not the same value as BW BASIC's own <em>MINNUM</em>).</td>
</tr>
<tr>
<td><em>MISSING</em></td>
<td><em>MISSING(</em>&lt;<em>varname</em>&gt;<em>)</em></td>
<td></td>
<td>Return true if the referenced variable (character or numeric) is missing. If an array is referenced, then return true if any of the elements is missing. Otherwise return false.</td>
</tr>
<tr>
<td><em>MOD</em></td>
<td><em>MOD(X%, Y%)</em></td>
<td><em>Y%</em> ≠ 0</td>
<td>Return <em>X%</em> modulo <em>Y%</em> (the remainder of floor division).</td>
</tr>
<tr>
<td><em>MRN</em></td>
<td><em>MRN(n, p)</em></td>
<td></td>
<td>Synonym for <em>NRN</em> (alternative naming convention for the binomial distribution).</td>
</tr>
<tr>
<td><em>N</em></td>
<td><em>N(</em>&lt;<em>varname</em>&gt;...<em>)</em></td>
<td></td>
<td>Return the count of non-missing values across the supplied arguments. Arguments may be individual values or array names, which are expanded automatically.</td>
</tr>
<tr>
<td><em>NCF</em></td>
<td><em>NCF(x,n,p</em>)</td>
<td><p>0 ≤ <em>x</em> ≤ <em>n</em></p>
<p><em>n &gt; 0</em></p>
<p><em>0 &lt;  p &lt; 1</em></p></td>
<td>Return the value of the cumulative distribution function for the binomial distribution where <em>x</em> is the evaluation point, <em>n</em> is the number of trials, and <em>p</em> is the probability of success in each trial.</td>
</tr>
<tr>
<td><em>NDF</em></td>
<td><em>NDF(x,n,p)</em></td>
<td><p>0 ≤ <em>x</em> ≤ <em>n</em></p>
<p><em>n &gt; 0</em></p>
<p><em>0 &lt;  p &lt; 1</em></p></td>
<td>Return the value of the probability density function for the binomial distribution where <em>x</em> is the evaluation point, <em>n</em> is the number of trials, and <em>p</em> is the probability of success in each trial.</td>
</tr>
<tr>
<td><em>NEXT</em></td>
<td><em>NEXT(</em>&lt;<em>varname</em>&gt; [<em>, </em>&lt;<em>n&gt;</em>]<em>)</em></td>
<td><em>n &gt; 0</em></td>
<td>Return the <em>n</em>th succeeding value of the specified scalar variable, array, or array subset of any type. If <em>n</em> is unspecified then it shall default to 1. If an array or array subset is specified, an array of the same size is returned. If there are fewer than <em>n</em> succeeding records, then return a missing value or an array of missing values as the case may require. The value returned shall always be of the same type as the specified variable. If a <em>BY</em> statement is in effect then the search shall be restricted to records within the current <em>BY</em> group.</td>
</tr>
<tr>
<td><em>NEXTC$</em></td>
<td><em>NEXTC$(</em>&lt;<em>varname</em>&gt; [<em>, </em>&lt;<em>n</em>&gt;]<em>)</em></td>
<td><em>n</em> &gt; 0</td>
<td>String-returning form of <em>NEXT</em>: returns the <em>n</em>th succeeding value of the named variable as a character value.</td>
</tr>
<tr>
<td><em>NIF</em></td>
<td><em>NIF(p,n,prob)</em></td>
<td><p>0 &lt; <em>p</em> &lt; 1</p>
<p><em>n &gt; 0</em></p>
<p>0 &lt; <em>prob</em> &lt; 1</p></td>
<td>Return the quantile (inverse cumulative distribution) of the binomial distribution: the smallest <em>x</em> such that <em>NCF(x,n,prob)</em> ≥ <em>p</em>. <em>n</em> is the number of trials and <em>prob</em> is the probability of success in each trial.</td>
</tr>
<tr>
<td><em>NDISTINCT</em></td>
<td><em>NDISTINCT(</em>&lt;<em>varname</em>&gt;...<em>)</em></td>
<td></td>
<td>Return the number of distinct non-missing values in the arguments (an aggregate: usable in <em>LET</em>, <em>AGGREGATE</em> and <em>STATS</em> <em>/STATS=</em>). Missing values and empty strings are not counted. Numbers compare exactly, an integer and a floating-point number by value (1 and 1.0 are the same value); character values compare case-sensitively. The result is an integer.</td>
</tr>
<tr>
<td><em>NMISS</em></td>
<td><em>NMISS(</em>&lt;<em>varname</em>&gt;...<em>)</em></td>
<td></td>
<td>Return the number of missing values in the arguments. For array arguments, all missing elements shall be counted.</td>
</tr>
<tr>
<td><em>NRN</em></td>
<td><em>NRN(n, p)</em></td>
<td><p><em>n &gt; 0</em></p>
<p><em>0 &lt;  p &lt; 1</em></p></td>
<td>Return a random number in the binomial distribution where <em>n</em> is the number of trials and <em>p</em> is the probability of success in each trial.</td>
</tr>
<tr>
<td><em>NUM</em></td>
<td><em>NUM(</em>&lt;<em>value</em>&gt;...<em>)</em></td>
<td></td>
<td>Convert a numeric-looking string to a floating-point value. Unlike Bywater BASIC's single-argument form, any number of arguments is accepted: if there is a single scalar argument, a single value is returned; otherwise an array is returned containing one element per scalar argument or array-argument element (individual array elements are treated as scalars). Only character arguments are allowed.</td>
</tr>
<tr>
<td><em>NUM$</em></td>
<td><em>NUM$(</em>&lt;<em>value</em>&gt;...<em>)</em></td>
<td></td>
<td>Format a numeric value as a string, the way <em>PRINT</em> would render it. Unlike Bywater BASIC's single-argument form, any number of arguments is accepted and processed the same way as <em>NUM</em>. Only numeric arguments are permitted. <em>STR$</em> is a synonym.</td>
</tr>
<tr>
<td><em>OBS</em></td>
<td><em>OBS(</em>&lt;<em>varname</em>&gt;<em>, </em>&lt;<em>row</em>&gt;<em>)</em></td>
<td><em>row</em> ≥ 1</td>
<td>Return the value of the named variable from the specified physical row (1-based), counting all rows regardless of any active <em>SELECT</em> filter — <em>OBS</em> ignores the logical/filtered view, unlike <em>LAG</em>/<em>NEXT</em>. Returns missing if <em>row</em> is out of range. <em>varname</em> may be given unquoted, e.g. <em>OBS(X, 3)</em>.</td>
</tr>
<tr>
<td><em>OBSC$</em></td>
<td><em>OBSC$(</em>&lt;<em>varname</em>&gt;<em>, </em>&lt;<em>row</em>&gt;<em>)</em></td>
<td><em>row</em> ≥ 1</td>
<td>String-returning form of <em>OBS</em>: returns the value of the named variable from the specified physical row as a character value.</td>
</tr>
<tr>
<td><em>OCT$</em></td>
<td><em>OCT$(X, Y% )</em></td>
<td>0 ≤ <em>Y%</em> ≤ 255</td>
<td>Return the octal (base 8) representation of <em>X</em> as a string. If <em>Y%</em> is given, the result is left-padded with zeros to at least <em>Y%</em> digits.</td>
</tr>
<tr>
<td><em>ORD</em></td>
<td><em>ORD(A$)</em></td>
<td><em>LEN(A$)</em> &gt; 0</td>
<td>With no arguments, return the current record number (equivalent to <em>RECNO</em>); with a string argument, return the ASCII/ordinal code of its first character (equivalent to <em>ASCII</em>).</td>
</tr>
<tr>
<td><em>PCF</em></td>
<td><em>PCF(x, p)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>p</em> &gt; 0</p></td>
<td>Return the value of the cumulative distribution function of the Poisson distribution where <em>x</em> is the evaluation point and <em>p</em> is the Poisson parameter.</td>
</tr>
<tr>
<td><em>PDF</em></td>
<td><em>PDF(</em>x<em>, p)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>p</em> &gt; 0</p></td>
<td>Return the value of the probability mass function of the Poisson distribution where <em>x</em> is the evaluation point and <em>p</em> is the Poisson parameter.</td>
</tr>
<tr>
<td><em>PI</em></td>
<td></td>
<td></td>
<td>Return &pi; (3.14159...), the ratio of a circle's circumference to its diameter, as precisely as the floating-point type will permit.</td>
</tr>
<tr>
<td><em>PIF</em></td>
<td><em>PIF(ᶲ, p)</em></td>
<td><p>0 ≤ <em>ᶲ</em> ≤ 1</p>
<p><em>p</em> &gt; 0</p></td>
<td>Return the value of the inverse probability mass function of the Poisson distribution where <em>ᶲ</em> is the probability and <em>p</em> is the Poisson parameter.</td>
</tr>
<tr>
<td><em>POS</em></td>
<td><em>POS(needle$, haystack$)</em></td>
<td></td>
<td>Return the 1-based position at which <em>needle$</em> first occurs within <em>haystack$</em>; 0 if not found. <strong>Note the argument order:</strong> needle first, haystack second — the reverse of <em>INDEX</em>, <em>INSTR</em>, and <em>MATCH</em>, which all take the haystack first (matching Bywater BASIC's own convention for those three). This is a genuine, verified difference in <em>POS</em>'s own argument order versus Bywater BASIC's <em>POS(A$, B$)</em> (haystack, needle), not just a documentation choice.</td>
</tr>
<tr>
<td><em>POS</em></td>
<td><em>POS(needle$, haystack$, X)</em></td>
<td></td>
<td>Return the 1-based position at which <em>needle$</em> first occurs within <em>haystack$</em>, searching from position <em>X</em>; 0 if not found. Same needle-first argument order as the two-argument form above.</td>
</tr>
<tr>
<td><em>PRN</em></td>
<td><em>PRN(p)</em></td>
<td><em>p</em> &gt; 0</td>
<td>Return a random number in the Poisson distribution where <em>p</em> is the Poisson parameter.</td>
</tr>
<tr>
<td><em>RAD</em>/<em>RADIAN</em></td>
<td><em>RAD(X)</em></td>
<td></td>
<td>Convert <em>X</em> from degrees to radians. <em>RADIAN</em> is a synonym.</td>
</tr>
<tr>
<td><em>RAN</em></td>
<td>No arguments</td>
<td></td>
<td>Return a uniform random number in [0, 1). <em>RANDOM</em> and <em>RND</em> are synonyms. Issue <em>RSEED n</em> before calling to get a reproducible sequence.</td>
</tr>
<tr>
<td><em>RANDOM</em></td>
<td>No arguments</td>
<td></td>
<td>Synonym for <em>RAN</em>.</td>
</tr>
<tr>
<td><em>RECNO</em></td>
<td>No arguments</td>
<td></td>
<td>Return the current logical record number (1-based). When a <em>SELECT</em> filter is active, <em>RECNO</em> counts only visible (filtered-in) records.</td>
</tr>
<tr>
<td><em>RIGHT$</em></td>
<td><em>RIGHT$(A$, X%)</em></td>
<td><em>X%</em> &gt; 0</td>
<td>Return the rightmost <em>X%</em> characters of <em>A$</em>.</td>
</tr>
<tr>
<td><em>RND</em></td>
<td>No arguments</td>
<td></td>
<td>Synonym for <em>RAN</em> (the BW BASIC spelling).</td>
</tr>
<tr>
<td><em>ROUND</em></td>
<td><em>ROUND(X, Y%)</em></td>
<td>Y% ≥ 0</td>
<td>Return <em>X</em> rounded to <em>Y%</em> decimal places (a negative <em>Y%</em> rounds to the left of the decimal point).</td>
</tr>
<tr>
<td><em>RTRIM$</em></td>
<td><em>RTRIM$(A$)</em></td>
<td></td>
<td>Return <em>A$</em> with trailing spaces removed.</td>
</tr>
<tr>
<td><em>SEC</em></td>
<td><em>SEC(X)</em></td>
<td></td>
<td>Return the secant of <em>X</em> (1/cos(X)), in radians.</td>
</tr>
<tr>
<td><em>SEG$</em></td>
<td><em>SEG$(A$, X%, Y%)</em></td>
<td><p><em>X%</em> ≥ 0</p>
<p><em>Y%</em> &gt; 0</p></td>
<td>Return a substring of <em>A$</em> of length <em>Y%</em> characters, beginning at position <em>X%</em> (a position of 0 is treated the same as 1).</td>
</tr>
<tr>
<td><em>SGN</em></td>
<td><em>SGN(X)</em></td>
<td></td>
<td>Return the sign of <em>X</em>: -1 if negative, 0 if zero, or 1 if positive.</td>
</tr>
<tr>
<td><em>SHELL</em></td>
<td><em>SHELL(A$)</em></td>
<td></td>
<td>Execute <em>A$</em> as an operating-system command, returning 0 on success or 1 on failure. Disabled when <em>--noshell</em> is in effect.</td>
</tr>
<tr>
<td><em>SIN</em></td>
<td><em>SIN(X)</em></td>
<td></td>
<td>Return the sine of <em>X</em>, in radians.</td>
</tr>
<tr>
<td><em>SIND</em></td>
<td><em>SIND(X)</em></td>
<td></td>
<td>Return the sine of <em>X</em>, in degrees.</td>
</tr>
<tr>
<td><em>SINH</em></td>
<td><em>SINH(X)</em></td>
<td></td>
<td>Return the hyperbolic sine of <em>X</em>. <em>HSN</em> is a synonym.</td>
</tr>
<tr>
<td><em>SQR</em></td>
<td><em>SQR(X)</em></td>
<td>X ≥ 0</td>
<td>Return the square root of <em>X</em>. <em>SQRT</em> is a synonym.</td>
</tr>
<tr>
<td><em>SQRT</em></td>
<td><em>SQRT(X)</em></td>
<td><em>X</em> ≥ 0</td>
<td>Return the square root of <em>X</em>. <em>SQR</em> is a synonym.</td>
</tr>
<tr>
<td><em>STD</em></td>
<td><em>STD(v1, [v2, ...])</em></td>
<td></td>
<td>Return the standard deviation of the arguments, each element of any array arguments being treated as a single argument. Missing values shall be ignored.</td>
</tr>
<tr>
<td><em>STR$</em></td>
<td><em>STR$(x)</em></td>
<td></td>
<td>Return the numeric value <em>x</em> formatted as a string.</td>
</tr>
<tr>
<td><em>SUM</em></td>
<td><em>SUM(v1, [v2, ...])</em></td>
<td></td>
<td>Row-wise sum. Arrays passed as arguments are expanded.</td>
</tr>
<tr>
<td><em>TAN</em></td>
<td><em>TAN(X)</em></td>
<td></td>
<td>Return the tangent of <em>X</em>, in radians.</td>
</tr>
<tr>
<td><em>TAND</em></td>
<td><em>TAND(X)</em></td>
<td></td>
<td>Return the tangent of <em>X</em>, in degrees.</td>
</tr>
<tr>
<td><em>TANH</em></td>
<td><em>TANH(X)</em></td>
<td></td>
<td>Return the hyperbolic tangent of <em>X</em>. <em>HTN</em> is a synonym.</td>
</tr>
<tr>
<td><em>TCF</em></td>
<td><em>TCF(t, df)</em></td>
<td><em>df </em>&gt; 0</td>
<td>Return the value of the cumulative distribution function of the T distribution where <em>t </em>is the evaluation point and <em>df </em>is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>TDF</em></td>
<td><em>TDF(t, df)</em></td>
<td><em>df </em>&gt; 0</td>
<td>Return the value of the probability density function of the T distribution where <em>t </em>is the evaluation point and <em>df </em>is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>TIF</em></td>
<td><em>TIF(ᶲ, df)</em></td>
<td><p>0 ≤ <em>ᶲ </em>≤ 1</p>
<p><em>df </em>&gt; 0</p></td>
<td>Return the value of the inverse probability density function of the T distribution where <em>ᶲ </em>  is the probability and <em>df </em>is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>TIME$</em></td>
<td>No arguments</td>
<td></td>
<td>Return the current time as <em>"HH:MM:SS"</em>.</td>
</tr>
<tr>
<td><em>TIMER</em></td>
<td>No arguments</td>
<td></td>
<td>Return the number of seconds elapsed since midnight, per the system clock.</td>
</tr>
<tr>
<td><em>TRIM$</em></td>
<td><em>TRIM$(A$)</em></td>
<td></td>
<td>Return <em>A$</em> with both leading and trailing spaces removed.</td>
</tr>
<tr>
<td><em>TRN</em></td>
<td><em>TRN(df)</em></td>
<td></td>
<td>Return a random number in the T distribution where <em>df</em> is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>TRUE</em></td>
<td>No arguments</td>
<td></td>
<td>Return 1, which is taken as true.</td>
</tr>
<tr>
<td><em>TRUNCATE</em></td>
<td><em>TRUNCATE(X, Y%)</em></td>
<td><em>Y%</em> ≥ 0</td>
<td>Return <em>X</em> truncated (toward zero) to <em>Y%</em> decimal places (a negative <em>Y%</em> truncates to the left of the decimal point).</td>
</tr>
<tr>
<td><em>UBOUND</em></td>
<td><em>UBOUND(arrayname)</em></td>
<td></td>
<td>Return the upper bound (last valid subscript) of the named array. Works for both virtual (<em>ARRAY</em>) and real (<em>DIM</em>) arrays; returns missing if the array does not exist. <em>HBOUND</em> is the SAS-compatible spelling.</td>
</tr>
<tr>
<td><em>UCASE$</em></td>
<td><em>UCASE$(A$)</em></td>
<td></td>
<td>Return <em>A$</em> with every lowercase letter replaced by its uppercase equivalent. <em>UPPER$</em> is a synonym.</td>
</tr>
<tr>
<td><em>UCF</em></td>
<td><em>UCF(x)</em></td>
<td><em>0 ≤ x ≤ 1</em></td>
<td>Return the value of the cumulative distribution function of the uniform distribution where <em>x</em> is the evaluation point.</td>
</tr>
<tr>
<td><em>UDF</em></td>
<td><em>UDF(x)</em></td>
<td><em>0 ≤ x ≤ 1</em></td>
<td>Return the value of the probability density function of the uniform distribution where <em>x</em> is the evaluation point.</td>
</tr>
<tr>
<td><em>UIF</em></td>
<td><em>UIF(ᶲ)</em></td>
<td><em>0 ≤ ᶲ ≤ 1</em></td>
<td>Return the value of the inverse probability density function of the uniform distribution where <em>ᶲ </em> is the probability.</td>
</tr>
<tr>
<td><em>UPPER$</em></td>
<td><em>UPPER$(A$)</em></td>
<td></td>
<td>Synonym for <em>UCASE$</em>.</td>
</tr>
<tr>
<td><em>URN</em></td>
<td>No arguments</td>
<td></td>
<td>Return a uniformly distributed random number between 0 and 1.</td>
</tr>
<tr>
<td><em>VAL</em></td>
<td><em>VAL(s$)</em></td>
<td></td>
<td>Parse the string <em>s$</em> as a number and return its numeric value.</td>
</tr>
<tr>
<td><em>VAR</em></td>
<td><em>VAR(v1, [v2, ...])</em></td>
<td></td>
<td>Row-wise sample variance.</td>
</tr>
<tr>
<td><em>WCF</em></td>
<td><em>WCF(x, p, q</em>)</td>
<td><p><em>x</em> ≥ 0</p>
<p><em>p</em> &gt; 0</p>
<p><em>q</em> &gt; 0</p></td>
<td>Return the value of the cumulative distribution function of the Weibull distribution where <em>x</em> is the evaluation point, <em>p</em> is the scale parameter, and <em>q</em> is the shape parameter.</td>
</tr>
<tr>
<td><em>WDF</em></td>
<td><em>WDF(x, p, q</em>)</td>
<td><p><em>x</em> ≥ 0</p>
<p><em>p</em> &gt; 0</p>
<p><em>q</em> &gt; 0</p></td>
<td>Return the value of the probability density function of the Weibull distribution where <em>x</em> is the evaluation point, <em>p</em> is the scale parameter, and <em>q</em> is the shape parameter.</td>
</tr>
<tr>
<td><em>WIF</em></td>
<td><em>WIF(ᶲ, p, q</em>)</td>
<td><p>0 ≤ ᶲ ≤ 1</p>
<p><em>p</em> &gt; 0</p>
<p><em>q</em> &gt; 0</p></td>
<td>Return the value of the quantile function (inverse cumulative distribution function) of the Weibull distribution where ᶲ is the probability, <em>p</em> is the scale parameter, and <em>q</em> is the shape parameter.</td>
</tr>
<tr>
<td><em>WRN</em></td>
<td><em>WRN(p, q</em>)</td>
<td><p><em>p</em> &gt; 0</p>
<p><em>q</em> &gt; 0</p></td>
<td>Return a random number on the Weibull distribution where <em>p</em> is the scale parameter, and <em>q</em> is the shape parameter.</td>
</tr>
<tr>
<td><em>XCF</em></td>
<td><em>XCF(x, df)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>df &gt; 0</em></p></td>
<td>Return the value of the cumulative distribution function of the chi square distribution where <em>x</em> is the evaluation point and <em>df</em> is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>XDF</em></td>
<td><em>XDF(x, df)</em></td>
<td><p><em>x</em> ≥ 0</p>
<p><em>df &gt; 0</em></p></td>
<td>Return the value of the probability density function of the chi square distribution where <em>x</em> is the evaluation point and <em>df</em> is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>XIF</em></td>
<td><em>XIF(ᶲ, df)</em></td>
<td><p><em>0 ≤ ᶲ ≤ 1</em></p>
<p><em>df &gt; 0</em></p></td>
<td>Return the value of the inverse probability density function of the chi square distribution where <em>ᶲ </em>is the probability and <em>df </em>is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>XRN</em></td>
<td><em>XRN(df)</em></td>
<td><em>df &gt; 0</em></td>
<td>Return a random number in the chi square distribution where <em>df</em> is the number of degrees of freedom.</td>
</tr>
<tr>
<td><em>ZCF</em></td>
<td><em>ZCF(x [, mu, sigma])</em></td>
<td><em>sigma</em> &gt; 0</td>
<td><p>Returns the value of the cumulative     </p>
<p> distribution function of the normal distribution evaluated at <em>x</em>, where <em>mu</em> is the mean and <em>sigma</em> is the standard deviation. If <em>mu</em> and <em>sigma</em> are omitted, the Standard Normal distribution (mean 0, standard deviation 1) is used.</p></td>
</tr>
<tr>
<td><em>ZDF</em></td>
<td><em>ZDF(x [, mu, sigma])</em></td>
<td><em>sigma</em> &gt; 0</td>
<td><p>Returns the value of the probability    </p>
<p> density function of the normal distribution evaluated at <em>x</em>, where <em>mu</em> is the mean and <em>sigma</em> is the standard deviation. If <em>mu</em> and <em>sigma</em> are omitted, the Standard Normal    </p>
<p> distribution (mean 0, standard deviation 1) is used.</p></td>
</tr>
<tr>
<td><em>ZIF</em></td>
<td><em>ZIF(p [, mu, sigma])</em></td>
<td><p>0 ≤ <em>p</em> ≤ 1</p>
<p><em>sigma</em> &gt; 0</p></td>
<td><p>Returns the inverse    </p>
<p> cumulative distribution function (quantile) of the normal distribution for probability *p*, </p>
<p> where *mu* is the mean and *sigma* is the standard deviation. If *mu* and *sigma* are      </p>
<p> omitted, the Standard Normal distribution (mean 0, standard deviation 1) is used.</p></td>
</tr>
<tr>
<td><em>ZRN</em></td>
<td><em>ZRN([mu, sigma])</em></td>
<td><em>sigma</em> &gt; 0</td>
<td>Returns a random variate from the normal distribution where <em>mu</em> is the mean and <em>sigma</em> is the standard deviation. If arguments are omitted, the Standard Normal distribution (mean 0, standard deviation 1) is used.</td>
</tr>
</tbody>
</table>

- Functions returning character values end with *\$.*
- Functions returning numeric values do not end with *\$.*

Function Arguments:

- Variable ranges may not be function arguments.
- If numeric argument set to character value (or vice versa): function call fails with error.
- Argument values outside permitted range: function call fails with error.
- Invalid arguments to mathematical functions (e.g., non-positive argument to *LOG*): fails with error

**Aliases:** Multiple function names separated by “/” are aliases of the same function. All aliases shown in the function table shall be supported; additional aliases are not required.

Aggregate Functions:

- Ignore missing values when making computations.
- If no non-missing arguments passed: return missing value.

### 7.3 Operators and Expression Evaluation

**Operator Precedence:** From highest (binds tightest) to lowest:

| Precedence | Operators | Associativity |
|---|---|---|
| 1 (highest) | Unary `-` (negation), *NOT* | prefix |
| 2 | `^` (exponentiation) | Left |
| 3 | `*`, `/` | Left |
| 4 | `+`, `-` (also string concatenation, see below) | Left |
| 5 | `=`, `<>`, `<`, `<=`, `>`, `>=` | Left |
| 6 | *AND* | Left |
| 7 (lowest) | *OR*, *XOR* | Left |

Notes:

- Unary `-` and *NOT* bind tighter than every binary operator, including `^`: `-2^2` evaluates to `4` (negation is applied first, then squared), not `-4`.
- `^` is left-associative, not right-associative: `2^3^2` evaluates to `(2^3)^2 = 64`, not `2^(3^2) = 512`.
- Comparison operators are left-associative and chain like any other left-associative operator rather than short-circuiting a multi-term comparison: `1<2<3` parses as `(1<2)<3`.
- *AND* binds tighter than *OR*/*XOR*, which share a precedence level.
- *AND* and *OR* evaluate their right operand only when it can matter: a false left operand decides *AND* (result 0) and a true left operand decides *OR* (result 1) without evaluating the right, so `IF X <> 0 AND 1/X > 1` does not divide by zero. A missing left operand still gives missing. *XOR* always evaluates both.
- `^` and `**` are interchangeable spellings of exponentiation, accepted in every expression-parsing context (the main statement parser and `SELECT` filter expressions alike). Prior to the fix for issue #65, the two contexts diverged (the main parser accepted only `^`; `SELECT` accepted only `**`); this is now resolved and both spellings work everywhere.
- *MOD* is not an infix operator — it is the two-argument function *MOD(x,y)* (see §7.2). There is no *DIV* operator or function.
- Parentheses group in the ordinary way, resetting precedence inside.

Expression Types:

- Arithmetic expressions: Numeric values, variables, and functions combined with arithmetic operators.
- String expressions: Character values, variables, and functions combined with string operators. String concatenation reuses the `+` operator at the same precedence as numeric addition (there is no dedicated concatenation operator); comparison operators also apply to two strings (lexicographic ordering). Any other operator (e.g. `-`, `*`, *AND*) applied to a string operand is a type-mismatch error.
- Logical expressions: Boolean values resulting from comparisons and logical operations.

**Type Checking:** Type mismatches in expressions result in error messages (e.g., adding numeric to character value).

## 8. IMPLEMENTATION NOTES

### 8.1 Usage

*sdata* \[*options*\] *\[filename\]*

See §8.11 below for the full list of options.

#### 8.11 Command-Line Options

#### The interpreter accepts the following command-line options:

An unrecognized option, or a second command-file argument, is an error (exit status 1); a command file that is not a regular file is reported as such.

General:

- *-h* / *--help*: Print a usage summary and exit.
- *-v* / *--version*: Print the version string and exit.
- *--copyright*: Print copyright and license information and exit.

Memory Management:

- *-m* \<*n*\>: Maximum in-memory table size. The unit is cells (rows × columns). 0 means unlimited (all data stays in memory). When the table exceeds this limit the rows are spilled to a temporary SQLite database, created in the directory named by TMPDIR (or TEMP / TMP), else /tmp, and removed on exit.
- *-t* \<*n*\>: Maximum number of temporary variables/array elements. 0 means unlimited.

Character Variables:

- *--clen* \<*length*\>: Maximum character variable length (default: 256).
- *--max-nesting=*\<*n*\>: Parser nesting limit for parentheses and block structures (default: 250; *n* must be a positive integer). The default suits the standard 8 MB stack; much larger values can exhaust it, which stops the script with the out-of-stack-space error.

Execution Control:

- *--noshell*: Disable the *SYSTEM* command and the *SHELL* function.
- *--ignore-math-errors*: Convert math domain errors (invalid arguments, *0/0*) into a warning and a missing value instead of a hard error. Disabled by default. See §2.4 and §2.5.
- *-k* / *--continue-on-error*: Continue executing the script after a statement-level error rather than aborting; the error message is printed to standard error and processing resumes with the next statement. After a caught error, *ERR()* returns 1 and *ERL()* returns the record number where the error occurred (see the *ERR*/*ERL* function rows, §7.2).
- *--nosubmit*: Disable the *SUBMIT* command.
- *--shell-timeout* \<*seconds*\>: Timeout for the *SYSTEM* command and the *SHELL* function. 0 disables the timeout (unlimited). Default: 300 seconds in batch mode, 0 (unlimited) in interactive mode. Requires the *timeout(1)* utility on *PATH*; if absent, a one-time warning is printed and the limit is not enforced. Can also be adjusted at runtime with *OPTIONS SHELLTIMEOUT n*.

Diagnostics:

- *--progress*: Report record-count progress on standard error for long-running operations (*USE* file loads, the per-record *RUN* data step, and *SORT*). A counter is printed every 10,000 records and updated in place; written only to standard error, never to the data stream. Can also be enabled at runtime with *OPTIONS PROGRESS YES*.
- *--debug*\[*=N*\]: Enable the debug inspection prompt used by *BREAK* (see §7.1's *BREAK* row for the prompt's own commands). *N* selects the verbosity level (default 3 if omitted): 1 (sparse) traces *USE*/*SUBMIT*/*RUN* completion events only; 2 (normal) adds a per-record header (annotated with BY-group transitions), *IF*/*ELSE* outcomes, *FOR* iterations, *SELECT* filter decisions, and *DELETE* marks; 3 (verbose) adds every *LET*/*SET* assignment. In interactive sessions, any non-zero level also pauses execution before each record at the inspection prompt. The level can be changed at runtime with *OPTIONS DEBUG n*.

Input Control:

- *-u* \<*filename*\>: Open the specified file as the input dataset (Equivalent to a *USE* statement).
- *--infmt* \<*format*\> or *--infmt=*\<*format*\>: Specify the format of the input dataset: *csv*, *ods* or *odf*, *xlsx* or *ooxml*, or *c5* (C4.5 / C5.0), in any case. It is used by the *-u* dataset and by any *USE* without */FMT=*. It counts as an explicit format, so for a *.data*, *.test* or *.cases* file it decides between C4.5 / C5.0 and CSV, overriding the names-file rule (§4.1).

Output Control:

- *-o* \<*filename*\>: Open the specified file for console output (Equivalent to an *OUTPUT* statement).
- *-p* \<specstr\>: Pager specification for interactive mode.
- *-q*: Suppress writing of console output to standard output (can be undone with *ECHO ON*).
- *-s* \<*filename*\>: Open the specified file as the output dataset (Equivalent to a *SAVE* statement).
- *--outfmt* \<*format*\> or *--outfmt=*\<*format*\>: Specify the format of the output dataset: *csv*, *ods* or *odf*, *xlsx* or *ooxml*, in any case. It is used by the *-s* dataset and by any *SAVE* without */FMT=*. *--outfmt c5* is an error (exit status 1), because C4.5 / C5.0 is read-only.

#### 8.12 Argument

The name of a script (“command file”) to run. If not specified then an interactive session is opened.

### 8.2 Case Insensitivity

The language is entirely case insensitive:

- Variable names: *TEMP*, *temp*, and *Temp* refer to same variable.
- Commands: *PRINT*, *print*, and *Print* are equivalent.
- Function names: *SIN*, *sin*, and *Sin* are equivalent.
- Keywords: *IF*, *if*, and *If* are equivalent.

**Exception:** Character string literals preserve case: - *"Hello"* and *"HELLO"* are different values.

### 8.3 Reserved Names and Keywords

Command and function names are reserved keywords in the sdata language. A column or variable whose name collides with a reserved keyword (e.g. a CSV file containing a column literally named `AS` or `USE`) can still be referenced using the backtick quoted-identifier form (see Section 3.2). When a dataset is loaded via *USE* and a column name matches a reserved keyword, sdata emits an advisory warning of the form:

> ``warning: column "AS" matches a reserved keyword; reference it as `AS` or rename it``

This warning can be suppressed with *OPTIONS WARNRESERVED NO*. Best practice remains to avoid reserved keyword names in column names when possible.

### 8.4 Error Messages

All error conditions specified in this document shall produce clear, descriptive error messages that:

- Identify the nature of the error.
- Indicate the location (line number if applicable).
- Suggest corrective action where appropriate.

### 8.5 Future Extensions

This specification notes several areas where future versions may provide additional capabilities:

- Additional file format support (beyond CSV, ODF, OOXML and read-only C4.5 / C5.0 input).
- Numeric literals in bases other than ten.
- Enhanced formula evaluation in spreadsheets.

These extensions are noted for planning purposes but are not requirements for the initial implementation.
