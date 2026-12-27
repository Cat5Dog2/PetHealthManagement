#!/usr/bin/env bash
# Stand-in for curl, used by local-smoke.tests.sh and check-site-basic-auth.tests.sh.
#
# Responses are scripted per URL through queue files in $FAKE_CURL_DIR:
#   q_<sanitized-url>   one "<curl_exit>|<http_status>" per line, consumed in order
# An empty or missing queue falls back to a successful 200, so a test only has
# to describe the endpoints it actually cares about.
#
# If $FAKE_CURL_DIR/basic_auth exists, the fake site is closed with Basic auth: a
# request whose config on stdin does not contain that exact header value gets a
# 401 and leaves the queue alone. /health stays open, as in the app.
#
# If $FAKE_CURL_DIR/health_waits_for_app exists, /health refuses connections until
# the fake app has written $FAKE_CURL_DIR/app_env.
#
# Invocations are recorded in $FAKE_CURL_DIR/calls.log as bare URLs. The
# argument list is deliberately never logged: the login POST carries the smoke
# account password. Basic auth credentials must not be in the arguments at all,
# so seeing any there is recorded in $FAKE_CURL_DIR/credentials_in_args.log. URLs
# requested with the credentials are also listed in $FAKE_CURL_DIR/auth_calls.log,
# and in $FAKE_CURL_DIR/auth_without_https_only.log if curl was not limited to https.
set -uo pipefail

out=""
dump=""
url=""
config=""
proto=""

args=("$@")
i=0
while (( i < ${#args[@]} )); do
  case "${args[$i]}" in
    -o|--output)
      i=$((i + 1))
      out="${args[$i]:-}"
      ;;
    -D|--dump-header)
      i=$((i + 1))
      dump="${args[$i]:-}"
      ;;
    -K|--config)
      i=$((i + 1))
      [[ "${args[$i]:-}" == "-" ]] && config="$(cat)"
      ;;
    --proto)
      i=$((i + 1))
      proto="${args[$i]:-}"
      ;;
    -u|--user|-u*|--user=*|*Authorization:*)
      printf '%s\n' "found" >>"$FAKE_CURL_DIR/credentials_in_args.log"
      ;;
    # Flags that take a value we do not care about; skip the value so it is
    # never mistaken for the URL.
    -w|--write-out|-c|--cookie-jar|-b|--cookie|-X|--request|--max-time|--max-redirs|--data-urlencode|--data)
      i=$((i + 1))
      ;;
    http://*|https://*)
      url="${args[$i]}"
      ;;
  esac
  i=$((i + 1))
done

printf '%s\n' "$url" >>"$FAKE_CURL_DIR/calls.log"
if [[ "$config" == *Authorization:* ]]; then
  printf '%s\n' "$url" >>"$FAKE_CURL_DIR/auth_calls.log"
  if [[ "$proto" != "=https" ]]; then
    printf '%s\n' "$url" >>"$FAKE_CURL_DIR/auth_without_https_only.log"
  fi
fi

# A trailing slash is dropped so readiness ("$BASE_URL") and the home-page check
# ("$BASE_URL/") draw from one queue. They hit the same endpoint, so a test that
# gave them separate queues could not tell whether readiness actually waited.
key="$(printf '%s' "${url#*://}" | sed 's:/$::' | tr -c 'A-Za-z0-9' '_')"
queue="$FAKE_CURL_DIR/q_$key"

curl_exit=0
status=200
if [[ "$url" == */health && -e "$FAKE_CURL_DIR/health_waits_for_app" && ! -s "$FAKE_CURL_DIR/app_env" ]]; then
  curl_exit=7
  status=000
elif [[ -f "$FAKE_CURL_DIR/basic_auth" && "$url" != */health ]] \
  && [[ "$config" != *"\"Authorization: Basic $(cat "$FAKE_CURL_DIR/basic_auth")\""* ]]; then
  status=401
elif [[ -s "$queue" ]]; then
  first_line="$(head -n 1 "$queue")"
  IFS='|' read -r curl_exit status <<<"$first_line"
  tail -n +2 "$queue" >"$queue.tmp" && mv "$queue.tmp" "$queue"
fi

if [[ -n "$out" ]]; then
  # The login page has to carry a token or extract_antiforgery_token aborts.
  if [[ "$url" == *Login* ]]; then
    printf '%s' '<input name="__RequestVerificationToken" type="hidden" value="fake-token" />' >"$out"
  else
    printf '%s' '<html></html>' >"$out"
  fi
fi

if [[ -n "$dump" ]]; then
  challenge=""
  [[ "$status" == "401" ]] && challenge=$'WWW-Authenticate: Basic realm="fake"\r\n'
  printf 'HTTP/1.1 %s\r\n%sX-Content-Type-Options: nosniff\r\n\r\n' "$status" "$challenge" >"$dump"
fi

if (( curl_exit != 0 )); then
  echo "curl: ($curl_exit) fake transport failure" >&2
  exit "$curl_exit"
fi

printf '%s' "$status"
