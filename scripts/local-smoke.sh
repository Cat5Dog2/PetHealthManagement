#!/usr/bin/env bash
set -euo pipefail

log() { echo "[$(basename "$0")] $*"; }

find_repo_root() {
  local start_dir="$1"
  local dir="$start_dir"
  for _ in {1..8}; do
    if [[ -d "$dir/.git" ]] \
      || [[ -f "$dir/dotnet-tools.json" ]] \
      || [[ -f "$dir/.config/dotnet-tools.json" ]] \
      || [[ -f "$dir/global.json" ]] \
      || compgen -G "$dir"/*.sln >/dev/null; then
      echo "$dir"
      return 0
    fi
    local parent
    parent="$(cd "$dir/.." && pwd)"
    if [[ "$parent" == "$dir" ]]; then
      break
    fi
    dir="$parent"
  done

  if [[ "$(basename "$start_dir")" == "scripts" || "$(basename "$start_dir")" == "script" ]]; then
    echo "$(cd "$start_dir/.." && pwd)"
  else
    echo "$start_dir"
  fi
}

make_temp_dir() {
  local temp_dir
  temp_dir="$(mktemp -d 2>/dev/null || mktemp -d -t pethealth-local-smoke)"
  echo "$temp_dir"
}

# Every request to the site goes through here, so the Basic auth credentials are
# added in one place. They reach curl on stdin: command-line arguments are
# visible in the process list and easy to print by accident. With credentials,
# curl itself also refuses anything but https.
#
# Clear BASIC_AUTH_CURL_CONFIG in a subshell to send one request without them.
site_curl() {
  if [[ -n "$BASIC_AUTH_CURL_CONFIG" ]]; then
    curl --proto '=https' --config - "$@" <<<"$BASIC_AUTH_CURL_CONFIG"
  else
    curl "$@"
  fi
}

probe_status() {
  site_curl -sS --output /dev/null --max-time 5 -w '%{http_code}' "$1" 2>/dev/null
}

wait_until_available() {
  local uri="$1"
  local startup_log_path="$2"
  local timeout_seconds="${3:-30}"
  # The deadline is wall-clock, so every poll spends real time out of the
  # budget: the sleep plus whatever the request itself costs. Tests drive this
  # loop through several not-ready responses with a stubbed curl, where the
  # sleeps are the avoidable part of that cost - spawning the stub is not - so
  # they set this to 0 the same way they zero the retry delay.
  local poll_delay="${SMOKE_READY_POLL_SECONDS:-0.5}"
  local deadline=$((SECONDS + timeout_seconds))
  local http_code=""
  local anonymous_code=""

  while (( SECONDS < deadline )); do
    if [[ -n "$startup_log_path" ]] && [[ -f "$startup_log_path" ]] \
      && grep -Fq "Now listening on: $uri" "$startup_log_path"; then
      return 0
    fi

    # curl exits 0 for any HTTP response it receives, 5xx included, so the exit
    # code alone cannot tell "ready" from "up but still failing". App Service
    # answers 500 while it finishes starting, which would otherwise let the
    # smoke run proceed against an app that is not serving yet.
    http_code="$(probe_status "$uri")" || http_code=""
    if [[ "$http_code" == "200" ]]; then
      if [[ -z "$BASIC_AUTH_CURL_CONFIG" ]]; then
        return 0
      fi

      # A 200 with credentials does not prove the gate is up: App Service can
      # keep serving the previous version for a while after a deploy, and a
      # version without the gate ignores the credentials. Wait until the same
      # page is refused without them.
      anonymous_code="$(BASIC_AUTH_CURL_CONFIG=""; probe_status "$uri")" || anonymous_code=""
      if [[ "$anonymous_code" == "401" ]]; then
        return 0
      fi
    fi

    sleep "$poll_delay"
  done

  echo "Timed out waiting for $uri (last status: ${http_code:-no response})" >&2
  if [[ "$http_code" == "401" ]]; then
    echo "The site requires Basic auth. Check that SITE_BASIC_AUTH_USERNAME and SITE_BASIC_AUTH_PASSWORD are set and match the app settings." >&2
  elif [[ "$http_code" == "200" ]]; then
    echo "The site does not require Basic auth (status without credentials: ${anonymous_code:-no response}, expected 401)." >&2
  fi
  return 1
}

resolve_request_uri() {
  local base_url="$1"
  local candidate="$2"

  if [[ "$candidate" =~ ^https?:// ]]; then
    printf '%s' "$candidate"
    return 0
  fi

  printf '%s/%s' "${base_url%/}" "${candidate#/}"
}

# Prints scheme://authority. Everything up to the first /, ? or # belongs to the
# authority, so "https://site@other/" and "https://site.other/" both differ from
# "https://site". Prints nothing for a URL it cannot read, such as "https:///host",
# which curl would still accept: treat empty output as a failure.
url_origin() {
  if [[ "$1" =~ ^(https?://[^/?#]+) ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
  fi
}

# Usage: perform_request <label> <expected_status> [curl args...]
#
# <label> names the endpoint in failure output. Never pass "$@" or a raw curl
# argument list here: the login POST carries the smoke account password, and
# anything printed from this function lands in the CD log.
perform_request() {
  local label="$1"
  local expected_status="$2"
  shift 2

  local max_retries=4
  local retry_delay="${SMOKE_RETRY_DELAY_SECONDS:-10}"
  local attempt=1

  while true; do
    : >"$RESPONSE_BODY_PATH"
    : >"$RESPONSE_HEADERS_PATH"

    set +e
    local http_code
    http_code="$(site_curl -sS \
      -o "$RESPONSE_BODY_PATH" \
      -D "$RESPONSE_HEADERS_PATH" \
      -w '%{http_code}' \
      "$@")"
    local curl_exit=$?
    set -e

    # Retry a 5xx only when it is unexpected. Some checks assert a server error
    # on purpose (/Error/500), and retrying those wasted 30s per run while
    # logging failures that were actually the expected result.
    if [[ $curl_exit -eq 0 ]] \
      && { [[ ! "$http_code" =~ ^5 ]] || [[ "$http_code" == "$expected_status" ]]; }; then
      printf '%s' "$http_code"
      return 0
    fi

    if (( attempt >= max_retries )); then
      if [[ $curl_exit -eq 0 ]]; then
        # Hand the status back and let the caller report the mismatch.
        printf '%s' "$http_code"
        return 0
      fi
      # Returning non-zero aborts the caller's assignment under `set -e` before
      # it can print anything, so name the endpoint here or the failure is
      # anonymous, which is exactly what happened in the CD run for #135.
      echo "$label: request failed after $max_retries attempts (curl exit: $curl_exit)." >&2
      return "$curl_exit"
    fi

    echo "$label: request failed (curl exit: $curl_exit, HTTP status: $http_code). Retrying in ${retry_delay}s... ($attempt/$max_retries)" >&2
    sleep "$retry_delay"
    attempt=$((attempt + 1))
  done
}

extract_antiforgery_token() {
  local token
  token="$(
    grep -o 'name="__RequestVerificationToken" type="hidden" value="[^"]*"' "$RESPONSE_BODY_PATH" \
      | head -n 1 \
      | sed 's/.* value="\([^"]*\)"/\1/'
  )"

  if [[ -z "$token" ]]; then
    return 1
  fi

  printf '%s' "$token"
}

BASE_URL="https://localhost:7115"
EMAIL=""
PASSWORD=""
USE_EXISTING_APP=false
IMAGE_URL=""
EXPECT_ADMIN=false
TIMEOUT_SECONDS=30

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-url)
      BASE_URL="${2:-}"
      shift 2
      ;;
    --email)
      EMAIL="${2:-}"
      shift 2
      ;;
    --password)
      PASSWORD="${2:-}"
      shift 2
      ;;
    --use-existing-app)
      USE_EXISTING_APP=true
      shift
      ;;
    --image-url)
      IMAGE_URL="${2:-}"
      shift 2
      ;;
    --expect-admin)
      EXPECT_ADMIN=true
      shift
      ;;
    --timeout)
      TIMEOUT_SECONDS="${2:-}"
      shift 2
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

# Credentials for a site that is closed with Basic auth. They come from the
# environment rather than arguments so that they stay out of the process list.
# Leave both unset for a site without the gate, such as a local run.
SITE_BASIC_AUTH_USERNAME="${SITE_BASIC_AUTH_USERNAME:-}"
SITE_BASIC_AUTH_PASSWORD="${SITE_BASIC_AUTH_PASSWORD:-}"
BASIC_AUTH_CURL_CONFIG=""

if [[ -n "$SITE_BASIC_AUTH_USERNAME" && -n "$SITE_BASIC_AUTH_PASSWORD" ]]; then
  BASIC_AUTH_CURL_CONFIG="header = \"Authorization: Basic $(
    printf '%s:%s' "$SITE_BASIC_AUTH_USERNAME" "$SITE_BASIC_AUTH_PASSWORD" | base64 | tr -d '\r\n'
  )\""
elif [[ -n "$SITE_BASIC_AUTH_USERNAME" || -n "$SITE_BASIC_AUTH_PASSWORD" ]]; then
  echo "Set both SITE_BASIC_AUTH_USERNAME and SITE_BASIC_AUTH_PASSWORD, or neither." >&2
  exit 1
fi

# site_curl adds the credentials to every request, so make sure up front that
# every request goes to the site itself, encrypted. Only the image URL can point
# somewhere else; all the other URLs are built from BASE_URL. The origin of
# BASE_URL has to match an allow-list rather than avoid known bad forms, so it is
# never empty and an image URL that cannot be read never compares equal to it.
if [[ -n "$BASIC_AUTH_CURL_CONFIG" ]]; then
  base_origin="$(url_origin "$BASE_URL")"
  if [[ ! "$base_origin" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?$ ]]; then
    echo "--base-url must start with https://<host>[:<port>] when Basic auth credentials are set." >&2
    exit 1
  fi

  if [[ -n "$IMAGE_URL" ]] \
    && [[ "$(url_origin "$(resolve_request_uri "$BASE_URL" "$IMAGE_URL")")" != "$base_origin" ]]; then
    echo "--image-url must be a path, or a URL with the same origin as --base-url, when Basic auth credentials are set." >&2
    exit 1
  fi
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(find_repo_root "$SCRIPT_DIR")"
TEMP_DIR="$(make_temp_dir)"
STDOUT_PATH="$TEMP_DIR/stdout.log"
STDERR_PATH="$TEMP_DIR/stderr.log"
COOKIE_JAR_PATH="$TEMP_DIR/cookies.txt"
RESPONSE_BODY_PATH="$TEMP_DIR/response-body.html"
RESPONSE_HEADERS_PATH="$TEMP_DIR/response-headers.txt"
COMPLETED=false
APP_PID=""

cleanup() {
  if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
    kill "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
  fi

  if [[ "$COMPLETED" == "true" ]]; then
    rm -rf "$TEMP_DIR"
  else
    log "Smoke run logs were kept for troubleshooting: $STDOUT_PATH"
    log "Smoke run logs were kept for troubleshooting: $STDERR_PATH"
  fi
}

trap cleanup EXIT

cd "$REPO_ROOT"
log "RepoRoot: $REPO_ROOT"

if ! command -v dotnet >/dev/null 2>&1; then
  echo "dotnet SDK is not installed or not on PATH." >&2
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "curl is required for local-smoke.sh." >&2
  exit 1
fi

if [[ "$USE_EXISTING_APP" == "false" ]]; then
  log "Checking HTTPS development certificate before smoke run..."
  bash "$SCRIPT_DIR/dev-certs.sh"

  log "Starting app at $BASE_URL ..."
  dotnet run --project src/PetHealthManagement.Web --launch-profile https --no-build \
    >"$STDOUT_PATH" 2>"$STDERR_PATH" &
  APP_PID="$!"
else
  log "Using existing app at $BASE_URL ..."
fi

wait_until_available "$BASE_URL" "$([[ "$USE_EXISTING_APP" == "true" ]] && printf '' || printf '%s' "$STDOUT_PATH")" "$TIMEOUT_SECONDS"

if [[ -n "$BASIC_AUTH_CURL_CONFIG" ]]; then
  status_code="$(BASIC_AUTH_CURL_CONFIG=""; perform_request "Home page without Basic auth" 401 "$BASE_URL/")"
  if [[ "$status_code" != "401" ]]; then
    echo "Home page without Basic auth returned unexpected status code: $status_code (expected 401)" >&2
    exit 1
  fi

  if ! grep -Eiq '^WWW-Authenticate:[[:space:]]*Basic' "$RESPONSE_HEADERS_PATH"; then
    echo "Home page without Basic auth did not return a Basic auth challenge." >&2
    exit 1
  fi

  log "The site is closed without Basic auth credentials."
fi

status_code="$(perform_request "Home page" 200 "$BASE_URL/")"
if [[ "$status_code" != "200" ]]; then
  echo "Home page returned unexpected status code: $status_code" >&2
  exit 1
fi

status_code="$(perform_request "Login page" 200 "$BASE_URL/Identity/Account/Login")"
if [[ "$status_code" != "200" ]]; then
  echo "Login page returned unexpected status code: $status_code" >&2
  exit 1
fi

status_code="$(perform_request "Anonymous /MyPage" 302 --max-redirs 0 "$BASE_URL/MyPage")"
if [[ "$status_code" != "302" ]]; then
  echo "Anonymous /MyPage request returned unexpected status code: $status_code" >&2
  exit 1
fi

for expected_status in 400 403 404 500; do
  status_code="$(perform_request "/Error/$expected_status" "$expected_status" "$BASE_URL/Error/$expected_status")"
  if [[ "$status_code" != "$expected_status" ]]; then
    echo "/Error/$expected_status returned unexpected status code: $status_code" >&2
    exit 1
  fi
done

log "Anonymous smoke checks passed."

if [[ -z "$EMAIL" || -z "$PASSWORD" ]]; then
  COMPLETED=true
  log "Skipping authenticated smoke step because --email/--password were not provided."
  exit 0
fi

status_code="$(perform_request "Login page (authenticated)" 200 -c "$COOKIE_JAR_PATH" -b "$COOKIE_JAR_PATH" "$BASE_URL/Identity/Account/Login")"
if [[ "$status_code" != "200" ]]; then
  echo "Login page for authenticated smoke returned unexpected status code: $status_code" >&2
  exit 1
fi

ANTIFORGERY_TOKEN="$(extract_antiforgery_token)" || {
  echo "Failed to find antiforgery token on the login page." >&2
  exit 1
}

status_code="$(
  perform_request "Login POST" 302 \
    -X POST \
    -c "$COOKIE_JAR_PATH" \
    -b "$COOKIE_JAR_PATH" \
    --max-redirs 0 \
    --data-urlencode "__RequestVerificationToken=$ANTIFORGERY_TOKEN" \
    --data-urlencode "Email=$EMAIL" \
    --data-urlencode "Password=$PASSWORD" \
    --data-urlencode "RememberMe=false" \
    "$BASE_URL/Identity/Account/Login"
)"
if [[ "$status_code" != "302" ]]; then
  echo "Login POST returned unexpected status code: $status_code" >&2
  exit 1
fi

status_code="$(perform_request "Authenticated /MyPage" 200 -c "$COOKIE_JAR_PATH" -b "$COOKIE_JAR_PATH" "$BASE_URL/MyPage")"
if [[ "$status_code" != "200" ]]; then
  echo "Authenticated /MyPage returned unexpected status code: $status_code" >&2
  exit 1
fi

status_code="$(perform_request "Authenticated /Pets" 200 -c "$COOKIE_JAR_PATH" -b "$COOKIE_JAR_PATH" "$BASE_URL/Pets")"
if [[ "$status_code" != "200" ]]; then
  echo "Authenticated /Pets returned unexpected status code: $status_code" >&2
  exit 1
fi

if [[ -n "$IMAGE_URL" ]]; then
  RESOLVED_IMAGE_URL="$(resolve_request_uri "$BASE_URL" "$IMAGE_URL")"
  status_code="$(perform_request "Authenticated image request" 200 -c "$COOKIE_JAR_PATH" -b "$COOKIE_JAR_PATH" "$RESOLVED_IMAGE_URL")"
  if [[ "$status_code" != "200" ]]; then
    echo "Authenticated image request returned unexpected status code: $status_code" >&2
    exit 1
  fi

  # -E rather than -F: grep 3.0 in Git for Windows aborts on -F together with -i.
  if ! grep -Eiq '^X-Content-Type-Options:[[:space:]]*nosniff' "$RESPONSE_HEADERS_PATH"; then
    echo "Authenticated image response did not include X-Content-Type-Options: nosniff." >&2
    exit 1
  fi
fi

if [[ "$EXPECT_ADMIN" == "true" ]]; then
  status_code="$(perform_request "Authenticated /Admin/Users" 200 -c "$COOKIE_JAR_PATH" -b "$COOKIE_JAR_PATH" "$BASE_URL/Admin/Users")"
  if [[ "$status_code" != "200" ]]; then
    echo "Authenticated /Admin/Users returned unexpected status code: $status_code" >&2
    exit 1
  fi
fi

log "Authenticated smoke checks passed."
COMPLETED=true
