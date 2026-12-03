-- F44: Ctrl-D (ASCII EOT) on a line by itself ends the session like end-of-file.
-- A Windows console delivers EOT as a character rather than EOF.  Nothing after
-- the EOT line runs.
LET X = 1
PRINT "before"
RUN

PRINT "after"
RUN
QUIT
