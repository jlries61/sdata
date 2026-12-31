-- ADR-091 (sdata#144): a USE statement-level option is a default for every
-- dataset; a dataset's own "(...)" option overrides it.
-- headerless files: /HEADER=NO and /PREFIX=A for both, B for the second
USE "tests/data/stmtdef_h1.csv", "tests/data/stmtdef_h2.csv" (PREFIX=B) /HEADER=NO /PREFIX=A
DISPLAY
-- a per-dataset HEADER=YES overrides the statement-level /HEADER=NO
USE "tests/data/stmtdef_a.csv" (HEADER=YES), "tests/data/stmtdef_h2.csv" /HEADER=NO /APPEND
DISPLAY
-- /MISSING= applies to both inputs of a match-merge
USE "tests/data/stmtdef_a.csv", "tests/data/stmtdef_b.csv" /BY=K /MISSING="-9"
DISPLAY
-- a per-dataset SKIP=0 overrides a statement-level /SKIP=1 (0 is a value)
USE "tests/data/stmtdef_h1.csv" (SKIP=0), "tests/data/stmtdef_h2.csv" /HEADER=NO /SKIP=1 /APPEND
DISPLAY
-- a single dataset may now combine "(...)" options with slash options
USE "tests/data/stmtdef_h1.csv" (KEEP=COL2) /HEADER=NO
DISPLAY
QUIT
