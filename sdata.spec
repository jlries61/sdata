Name:           sdata
Version:        0.39.0
Release:        1%{?dist}
Summary:        A statistical data interpreter for processing datasets.

# Bundled sdata-core version (path-pin sibling during development).
# Fallback only: `make srpm` overwrites this in rpmbuild/SPECS/sdata.spec with
# the value derived from ../sdata-core/alire.toml, so it cannot drift for a
# packaged build. Kept current here so a direct build from the committed spec
# still resolves Source5.
%global sdata_core_version 0.1.26

License:        GPLv3
URL:            https://github.com/jlries61/sdata
Source0:        %{name}-%{version}.tar.gz
Source1:        zipada-61.0.0.tar.gz
Source2:        xmlada-26.0.0.tar.gz
Source3:        mathpaqs-20260205.0.0.tar.gz
Source4:        ada_sqlite3_0.1.1_2edbcebd.tar.gz
Source5:        sdata-core-%{sdata_core_version}.tar.gz

# GNAT (Ada compiler) package name differs across RPM distributions:
#   gcc-ada   — openSUSE, SLES
#   gcc-gnat  — Fedora, RHEL/CentOS Stream/Rocky/Alma, Mageia, OpenMandriva
# The boolean OR syntax requires RPM >= 4.13 (Fedora 27+, openSUSE Leap 15.1+,
# RHEL 8+).  If building on an older release substitute the appropriate name.
BuildRequires:  (gcc-ada or gcc-gnat)
BuildRequires:  make
BuildRequires:  sqlite-devel

%description
sdata is a statistical data interpreter designed for data step-based
processing. It includes a comprehensive suite of statistical distributions,
aggregate functions, and advanced variable handling.

%prep
%setup -q
# Extract vendored Ada library dependencies alongside the main source.
tar xzf %{SOURCE1} -C %{_builddir}
tar xzf %{SOURCE2} -C %{_builddir}
tar xzf %{SOURCE3} -C %{_builddir}
tar xzf %{SOURCE4} -C %{_builddir}
# sdata-core is path-pinned in alire.toml; bundled here as a regular tarball
# since 'alr build' is not used in the RPM environment.
tar xzf %{SOURCE5} -C %{_builddir}

# Suppress strict style checks and warnings in the ada_sqlite3 dependency to reduce build log noise.
sed -i 's/"-gnaty.*"/"-gnatws"/g' %{_builddir}/ada_sqlite3_0.1.1_2edbcebd/config/ada_sqlite3_config.gpr
sed -i 's/"-gnatwa"/"-gnatws"/g' %{_builddir}/ada_sqlite3_0.1.1_2edbcebd/config/ada_sqlite3_config.gpr

%build
# Point gprbuild at the vendored dependency .gpr files.
# xmlada keeps dom and input_sources in separate subdirectories.
# sdata-core's .gpr lives at the root of its unpacked tarball.
export GPR_PROJECT_PATH="%{_builddir}/zipada_61.0.0_54fc9836:%{_builddir}/xmlada_26.0.0_b140ed4a/dom:%{_builddir}/xmlada_26.0.0_b140ed4a/input_sources:%{_builddir}/mathpaqs_20260205.0.0_abed7ef9:%{_builddir}/ada_sqlite3_0.1.1_2edbcebd:%{_builddir}/sdata-core-%{sdata_core_version}"
make %{?_smp_mflags}

%install
rm -rf %{buildroot}
# Override DOCDIR so it matches RPM's %{_docdir} convention (which differs
# between distros: /usr/share/doc on Fedora/RHEL, /usr/share/doc/packages
# on openSUSE).
make install DESTDIR=%{buildroot} PREFIX=/usr DOCDIR=%{_docdir}/%{name}

%files
%license LICENSE
%{_bindir}/sdata
%{_mandir}/man1/sdata.1*
%{_docdir}/%{name}/README.md
%{_docdir}/%{name}/threat_model.md
%{_docdir}/%{name}/LICENSE

%changelog
* Fri Jan 01 2027 John L. Ries <john@theyarnbard.com> - 0.39.0-1
- TABLES groups, array elements and array/range crossings; USE /PREFIX= and statement-level option defaults; /FMT=MSEXCEL; NAMES backticks; faster TABLES and wide merges

* Mon Dec 28 2026 John L. Ries <john@theyarnbard.com> - 0.38.0-1
- C4.5/C5.0 input format (USE reads .names + .data/.test/.cases)

