#!/usr/bin/env bash
# Regression tests for scripts/check-site-basic-auth.sh and
# scripts/check-published-basic-auth.sh, and for how the rollback workflow uses
# them. A rollback must neither deploy a version without Basic auth
# nor judge the result with the smoke script of the version it rolls back to:
# before Basic auth, that script took an open site for a healthy one.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CHECK_SCRIPT="$REPO_ROOT/scripts/check-site-basic-auth.sh"
PUBLISHED_CHECK_SCRIPT="$REPO_ROOT/scripts/check-published-basic-auth.sh"
ROLLBACK_WORKFLOW="$REPO_ROOT/.github/workflows/rollback-production.yml"

tests_run=0
tests_failed=0
SOURCE_DIR="$(mktemp -d)"
trap 'rm -rf "$SOURCE_DIR"' EXIT
mkdir -p "$SOURCE_DIR/src/PetHealthManagement.Web"

log() { echo "[check-site-basic-auth.tests] $*"; }

start_test() {
  tests_run=$((tests_run + 1))
  echo "- $1"
}

fail() {
  echo "  FAIL: $*" >&2
  tests_failed=$((tests_failed + 1))
}

write_program() {
  printf '%s\n' "$@" >"$SOURCE_DIR/src/PetHealthManagement.Web/Program.cs"
}

# Prints the line number of the first match, or nothing.
workflow_line() {
  grep -n -F -m 1 -- "$1" "$ROLLBACK_WORKFLOW" | cut -d: -f1
}

# If Program.cs starts adding the middleware in another way, this fails here
# rather than in the middle of an urgent rollback.
start_test "the current source tree is accepted"
bash "$CHECK_SCRIPT" "$REPO_ROOT" >/dev/null 2>&1 || fail "expected the current source tree to pass"

start_test "a version from before Basic auth is rejected"
write_program 'app.UseHttpsRedirection();' 'app.UseRouting();'
bash "$CHECK_SCRIPT" "$SOURCE_DIR" >/dev/null 2>&1 && fail "expected a version without Basic auth to be rejected"

start_test "a version with Basic auth commented out is rejected"
write_program 'app.UseHttpsRedirection();' '// app.UseMiddleware<SiteBasicAuthMiddleware>();'
bash "$CHECK_SCRIPT" "$SOURCE_DIR" >/dev/null 2>&1 && fail "expected commented-out Basic auth to be rejected"

start_test "a source tree without Program.cs is rejected"
rm -f "$SOURCE_DIR/src/PetHealthManagement.Web/Program.cs"
bash "$CHECK_SCRIPT" "$SOURCE_DIR" >/dev/null 2>&1 && fail "expected a source tree without Program.cs to be rejected"

start_test "the rollback checks the target with the script from main before it builds and deploys"
check_line="$(workflow_line 'bash ./.main/scripts/check-site-basic-auth.sh')"
build_line="$(workflow_line 'bash ./scripts/build.sh')"
publish_line="$(workflow_line 'run: dotnet publish')"
published_check_line="$(workflow_line 'bash ./.main/scripts/check-published-basic-auth.sh')"
deploy_line="$(workflow_line 'uses: azure/webapps-deploy')"
if [[ -z "$check_line" || -z "$build_line" || -z "$deploy_line" ]] \
  || (( check_line > build_line || check_line > deploy_line )); then
  fail "expected the check (line ${check_line:-none}) before build (${build_line:-none}) and deploy (${deploy_line:-none})"
fi

start_test "the rollback checks the published app before it deploys"
if [[ -z "$publish_line" || -z "$published_check_line" || -z "$deploy_line" ]] \
  || (( published_check_line < publish_line || published_check_line > deploy_line )); then
  fail "expected the published app check (line ${published_check_line:-none}) between publish (${publish_line:-none}) and deploy (${deploy_line:-none})"
fi

start_test "the rollback runs the smoke script from main, not from the target"
[[ -n "$(workflow_line 'bash ./.main/scripts/local-smoke.sh')" ]] || fail "expected the smoke script from main"
[[ -z "$(workflow_line 'bash ./scripts/local-smoke.sh')" ]] || fail "expected no smoke script from the target"

# From here on, the published app is a sleeping process and curl is a stub, so these
# cover how the script reads the answers, not the app itself.
PUBLISH_DIR="$SOURCE_DIR/publish"
export FAKE_CURL_DIR="$SOURCE_DIR/fake"
mkdir -p "$PUBLISH_DIR" "$FAKE_CURL_DIR/bin"
: >"$PUBLISH_DIR/PetHealthManagement.Web.dll"
cp "$SCRIPT_DIR/fake-curl.sh" "$FAKE_CURL_DIR/bin/curl"
chmod +x "$FAKE_CURL_DIR/bin/curl"

