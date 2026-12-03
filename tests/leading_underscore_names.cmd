-- F15: a bare identifier may start with an underscore.  Covers LET, a CSV with
-- SAS-style _TYPE_/_FREQ_ columns, a SELECT filter (sdata-core's expression
-- lexer), the backtick spelling of the same name, and STATS's own _NAME_$.
USE "tests/data/leading_underscore.csv"
SELECT _FREQ_ > 1
LET _TWICE = _FREQ_ * 2
LET `_THRICE` = _FREQ_ * 3
RUN
DISPLAY _TYPE_$, _FREQ_, _TWICE, _THRICE
STATS V
DISPLAY _NAME_$
QUIT
