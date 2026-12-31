-- ADR-089: a TABLES request that is one array name or one dash range gives
-- one one-way table per variable, in order (array members, or table order).
USE "tests/data/tables_array.csv"
ARRAY ch$ `Visit Type$`-`US State$` Email$
-- a virtual array of names with spaces, and options applying to each table
TABLES ch$ /MISSING /NOCUM
-- a dash range, alongside a plain request
TABLES `Browser$`-`US State$` N
-- a DIM array (element columns X(1), X(2))
NEW
USE "tests/data/tables_array.csv" (KEEP=N)
DIM X(2)
LET X(1) = N > 2
LET X(2) = N > 3
RUN
TABLES X /NOPERCENT
-- /SAVE with an array of one member is one table
ARRAY one N
TABLES one /SAVE="tests/data/tables_array_one_out.csv"
SYSTEM "cat tests/data/tables_array_one_out.csv"
SYSTEM "rm -f tests/data/tables_array_one_out.csv"
QUIT
