-- ADR-089: an array cannot (yet) be crossed with '*'.
USE "tests/data/tables_array.csv"
ARRAY ch$ `Visit Type$` Browser$
TABLES ch$*N
QUIT
