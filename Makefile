# Makefile for SData

VERSION          := 0.39.0
ZIPADA_VERSION      := 61.0.0
XMLADA_VERSION      := 26.0.0
MATHPAQS_VERSION    := 20260205.0.0
SQLITE3_TARBALL     := ada_sqlite3_0.1.1_2edbcebd

# Path to the sibling sdata-core checkout for packaging targets.
SDATA_CORE_REPO     := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../sdata-core)

# Bundled sdata-core version, derived from the sibling checkout's alire.toml so
# it can never drift out of sync.  Only used by the packaging targets, which
# already require SDATA_CORE_REPO to exist; the lookup is silenced (2>/dev/null)
# and resolves to empty in contexts where the sibling is absent — e.g. inside
# an unpacked source tarball during 'make build' from the SRPM — which is
# harmless since 'build' never references this variable.  Keep
# %global sdata_core_version in sdata.spec matching this value.
SDATA_CORE_VERSION  := $(shell sed -n 's/^version *= *"\([^"]*\)".*/\1/p' $(SDATA_CORE_REPO)/alire.toml 2>/dev/null | head -1)

GPR_FILE = sdata.gpr
# Use GPRBUILD from the environment or command line if set; otherwise detect
# from PATH.  When working with an Alire-managed toolchain, run 'alr build'
# directly, or ensure the toolchain is on PATH via 'eval $(alr printenv)'.
#
# When alr is available, build via 'alr exec -- gprbuild' so that alire
# manages GPR_PROJECT_PATH for all transitive dependencies (including
# sdata-core and its deps).  Fall back to raw gprbuild for packaging builds
# where GPR_PROJECT_PATH is provided externally (e.g. RPM spec).
ALR      := $(firstword $(shell which alr 2>/dev/null))
GPRBUILD ?= $(firstword $(shell which gprbuild 2>/dev/null) gprbuild)
# If GPR_PROJECT_PATH was supplied by the calling environment (e.g. by the
# RPM/Debian/Slackware spec), the caller has already wired in every dependency
# path and 'alr exec' must NOT be invoked — alire would try to resolve the
# alire.toml path pin to ../sdata-core, which doesn't exist in a packaging
# BUILD directory.  In that case, fall through to bare gprbuild.
ifeq ($(origin GPR_PROJECT_PATH),environment)
  BUILD_CMD = $(GPRBUILD) -P $(GPR_FILE)
else ifneq ($(ALR),)
  BUILD_CMD = $(ALR) exec -- $(GPRBUILD) -P $(GPR_FILE)
else
  BUILD_CMD = $(GPRBUILD) -P $(GPR_FILE)
endif
# GNU coreutils 'timeout' is 'gtimeout' on macOS/MacPorts; fall back to plain
# 'timeout' (Linux) if 'gtimeout' is not found.
TIMEOUT  := $(firstword $(shell which gtimeout 2>/dev/null) timeout)

# GPR_PROJECT_PATH: tells gprbuild where to find dependency .gpr files.
# If already set in the environment (e.g. by the RPM spec), use that.
# Otherwise auto-detect from the sibling source directories in the parent.
#
# Note: these sibling directories (zipada_*, xmlada_*, mathpaqs_*) are the
# library sources used for packaging targets (srpm, dsc, slackware) where
# alr may not be available.  They are separate from the copies that
# 'alr build' manages in ~/.local/share/alire/builds/ -- both paths use
# the same library versions, they are just physically independent.
DEP_BASE := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
_ZIPADA_DIR    := $(firstword $(wildcard $(DEP_BASE)/zipada_*))
_XMLADA_DIR    := $(firstword $(wildcard $(DEP_BASE)/xmlada_*))
_MATHPAQS_DIR  := $(firstword $(wildcard $(DEP_BASE)/mathpaqs_*))
_SQLITE3_DIR   := $(firstword $(wildcard $(DEP_BASE)/ada_sqlite3_*))
_SDATA_CORE_DIR := $(DEP_BASE)/sdata-core
_LOCAL_GPR_PATH := $(_ZIPADA_DIR):$(_XMLADA_DIR)/dom:$(_XMLADA_DIR)/input_sources:$(_MATHPAQS_DIR):$(_SQLITE3_DIR):$(_SDATA_CORE_DIR)
export GPR_PROJECT_PATH ?= $(_LOCAL_GPR_PATH)
PREFIX ?= /usr/local
BINDIR  = $(PREFIX)/bin
MANDIR  = $(PREFIX)/share/man
DOCDIR  = $(PREFIX)/share/doc/sdata
INSTALL_DIR  = $(DESTDIR)$(BINDIR)
MAN1_DIR     = $(DESTDIR)$(MANDIR)/man1
DOC_DIR      = $(DESTDIR)$(DOCDIR)

