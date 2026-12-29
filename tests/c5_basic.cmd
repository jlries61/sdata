-- C5 reader: target-attribute form.  A .data file with a .names partner is
-- read as C5: continuous, value-list, [ordered], ignore, date, time and
-- discrete N attributes; escaped names/values; NULL kept as text; ? and N/A
-- missing; a " inside a value kept; blank and comment lines skipped; the
-- last case (no final newline) loaded.
USE "tests/data/c5/basic.data"
NAMES
DISPLAY
QUIT
