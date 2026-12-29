-- TABLES on a spilled table: performance guard and spilled-path coverage.
-- A 10,000-row x 41-column table read with MAXINTAB 100000 spills to the
-- SQLite backing store. TABLES used to re-read the whole spilled table on
-- every pass down a column (over 20 s here); it now gathers each crossing
-- variable once, so a regression times out at the suite's 10 s limit.
-- The output is identical to the same script with MAXINTAB 0 (no spill).
-- Covers one-way, two-way, list (3-way), BY groups, /CHISQ and /SAVE.
OPTIONS MAXINTAB 100000
USE "tests/data/tables_spill_gen/s.csv"
TABLES V1$ V2$ V3$ V4$ V5$ V6$ V7$ V8$ V9$ V10$ V11$ V12$ V13$ V14$ V15$,
       V16$ V17$ V18$ V19$ V20$ V1$*V2$ V3$*V4$*V5$
TABLES V6$*V7$ /CHISQ /SAVE="tests/data/tables_spill_gen/out.csv"
SYSTEM "cat tests/data/tables_spill_gen/out.csv"
BY G
TABLES V8$ V9$*V10$ /NOPERCENT /NOCUM
QUIT
