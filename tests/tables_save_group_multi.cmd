-- ADR-092: /SAVE takes one table; a group of two is two.
USE "tests/data/tables_groups.csv"

TABLES (a b)*c /SAVE="tests/data/tables_save_group_multi_out.csv"
QUIT
