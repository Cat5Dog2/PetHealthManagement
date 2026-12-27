#!/usr/bin/env bash
# Regression tests for scripts/local-smoke.sh.
#
# These cover the two defects that made the CD run for #135 fail without saying
# where: readiness treated an HTTP 500 as "ready", and perform_request retried
# server errors that a check was deliberately asserting. They also cover a site
# closed with Basic auth: the run has to get through with the credentials, fail
# if the site is open without them, and never print them.
#
# curl is replaced by tests/scripts/fake-curl.sh, and both wait knobs
# (SMOKE_RETRY_DELAY_SECONDS and SMOKE_READY_POLL_SECONDS) are set to 0, so
# nothing here waits on real time. Readiness polls against a wall-clock
# deadline, so a non-zero poll delay made the "waits through 500" case fail on
# a loaded machine.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SMOKE_SCRIPT="$REPO_ROOT/scripts/local-smoke.sh"

BASE_URL="https://smoke.invalid"
SMOKE_PASSWORD="hunter2-should-never-be-logged"
BASIC_AUTH_USERNAME="reviewer-should-never-be-logged"
# Quotes, a backslash and a colon would break naive quoting on the way to curl.
BASIC_AUTH_PASSWORD='gate:"pass\word"-should-never-be-logged'
BASIC_AUTH_VALUE="$(printf '%s:%s' "$BASIC_AUTH_USERNAME" "$BASIC_AUTH_PASSWORD" | base64 | tr -d '\r\n')"

tests_run=0
tests_failed=0
FAKE_CURL_DIR=""
STDOUT_FILE=""
STDERR_FILE=""
SMOKE_EXIT=0
# What run_smoke puts in SITE_BASIC_AUTH_*; reset to "no gate" for every test.
RUN_BASIC_AUTH_USERNAME=""
RUN_BASIC_AUTH_PASSWORD=""

log() { echo "[local-smoke.tests] $*"; }

setup() {
  FAKE_CURL_DIR="$(mktemp -d)"
  mkdir -p "$FAKE_CURL_DIR/bin"
  cp "$SCRIPT_DIR/fake-curl.sh" "$FAKE_CURL_DIR/bin/curl"
  chmod +x "$FAKE_CURL_DIR/bin/curl"
  : >"$FAKE_CURL_DIR/calls.log"
  STDOUT_FILE="$FAKE_CURL_DIR/stdout.txt"
  STDERR_FILE="$FAKE_CURL_DIR/stderr.txt"
  RUN_BASIC_AUTH_USERNAME=""
  RUN_BASIC_AUTH_PASSWORD=""
  queue_defaults
}

# A baseline where every check gets the status it asserts, so each test only has
# to describe the endpoint it wants to go wrong. The fake serves 200 for
# anything left unqueued.
queue_defaults() {
  # Anonymous 302, then authenticated 200.
  queue_response "$BASE_URL/MyPage" "0|302" "0|200"
  # Anonymous GET, authenticated GET, then the login POST redirect.
  queue_response "$BASE_URL/Identity/Account/Login" "0|200" "0|200" "0|302"
  local code
  for code in 400 403 404 500; do
    queue_response "$BASE_URL/Error/$code" "0|$code"
  done
}

# Makes the fake site refuse requests without the credentials.
close_site() {
  printf '%s' "$BASIC_AUTH_VALUE" >"$FAKE_CURL_DIR/basic_auth"
}

use_basic_auth() {
  RUN_BASIC_AUTH_USERNAME="$BASIC_AUTH_USERNAME"
  RUN_BASIC_AUTH_PASSWORD="$BASIC_AUTH_PASSWORD"
}

teardown() {
  [[ -n "$FAKE_CURL_DIR" ]] && rm -rf "$FAKE_CURL_DIR"
  FAKE_CURL_DIR=""
}

