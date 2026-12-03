-- F08 regression: a CSV with NUL bytes (UTF-16 saved without a byte-order
-- mark) is refused in AUTO mode with a message naming the fix, instead of
-- loading NULs into column names and values.  The named charset reads it.
-- Run with -k.
USE "tests/data/utf16le_nobom.csv"
USE "tests/data/utf16be_nobom.csv"
USE "tests/data/utf16le_nobom.csv" /CHARSET=UTF-16LE
PRINT A, B
RUN
USE "tests/data/utf16be_nobom.csv" /CHARSET=UTF-16BE
PRINT A, B
RUN
QUIT
