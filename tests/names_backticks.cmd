-- NAMES shows a name in backticks when it could not be typed bare
-- (ADR-086): spaces, a keyword, a leading digit, a slash.  Plain names,
-- including ones with '.', '_' and type suffixes, stay bare.  Session
-- variables follow the same rule.  The quoted forms paste back as input.
USE "tests/data/names_quoting.csv"
SET `TOTAL COUNT` = 3
SET PLAIN = 1
PRINT `A B$`, `BY`, `1ST`, `MAIN/HOME`, OK.NAME$, _N%, `TOTAL COUNT`
RUN
NAMES
QUIT
