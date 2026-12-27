#!/usr/bin/env bash
# Starts a published web app as Production and checks that Basic auth closes it.
#
# Usage: check-published-basic-auth.sh <publish-dir>
#
# The rollback workflow runs this copy from main against the files it is about to
# deploy. check-site-basic-auth.sh only reads the source: it cannot tell whether
# the middleware really runs in Production.
#
# All settings are placeholders. Nothing here reaches the database or Azure: the
# hosts do not exist, and only pages that need neither are requested.
set -euo pipefail

publish_dir="${1:-}"
if [[ -z "$publish_dir" ]]; then
  echo "Usage: $(basename "$0") <publish-dir>" >&2
  exit 2
fi

assembly="PetHealthManagement.Web.dll"
if [[ ! -f "$publish_dir/$assembly" ]]; then
  echo "$assembly was not found in the directory to deploy." >&2
  exit 1
fi

port="${BASIC_AUTH_CHECK_PORT:-5199}"
timeout_seconds="${BASIC_AUTH_CHECK_TIMEOUT_SECONDS:-90}"
poll_delay="${BASIC_AUTH_CHECK_POLL_SECONDS:-0.5}"
base_url="http://127.0.0.1:$port"
username="placeholder-user"
password="placeholder-password"
work_dir="$(mktemp -d)"
app_log="$work_dir/app.log"
app_pid=""

cleanup() {
  if [[ -n "$app_pid" ]]; then
    kill "$app_pid" 2>/dev/null || true
    wait "$app_pid" 2>/dev/null || true
  fi
  rm -rf "$work_dir"
}
trap cleanup EXIT

# Prints the status code, or 000 without a response. As on App Service, TLS ends
# in front of the app, which learns about it from X-Forwarded-Proto.
status_of() {
  local status
  status="$(curl -sS -o /dev/null --max-time 10 -w '%{http_code}' -H 'X-Forwarded-Proto: https' "$@" 2>/dev/null)" || status=000
  printf '%s' "$status"
}

fail() {
  echo "$1" >&2
  echo "--- end of the app log ---" >&2
  tail -n 20 "$app_log" >&2
  exit 1
}

# Another process on the port would be checked instead of the app.
if [[ "$(status_of "$base_url/health")" != "000" ]]; then
  echo "Port $port is already in use. Set BASIC_AUTH_CHECK_PORT to a free port." >&2
  exit 1
fi

# SiteBasicAuth__Enabled is removed, not set: the version has to be closed by default.
# Both environment variables are set because DOTNET_ENVIRONMENT, if the caller has
# it, wins over ASPNETCORE_ENVIRONMENT.
(
  cd "$publish_dir"
  exec env \
    -u SiteBasicAuth__Enabled \
    DOTNET_ENVIRONMENT=Production \
    ASPNETCORE_ENVIRONMENT=Production \
    ASPNETCORE_URLS="$base_url" \
    ASPNETCORE_FORWARDEDHEADERS_ENABLED=true \
    ConnectionStrings__DefaultConnection="Server=database.invalid;Database=placeholder;Connect Timeout=1" \
    Storage__RootPath=/home/basic-auth-check \
    DataProtection__BlobUri=https://storage.invalid/keys/keys.xml \
    DataProtection__KeyVaultKeyIdentifier=https://vault.invalid/keys/placeholder \
    SiteBasicAuth__Username="$username" \
    SiteBasicAuth__Password="$password" \
    dotnet "$assembly"
) >"$app_log" 2>&1 &
app_pid=$!

deadline=$((SECONDS + timeout_seconds))
until [[ "$(status_of "$base_url/health")" == "200" ]]; do
  kill -0 "$app_pid" 2>/dev/null || fail "The published app stopped before it answered /health."
  (( SECONDS < deadline )) || fail "The published app did not answer /health within $timeout_seconds seconds."
  sleep "$poll_delay"
done

for path in / /Identity/Account/Login /Identity/Account/Register /css/site.css /Error/404; do
  status="$(status_of "$base_url$path")"
  if [[ "$status" != "401" ]]; then
    fail "$path returned $status without Basic auth credentials, expected 401. Deploying this version would open the site."
  fi
done

# A static file, because pages need the Data Protection keys.
authorization="Basic $(printf '%s' "$username:$password" | base64)"
status="$(status_of --config - "$base_url/css/site.css" <<<"header = \"Authorization: $authorization\"")"
if [[ "$status" != "200" ]]; then
  fail "/css/site.css returned $status with Basic auth credentials, expected 200."
fi

kill -0 "$app_pid" 2>/dev/null || fail "The published app stopped during the check."
echo "The published app is closed without Basic auth credentials."
