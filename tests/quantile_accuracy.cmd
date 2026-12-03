-- F21: quantile functions (XIF, TIF, FIF, GIF) are accurate to ~1e-9 or better
-- relative to scipy.stats.ppf, including a bracket that must widen, an exact
-- median, a tiny root, and an upper tail near 1.  Each line prints 1 if the
-- value is within tolerance of the scipy reference, else 0.
REPEAT 1
LET MEDIAN_T  = TIF(0.5, 3) = 0
LET CHI_SMALL = ABS(XIF(0.000001, 5) / 0.012896160206497087 - 1) < 1E-12
LET T_WIDE    = ABS(TIF(0.0001, 1) / (-3183.0987571181513) - 1) < 1E-9
LET F_WIDE    = ABS(FIF(0.99, 1, 1) / 4052.1806954768217 - 1) < 1E-9
LET CHI_BIG   = ABS(XIF(0.5, 1000) / 999.333412403381 - 1) < 1E-9
LET G_TINY    = ABS(GIF(0.000000001, 0.1, 1) / 6.073048362407965E-91 - 1) < 1E-9
LET F_TAIL    = ABS(FIF(0.999999, 0.5, 0.5) / 8.462352467994021E22 - 1) < 1E-9
PRINT MEDIAN_T, CHI_SMALL, T_WIDE, F_WIDE, CHI_BIG, G_TINY, F_TAIL
RUN
QUIT
