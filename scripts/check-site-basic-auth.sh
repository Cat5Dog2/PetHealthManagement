#!/usr/bin/env bash
# Checks that a source tree adds the Basic auth middleware.
#
# Usage: check-site-basic-auth.sh <source-dir>
#
# The rollback workflow runs this copy from main against the ref it is about to
# deploy: versions from before Basic auth would open the site to everyone. This is
# only an early stop, before the build. It does not prove that the middleware runs
# in Production; check-published-basic-auth.sh checks that on the built app.
set -euo pipefail

source_dir="${1:-}"
if [[ -z "$source_dir" ]]; then
  echo "Usage: $(basename "$0") <source-dir>" >&2
  exit 2
fi

program="$source_dir/src/PetHealthManagement.Web/Program.cs"
if [[ ! -f "$program" ]]; then
  echo "Program.cs was not found in the source tree to deploy." >&2
  exit 1
fi

if ! grep -Eq '^[[:space:]]*app\.UseMiddleware<SiteBasicAuthMiddleware>\(\);' "$program"; then
  echo "The version to deploy does not close the site with Basic auth, so deploying it would open the site." >&2
  echo "Add the Basic auth change to a branch made from that version, and deploy the branch instead." >&2
  exit 1
fi

echo "The version to deploy adds the Basic auth middleware."