.PHONY: all build clean run check check-scripts check-repl-interrupt fuzz-corpus gnatcheck complexity-check \
        check-syntax-doc-sync install srpm pkg msi sdata-core-tarball coverage

all: build

build:
	$(BUILD_CMD)

run: build
	@if [ -z "$(FILE)" ]; then \
		echo "Error: please specify a script to run with FILE=<path>"; \
		echo "Usage: make run FILE=tests/test1.cmd"; \
		exit 1; \
	fi
	./bin/sdata $(FILE)

check: build
	@[ -x bin/csv_unit_test ] || $(BUILD_CMD)
	@[ -x bin/sdata_unit_test ] || $(BUILD_CMD)
	@echo "Running unit tests..."
	@$(TIMEOUT) 30 ./bin/csv_unit_test; \
	 if [ $$? -ne 0 ]; then \
	   echo "Unit tests FAILED"; exit 1; \
	 fi
	@$(TIMEOUT) 30 ./bin/sdata_unit_test; \
	 if [ $$? -ne 0 ]; then \
	   echo "Unit tests FAILED"; exit 1; \
	 fi
	@[ -x bin/evaluator_unit_test ] || $(BUILD_CMD)
	@$(TIMEOUT) 30 ./bin/evaluator_unit_test; \
	 if [ $$? -ne 0 ]; then \
	   echo "Unit tests FAILED"; exit 1; \
	 fi
	@[ -x bin/file_io_unit_test ] || $(BUILD_CMD)
	@$(TIMEOUT) 30 ./bin/file_io_unit_test; \
	 if [ $$? -ne 0 ]; then \
	   echo "Unit tests FAILED"; exit 1; \
	 fi
	@[ -x bin/interpreter_unit_test ] || $(BUILD_CMD)
	@$(TIMEOUT) 30 ./bin/interpreter_unit_test; \
	 if [ $$? -ne 0 ]; then \
	   echo "Unit tests FAILED"; exit 1; \
	 fi
	@$(MAKE) --no-print-directory check-scripts
	@$(MAKE) --no-print-directory check-repl-interrupt
	@echo ""
	@echo "Running tests..."
	@#  Generate the SUBMIT depth-limit chain (gitignored; see submit_depth_test.cmd).
	@mkdir -p tests/data/submit_depth_gen; \
	 i=1; while [ $$i -le 64 ]; do \
	   n=$$(printf "%03d" $$i); m=$$(printf "%03d" $$((i+1))); \
	   printf 'SUBMIT "tests/data/submit_depth_gen/c%s.cmd"\n' "$$m" > "tests/data/submit_depth_gen/c$$n.cmd"; \
	   i=$$((i+1)); \
	 done; \
	 printf -- '-- depth-chain terminal (reached only without the guard)\n' > tests/data/submit_depth_gen/c065.cmd
	@#  Wide synthetic CSV for the sdata-core#156/ADR-0028/ADR-0029 duplicate-
	@#  column-name + cursor-cache perf regression test (dupcol_wide_perf_test.cmd)
	@#  -- gitignored, generated at test time rather than committed (same
	@#  precedent as the SUBMIT depth chain above). 3 columns literally named
	@#  DUP (exercises Name_Sets.Insert called only on the non-duplicate branch
	@#  -- a 3rd occurrence is the case that would raise Constraint_Error if
	@#  Insert were ever called unconditionally) padded to 20,000 total columns
	@#  -- wide enough that the pre-fix O(n^2) scan measured ~49s at this width
	@#  (doc/performance_assessment.md Sec4), far past this suite's 10s
	@#  per-test timeout, so a regression back to either the linear scan or
	@#  the unconditional per-insert cache rebuild fails this test by timing
	@#  out, not just running slow.
	@mkdir -p tests/data/dupcol_wide_gen; \
	 { printf 'DUP,DUP,DUP'; i=1; while [ $$i -le 19997 ]; do printf ',C%d' "$$i"; i=$$((i+1)); done; printf '\n'; \
	   printf '1,2,3'; i=1; while [ $$i -le 19997 ]; do printf ',%d' "$$i"; i=$$((i+1)); done; printf '\n'; \
	 } > tests/data/dupcol_wide_gen/dupcol_wide.csv
	@#  General wide-column-count perf regression guard (wide_column_load_perf_test.cmd)
	@#  -- gitignored, generated at test time. Deliberately NOT tied to any one
	@#  bug: 20,000 all-UNIQUE column names, so this is independent of
	@#  Warn_If_Duplicate_Name/ADR-0028 (the dupcol_wide_gen fixture above
	@#  already covers that) and guards the general per-column load +
	@#  per-record output-flush path (Add_Column/Add_Output_Column, ADR-0029)
	@#  against any future O(n^2) regression introduced anywhere in that path
	@#  -- not just the one already fixed. Same 10s-timeout-as-pass/fail-
	@#  boundary pattern as dupcol_wide_gen above.
	@mkdir -p tests/data/wide_column_load_gen; \
	 { printf 'C1'; i=2; while [ $$i -le 20000 ]; do printf ',C%d' "$$i"; i=$$((i+1)); done; printf '\n'; \
	   printf '1'; i=2; while [ $$i -le 20000 ]; do printf ',%d' "$$i"; i=$$((i+1)); done; printf '\n'; \
	 } > tests/data/wide_column_load_gen/wide_column_load.csv
	@#  Wide positional merge (wide_merge_perf_test.cmd, sdata-core#202) --
	@#  gitignored, generated at test time. 100 rows x 2,000 columns merged
	@#  with a 1-column file: the old linear by-name column lookup in
	@#  SData.Transient_Table made this O(rows x cols^2) (2,000 columns took
	@#  49 s), so a regression times out at the suite's 10 s limit.
	@mkdir -p tests/data/wide_merge_gen; \
	 awk 'BEGIN { for (c = 1; c <= 2000; c++) printf "%sC%d", (c > 1 ? "," : ""), c; print ""; \
	              for (r = 1; r <= 100; r++) { printf "%d", r; \
	                for (c = 2; c <= 2000; c++) printf ",%d", c; print "" } }' \
	   > tests/data/wide_merge_gen/wide.csv; \
	 awk 'BEGIN { print "LABEL"; for (r = 1; r <= 100; r++) print r % 2 }' \
	   > tests/data/wide_merge_gen/label.csv
	@#  TABLES on a spilled table (tables_spill_perf.cmd) -- gitignored,
	@#  generated at test time: 10,000 rows x 41 columns, read with a small
	@#  MAXINTAB so it spills. Each TABLES pass used to re-read the whole
	@#  spilled table through segment loads (over 20 s); gathered columns take
	@#  a few seconds, so with tables_spill_perf.timeout's 15 s a regression
	@#  times out.
	@mkdir -p tests/data/tables_spill_gen; \
	 awk 'BEGIN { printf "ID"; for (c = 1; c <= 39; c++) printf ",V%d$$", c; print ",G"; \
	              for (r = 1; r <= 10000; r++) { printf "%d", r; \
	                for (c = 1; c <= 39; c++) { k = (r * (c + 3) + int(r / 7)) % (c + 2); \
	                  printf ",%s", (k == 0 ? "" : "L" k) } \
	                print "," int((r - 1) / 2500) } }' \
	   > tests/data/tables_spill_gen/s.csv
	@#  C5 reader fixtures (2026-12-29 final review) -- gitignored, generated at
	@#  test time. A 12 MB data line (c5_long_line.cmd), longer than an 8 MB
	@#  stack, which the line splitter's old stack buffer overflowed; and a
	@#  sparse 2 GiB data file (c5_too_large.cmd) for the reader's size check,
	@#  which refuses it before reading a byte. dd's seek makes the sparse file
	@#  portably (no data blocks written); it is removed after the run.
	@mkdir -p tests/data/c5_gen; \
	 printf 'Out.\nOut: yes, no.\nText: ignore.\n' > tests/data/c5_gen/long_line.names; \
	 { printf 'yes,'; head -c 12000000 /dev/zero | tr '\000' 'x'; printf '\nno,short\n'; } \
	   > tests/data/c5_gen/long_line.data; \
	 printf 'Out.\nOut: yes, no.\n' > tests/data/c5_gen/too_large.names; \
	 rm -f tests/data/c5_gen/too_large.data; \
	 dd if=/dev/null of=tests/data/c5_gen/too_large.data bs=1 count=0 seek=2147483648 2>/dev/null
	@#  An optional tests/<name>.timeout file (seconds, default 10) overrides the
	@#  per-test timeout for tests that are legitimately heavy (the 1M-row grid-limit
	@#  tests run 7-9s) without loosening the 10s boundary the perf tests rely on.
	@#  A tests/<name>.repl marker (issue #69) runs the script via piped
	@#  stdin instead of a filename argument, exercising Run_REPL (the
	@#  interactive dispatch loop) instead of batch mode; the fixed 3-line
	@#  startup banner is stripped before diffing since it embeds the live
	@#  version string.
	@failures=0; failed_list=""; total=0; \
	for f in tests/*.cmd; do \
		total=$$((total+1)); \
		base=$$(basename $$f .cmd); \
		exp="tests/expected/$$base.out"; \
		flags="tests/$$base.flags"; \
		extra_flags=""; \
		if [ -f "$$flags" ]; then extra_flags=$$(cat "$$flags"); fi; \
		printf "Testing $$f... "; \
		exitcode_file="tests/$$base.exitcode"; \
		expected_exit=0; \
		if [ -f "$$exitcode_file" ]; then expected_exit=$$(cat "$$exitcode_file"); fi; \
		test_timeout=10; \
		if [ -f "tests/$$base.timeout" ]; then test_timeout=$$(cat "tests/$$base.timeout"); fi; \
		if [ -f "tests/$$base.repl" ]; then \
			$(TIMEOUT) $$test_timeout ./bin/sdata $$extra_flags < $$f > tests/$$base.tmp 2>&1; \
		else \
			$(TIMEOUT) $$test_timeout ./bin/sdata $$extra_flags $$f > tests/$$base.tmp 2>&1; \
		fi; \
		actual_exit=$$?; \
		if [ -f "tests/$$base.repl" ] && [ -f "tests/$$base.tmp" ]; then \
			tail -n +4 tests/$$base.tmp > tests/$$base.tmp.stripped; \
			mv tests/$$base.tmp.stripped tests/$$base.tmp; \
		fi; \
		if [ $$actual_exit -eq 124 ]; then \
			echo "FAILED (Timed out after $${test_timeout}s)"; \
			rm -f tests/$$base.tmp; \
			failures=$$((failures+1)); failed_list="$$failed_list $$f"; \
		elif [ $$actual_exit -ne $$expected_exit ]; then \
			echo "FAILED (exit $$actual_exit, expected $$expected_exit)"; \
			mv tests/$$base.tmp tests/$$base.failed.tmp; \
			failures=$$((failures+1)); failed_list="$$failed_list $$f"; \
		elif [ ! -f "$$exp" ]; then \
			echo "FAILED (no expected output file)"; \
			rm -f tests/$$base.tmp; \
			failures=$$((failures+1)); failed_list="$$failed_list $$f"; \
		else \
			diff --strip-trailing-cr -u "$$exp" tests/$$base.tmp > tests/$$base.diff; \
			if [ $$? -eq 0 ]; then \
				echo "PASSED"; \
				rm -f tests/$$base.tmp tests/$$base.diff; \
			else \
				echo "FAILED (output mismatch)"; \
				cat tests/$$base.diff; \
				rm -f tests/$$base.tmp tests/$$base.diff; \
				failures=$$((failures+1)); failed_list="$$failed_list $$f"; \
			fi; \
		fi; \
	done; \
	rm -f tests/data/c5_gen/too_large.data; \
	echo ""; \
	if [ $$failures -gt 0 ]; then \
		echo "$$failures/$$total tests FAILED:"; \
		for t in $$failed_list; do echo "  $$t"; done; \
		exit 1; \
	else \
		echo "All $$total tests passed."; \
	fi

gnatcheck: build
	gnatcheck -P $(GPR_FILE) --rules-file=gnatcheck.rules -j0

complexity-check:
	@GNATMETRIC=$$(scripts/provision-gnatmetric.sh) scripts/check-complexity.sh

# Line-coverage report for sdata + sdata-core (gcov; see scripts/coverage-report.py
# for the aggregation and why its own output, not a number quoted here, is the
# source of truth -- same ADR-079 lesson that already applies to test counts).
#
# Deliberately a separate, on-demand target rather than part of `make check`:
# the coverage-instrumented build takes roughly 5-10x longer than a normal one
# (full rebuild of the whole dependency closure, debug-profile-adjacent
# overhead), so it doesn't belong in every push's CI run.
#
# Wipes both crates' obj/lib first -- cheap insurance against a stale
# mixed-profile cache leaving some objects instrumented and others not (seen
# in practice: an incremental rebuild on top of an already-built, non-
# instrumented sdata-core left barely half its units with a matching .gcno).
# A later plain `alr build`/`make build` will NOT itself revert this
# instrumented state (gprbuild sees no source changes and leaves the
# instrumented objects alone) -- run `rm -rf obj lib bin ../sdata-core/obj
# ../sdata-core/lib && alr build` to return to a normal, non-instrumented
# build when you're done measuring coverage.
#
# The nested `make check` below is explicitly run through `alr exec --`
# rather than bare `$(MAKE)`. Root cause, traced via `make -n coverage`
# (whose dry run still really executes recursive $(MAKE) lines -- GNU
# Make's own documented exception, so it can show what the sub-make would
# do): if `GPR_PROJECT_PATH` is ALREADY an environment-origin variable in
# the invoking shell (e.g. left over from an earlier interactive `alr exec`
# in the same session) but a bare `$(MAKE) check` doesn't itself re-run
# `alr exec` to keep that value populated correctly for this invocation,
# this file's own `ifeq ($(origin GPR_PROJECT_PATH),environment)` branch
# fires and picks bare gprbuild -- the branch meant for packaging builds
# with an externally-supplied project path -- which can't resolve
# sdata-core's dependencies here. Wrapping with `alr exec --` guarantees
# `GPR_PROJECT_PATH` is both environment-origin *and* correctly populated
# for this specific call, regardless of whatever the ambient shell state
# happens to be.
coverage:
	@rm -rf obj lib bin
	@rm -rf ../sdata-core/obj ../sdata-core/lib
	alr build -- -cargs:Ada -fprofile-arcs -ftest-coverage -largs -lgcov
	@alr exec -- $(MAKE) --no-print-directory check
	@python3 scripts/coverage-report.py

# The scripts' own tests plus the ADR summary-table consistency check. Pure
# Python (no build), and part of `make check`, so a failure shows up locally
# and in CI's `make check` rather than being run by hand or not at all (they
# used to be exactly that: milestone verify N-2 / N-3).
# F44: Ctrl-C in the interactive REPL, driven through a pseudo-terminal (the
# .repl tests pipe stdin and cannot deliver a real SIGINT).  Skips itself where
# python's pty module is unavailable (Windows).
# (No build prerequisite: `check` has already built, and a sub-make's second
# build would run outside the Alire environment.  Run `make build` first when
# invoking this target on its own.)
check-repl-interrupt:
	@[ -x bin/sdata ] || { echo "bin/sdata not built; run 'make build' first"; exit 1; }
	@python3 scripts/repl_interrupt_test.py ./bin/sdata

check-scripts:
	@echo "Running script checks..."
	@for t in scripts/ssd_archive_test.py scripts/check_syntax_doc_sync_test.py \
	          scripts/check_adr_table_test.py; do \
	   out=$$(python3 $$t 2>&1) || { echo "$$t FAILED"; echo "$$out"; exit 1; }; \
	 done
	@python3 scripts/check-adr-table.py

# Verifies a commit that changes a statement-kind-defining file (AST/
# parser/lexer) also updates the user-facing doc set (HELP text, man
# page, design.md) in the same change. See scripts/check-syntax-doc-sync.py
# and CLAUDE.md's "Keeping the user-facing surface in sync" section. Pure
# git diff + commit-message check -- no build required.
check-syntax-doc-sync:
	python3 scripts/check-syntax-doc-sync.py

fuzz-corpus: build
	@echo "Running corpus regression (csv_fuzz_driver)..."
	@failed=0; \
	for f in tests/fuzz_corpus/csv/*; do \
		[ -f "$$f" ] || continue; \
		printf "  %-52s" "$$f"; \
		if $(TIMEOUT) 5 ./bin/csv_fuzz_driver < "$$f" >/dev/null 2>&1; then \
			echo "OK"; \
		else \
			echo "CRASH (exit $$?)"; failed=$$((failed+1)); \
		fi; \
	done; \
	echo "Running corpus regression (parser_fuzz_driver)..."; \
	for f in tests/fuzz_corpus/script/*; do \
		[ -f "$$f" ] || continue; \
		printf "  %-52s" "$$f"; \
		if $(TIMEOUT) 5 ./bin/parser_fuzz_driver < "$$f" >/dev/null 2>&1; then \
			echo "OK"; \
		else \
			echo "CRASH (exit $$?)"; failed=$$((failed+1)); \
		fi; \
	done; \
	echo "Running corpus regression (ods_fuzz_driver)..."; \
	for f in tests/fuzz_corpus/ods/*; do \
		[ -f "$$f" ] || continue; \
		printf "  %-52s" "$$f"; \
		if $(TIMEOUT) 5 ./bin/ods_fuzz_driver "$$f" >/dev/null 2>&1; then \
			echo "OK"; \
		else \
			echo "CRASH (exit $$?)"; failed=$$((failed+1)); \
		fi; \
	done; \
	echo "Running corpus regression (xlsx_fuzz_driver)..."; \
	for f in tests/fuzz_corpus/xlsx/*; do \
		[ -f "$$f" ] || continue; \
		printf "  %-52s" "$$f"; \
		if $(TIMEOUT) 5 ./bin/xlsx_fuzz_driver "$$f" >/dev/null 2>&1; then \
			echo "OK"; \
		else \
			echo "CRASH (exit $$?)"; failed=$$((failed+1)); \
		fi; \
	done; \
	echo "Running corpus regression (merge_fuzz_driver)..."; \
	for f in tests/fuzz_corpus/merge/*; do \
		[ -f "$$f" ] || continue; \
		printf "  %-52s" "$$f"; \
		if $(TIMEOUT) 5 ./bin/merge_fuzz_driver < "$$f" >/dev/null 2>&1; then \
			echo "OK"; \
		else \
			echo "CRASH (exit $$?)"; failed=$$((failed+1)); \
		fi; \
	done; \
	echo "Running corpus regression (c5_fuzz_driver)..."; \
	for f in tests/fuzz_corpus/c5/*; do \
		[ -f "$$f" ] || continue; \
		printf "  %-52s" "$$f"; \
		if $(TIMEOUT) 5 ./bin/c5_fuzz_driver < "$$f" >/dev/null 2>&1; then \
			echo "OK"; \
		else \
			echo "CRASH (exit $$?)"; failed=$$((failed+1)); \
		fi; \
	done; \
	if [ $$failed -gt 0 ]; then \
		echo "$$failed corpus file(s) caused unexpected crashes."; \
		exit 1; \
	fi; \
	echo "Corpus regression: all OK"

# Build a self-contained sdata-core source tarball for inclusion in the
# srpm / dsc / slackware packages.  Uses 'git archive' on the sibling
# sdata-core checkout, then injects a minimal config/sdata_core_config.gpr
# stub so the tarball builds without Alire (which normally generates
# config/ on first 'alr build').  Output: sdata-core-$(SDATA_CORE_VERSION).tar.gz
# in the current directory.
sdata-core-tarball:
	@if [ ! -d "$(SDATA_CORE_REPO)" ]; then \
	    echo "ERROR: sdata-core not found at $(SDATA_CORE_REPO)"; \
	    echo "  Clone the sibling repo first: git clone <url> $(SDATA_CORE_REPO)"; \
	    exit 1; \
	  fi
	@if [ -n "$$(cd "$(SDATA_CORE_REPO)" && git status --untracked-files=no --porcelain)" ]; then \
	    echo "ERROR: sdata-core working tree not clean ($(SDATA_CORE_REPO))."; \
	    echo "  Commit changes before packaging."; \
	    exit 1; \
	  fi
	@TEMP=$$(mktemp -d); \
	 BASE="sdata-core-$(SDATA_CORE_VERSION)"; \
	 mkdir "$$TEMP/$$BASE"; \
	 (cd "$(SDATA_CORE_REPO)" && git archive --format=tar HEAD) | \
	   tar -x -C "$$TEMP/$$BASE/"; \
	 mkdir -p "$$TEMP/$$BASE/config"; \
	 { \
	   echo '--  Use mathpaqs.gpr (the standalone variant that bundles its own'; \
	   echo '--  APDF copy in graph_pdf/) rather than mathpaqs_project_tree.gpr'; \
	   echo '--  which would import a separate apdf project we do not bundle.'; \
	   echo 'with "mathpaqs.gpr";'; \
	   echo ''; \
	   echo 'abstract project Sdata_Core_Config is'; \
	   echo '   type Build_Profile_Kind is ("release", "validation", "development");'; \
	   echo '   Build_Profile : Build_Profile_Kind := "release";'; \
	   echo '   Ada_Compiler_Switches := ();'; \
	   echo 'end Sdata_Core_Config;'; \
	 } > "$$TEMP/$$BASE/config/sdata_core_config.gpr"; \
	 (cd "$$TEMP" && tar czf "sdata-core-$(SDATA_CORE_VERSION).tar.gz" "$$BASE"); \
	 mv "$$TEMP/sdata-core-$(SDATA_CORE_VERSION).tar.gz" .; \
	 rm -rf "$$TEMP"
	@echo "sdata-core tarball created: sdata-core-$(SDATA_CORE_VERSION).tar.gz"

srpm: clean
	@echo "Creating source tarball..."
	@{ \
		if [ -z "$$(git status --untracked-files=no --porcelain)" ]; then \
			git archive --format=tar --prefix=sdata-$(VERSION)/ HEAD | gzip > sdata-$(VERSION).tar.gz; \
		else \
			echo "ERROR: Working directory is not clean. Please commit changes before creating a source package."; \
			exit 1; \
		fi \
	}
	@echo "Building SRPM..."
	@mkdir -p rpmbuild/{BUILD,RPMS,SOURCES,SPECS,SRPMS}
	@mv sdata-$(VERSION).tar.gz rpmbuild/SOURCES/
	@cp sdata.spec rpmbuild/SPECS/
	@# Inject the live sdata-core version so the spec's Source5 / build dir
	@# always match the bundled tarball, regardless of the committed %global.
	@sed -i 's/^%global sdata_core_version .*/%global sdata_core_version $(SDATA_CORE_VERSION)/' rpmbuild/SPECS/sdata.spec
	@# Copy vendored Ada library tarballs from their canonical location.
	@TARBALL_DIR="$(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../Data/tarballs)"; \
	 for tb in zipada-$(ZIPADA_VERSION).tar.gz xmlada-$(XMLADA_VERSION).tar.gz mathpaqs-$(MATHPAQS_VERSION).tar.gz $(SQLITE3_TARBALL).tar.gz $(SQLITE3_TARBALL).tar.gz; do \
	   if [ ! -f "$$TARBALL_DIR/$$tb" ]; then \
	     echo "ERROR: dependency tarball not found: $$TARBALL_DIR/$$tb"; exit 1; \
	   fi; \
	   cp "$$TARBALL_DIR/$$tb" rpmbuild/SOURCES/; \
	 done
	@# Bundle sdata-core (path-pin sibling) as a regular source tarball.
	@$(MAKE) --no-print-directory sdata-core-tarball
	@mv sdata-core-$(SDATA_CORE_VERSION).tar.gz rpmbuild/SOURCES/
	@rpmbuild -bs rpmbuild/SPECS/sdata.spec --define "_topdir $(CURDIR)/rpmbuild"
	@mv rpmbuild/SRPMS/sdata-$(VERSION)-1.src.rpm .
	@rm -rf rpmbuild
	@echo "SRPM created: sdata-$(VERSION)-1.src.rpm"

