-- F09: a numeric CSV token that overflows to +/-Inf or underflows to 0 is
-- stored as that IEEE value (design.md 2.4) but warns.  Not flagged: literal
-- inf/-Infinity, a denormal (4.9e-324), and true zeros (0e5, 0.000).
USE "tests/data/csv_range_loss.csv"
LET OV = INF(A)
PRINT A, OV
RUN
QUIT
