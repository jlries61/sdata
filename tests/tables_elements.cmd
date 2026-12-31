-- ADR-092 (sdata#158): NAME(i) and NAME(i:j) in a TABLES request name
-- elements of an array, DIM or virtual, by the array's own subscripts.
USE "tests/data/tables_groups.csv"
DIM X(2)
DIM M(0 TO 1)
LET X(1) = a
LET X(2) = b
LET M(0) = c
LET M(1) = d
RUN
TABLES X(1)*X(2) /LIST /NOCUM /NOPERCENT
-- an element range stands for those elements
TABLES X(1:2)*y /LIST /NOCUM /NOPERCENT
-- custom DIM bounds
TABLES M(0)*M(1) /LIST /NOCUM /NOPERCENT
-- an element of a virtual array is its member
ARRAY v b c
TABLES v(2)*a /LIST /NOCUM /NOPERCENT
-- elements inside a group
TABLES (X(2) M(1))*a /LIST /NOCUM /NOPERCENT
-- one element is one table, so /SAVE works
TABLES X(1)*y /SAVE="tests/data/tables_elements_out.csv"
SYSTEM "cat tests/data/tables_elements_out.csv"
SYSTEM "rm -f tests/data/tables_elements_out.csv"
QUIT