dsc: clean
	@echo "Creating Debian Source Package..."
	@TARBALL_DIR="$(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../Data/tarballs)"; \
	 CUR_DIR=$$(pwd); \
	 TEMP_DIR=$$(mktemp -d); \
	 BASE_DIR="sdata-$(VERSION)"; \
	 SRC_DIR="$$TEMP_DIR/$$BASE_DIR"; \
	 mkdir -p "$$SRC_DIR"; \
	 git archive --format=tar HEAD | tar -x -C "$$SRC_DIR/"; \
	 for tb in zipada-$(ZIPADA_VERSION).tar.gz xmlada-$(XMLADA_VERSION).tar.gz mathpaqs-$(MATHPAQS_VERSION).tar.gz $(SQLITE3_TARBALL).tar.gz; do \
	   tar xzf "$$TARBALL_DIR/$$tb" -C "$$SRC_DIR/"; \
	 done; \
	 $(MAKE) --no-print-directory sdata-core-tarball >/dev/null; \
	 tar xzf "$$CUR_DIR/sdata-core-$(SDATA_CORE_VERSION).tar.gz" -C "$$SRC_DIR/"; \
	 rm -f "$$CUR_DIR/sdata-core-$(SDATA_CORE_VERSION).tar.gz"; \
	 cd "$$TEMP_DIR" && tar czf "sdata_$(VERSION).orig.tar.gz" "$$BASE_DIR"; \
	 cd "$$SRC_DIR" && dpkg-source -b .; \
	 mv "$$TEMP_DIR"/sdata_$(VERSION)* "$$CUR_DIR/" ; \
	 rm -rf "$$TEMP_DIR"
	@echo "Debian Source Package created (sdata_$(VERSION)-1.dsc, sdata_$(VERSION).orig.tar.gz, etc.)"

