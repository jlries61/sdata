-- C5 reader: two 70-character attribute names sharing their first 66
-- characters are each cut to 64 (with the $ counting) with a warning; the
-- second collides and gets a numeric tail, so no column is lost.
USE "tests/data/c5/long.data"
NAMES
DISPLAY
QUIT
