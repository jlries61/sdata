-- Performance regression guard (standards review remediation #10).
--
-- Exercises the three data-step paths that were O(n^2) before v0.9.7 on a
-- non-trivial row count:
--   1. per-record output flush  (Get_Column_Type whole-column copy)
--   2. transient /APPEND build   (Add_Row/Set_Value copy-per-cell)
--   3. BY re-sort                (BY dispatched per record)
--
-- With the linear implementations this takes about 3.6 s on a single-core
-- box (measured 2026-12-02): under 3x headroom, so a busy machine can trip
-- it.  If any path regresses to O(n^2), 20k/40k rows take minutes and this
-- test blows the harness 10s per-test timeout (TIMEOUT in the Makefile) ->
-- the suite fails.
-- The point is the time bound; the printed count is just a correctness anchor.
OPTIONS SAVEOVERWRT YES

-- Generate 20k rows and write them out (exercises path #1).
REPEAT 20000
LET X = RECNO
LET GRP$ = IF(MOD(RECNO, 2) = 1, "A", "B")
SAVE "tests/data/perf_regression_a.csv"
RUN
NEW

-- Vertically stack two copies -> 40k rows (exercises path #2, then #1).
USE "tests/data/perf_regression_a.csv", "tests/data/perf_regression_a.csv" /APPEND
SAVE "tests/data/perf_regression_b.csv"
RUN
NEW

-- Group the 40k rows and count (exercises path #3, then #1).
USE "tests/data/perf_regression_b.csv"
BY GRP$
IF BOF THEN SET na = 0
IF GRP$ = "A" THEN SET na = na + 1
RUN
REPEAT 1
PRINT "A rows=", na
RUN

-- ---- audit remediation #3: reshape-command efficiency guards ----
-- TABLES on a high-cardinality column (20000 distinct X over 80000 rows) guards
-- Build_Levels / cell-index lookups against the O(rows*levels) linear-scan
-- regression; STATS with six statistics guards the per-statistic column
-- re-copy.  Wrapped in ECHO OFF so the timed work runs but produces no console
-- output -- the 10s timeout is the guard; TABLES/STATS output correctness is
-- covered by their own functional tests.
NEW
ECHO OFF
USE "tests/data/perf_regression_b.csv", "tests/data/perf_regression_b.csv" /APPEND
TABLES X
STATS X /STATS=N MIN MEAN MAX STD SUM /NOPRINT

-- K>=3 crossing guards Render_List against the Cartesian-product odometer.
-- Four columns of 200 levels each give a 200^4 (~1.6e9) product: the old walk
-- enumerated all of it (blowing the 10s timeout) though only ~200 tuples are
-- ever observed.  The observed-and-sorted walk stays proportional to the rows.
NEW
REPEAT 5000
LET A = MOD(RECNO, 200)
LET B = MOD(RECNO, 200)
LET C = MOD(RECNO, 200)
LET D = MOD(RECNO, 200)
SAVE "tests/data/perf_regression_c.csv"
RUN
NEW
USE "tests/data/perf_regression_c.csv"
TABLES A*B*C*D
ECHO ON
END
