REM USE /PREFIX= names a column with no usable header name (sdata#143,
REM ADR-088): <prefix><n>, n the 1-based column position; default COL.
REM Headerless CSV, default and chosen prefix:
USE "tests/data/prefix_a.csv" /HEADER=NO
NAMES
USE "tests/data/prefix_a.csv" /HEADER=NO /PREFIX=X
NAMES
REM Per-dataset prefixes keep merged headerless files apart (no collision
REM warnings); a quoted value and lower case are accepted (names are
REM upper-cased like any column name):
USE "tests/data/prefix_a.csv" (HEADER=NO PREFIX=A), "tests/data/prefix_b.csv" (HEADER=NO PREFIX="b_")
NAMES
PRINT A1 A2 A3 B_1 B_2
RUN
REM Without prefixes the same merge collides, as before:
USE "tests/data/prefix_a.csv" (HEADER=NO), "tests/data/prefix_b.csv" (HEADER=NO)
NAMES
REM A single spec may carry it in parentheses too:
USE "tests/data/prefix_a.csv" (HEADER=NO PREFIX=Q)
NAMES
REM A blank header cell gets the prefix as well, in CSV, OOXML and ODF:
USE "tests/data/prefix_blank_header.csv"
NAMES
USE "tests/data/prefix_blank_header.csv" /PREFIX=F
NAMES
USE "tests/data/prefix_blank_header.xlsx" /PREFIX=F
NAMES
USE "tests/data/prefix_blank_header.ods" /PREFIX=F
NAMES
PRINT A F2$ C
RUN
QUIT
