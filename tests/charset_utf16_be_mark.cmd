-- /CHARSET=UTF-16 takes the byte order from a byte-order mark and assumes
-- little-endian only when there is none (design.md, CSV input).  It used to
-- ignore the mark and always read little-endian, so a big-endian file loaded
-- as garbage with no error (milestone 2026-12-02 finding P-3).
-- Big-endian with a mark (FE FF):
USE "tests/data/utf16be_bom.csv" /CHARSET=UTF-16
DISPLAY
-- Little-endian with a mark (FF FE): unchanged.
USE "tests/data/charset_utf16le.csv" /CHARSET=UTF-16
NAMES
-- Little-endian without a mark: still the default.
USE "tests/data/utf16le_nobom.csv" /CHARSET=UTF-16
NAMES
QUIT
