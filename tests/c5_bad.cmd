-- C5 reader warnings: undeclared discrete values (10 shown, then a total),
-- a non-numeric continuous value (stored missing), out-of-range numbers
-- (warned as the CSV reader warns them), a short case (padded with missing)
-- and a long case (extra fields ignored).  Warnings cite the physical line:
-- a comment line after the first case puts every later line one ahead of
-- its case number.
USE "tests/data/c5/bad.data"
DISPLAY
QUIT
