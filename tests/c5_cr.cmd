-- C5 reader: classic-Mac CR-only line endings (names and data files).  A
-- lone CR ends a line, as in the CSV reader, so this loads like c5_crlf; the
-- last case is short, and its warning cites physical line 7.  The CRLF copy
-- after it must cite the same line: a CRLF is one line end, not two.
USE "tests/data/c5/cr.data"
NAMES
DISPLAY
USE "tests/data/c5/crlf_count.data"
DISPLAY
QUIT