* Fri Dec 11 2026 John L. Ries <john@theyarnbard.com> - 0.37.34-1
- USE /CHARSET=UTF-16 reads the byte order from a byte-order mark; a UTF-16BE file no longer loads as garbage (P-3)

* Fri Dec 11 2026 John L. Ries <john@theyarnbard.com> - 0.37.33-1
- -s <file> now saves the dataset (it was treated as a bare SAVE); -u/-s built through the parser (P-11)

* Wed Dec 02 2026 John L. Ries <john@theyarnbard.com> - 0.37.32-1
- Ctrl-C in the REPL cancels a running step or prints a hint; Ctrl-D exits on Windows (F44)

* Wed Dec 02 2026 John L. Ries <john@theyarnbard.com> - 0.37.31-1
- Quantile functions accurate to ~1e-9; no silent bracket clamping (F21)

* Wed Dec 02 2026 John L. Ries <john@theyarnbard.com> - 0.37.30-1
- Bare names may start with an underscore (F15)

* Wed Dec 02 2026 John L. Ries <john@theyarnbard.com> - 0.37.29-1
- CSV with NUL bytes is refused in AUTO mode (F08)

* Wed Dec 02 2026 John L. Ries <john@theyarnbard.com> - 0.37.28-1
- CSV numeric overflow/underflow on load warns (F09)

* Thu Nov 26 2026 John L. Ries <john@theyarnbard.com> - 0.37.27-1
- SYSTEM: unquoted argument is a variable/expression; command runs under sh -c; timeout stops the whole command (F30)

* Wed Nov 25 2026 John L. Ries <john@theyarnbard.com> - 0.37.26-1
- Distribution boundary densities, non-integer PMF points, TDF precision (F23)

* Wed Nov 25 2026 John L. Ries <john@theyarnbard.com> - 0.37.25-1
- Stricter validation: unknown CLI options, LET with a literal target, DISPLAY of unknown variables; 0**negative honours IEEE_DIVIDE

* Wed Nov 18 2026 John L. Ries <john@theyarnbard.com> - 0.37.24-1
- Deterministic nesting limit (250 levels) replaces reliance on stack exhaustion (F03 follow-up)

* Tue Nov 17 2026 John L. Ries <john@theyarnbard.com> - 0.37.23-1
- Long string literals in expressions; scripts may start with a UTF-8 BOM (F40/F43)

* Tue Nov 17 2026 John L. Ries <john@theyarnbard.com> - 0.37.22-1
- Deep expression/block nesting reports a clean error instead of STORAGE_ERROR (F03)

* Tue Nov 17 2026 John L. Ries <john@theyarnbard.com> - 0.37.21-1
- E-notation literals are floats and accept a leading-dot mantissa (F48/F49)

* Thu Nov 12 2026 John L. Ries <john@theyarnbard.com> - 0.37.20-1
- Unit tests for CSV_Unquote edge cases (F47 load-path rewrite in sdata-core 0.16.21)

* Thu Nov 12 2026 John L. Ries <john@theyarnbard.com> - 0.37.19-1
- feat: NDISTINCT aggregate (distinct non-missing count) for STATS/AGGREGATE/LET

* Wed Nov 11 2026 John L. Ries <john@theyarnbard.com> - 0.37.18-1
- fix: XLSX/ODS writers remove XML-illegal control characters, preserve padded strings (F10)

* Wed Nov 11 2026 John L. Ries <john@theyarnbard.com> - 0.37.17-1
- fix: SAVE to XLSX/ODS fails up front beyond the 16384 x 1048576 sheet grid (F35)

* Mon Nov 09 2026 John L. Ries <john@theyarnbard.com> - 0.37.16-1
- perf: STATS reads spilled wide tables a column at a time (F41); spill file in TMPDIR

* Thu Oct 29 2026 John L. Ries <john@theyarnbard.com> - 0.37.15-1
- Any character set the system's iconv knows is supported for USE, SAVE and OUTPUT /CHARSET=; explicit UTF-8 rejects malformed input; unrepresentable output fails (F46)

* Thu Oct 29 2026 John L. Ries <john@theyarnbard.com> - 0.37.14-1
- Invalid option values and flag values are errors, not silent defaults: OPTIONS (YES/NO keys, TXTFMT, CHARSET, DEBUG, CSVDLM), USE/SAVE /FMT /HEADER /DLM /CHARSET, OUTPUT flags (F32)

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.13-1
- FOR loop variable retains the first out-of-range value after normal termination, as design.md 7.1 specifies (F13)

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.12-1
- RENAME rejects unknown/duplicate names and numeric-character crossings; long column names warn.

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.11-1
- TABLES colon ranges; AND/OR short-circuit; blank CSV lines skipped.

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.10-1
- Distribution parameter domain checks (no hangs); NaN results are errors.

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.9-1
- Domain errors replace Ada runtime text in user-facing messages.

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.8-1
- OUTPUT /FMT= and /CHARSET= apply to the redirected file.

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.7-1
- HEX$/OCT$/BIN$ width argument; gamma and exponential arities documented.