# queue_response <url> <curl_exit>|<status> ...
queue_response() {
  local url="$1"
  shift
  local key
  key="$(printf '%s' "${url#*://}" | tr -c 'A-Za-z0-9' '_')"
  printf '%s\n' "$@" >"$FAKE_CURL_DIR/q_$key"
}

# The readiness timeout is deliberately generous: with the poll delay zeroed the
# only cost left is spawning the stubbed curl, which is slow on Windows and
# slower still on a loaded machine. The loop returns as soon as the queue yields
# 200, so a larger budget costs no run time. Lowering it back to a few seconds is
# what made this suite flaky. The tests that do assert a readiness timeout pass
# their own --timeout: there the site never becomes ready, so slowness cannot
# change the outcome.
run_smoke() {
  PATH="$FAKE_CURL_DIR/bin:$PATH" \
  FAKE_CURL_DIR="$FAKE_CURL_DIR" \
  SMOKE_RETRY_DELAY_SECONDS=0 \
  SMOKE_READY_POLL_SECONDS=0 \
  SITE_BASIC_AUTH_USERNAME="$RUN_BASIC_AUTH_USERNAME" \
  SITE_BASIC_AUTH_PASSWORD="$RUN_BASIC_AUTH_PASSWORD" \
    bash "$SMOKE_SCRIPT" --use-existing-app --base-url "$BASE_URL" --timeout 20 "$@" \
    >"$STDOUT_FILE" 2>"$STDERR_FILE"
  SMOKE_EXIT=$?
  return 0
}

fail() {
  echo "  FAIL: $*" >&2
  tests_failed=$((tests_failed + 1))
}

assert_exit_zero() {
  if (( SMOKE_EXIT != 0 )); then
    fail "expected exit 0, got $SMOKE_EXIT. stderr: $(cat "$STDERR_FILE")"
  fi
}

assert_exit_nonzero() {
  if (( SMOKE_EXIT == 0 )); then
    fail "expected a non-zero exit, got 0"
  fi
}

assert_output_contains() {
  if ! grep -Fq -e "$1" "$STDOUT_FILE" "$STDERR_FILE"; then
    fail "expected output to contain: $1"
  fi
}

assert_output_missing() {
  if grep -Fq -e "$1" "$STDOUT_FILE" "$STDERR_FILE"; then
    fail "expected output NOT to contain: $1"
  fi
}

assert_basic_auth_not_exposed() {
  assert_output_missing "$BASIC_AUTH_USERNAME"
  assert_output_missing "$BASIC_AUTH_PASSWORD"
  assert_output_missing "$BASIC_AUTH_VALUE"
  if [[ -e "$FAKE_CURL_DIR/credentials_in_args.log" ]]; then
    fail "expected the Basic auth credentials to stay out of the curl arguments"
  fi
  if [[ -e "$FAKE_CURL_DIR/auth_without_https_only.log" ]]; then
    fail "expected every request with the credentials to limit curl to https"
  fi
}

# Counting requests is how a "did not retry" claim is checked without depending
# on the wording of any log line.
assert_call_count() {
  local needle="$1" expected="$2" actual
  actual="$(grep -c -F -- "$needle" "$FAKE_CURL_DIR/calls.log" 2>/dev/null || true)"
  actual="${actual:-0}"
  if [[ "$actual" != "$expected" ]]; then
    fail "expected $expected request(s) to $needle, saw $actual"
  fi
}

start_test() {
  tests_run=$((tests_run + 1))
  echo "- $1"
  setup
}

# ---------------------------------------------------------------------------

start_test "readiness waits through 500 until the app returns 200"
# Readiness and the home-page check share this queue, so the run only survives
# if readiness consumed every 500 before the checks began. Returning early on
# the first 500 leaves the remaining ones for the home-page check, which then
# exhausts its retries and fails the run.
queue_response "$BASE_URL" "0|500" "0|500" "0|500" "0|500" "0|500" "0|200"
run_smoke
assert_exit_zero
assert_output_contains "Anonymous smoke checks passed."
teardown

start_test "readiness waits through a transport failure until the app returns 200"
queue_response "$BASE_URL" "7|000" "7|000" "7|000" "7|000" "7|000" "0|200"
run_smoke
assert_exit_zero
assert_output_contains "Anonymous smoke checks passed."
teardown

start_test "an expected /Error/500 succeeds without retrying"
run_smoke
assert_exit_zero
assert_call_count "$BASE_URL/Error/500" 1
teardown

start_test "an unexpected 500 fails the smoke run after the retry budget"
# The leading 200 lets readiness through; the 500s then belong to the home-page
# check and outlast its four attempts.
queue_response "$BASE_URL" "0|200" "0|500" "0|500" "0|500" "0|500"
run_smoke
assert_exit_nonzero
assert_output_contains "Home page returned unexpected status code: 500"
teardown

start_test "a final transport failure names the endpoint that failed"
queue_response "$BASE_URL" "0|200" "7|000" "7|000" "7|000" "7|000"
run_smoke
assert_exit_nonzero
assert_output_contains "Home page: request failed after 4 attempts"
teardown

start_test "the smoke account password never reaches stdout or stderr"
run_smoke --email "smoke@example.com" --password "$SMOKE_PASSWORD"
assert_exit_zero
assert_output_missing "$SMOKE_PASSWORD"
teardown

start_test "a site closed with Basic auth passes with the credentials and never exposes them"
close_site
use_basic_auth
run_smoke --email "smoke@example.com" --password "$SMOKE_PASSWORD"
assert_exit_zero
assert_output_contains "The site is closed without Basic auth credentials."
assert_output_contains "Authenticated smoke checks passed."
assert_basic_auth_not_exposed
assert_output_missing "$SMOKE_PASSWORD"
teardown

start_test "a site closed with Basic auth fails without the credentials and says why"
close_site
run_smoke --timeout 3
assert_exit_nonzero
assert_output_contains "Timed out waiting for $BASE_URL (last status: 401)"
assert_output_contains "Check that SITE_BASIC_AUTH_USERNAME and SITE_BASIC_AUTH_PASSWORD are set"
teardown

start_test "wrong Basic auth credentials fail without being exposed"
close_site
use_basic_auth
RUN_BASIC_AUTH_PASSWORD="mistyped-should-never-be-logged"
run_smoke --timeout 3
assert_exit_nonzero
assert_output_contains "Timed out waiting for $BASE_URL (last status: 401)"
assert_output_missing "$RUN_BASIC_AUTH_PASSWORD"
assert_basic_auth_not_exposed
teardown

start_test "a site that is open without the credentials fails the smoke run"
use_basic_auth
run_smoke --timeout 3
assert_exit_nonzero
assert_output_contains "The site does not require Basic auth (status without credentials: 200, expected 401)."
assert_basic_auth_not_exposed
teardown

start_test "readiness waits for the previous version without Basic auth to go away"
# Each poll asks with the credentials and then without. The first round is the
# old version, which answers 200 to both; the second is the new one. The final
# 401 belongs to the explicit check that follows readiness.
use_basic_auth
queue_response "$BASE_URL" "0|200" "0|200" "0|200" "0|401" "0|401"
run_smoke
assert_exit_zero
assert_output_contains "Anonymous smoke checks passed."
teardown

start_test "an opened home page after readiness names the missing Basic auth"
use_basic_auth
queue_response "$BASE_URL" "0|200" "0|401" "0|200"
run_smoke
assert_exit_nonzero
assert_output_contains "Home page without Basic auth returned unexpected status code: 200 (expected 401)"
teardown

start_test "half-configured Basic auth credentials are rejected before any request"
RUN_BASIC_AUTH_USERNAME="$BASIC_AUTH_USERNAME"
run_smoke
assert_exit_nonzero
assert_output_contains "Set both SITE_BASIC_AUTH_USERNAME and SITE_BASIC_AUTH_PASSWORD, or neither."
assert_call_count "$BASE_URL" 0
assert_basic_auth_not_exposed
teardown

start_test "Basic auth credentials are never sent to another origin or over HTTP"
use_basic_auth
for image_url in \
  "https://other.invalid/images/1" \
  "https://smoke.invalid.other.invalid/images/1" \
  "https://smoke.invalid@other.invalid/images/1" \
  "https://smoke.invalid:8443/images/1" \
  "https:///other.invalid/images/1" \
  "https:///smoke.invalid/images/1" \
  "https://" \
  "http://smoke.invalid/images/1"; do
  run_smoke --email "smoke@example.com" --password "$SMOKE_PASSWORD" --image-url "$image_url"
  assert_exit_nonzero
  assert_output_contains "--image-url must be a path, or a URL with the same origin as --base-url"
done
# curl accepts more spellings than url_origin can read. Two unreadable URLs must
# not pass for the same origin.
for base_url in \
  "http://smoke.invalid" \
  "https:///smoke.invalid" \
  "https://" \
  "https://user@smoke.invalid" \
  'https://smoke.invalid\other.invalid' \
  "smoke.invalid"; do
  run_smoke --base-url "$base_url"
  assert_exit_nonzero
  assert_output_contains "--base-url must start with https://<host>[:<port>]"
  run_smoke --base-url "$base_url" --email "smoke@example.com" --password "$SMOKE_PASSWORD" --image-url "https:///other.invalid/images/1"
  assert_exit_nonzero
  assert_output_contains "--base-url must start with https://<host>[:<port>]"
done
# Rejected up front, so nothing was requested at all.
assert_call_count "://" 0
assert_basic_auth_not_exposed
teardown

start_test "an image on the same origin is requested with the Basic auth credentials"
for image_url in "/images/1" "$BASE_URL/images/1"; do
  close_site
  use_basic_auth
  run_smoke --email "smoke@example.com" --password "$SMOKE_PASSWORD" --image-url "$image_url"
  assert_exit_zero
  if ! grep -Fxq "$BASE_URL/images/1" "$FAKE_CURL_DIR/auth_calls.log"; then
    fail "expected $image_url to be requested with the credentials"
  fi
  teardown
  setup
done
teardown

start_test "a site without Basic auth can still be checked over HTTP"
run_smoke --base-url "http://smoke.invalid"
assert_exit_zero
assert_output_contains "Anonymous smoke checks passed."
teardown

start_test "the production retry delay stays at 10 seconds"
# Static guard: the tests force the delay to 0, so an accidental edit to the
# default would otherwise go unnoticed here and only show up in CD.
if ! grep -Fq 'SMOKE_RETRY_DELAY_SECONDS:-10' "$SMOKE_SCRIPT"; then
  fail "the default retry delay in local-smoke.sh is no longer 10 seconds"
fi
teardown

start_test "the production readiness poll delay stays at 0.5 seconds"
# Same static guard: the tests force this to 0, so a default that no longer
# paces the readiness polling would only show up in CD.
if ! grep -Fq 'SMOKE_READY_POLL_SECONDS:-0.5' "$SMOKE_SCRIPT"; then
  fail "the default readiness poll delay in local-smoke.sh is no longer 0.5 seconds"
fi
teardown

# ---------------------------------------------------------------------------

if (( tests_failed > 0 )); then
  # Counted per assertion, not per test: one broken test can report several.
  log "$tests_failed assertion failure(s) across $tests_run tests."
  exit 1
fi

log "All $tests_run tests passed."
