-- ADR-092 (sdata#157): a parenthesised group in a TABLES request stands for
-- its items' variables in order; a request crosses every combination,
-- the leftmost factor varying slowest.
USE "tests/data/tables_groups.csv"
-- a*(b c) is a*b a*c
TABLES a*(b c) /LIST /NOCUM /NOPERCENT
-- (a b)*(c d) is a*c a*d b*c b*d
TABLES (a b)*(c d) /LIST /NOCUM /NOPERCENT
-- a group may hold ranges and array names
ARRAY v b c
TABLES (x1:x3 y)*a /LIST /NOCUM /NOPERCENT
TABLES (v a-b)*y /LIST /NOCUM /NOPERCENT
-- a group alone: one one-way table per member
TABLES (c d) /NOCUM /NOPERCENT
-- after a name, "(" followed by a name starts a new request: two requests
TABLES y (a b)*c /LIST /NOCUM /NOPERCENT
-- a continuation comma may fall between a group's items
TABLES (a,
        b)*d /LIST /NOCUM /NOPERCENT
QUIT
