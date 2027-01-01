# TABLES: parenthesised groups and array elements (sdata#157, sdata#158)

**Date:** 2026-12-30 | **Status:** Approved (user, 2026-12-30: "Go ahead"; no nested groups)

## Intent

Let a TABLES request say `a*(b c)` without first defining an array (#157), and let it name an
array element such as `X(1)` or an element range `X(2:3)` (#158). Both need the same parser
change: what a `(` means after a factor.

## Decisions

1. **Group.** `( item item ... )` is a factor. Its items are names, dash ranges, colon ranges,
   array names and array elements; it stands for the items' variables, in order, concatenated.
   A request crosses every combination of its factors, leftmost slowest (ADR-090), so
   `a*(b c)` is `a*b a*c` and `(a b)*(c d)` is `a*c a*d b*c b*d`. A group may stand alone
   (`tables (a b)` is one one-way table per member) and may appear on either side of `*`.
2. **No nesting, no crossing inside** (user, 2026-12-30): `((a b) c)` and `(a*b c)` are parse
   errors. `()` is a parse error, and so is a missing `)`.
3. **Element.** `NAME(i)` and `NAME(i:j)`, with integer literals (an optional leading `-`, for
   DIM's custom bounds), name element i, or elements i through j, of the array NAME — virtual or
   DIM — using the array's own subscripts. `i > j` is a parse error. Resolved when TABLES runs:
   NAME not an array, or a subscript out of range, is a run-time error before any output.
4. **Disambiguation.** After a name, `(` followed by a number or `-` is a subscript; `(` followed
   by a name starts a group, which begins the next request. So `tables x (a b)*c` is two requests.
   Subscripts in TABLES are literals only, so this is never ambiguous.
5. Duplicate members are not checked (as with arrays). `/SAVE=` still takes exactly one table;
   a group that expands to more is refused when TABLES runs (ADR-090 point 1).

## Approaches considered

- **Expand groups in the parser** into separate requests: rejected, because array members and
  ranges are resolved at run time (ADR-089), and a group may contain them.
- **Group as a list of members on the factor node** (chosen): the factor node gains a `Members`
  list and element bounds; the executor's factor expansion recurses one level. Small AST change,
  executor change local to `Factor_Names`.

## Left to the builder

Error wording; the ADR (ADR-092); HELP TABLES, the man page and design.md's TABLES row and
element-range section.
