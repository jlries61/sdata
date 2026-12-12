-- -u <file> and -s <file> on the command line are equivalent to USE and SAVE
-- statements (design.md §8.1).  -s used to build its SAVE node by hand with an
-- empty Save_List, which means a bare SAVE (cancel), so nothing was saved
-- (milestone 2026-12-02 finding P-11).  The flags open tests/data/sample.csv
-- and target tests/data/cli_use_save_options_out.csv; delete any stale copy
-- first so the reload below proves this run wrote it.
SYSTEM "rm -f tests/data/cli_use_save_options_out.csv"
LET TOTAL = VAL1 + VAL2 + VAL3
RUN
USE "tests/data/cli_use_save_options_out.csv"
DISPLAY
