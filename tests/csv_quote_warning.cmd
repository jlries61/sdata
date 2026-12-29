-- The CSV reader's "unclosed quote" warning fires only for a field whose
-- opening quote is never closed (sdata-core#201). A properly quoted value
-- that itself starts with a quote -- """q"" x" (as SAVE writes it), """"
-- (a lone "), "'a'" -- loads silently. Row 6's quote never closes: it runs
-- to end of file as one field and is warned about. Then the issue's own
-- round trip: SAVE writes '"q" x' as """q"" x", which reads back silently.
USE "tests/data/csv_quote_warning.csv"
PRINT ID, S$
RUN
NEW
SAVE "tests/data/csv_quote_roundtrip.csv"
LET S$ = '"q" x'
RUN
USE "tests/data/csv_quote_roundtrip.csv"
PRINT S$
RUN
SYSTEM "rm -f tests/data/csv_quote_roundtrip.csv"
QUIT
