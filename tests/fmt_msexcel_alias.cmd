REM /FMT=MSEXCEL is an alias of OOXML (sdata#142, ADR-087), on SAVE,
REM per-target SAVE, USE and TABLES /SAVE=.  The .dat names carry no
REM spreadsheet extension, so only /FMT= can choose OOXML; reading each
REM file back with /FMT=OOXML (or XLSX) shows it was written as OOXML.
NEW
SAVE "tests/data/fmt_msexcel_a.dat" /FMT=MSEXCEL
LET X = 1
LET S$ = "one"
RUN
USE "tests/data/fmt_msexcel_a.dat" /FMT=OOXML
PRINT X S$
RUN
SAVE "tests/data/fmt_msexcel_b.dat" (FMT=msexcel), "tests/data/fmt_msexcel_c.dat" (FMT=CSV)
RUN
USE "tests/data/fmt_msexcel_b.dat" /FMT=MsExcel
PRINT X S$
RUN
TABLES S$ /SAVE="tests/data/fmt_msexcel_t.dat" /FMT=MSEXCEL
USE "tests/data/fmt_msexcel_t.dat" /FMT=XLSX
NAMES
SYSTEM "rm -f tests/data/fmt_msexcel_a.dat tests/data/fmt_msexcel_b.dat tests/data/fmt_msexcel_c.dat tests/data/fmt_msexcel_t.dat"
QUIT
