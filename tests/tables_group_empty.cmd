-- ADR-092: an empty group is an error.
USE "tests/data/tables_groups.csv"

TABLES ()*a
QUIT
