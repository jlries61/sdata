-- ADR-092: the first subscript may not be larger.
USE "tests/data/tables_groups.csv"
DIM X(2)
TABLES X(2:1)
QUIT
