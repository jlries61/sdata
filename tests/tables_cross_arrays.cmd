-- ADR-090: an array or range inside a TABLES crossing stands for every
-- combination of its variables, the leftmost factor varying slowest.
-- (These forms were errors under ADR-089, and before that F36.)
USE "tests/data/tables_array.csv"
ARRAY ch$ `Visit Type$` Browser$
ARRAY e$ Email$
-- an array crossed with a variable, and a variable crossed with an array
TABLES ch$*N /LIST /NOCUM /NOPERCENT
TABLES Email$*ch$ /LIST /NOCUM /NOPERCENT
-- two arrays and a dash range: VISIT TYPE$*BROWSER$*... order, three-way
TABLES ch$*`Browser$`-`US State$` /LIST /NOCUM /NOPERCENT
-- an array of one member crossed with a variable is one table, so /SAVE works
TABLES e$*`Visit Type$` /SAVE="tests/data/tables_cross_arrays_out.csv"
SYSTEM "cat tests/data/tables_cross_arrays_out.csv"
SYSTEM "rm -f tests/data/tables_cross_arrays_out.csv"
NEW
-- a colon range crossed (the F36 case)
USE "tests/data/colon_ranges.csv"
TABLES X1:X2*Y /LIST /NOCUM /NOPERCENT
QUIT
