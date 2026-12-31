-- ADR-090: /SAVE takes one table; ARR*Y with two members is two.
USE "tests/data/tables_array.csv"
ARRAY ch$ `Visit Type$` Browser$
TABLES ch$*N /SAVE="tests/data/tables_save_cross_multi_out.csv"
QUIT
