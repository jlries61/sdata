-- C5 reader and /CHARSET=, which applies to both files.  latin1.names and
-- latin1.data are ISO-8859-1: /CHARSET=LATIN1 shows Café in a column name
-- and in a value.  Without /CHARSET= the bytes load as they are, as the CSV
-- reader does under AUTO (no error).  A named UTF-16 charset on a file with
-- no NUL bytes is refused as not UTF-16, as the CSV reader refuses it.
USE "tests/data/c5/latin1.data" /CHARSET=LATIN1
NAMES
DISPLAY
USE "tests/data/c5/latin1.data"
NAMES
DISPLAY
USE "tests/data/c5/basic.data" /CHARSET=UTF-16
USE "tests/data/c5/basic.data" /CHARSET=UTF-16LE
QUIT
