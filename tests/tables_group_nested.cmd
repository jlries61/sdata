-- ADR-092: groups do not nest.
USE "tests/data/tables_groups.csv"

TABLES ((a b) c)*d
QUIT
