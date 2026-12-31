-- ADR-092: a subscript must be within the array's bounds.
USE "tests/data/tables_groups.csv"
DIM M(0 TO 1)
TABLES M(2)
QUIT
