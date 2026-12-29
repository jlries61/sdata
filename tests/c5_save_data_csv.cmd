-- SAVE "x.data" with no /FMT= keeps writing CSV after a C5 load (C5 is
-- read-only); reading it back (no .names partner) loads it as CSV.
USE "tests/data/c5/classic.data"
SAVE "tests/data/c5_roundtrip_out.data"
RUN
USE "tests/data/c5_roundtrip_out.data"
NAMES
DISPLAY
QUIT