* Tue Oct 27 2026 John L. Ries <john@theyarnbard.com> - 0.37.6-1
- Colon and dash ranges expand in function arguments, STATS, TRANSPOSE, SORT, BY and USE KEEP/DROP.

* Thu Oct 22 2026 John L. Ries <john@theyarnbard.com> - 0.37.5-1
- SELECT CASE accepted; BREAK resumes the record in batch mode; SAVE /FMT= overrides the extension.

* Thu Oct 22 2026 John L. Ries <john@theyarnbard.com> - 0.37.4-1
- Empty table and REPEAT 0 run the data step zero times.

* Thu Oct 22 2026 John L. Ries <john@theyarnbard.com> - 0.37.3-1
- Fix NRN, WIF; character-based UTF-8 string functions; --clen truncation on character boundaries.

* Wed Oct 21 2026 John L. Ries <john@theyarnbard.com> - 0.37.2-1
- Stable VAR/STD (Welford) and heap-held group values so STATS/AGGREGATE handle groups over 350k rows (sdata-core 0.16.3).

* Wed Oct 21 2026 John L. Ries <john@theyarnbard.com> - 0.37.1-1
- CSV and spreadsheet reader fixes: XLSX blank cells, ODS repeated rows, CRLF/bare-CR, quoted newlines, long lines, exact int64 (sdata-core 0.16.2).

* Sat Sep 26 2026 John L. Ries <john@theyarnbard.com> - 0.37.0-1
- USE /MISSING= now reads ODF and OOXML input, not just CSV (sdata-core ADR-0026 amendment).

* Sat Sep 26 2026 John L. Ries <john@theyarnbard.com> - 0.36.0-1
- Add USE /TYPES=, a per-column type declaration overriding NSCAN inference (ADR-084).

* Fri Sep 25 2026 John L. Ries <john@theyarnbard.com> - 0.35.0-1
- Add USE /MISSING= and SAVE /MISSING= for user-declared missing-value tokens (ADR-083).

* Sat Sep 19 2026 John L. Ries <john@theyarnbard.com> - 0.34.0-1
- Comma and statement rules (ADR-080): a blank line ends a continuation; a mid-line comma in an option loop or between statements is a syntax error; a statement must end at a newline, colon or end of input (PRINT 1 RUN and LET X = 1 PRINT X are now errors); a missing expression is a syntax error instead of a hang; new HELP SYNTAX topic

* Wed Sep 16 2026 John L. Ries <john@theyarnbard.com> - 0.33.0-1
- DISPLAY gains /FIRST=, /LAST=, and /BY= options (ADR-078)

* Wed Sep 16 2026 John L. Ries <john@theyarnbard.com> - 0.32.1-1
- Fix TABLES /SAVE= and /CHISQFILE= to uppercase unquoted filenames (ADR-077)

* Wed Sep 16 2026 John L. Ries <john@theyarnbard.com> - 0.32.0-1
- TABLES output reformatted to match STATS's column-aligned, ruled style (ADR-076)

