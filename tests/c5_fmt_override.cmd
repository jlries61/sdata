-- C5 extension rule: an explicit /FMT= decides for .data files.  prose.data
-- has a UCI-style prose .names partner, so without /FMT= it is read as C5
-- and the prose fails to parse; /FMT=CSV reads it as the headered CSV it is.
USE "tests/data/c5/prose.data"
USE "tests/data/c5/prose.data" /FMT=CSV
NAMES
DISPLAY
-- The per-dataset form decides per file: (FMT=CSV) beats the partner, and
-- the C45 alias reads classic.data as C5 in the same multi-file USE.
USE "tests/data/c5/prose.data" (FMT=CSV), "tests/data/c5/classic.data" (FMT=C45)
NAMES
DISPLAY
QUIT
