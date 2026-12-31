-- A malformed colon range is a parse error inside a crossing too.
USE "tests/data/tables_array.csv"
TABLES N*X1:Y2
QUIT