* Wed Sep 16 2026 John L. Ries <john@theyarnbard.com> - 0.31.0-1
- STATS and AGGREGATE gain a general PCTL percentile function (ADR-075, closes #93).

* Wed Sep 16 2026 John L. Ries <john@theyarnbard.com> - 0.30.0-1
- USE gains a per-dataset IF= option, modeled on SAS's WHERE= dataset option (ADR-074, closes #92).

* Mon Sep 14 2026 John L. Ries <john@theyarnbard.com> - 0.29.3-1
- Fix USE's IN= provenance variable leaking into saved output and NAMES (now genuinely temporary); fix trailing-comma continuation gaps in TABLES, AGGREGATE, TRANSPOSE, STATS, USE, and SAVE option/list parsing

* Mon Sep 14 2026 John L. Ries <john@theyarnbard.com> - 0.29.2-1
- Fix trailing-comma continuation reaching IF's single-line ELSEIF/ELSE and an orphaned-comma dispatch error; document IF single-line vs block form and USE/SAVE per-spec options

* Mon Sep 14 2026 John L. Ries <john@theyarnbard.com> - 0.29.1-1
- Fix trailing-comma line continuation silently dropping the comma (sdata#90, ADR-072)

* Mon Sep 14 2026 John L. Ries <john@theyarnbard.com> - 0.29.0-1
- TABLES /SAVE option: write the crosstab to an external dataset without touching the internal table (ADR-071)

* Fri Sep 11 2026 John L. Ries <john@theyarnbard.com> - 0.28.1-1
- DISPLAY now rebuilds the SELECT filter map itself (ADR-070), so a SELECT with no intervening RUN takes effect immediately; closes sdata#89

* Thu Sep 10 2026 John L. Ries <john@theyarnbard.com> - 0.28.0-1
- Model DISPLAY's text output on SAS PROC PRINT (ADR-069).

* Tue Sep 08 2026 John L. Ries <john@theyarnbard.com> - 0.27.0-1
- Format STATS' default text output as a SAS PROC MEANS-style boxed table instead of the generic DISPLAY row dump (ADR-068).

* Tue Sep 08 2026 John L. Ries <john@theyarnbard.com> - 0.26.0-1
- Fix single-target SAVE (IF=...) silently ignoring its filter (#82); fix unterminated double/single-quoted string literals having no diagnostic (#88).

* Sat Sep 05 2026 John L. Ries <john@theyarnbard.com> - 0.25.0-1
- Fix OUTPUT-file transcript dropping status messages under -q (ADR-065, closes #81)

* Sat Sep 05 2026 John L. Ries <john@theyarnbard.com> - 0.24.0-1
- Fix lexer Token_Bad silent-continue bug (ADR-064, closes sdata#77)

* Fri Sep 04 2026 John L. Ries <john@theyarnbard.com> - 0.23.1-1
- Fix #76: unknown-function/arity checking now reaches RSEED/NOTE/DIM/SAVE's IF=, matching PRINT (ADR-062)

* Thu Sep 03 2026 John L. Ries <john@theyarnbard.com> - 0.23.0-1
- ECHO ON now genuinely undoes -q (PE-4, sdata-core ADR-0022): Quiet_Mode retired, Local_Echo is the sole console-output-suppression flag; ODF/OOXML import warnings now print under -q.

* Mon Aug 31 2026 John L. Ries <john@theyarnbard.com> - 0.22.0-1
- Interactive-mode statements (including BREAK's debug prompt) are now echoed to screen under piped/non-tty stdin, per design.md sec6.3 (PE-7, ADR-061).

* Mon Aug 31 2026 John L. Ries <john@theyarnbard.com> - 0.21.0-1
- Parser errors now raise Script_Error instead of printing and continuing (PE-8, ADR-060).

* Sat Aug 29 2026 John L. Ries <john@theyarnbard.com> - 0.20.0-1
- Add NOTE command: immediate-execution counterpart to PRINT

* Sat Aug 29 2026 John L. Ries <john@theyarnbard.com> - 0.19.2-1
- Fix ECHO silently accepting invalid arguments instead of erroring

* Mon Aug 24 2026 John L. Ries <john@theyarnbard.com> - 0.19.1-1
- Cap non-numeric-value coercion warnings at 10 per USE source file (PD-7); regression coverage for PD-3/PD-5/PD-6.

* Mon Aug 24 2026 John L. Ries <john@theyarnbard.com> - 0.19.0-1
- Accumulated fixes since v0.18.0: PD-1 BY-sort scoping, PC-1 array-element hard errors, PC-3 DIM/ARRAY symmetry, PC-5 --clen default, PC-6 doc fix, PD-2 SUBMIT-in-loop warning, PD-3 OOXML absolute-Target regression test.

* Sat Aug 15 2026 John L. Ries <john@theyarnbard.com> - 0.18.0-1
- Reconcile execution-tier classification (USE/RENAME/HOLD/UNHOLD/RSEED/ECHO/DIGITS/NAMES/HELP/SUBMIT/OUTPUT/SYSTEM); add NEW /PROGRAM and UNSET /ALL; fix NEW's batch pending-statement bug and KEEP/DROP's missing existence validation (sdata-core 0.6.0).

* Sat Aug 08 2026 John L. Ries <john@theyarnbard.com> - 0.17.3-1
- Add .i/-.i/.n typed literal syntax for IEEE 754 Infinity/NaN (issue #71, ADR-057)

* Wed Aug 05 2026 John L. Ries <john@theyarnbard.com> - 0.17.2-1
- Design-vs-implementation audit fixes: negative-base exponentiation crash, EOF() during REPEAT, DIM declarative dispatch and resize data loss, KEEP/DROP dash-range no-op, SAVE missing-directory clean error, declarative statement in loop now warns instead of silently misbehaving (ADR-056), bare PRINT no-op; closes all findings in doc/adrs.md and .ssd/audits/2026-08-03-design-vs-implementation/.

* Mon Aug 03 2026 John L. Ries <john@theyarnbard.com> - 0.17.1-1
- Implicit RUN instead of rejecting SORT/AGGREGATE/TRANSPOSE/STATS with a pending program (issue #70, ADR-055); requires sdata-core 0.4.2.

* Mon Aug 03 2026 John L. Ries <john@theyarnbard.com> - 0.17.0-1
- Resolve REPEAT/DELETE keyword overloading: REPEAT/UNTIL loop renamed to DO/UNTIL, DELETE n[-m] line editor renamed to REMOVE n[-m] (issue #63, ADR-054, breaking change).

* Mon Aug 03 2026 John L. Ries <john@theyarnbard.com> - 0.16.8-1
- Add REPL integration test coverage via a Makefile .repl marker convention (issue #69, ADR-053).

* Mon Aug 03 2026 John L. Ries <john@theyarnbard.com> - 0.16.7-1
- Accept ^ and ** as interchangeable exponentiation spellings everywhere (issue #65).

* Thu Jul 30 2026 John L. Ries <john@theyarnbard.com> - 0.16.6-1
- Add Stmt_TABLES to Is_Immediate; REPL was silently dropping TABLES (issue #68)

* Thu Jul 30 2026 John L. Ries <john@theyarnbard.com> - 0.16.5-1
- Validate SORT/BY variable names unconditionally, not gated on Column_Count > 0 (issue #67)

* Thu Jul 30 2026 John L. Ries <john@theyarnbard.com> - 0.16.4-1
- Reject SORT/AGGREGATE/TRANSPOSE/STATS inside an active REPEAT block (issue #66)

* Wed Jul 29 2026 John L. Ries <john@theyarnbard.com> - 0.16.3-1
- Bump sdata_core floor to ^0.4.0 (EAV disk-spill schema, jlries61/sdata#64); add spill_delete_all_test.cmd + spill_sort_undef_var_test.cmd; rewrite wide_table_spill.cmd to assert the ~2000-column ceiling is gone.

* Tue Jul 28 2026 John L. Ries <john@theyarnbard.com> - 0.16.2-1
- SET/LET storage-class redefinition is now a hard error (#56)

* Thu Jul 23 2026 John L. Ries <john@theyarnbard.com> - 0.16.1-1
- SELECT/condition filters can now reference character ($) and integer (%) columns directly (sdata-core #73 fix; floors sdata_core ^0.3.1).

* Wed Jul 22 2026 John L. Ries <john@theyarnbard.com> - 0.16.0-1
- empty character value is the missing value (#55)

* Thu Jul 16 2026 John L. Ries <john@theyarnbard.com> - 0.15.0-1
- 64-bit numeric types: IEEE double floats and 64-bit signed integers (#54)

* Mon Jul 13 2026 John L. Ries <john@theyarnbard.com> - 0.14.3-1
- Fix doubled-quote string escape dropping characters in the lexer (#52)

* Mon Jul 13 2026 John L. Ries <john@theyarnbard.com> - 0.14.2-1
- Allow assigning a missing value to an existing typed column (#51)

* Mon Jul 13 2026 John L. Ries <john@theyarnbard.com> - 0.14.1-1
- SORT/BY reject undefined variables instead of silently leaving data unsorted (#50)

* Sat Jul 11 2026 John L. Ries <john@theyarnbard.com> - 0.14.0-1
- SAVE /DECIMALS=N option and round-trip float output in CSV/ODF/OOXML writers

* Wed Jul 08 2026 John L. Ries <john@theyarnbard.com> - 0.13.3-1
- Complete audit remediation #3: Render_List enumerates observed tuples instead of the full Cartesian product of level cardinalities (O(rows) not O(product), byte-identical output).

* Wed Jul 08 2026 John L. Ries <john@theyarnbard.com> - 0.13.2-1
- Audit remediations #3 (TABLES/STATS efficiency: O(1) hashed level lookups, STATS per-statistic re-copy hoist) and #4 (actionable $/%-in-SELECT diagnostic, issue #73). Requires sdata-core 0.1.26.

* Tue Jul 07 2026 John L. Ries <john@theyarnbard.com> - 0.13.1-1
- Milestone refactor: TABLES consumes sdata-core Group_Boundaries (R3)

* Fri Jul 03 2026 John L. Ries <john@theyarnbard.com> - 0.13.0-1
- Add TABLES command (PROC FREQ analogue): one-way, two-way, and multiway frequency/crosstabulation reports with optional chi-square-family statistics

* Fri Jul 03 2026 John L. Ries <john@theyarnbard.com> - 0.12.3-1
- Clearer error when a wide dataset exceeds the SQLite disk-spill column limit (A/B for the OUTPUT-adjacent spill report)

* Thu Jul 02 2026 John L. Ries <john@theyarnbard.com> - 0.12.2-1
- Fix OUTPUT redirect file being truncated by a subsequent RUN (issue #40)

* Thu Jul 02 2026 John L. Ries <john@theyarnbard.com> - 0.12.1-1
- Entry-time semantic checking of deferred statements (type-mismatch, unknown-function, arity, undefined-variable); USE/REPEAT cancel the deferred program

* Wed Jul 01 2026 John L. Ries <john@theyarnbard.com> - 0.12.0-1
- Add STATS command (PROC MEANS analogue)

* Fri Jun 26 2026 John L. Ries <john@theyarnbard.com> - 0.11.1-1
- INSERT command for interactive program-buffer editing (issue #32).

* Fri Jun 26 2026 John L. Ries <john@theyarnbard.com> - 0.11.0-1
- TRANSPOSE command — reshape table columns to rows

* Wed Jun 24 2026 John L. Ries <john@theyarnbard.com> - 0.10.1-1
- Fix NEW crash after a failed RUN; detect literal LET/SET type conflicts at entry (#31).

* Tue Jun 23 2026 John L. Ries <john@theyarnbard.com> - 0.10.0-1
- AGGREGATE command

* Sat Jun 20 2026 John L. Ries <john@theyarnbard.com> - 0.9.8-1
- Backtick-quoted identifiers; USE-time reserved-keyword warning; OPTIONS WARNRESERVED command

* Tue Jun 09 2026 John L. Ries <john@theyarnbard.com> - 0.9.7-1
- Performance: fix three O(n^2) hotspots in the data step (Get_Column_Type whole-column copy, transient-table copy-per-cell, BY re-sort per record) -- large data-step scripts ~70x faster

* Sat Jun 06 2026 John L. Ries <john@theyarnbard.com> - 0.9.6-1
- USE/SAVE RENAME= applies suffix-determines-type: float<->integer convert (truncating toward zero), numeric<->character rejected; single-dataset USE and single-target SAVE now honor rename/keep/drop options

* Fri Jun 05 2026 John L. Ries <john@theyarnbard.com> - 0.9.5-1
- Load %-suffixed header columns as integer (sdata-core 0.1.5).

* Wed Jun 03 2026 John L. Ries <john@theyarnbard.com> - 0.9.4-1
- Add USE /APPEND merge mode for vertical concatenation of datasets

* Mon Jun 01 2026 John L. Ries <john@theyarnbard.com> - 0.9.3-1
- Migrate sdata_unit_test.adb's direct Runtime field writes to Execute_OPTIONS helper (precondition for sdata-core Runtime privatization).

* Mon Jun 01 2026 John L. Ries <john@theyarnbard.com> - 0.9.2-1
- Phase B of audit item #5 — migrate direct Runtime field writes to End_Repeat / Clear_Pending_Save helpers (precondition for Phase C privatization).

* Mon Jun 01 2026 John L. Ries <john@theyarnbard.com> - 0.9.1-1
- USE alias uniqueness, IN= read-only enforcement, build-warning cleanup, missing error tests, architecture doc refresh

* Mon Jun 01 2026 John L. Ries <john@theyarnbard.com> - 0.9.0-1
- Multi-dataset USE merge (4 modes), multi-target SAVE with per-record IF= routing, per-row IN= provenance, OPTIONS JOIN_WARN_THRESHOLD

* Tue May 26 2026 John L. Ries <john@theyarnbard.com> - 0.8.1-1
- Packaging fixes for sdata-core split (RPM, Debian, Slackware); AST Options_Key_Len/Val_Len initialization fix.

* Thu May 21 2026 John L. Ries <john@theyarnbard.com> - 0.8.0-1
- Extract VANDALIZE into standalone data-vandal application; introduce sdata-core shared library.

* Mon May 18 2026 John L. Ries <john@theyarnbard.com> - 0.7.1-1
- feat: VANDALIZE supports virtual arrays (ARRAY command) as source

* Fri May 15 2026 John L. Ries <john@theyarnbard.com> - 0.7.0-1
- Add VANDALIZE command for synthetic data generation, anonymisation, and sensitivity testing

* Thu May 14 2026 John L. Ries <john@theyarnbard.com> - 0.6.14-1
- configurable --debug log levels (--debug=N, OPTIONS DEBUG N)

* Wed May 13 2026 John L. Ries <john@theyarnbard.com> - 0.6.13-1
- Decompose interpreter monolith into 9 Ada subunits; add shell timeout (ADR-037)

* Tue May 12 2026 John L. Ries <john@theyarnbard.com> - 0.6.12-1
- refactor: decompose sdata-file_io.adb into child packages; fix broad when-others handlers; add Execute_Assignment unit tests (IC-35..IC-41)

* Fri May 08 2026 John L. Ries <john@theyarnbard.com> - 0.6.11-1
- Refactor Parse_ODF/Parse_OOXML; remove version from HELP output

* Thu May 07 2026 John L. Ries <john@theyarnbard.com> - 0.6.10-1
- Expand unit tests (csv_unit_test 71 tests, sdata_unit_test 98 tests); fix NRN() normal distribution bug; add SYSTEM as immediate command; annotate standards review.

* Wed May 06 2026 John L. Ries <john@theyarnbard.com> - 0.6.9-1
- Add Inf/-Inf support: first-class IEEE 754 infinity, INF() function, OPTIONS IEEE_DIVIDE, NaN detection, full CSV/ODF/OOXML round-trip.

* Tue May 05 2026 John L. Ries <john@theyarnbard.com> - 0.6.8-1
- Refactor evaluator into child packages; add HELP CONCEPTS; correct SET variable description.

* Sat May 02 2026 John L. Ries <john@theyarnbard.com> - 0.6.7-1
- HELP coverage (8 tests); CI binary guard; DIM resize fix + expand/shift tests (110 total)

* Fri May 01 2026 John L. Ries <john@theyarnbard.com> - 0.6.6-1
- Debug system: passive trace, BREAK/BREAK WHEN statement, inspection REPL
- Fix SELECT CASE parsing in interactive REPL (Incomplete_Statement on EOF)

* Thu Apr 30 2026 John L. Ries <john@theyarnbard.com> - 0.6.5-1
- Software standards review and Pi verification audit (Stages 1-5)

* Wed Apr 29 2026 John L. Ries <john@theyarnbard.com> - 0.6.4-1
- Array slice/list assignment; range subscripts in aggregate functions and PRINT; LET/SET array element restrictions; NEW clears virtual arrays

* Tue Apr 28 2026 John L. Ries <john@theyarnbard.com> - 0.6.3-1
- Bump to 0.6.3: SKIP/MAXROWS for USE; ZCF/ZDF/ZIF/ZRN optional mu/sigma;
  URN/ZRN zero-arg defaults; undefined variable errors; expand no-paren
  function whitelist; multi-char delimiters; CHARSET encoding for CSV

* Mon Apr 27 2026 John L. Ries <john@theyarnbard.com> - 0.6.2-1
- Bump to 0.6.2

* Fri Apr 24 2026 John L. Ries <john@theyarnbard.com> - 0.6.1-1
- Fix 101x spillover penalty: segment-level prefetch and Constant_Reference spill.

* Tue Apr 21 2026 John L. Ries <john@theyarnbard.com> - 0.6.0-1
- Add DISPLAY command, LIST program-buffer display, DELETE n[-m] program-buffer deletion, ERR/ERL functions

* Fri Apr 17 2026 John L. Ries <john@theyarnbard.com> - 0.5.2-1
- Register SIGTERM/SIGINT handlers for temp-file cleanup; extract SData.Config.Runtime; complete dispatch table; break evaluator-interpreter cycle.

* Wed Apr 15 2026 John L. Ries <john@theyarnbard.com> - 0.5.1-1
- Fix storage engine stability and data ordering; improve internal pager newline handling.

* Wed Apr 15 2026 John L. Ries <john@theyarnbard.com> - 0.5.0-1
- Complete Phase 5: Implement Memory-to-Disk Spillover, SQLite-backed sorting, and performance optimizations.

* Wed Apr 15 2026 John L. Ries <john@theyarnbard.com> - 0.4.2-1
- Address SKEPTIC review findings; refactor Config and Evaluator; complete distribution RNs.

* Wed Apr 15 2026 John L. Ries <john@theyarnbard.com> - 0.4.1-1
- Finalize Phase 3 and Phase 4 development.
- Implement LIST command for data display.
- Finalize statistical distributions: add MIF (Binomial IDF) and BRN (Beta RN).
- Enhance SELECT record filter: make non-cumulative and add /ALL to cancel.
- Implement merged cell detection for ODF and OOXML (fails with error).
- Implement ORD() function as synonym for logical record number.
- Document -p pager/noshell incompatibility and batch-mode behavior.

* Fri Apr 10 2026 John L. Ries <john@theyarnbard.com> - 0.4.0-1
- Add multi-sheet ODF/OOXML support (/SHEET= flag); formula detection with LibreOffice subprocess fallback.

* Fri Apr 10 2026 John L. Ries <john@theyarnbard.com> - 0.3.4-1
- Harden sdata_main.adb: unbounded REPL input, numeric arg error handling, bounds checks; add bump-version.sh script; fix Is_Immediate gaps; add AST memory management; narrow exception handlers in evaluator.

* Fri Apr 10 2026 John L. Ries <john@theyarnbard.com> - 0.3.3-1
- Add GPL-3.0 license file; update license declarations throughout.
- Fix Makefile: remove hardcoded Alire path; centralize VERSION and tarball version variables.
- Harden sdata_main.adb: safe Read_File, bounds checks on command-line path arguments.
- Extract Is_Immediate predicate into SData.Interpreter; fix missing ECHO/SORT/BY/SELECT_FILTER.
- Add AST memory management: Free_Program recursively frees all AST node types.
- Narrow broad 'when others' exception handlers in sdata-evaluator.adb to Constraint_Error.
- Sync alire.toml dependency versions with installed libraries.

* Wed Apr 08 2026 John L. Ries <john@theyarnbard.com> - 0.3.2-1
- Fix ODF/OOXML import: infer column types from first data row; warn on skipped cells.
- Refactor Execute_Statement into named handler procedures; promote Run_One_Step.
- Add --debug flag to trace statement execution and record numbers to stderr.
- Set POSIX exit status on script errors; add .exitcode support to test harness.
- Add doc/architecture.md describing the three-tier execution model.

* Tue Apr 07 2026 John L. Ries <john@theyarnbard.com> - 0.3.1-1
- Code quality: refactor Print_Help into data-driven SData.Help package;
  eliminates 685-line if/elsif chain and ~18 unreachable duplicate entries.
- Bug fix: table row limit now raises Script_Error instead of Program_Error.
- Bug fix: narrow OOXML cell parse exception handler to Constraint_Error.
- Add CI workflow (.github/workflows/test.yml) to run make check on push/PR.
- Repo cleanup: remove stale root-level data files; move test data to tests/data/.

* Mon Apr 06 2026 John L. Ries <john@theyarnbard.com> - 0.3.0-1
- Phase 3 complete: SELECT row filter, BY-group processing, filter-aware
  LAG/NEXT/RECNO/BOF/EOF, SELECT /ALL, bare BY to cancel grouping, NEW
  resets both filter and grouping.
- Add manpage (man/man1/sdata.1).
- Expand HELP text for aggregate and statistical functions.
- Add explanatory comments to interpreter, evaluator, and parser.

* Mon Mar 30 2026 John L. Ries <john@theyarnbard.com> - 0.2.2-1
- Performance optimizations for SORT and data steps.
- Replaced bubble sort with heapsort (O(n log n)).
- Optimized Value type using Unbounded_String to reduce memory footprint.
- Optimized table access using Ada 2012 Reference types.
- Fixed FPATH not executing in REPL.
- Fixed several CSV parsing and header preservation bugs.

* Mon Mar 23 2026 John L. Ries <john@theyarnbard.com> - 0.2.0-1
- Phase 2 complete: Robust control flow and standardized function library.

* Mon Mar 23 2026 John L. Ries <john@theyarnbard.com> - 0.1.1-1
- Finalize Phase 1 with corrected memory architecture and parser.

* Tue Mar 17 2026 John L. Ries <john@theyarnbard.com> - 0.1-1
- Bundle Ada library dependencies (zipada, xmlada, mathpaqs)
  as vendored sources so the build requires only gcc-gnat/gcc-ada and
  make with no additional Ada library packages.
- Use (gcc-ada or gcc-gnat) boolean dependency to support both
  openSUSE/SLES and Fedora/RHEL naming conventions.
- Remove explicit gprbuild dependency to allow builds using Alire-managed
  toolchains in the user's path.
