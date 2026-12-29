-- NAMES and array element columns (ADR-086): base(n) stays bare only when
-- a bare base(n) reaches that column.  T(1)/T(3) register as an array (T(2)
-- is created as the gap), so they stay bare.  Q(1) does not register --
-- a plain Q column exists -- so bare Q(1) would be a call: quoted.  R(0)
-- and S(01) are not canonical subscripts: quoted.  Every name as shown is
-- then printed back, to prove the listing pastes back as input.
USE "tests/data/names_quoting_arrays.csv"
NAMES
PRINT ID, Q, `Q(1)`, `Q(2)`, `R(0)`, `S(01)`, `S(02)`, T(1), T(3)
RUN
QUIT