# Usage: write_fake_app <shell command>
write_fake_app() {
  printf '#!/usr/bin/env bash\n%s\n' "$1" >"$FAKE_CURL_DIR/bin/dotnet"
  chmod +x "$FAKE_CURL_DIR/bin/dotnet"
}

# Usage: queue_status <path> <curl exit|status>...
queue_status() {
  local key
  key="$(printf '%s' "127.0.0.1:5199$1" | sed 's:/$::' | tr -c 'A-Za-z0-9' '_')"
  shift
  printf '%s\n' "$@" >"$FAKE_CURL_DIR/q_$key"
}

run_published_check() {
  PATH="$FAKE_CURL_DIR/bin:$PATH" BASIC_AUTH_CHECK_PORT=5199 BASIC_AUTH_CHECK_POLL_SECONDS=0 \
    bash "$PUBLISHED_CHECK_SCRIPT" "$PUBLISH_DIR" >"$SOURCE_DIR/output.txt" 2>&1
}

assert_published_output() {
  grep -Fq -e "$1" "$SOURCE_DIR/output.txt" || fail "expected output to contain: $1. output: $(cat "$SOURCE_DIR/output.txt")"
}

printf '%s' "$(printf '%s' 'placeholder-user:placeholder-password' | base64)" >"$FAKE_CURL_DIR/basic_auth"
write_fake_app 'exec sleep 60'

start_test "a published app that is closed without the credentials is accepted"
# No answer before the app starts, a 503 while it starts, then ready.
queue_status /health "7|000" "0|503" "0|200"
run_published_check || fail "expected a closed app to pass. output: $(cat "$SOURCE_DIR/output.txt")"
assert_published_output "The published app is closed without Basic auth credentials."

start_test "the published app runs as Production with its own default, whatever the caller has set"
write_fake_app "printf '%s|%s|%s' \"\$DOTNET_ENVIRONMENT\" \"\$ASPNETCORE_ENVIRONMENT\" \"\${SiteBasicAuth__Enabled-unset}\" >\"\$FAKE_CURL_DIR/app_env\"; exec sleep 60"
: >"$FAKE_CURL_DIR/health_waits_for_app"
DOTNET_ENVIRONMENT=Staging ASPNETCORE_ENVIRONMENT=Development SiteBasicAuth__Enabled=true run_published_check \
  || fail "expected a closed app to pass. output: $(cat "$SOURCE_DIR/output.txt")"
app_env="$(cat "$FAKE_CURL_DIR/app_env" 2>/dev/null)"
[[ "$app_env" == "Production|Production|unset" ]] || fail "expected Production|Production|unset, got: ${app_env:-nothing}"
rm -f "$FAKE_CURL_DIR/health_waits_for_app"
write_fake_app 'exec sleep 60'

start_test "a published app that is open without the credentials is rejected"
mv "$FAKE_CURL_DIR/basic_auth" "$FAKE_CURL_DIR/basic_auth.off"
queue_status /health "7|000" "0|200"
run_published_check && fail "expected an open app to be rejected"
assert_published_output "/ returned 200 without Basic auth credentials, expected 401."

start_test "a published app that leaves only some pages open is rejected"
for path in / /Identity/Account/Login /Identity/Account/Register; do queue_status "$path" "0|401"; done
queue_status /health "7|000" "0|200"
run_published_check && fail "expected a partly open app to be rejected"
assert_published_output "/css/site.css returned 200 without Basic auth credentials, expected 401."
mv "$FAKE_CURL_DIR/basic_auth.off" "$FAKE_CURL_DIR/basic_auth"

start_test "a published app that does not start is rejected"
write_fake_app 'echo "startup failed"; exit 1'
queue_status /health "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000" "7|000"
run_published_check && fail "expected an app that does not start to be rejected"
assert_published_output "The published app stopped before it answered /health."
assert_published_output "startup failed"

start_test "a port that is already in use is rejected"
write_fake_app 'exec sleep 60'
queue_status /health "0|200"
run_published_check && fail "expected a used port to be rejected"
assert_published_output "Port 5199 is already in use."

start_test "a directory without the published app is rejected"
rm -f "$PUBLISH_DIR/PetHealthManagement.Web.dll"
run_published_check && fail "expected a directory without the app to be rejected"
assert_published_output "PetHealthManagement.Web.dll was not found"

if (( tests_failed > 0 )); then
  log "$tests_failed assertion failure(s) across $tests_run tests."
  exit 1
fi

log "All $tests_run tests passed."
