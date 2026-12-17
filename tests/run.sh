#!/usr/bin/env bash
# The test suite. make test runs this; exit 0 only if everything passes.
#
#   tests/ok/*.pcd  + *.out   console programs: compile, run through
#                             Node, compare stdout exactly
#   tests/err/*.pcd + *.err   programs with an error: compare the
#                             diagnostics exactly
#   tests/note/*.pcd + *.note programs that only produce notes: exit 0,
#                             compare stderr exactly
#   examples/*.pcd            every UI example must build
#   examples/broken.pcd       must fail with a diagnostic
set -u
cd "$(dirname "$0")/.." || exit 2

CASCADE=build/pascade
PASS=0
FAIL=0
FAILED_NAMES=""

fail() {
  FAIL=$((FAIL + 1))
  FAILED_NAMES="$FAILED_NAMES $1"
  echo "FAIL  $1"
}

ok() {
  PASS=$((PASS + 1))
}

# ---------- tests/ok ----------
for f in tests/ok/*.pcd; do
  name=$(basename "$f" .pcd)
  expected="$f.out"
  actual_out=$(mktemp)
  actual_err=$(mktemp)
  "$CASCADE" run "$f" >"$actual_out" 2>"$actual_err"
  rc=$?
  if [ $rc -ne 0 ]; then
    fail "$name (exit $rc)"
    sed 's/^/      /' "$actual_err" | head -5
  elif ! diff -u "$expected" "$actual_out" > /tmp/pascade_diff_$$; then
    fail "$name (output differs)"
    sed 's/^/      /' /tmp/pascade_diff_$$ | head -20
  else
    ok
  fi
  rm -f "$actual_out" "$actual_err" /tmp/pascade_diff_$$
done

# ---------- tests/err ----------
for f in tests/err/*.pcd; do
  name=$(basename "$f" .pcd)
  expected="$f.err"
  actual_err=$(mktemp)
  "$CASCADE" check "$f" >/dev/null 2>"$actual_err"
  rc=$?
  if [ $rc -ne 1 ]; then
    fail "$name (expected exit 1, got $rc)"
  elif ! diff -u "$expected" "$actual_err" > /tmp/pascade_diff_$$; then
    fail "$name (diagnostics differ)"
    sed 's/^/      /' /tmp/pascade_diff_$$ | head -20
  else
    ok
  fi
  rm -f "$actual_err" /tmp/pascade_diff_$$
done

# ---------- tests/note ----------
for f in tests/note/*.pcd; do
  name=$(basename "$f" .pcd)
  expected="$f.note"
  actual_err=$(mktemp)
  "$CASCADE" check "$f" >/dev/null 2>"$actual_err"
  rc=$?
  if [ $rc -ne 0 ]; then
    fail "$name (expected exit 0, got $rc)"
    sed 's/^/      /' "$actual_err" | head -5
  elif ! diff -u "$expected" "$actual_err" > /tmp/pascade_diff_$$; then
    fail "$name (notes differ)"
    sed 's/^/      /' /tmp/pascade_diff_$$ | head -20
  else
    ok
  fi
  rm -f "$actual_err" /tmp/pascade_diff_$$
done

# ---------- examples ----------
mkdir -p build/html
for f in examples/tour.pcd examples/fibonacci.pcd examples/counter.pcd \
         examples/todo.pcd examples/calculator.pcd; do
  name=$(basename "$f" .pcd)
  if ! "$CASCADE" build "$f" -o "build/html/$name.html" >/dev/null 2>&1; then
    fail "example $name (does not build)"
    continue
  fi
  # the generated JavaScript must at least parse
  if ! "$CASCADE" js "$f" 2>/dev/null | node --check /dev/stdin >/dev/null 2>&1; then
    fail "example $name (generated JS does not parse)"
    continue
  fi
  ok
done

# broken.pcd must fail with a diagnostic
if "$CASCADE" check examples/broken.pcd >/dev/null 2>&1; then
  fail "example broken (should not check)"
else
  ok
fi

echo
echo "passed: $PASS  failed: $FAIL"
if [ $FAIL -ne 0 ]; then
  echo "failed tests:$FAILED_NAMES"
  exit 1
fi
exit 0
