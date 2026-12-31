# TABLES groups and array elements — Implementation Plan

**Spec:** doc/specs/2026-12-30-tables-groups-and-elements-design.md
**Execution:** native (single small change).

1. AST (`src/ast/sdata-ast.ads/.adb`): `Variable_List_Node` gains `Members : Variable_List`
   (a group's items), `Is_Element : Boolean`, `Elem_Lo, Elem_Hi : Integer`. `Free` frees
   `Members` recursively.
2. Parser (`Parse_Table_Factor`, `Parse_TABLES`): a factor may start with `(` (group of items,
   each parsed as a non-group factor); after a name, `(` + number/`-` is a subscript (two-token
   lookahead by copying the lexer context). The request loop also starts a request on `(`;
   after `*`, a `(` is accepted as a factor.
3. Executor (`Expand_Requests.Factor_Names`): a group concatenates its members' names; an
   element resolves through `Get_Array_Bounds` / `Get_Array_Element_Column`.
4. Tests: groups (`a*(b c)`, `(a b)*(c d)`, `(x1:x3 y)*z`, group alone, group + array),
   elements (`X(1)*X(2)`, `X(1:2)*Y`, virtual-array element, DIM custom bounds), errors
   (nested, `*` inside, empty, missing `)`, `i > j`, not an array, out of range, /SAVE with group).
5. Docs: HELP TABLES (+ help_all/help_lowercase/help_use snapshots as affected), man page,
   design.md, ADR-092 + table row. Gate: make check, check-syntax-doc-sync, check-adr-table,
   complexity-check, fuzz-corpus.
