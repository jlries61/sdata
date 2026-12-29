-- C5 explicit format: /FMT=C5 with no .names partner names both candidates
-- tried; /FMT=C5 on a bare unquoted name (upper-cased to EXPLICIT) appends the
-- default extension .DATA and resolves through FPATH.
USE "tests/data/c5/nopartner.data" /FMT=C5
FPATH "tests/data/c5" /USE
USE explicit /FMT=C5
NAMES
QUIT
