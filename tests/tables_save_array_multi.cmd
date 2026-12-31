-- ADR-089: /SAVE takes one table; an array of two members is two.
USE "tests/data/tables_array.csv"
ARRAY ch$ `Visit Type$` Browser$
TABLES ch$ /SAVE="tests/tmp_tables_array_multi.csv"
QUIT
