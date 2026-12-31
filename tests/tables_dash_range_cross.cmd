-- ADR-089: a dash range cannot be crossed with '*'.
USE "tests/data/tables_array.csv"
TABLES `Visit Type$`-Browser$*N
QUIT