slackware: clean
	@echo "Creating SlackBuild tarball..."
	@{ \
		if [ -z "$$(git status --untracked-files=no --porcelain)" ]; then \
			git archive --format=tar --prefix=sdata-$(VERSION)/ HEAD | gzip > sdata-$(VERSION).tar.gz; \
		else \
			echo "ERROR: Working directory is not clean. Please commit changes before creating a source package."; \
			exit 1; \
		fi \
	}
	@TARBALL_DIR="$(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../Data/tarballs)"; \
	 CUR_DIR=$$(pwd); \
	 TEMP_DIR=$$(mktemp -d); \
	 cp sdata-$(VERSION).tar.gz "$$TEMP_DIR/"; \
	 cp slackware/* "$$TEMP_DIR/"; \
	 chmod +x "$$TEMP_DIR/sdata.SlackBuild"; \
	 sed -i 's#sdata-core-[0-9][0-9.]*\.tar\.gz#sdata-core-$(SDATA_CORE_VERSION).tar.gz#' "$$TEMP_DIR/sdata.SlackBuild"; \
	 sed -i 's#^SDATA_CORE_DIR=.*#SDATA_CORE_DIR="sdata-core-$(SDATA_CORE_VERSION)"#' "$$TEMP_DIR/sdata.SlackBuild"; \
	 for tb in zipada-$(ZIPADA_VERSION).tar.gz xmlada-$(XMLADA_VERSION).tar.gz mathpaqs-$(MATHPAQS_VERSION).tar.gz $(SQLITE3_TARBALL).tar.gz; do \
	   cp "$$TARBALL_DIR/$$tb" "$$TEMP_DIR/"; \
	 done; \
	 $(MAKE) --no-print-directory sdata-core-tarball >/dev/null; \
	 mv "sdata-core-$(SDATA_CORE_VERSION).tar.gz" "$$TEMP_DIR/"; \
	 cd "$$TEMP_DIR" && tar czf sdata-$(VERSION)-slackbuild.tar.gz *; \
	 mv "$$TEMP_DIR/sdata-$(VERSION)-slackbuild.tar.gz" "$$CUR_DIR/"; \
	 rm -rf "$$TEMP_DIR"
	@echo "SlackBuild package created: sdata-$(VERSION)-slackbuild.tar.gz"


pkg: build
	@echo "Creating macOS installer package..."
	@TEMP_DIR=$$(mktemp -d); \
	 PKG_ROOT="$$TEMP_DIR/root"; \
	 mkdir -p "$$PKG_ROOT/usr/local/bin"; \
	 mkdir -p "$$PKG_ROOT/usr/local/share/man/man1"; \
	 cp bin/sdata "$$PKG_ROOT/usr/local/bin/sdata"; \
	 chmod 755 "$$PKG_ROOT/usr/local/bin/sdata"; \
	 gzip -9 -c man/man1/sdata.1 > "$$PKG_ROOT/usr/local/share/man/man1/sdata.1.gz"; \
	 chmod 644 "$$PKG_ROOT/usr/local/share/man/man1/sdata.1.gz"; \
	 mkdir -p "$$PKG_ROOT/usr/local/share/doc/sdata"; \
	 install -m 644 README.md "$$PKG_ROOT/usr/local/share/doc/sdata/README.md"; \
	 install -m 644 doc/threat_model.md "$$PKG_ROOT/usr/local/share/doc/sdata/threat_model.md"; \
	 install -m 644 LICENSE "$$PKG_ROOT/usr/local/share/doc/sdata/LICENSE"; \
	 pkgbuild \
	   --root "$$PKG_ROOT" \
	   --identifier com.sdata.pkg \
	   --version $(VERSION) \
	   --install-location / \
	   sdata-$(VERSION).pkg; \
	 rm -rf "$$TEMP_DIR"
	@echo "macOS package created: sdata-$(VERSION).pkg"

install:
	@test -x bin/sdata || { echo "Error: bin/sdata not found. Run 'make' first."; exit 1; }
	install -d $(INSTALL_DIR)
	install -m 755 bin/sdata $(INSTALL_DIR)/sdata
	install -d $(MAN1_DIR)
	install -m 644 man/man1/sdata.1 $(MAN1_DIR)/sdata.1
	gzip -9 -f $(MAN1_DIR)/sdata.1
	install -d $(DOC_DIR)
	install -m 644 README.md $(DOC_DIR)/README.md
	install -m 644 doc/threat_model.md $(DOC_DIR)/threat_model.md
	install -m 644 LICENSE $(DOC_DIR)/LICENSE

# Convert the Unix man page to a self-contained HTML file, used by
# the Windows installer in place of the man page.
sdata.html: man/man1/sdata.1
	@command -v pandoc >/dev/null 2>&1 || { echo "Error: pandoc not found"; exit 1; }
	pandoc -s -f man -t html $< -o $@

# Build a Windows MSI installer using the WiX Toolset (v4 or later;
# v7 recommended). Requires: bin/sdata.exe (run 'make' under MinGW/MSYS
# first), the 'wix' .NET tool, and pandoc on PATH. Install WiX with:
#   dotnet tool install --global wix
# Produces sdata-$(VERSION)-x64.msi.
msi: build sdata.html
	@command -v wix >/dev/null 2>&1 || { echo "Error: wix not found (install with: dotnet tool install --global wix)"; exit 1; }
	@test -x bin/sdata.exe || { echo "Error: bin/sdata.exe not found. Build under Windows first."; exit 1; }
	@echo "Building MSI installer..."
	wix build -arch x64 -d Version=$(VERSION) -out sdata-$(VERSION)-x64.msi wix/sdata.wxs
	@echo "MSI created: sdata-$(VERSION)-x64.msi"

clean:
	@echo "Cleaning build artifacts..."
	rm -rf obj bin tests/*.tmp tests/*.diff sdata_opt_tab.csv sdata_opt_nohdr.csv \
	       sdata.html wix/*.wixobj *.wixpdb sdata-*-x64.msi
