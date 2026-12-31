-- ADR-092: a group cannot contain '*'.
USE "tests/data/tables_groups.csv"

TABLES (a*b c)
QUIT
