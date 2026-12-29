-- C5 reader in a multi-file USE: a C5 dataset match-merged with a CSV by
-- AGE, and per-dataset RENAME= and KEEP= honoured on the C5 spec.  RENAME=
-- is applied before KEEP= (design.md, USE), so KEEP= naming the old name
-- OUTCOME$ keeps only AGE; naming the new name Y$ keeps the renamed column.
USE "tests/data/c5/basic.data", "tests/data/c5/extra.csv" /BY=AGE
NAMES
DISPLAY
USE "tests/data/c5/basic.data" (KEEP=AGE OUTCOME$ RENAME=(OUTCOME$=Y$)), "tests/data/c5/extra.csv" /BY=AGE
NAMES
DISPLAY
USE "tests/data/c5/basic.data" (KEEP=AGE Y$ RENAME=(OUTCOME$=Y$)), "tests/data/c5/extra.csv" /BY=AGE
NAMES
DISPLAY
QUIT
