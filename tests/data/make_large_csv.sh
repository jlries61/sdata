#!/bin/sh
# Writes a ~10 MB many-row CSV (test fixture generator for charset_large_file).
# One pipeline, no per-line/per-block process spawns: an earlier version looped
# 1000 times over `cat`, which took ~39 s under MSYS/Cygwin on Windows (process
# creation is expensive there) and blew the suite's 10 s per-test timeout.
out=tests/data/cs_large.csv
line=$(head -c 99 /dev/zero | tr '\000' x)
{ printf 'A$\n'; yes "$line" 2>/dev/null | head -n 100000; } > $out
