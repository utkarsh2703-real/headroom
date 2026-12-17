#!/bin/bash
# Builds, signs, zips, and publishes the next patch release from a clean, CI-green main.
# Usage: Scripts/release.sh [--dry-run]
set -euo pipefail
cd "$(dirname "$0")/.."

dry_run=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    *)
      echo "Usage: Scripts/release.sh [--dry-run]" >&2
      exit 2
      ;;
  esac
done

die() {
  echo "Release refused: $*" >&2
  exit 1
}

# 1. Must be on branch main.
branch="$(git symbolic-ref --short HEAD 2>/dev/null || true)"
[ "$branch" = "main" ] || die "must be on branch 'main' (currently '${branch:-detached HEAD}')."

# 2. Working tree must be completely clean (tracked and untracked).
[ -z "$(git status --porcelain)" ] || die "working tree is not clean."

# 3. HEAD must match origin/main.
git fetch --quiet origin main --tags || die "could not fetch origin/main."
head_sha="$(git rev-parse HEAD)"
origin_sha="$(git rev-parse origin/main 2>/dev/null || true)"
[ -n "$origin_sha" ] || die "origin/main not found."
[ "$head_sha" = "$origin_sha" ] || die "HEAD ($head_sha) does not match origin/main ($origin_sha)."

# 4. CI must have passed for HEAD on main.
command -v gh >/dev/null 2>&1 || die "gh CLI is not installed."
ci_json="$(gh run list \
  --workflow ci.yml \
  --branch main \
  --commit "$head_sha" \
  --status completed \
  --limit 20 \
  --json conclusion,headSha,databaseId 2>/dev/null)" || die "failed to query CI runs via gh run list."

ci_passed="$(python3 -c '
import json, sys
runs = json.loads(sys.stdin.read() or "[]")
sha = sys.argv[1]
ok = any(r.get("headSha") == sha and r.get("conclusion") == "success" for r in runs)
print("yes" if ok else "no")
' "$head_sha" <<<"$ci_json")"
[ "$ci_passed" = "yes" ] || die "no passing ci.yml run found on main for commit $head_sha."

# 5. Compute the next patch version from vX.Y.Z tags.
latest_tag="$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' \
  | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sed 's/^v//' \
  | sort -t. -k1,1n -k2,2n -k3,3n \
  | tail -n 1 || true)"

if [ -z "$latest_tag" ]; then
  next_version="0.1.0"
else
  IFS=. read -r major minor patch <<<"$latest_tag"
  next_version="${major}.${minor}.$((patch + 1))"
fi

next_tag="v${next_version}"
if git rev-parse -q --verify "refs/tags/${next_tag}" >/dev/null 2>&1; then
  die "tag ${next_tag} already exists."
fi

# 6. Verify update signing key is reachable (never print it).
if [ -z "${HEADROOM_UPDATE_KEY:-}" ]; then
  security find-generic-password -s "Headroom update key" -w >/dev/null 2>&1 \
    || die "update signing key 'Headroom update key' not found in login Keychain."
fi

zip="dist/Headroom-${next_version}.zip"
sig="${zip}.sig"

if [ "$dry_run" -eq 1 ]; then
  echo "Dry run OK:"
  echo "  commit:  ${head_sha}"
  echo "  version: ${next_version} (tag ${next_tag})"
  echo "  assets:  ${zip}, ${sig}"
  echo "  action:  would build, sign, zip, sign zip, and run gh release create ${next_tag}"
  exit 0
fi

Scripts/make-app.sh "$next_version"
Scripts/make-update.sh "$next_version"

[ -f "$zip" ] && [ -f "$sig" ] || die "expected release assets missing (${zip}, ${sig})."

gh release create "$next_tag" "$zip" "$sig" \
  --target "$head_sha" \
  --title "$next_tag" \
  --generate-notes

echo "Published release ${next_tag} for ${head_sha}"
