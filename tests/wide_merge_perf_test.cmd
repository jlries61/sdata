-- Wide positional merge performance guard (sdata-core#202). Merges a
-- 100-row x 3,000-column file with a 1-column file. Every by-name cell
-- access on SData.Transient_Table used to scan all columns, making the
-- merge O(rows x cols^2) (2,000 columns took 49 s); with the hashed index
-- it finishes well inside this suite's 10 s per-test timeout, so a
-- regression fails by timing out.
USE "tests/data/wide_merge_gen/wide.csv", "tests/data/wide_merge_gen/label.csv"
RUN
QUIT
