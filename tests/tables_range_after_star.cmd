-- ADR-089: a range after '*' is rejected with the same message.
USE "tests/data/tables_array.csv"
TABLES N*`Visit Type$`-Browser$
QUIT
