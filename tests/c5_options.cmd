-- C5 reader and the USE options (basic.data).  /TYPES= makes a discrete
-- column integer (non-integers become missing with a warning that cites the
-- physical line, not the case number: a blank and a comment line precede
-- cases 3-5) and a continuous column integer (51.5 truncated).  /MISSING=
-- applies to numeric columns only: a -1 age becomes missing, a -1 agent
-- stays text.  /SKIP= and /MAXROWS= count cases.  /NSCAN= gives a note;
-- /HEADER= and /DLM= change nothing.
USE "tests/data/c5/basic.data" /TYPES="AGENT%"
NAMES
DISPLAY
USE "tests/data/c5/basic.data" /TYPES="AGE%"
DISPLAY
USE "tests/data/c5/basic.data" /MISSING="-1"
DISPLAY
USE "tests/data/c5/basic.data" /SKIP=1 /MAXROWS=2
DISPLAY
USE "tests/data/c5/basic.data" /NSCAN=5
USE "tests/data/c5/basic.data" /HEADER=NO /DLM=";"
NAMES
DISPLAY
-- /TYPES= names the columns as finally loaded: the 64-character cut name
-- works; the full 70-character attribute name is an unknown column.
USE "tests/data/c5/long.data" /TYPES="Average page view duration for sessions referred by partner sit%"
NAMES
USE "tests/data/c5/long.data" /TYPES="Average page view duration for sessions referred by partner site nAlph%"
QUIT
