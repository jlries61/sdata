# USE `/PREFIX=` and the documented `COLn` naming rule

**Date:** 2026-12-29 · **Issue:** sdata#143 · **ADR:** ADR-088 (sdata), ADR-0032 (sdata-core)

## Intent

A headerless file (`/HEADER=NO`) gets columns `COL1`, `COL2`, … That rule is undocumented, and when
several headerless files are merged every one of them produces `COL1…`, so their columns collide
("last dataset wins") and the earlier file's data is silently replaced. The user wants the rule
documented and a way to choose the prefix (user decision, 2026-12-29: "Documentation plus /PREFIX=
as you described it").

## The rule (documented as it is today, with the prefix made selectable)

A column with no usable name is named `<prefix><n>`: the prefix (default `COL`) followed by the
column's 1-based position in the file. That covers every column of a CSV read with `/HEADER=NO`
(the ODF and OOXML readers always take row 1 as the header), and a blank (or otherwise unusable)
header cell in a CSV, ODF or OOXML file. As for any column, a character column's
name then gains `$` (`COL2$`). If the generated name equals another column's name, the usual
duplicate-name rule applies (within a file the last column wins with a warning; across merged files
the last dataset wins with a warning) — `/PREFIX=` is the remedy.

## Decisions

- **Syntax:** `/PREFIX=<name>` on USE, as a whole-statement option, and `PREFIX=<name>` as a
  per-dataset option in a spec's parentheses, exactly where `/TYPES=` is accepted. USE only: SAVE
  and its targets reject it, as they reject `TYPES=`. Example:
  `USE "a.csv" (HEADER=NO PREFIX=A), "b.csv" (HEADER=NO PREFIX=B)` gives `A1 A2 A3 B1 B2`.
- **Value:** an unquoted name or a quoted string. It must start with an ASCII letter or `_` and
  contain only ASCII letters, digits and `_`, so every generated name can be typed bare; at most 32
  characters. Anything else is a parse error (`/PREFIX= must be a name of at most 32 characters: a letter or _
  followed by letters, digits or _`). Like every column name the result is stored in upper case
  (`/PREFIX=abc` gives `ABC1`; found while implementing).
- **Blank header cells** use the prefix too: one rule, "a column with no usable name".
- **Formats:** CSV, ODF and OOXML. C4.5/C5.0 always names its attributes, so the option has no
  effect there (accepted, not an error). MOCK ignores it likewise.
- **sdata-core:** `Execute_USE` and `File_IO.Open_Input` gain `Column_Prefix : String := "COL"`,
  threaded to the CSV, ODF and OOXML readers, replacing their literal `"COL"`. The default keeps
  data-vandal (which never passes it) byte-for-byte unchanged.

## Approaches considered

1. **A parameter threaded through `Execute_USE` → `Open_Input` → readers** (chosen). Same path as
   `/TYPES=` (ADR-084); explicit, per-call, so a merge can give each input its own prefix.
2. *A runtime global set around each load.* Fewer signature changes, but hidden state that a later
   load could inherit by mistake; rejected.
3. *Rename columns after loading.* Can't tell a generated `COL2` from a real header `COL2`;
   rejected.

## Not done

data-vandal's parser does not gain `PREFIX=`; `--infmt`-style CLI defaults and an `OPTIONS PREFIX`
are not added.
