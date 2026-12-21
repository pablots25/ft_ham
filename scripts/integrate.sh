#!/usr/bin/env bash
# Integration build: the one place that installs FT Ham on the iPhone.
#
# Every session merges its finished branch into the local `integration`
# branch (app + premium, same name) and this script builds that branch and
# installs it, so the phone always carries every pending feature together
# instead of whichever session installed last.
#
#   scripts/integrate.sh <branch>     merge <branch> (app, and premium if the
#                                     premium repo has it), build, install
#   scripts/integrate.sh develop      bring integration up to date with develop
#   scripts/integrate.sh              rebuild and install what is there
#   scripts/integrate.sh --list       branches integrated and whether they are
#                                     already in develop
#
# Options: --no-install (build only), --no-build (merge only).
# Env:     INTEGRATION_DEVICE (default: the iPhone 15).
#
# Rules: integration is local only and is never merged into anything.
# Features still reach develop from their own branches. Only merges land on
# integration (the commit-msg hook enforces it): fix things on the feature
# branch and run this again.
#
# Merges are idempotent: running the same command again skips what is already
# merged. On a conflict that rerere cannot resolve, the merge is left open in
# the integration worktree. Resolve it there, `git commit --no-edit`, and run
# the same command again to continue.
set -euo pipefail

DEVICE="${INTEGRATION_DEVICE:-00008120-001055481EE9A01E}"
SCHEME="ft8_ham"
CONFIGURATION="Debug"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/.." && pwd)"
github_dir="$(cd "${repo_root}/.." && pwd)"
APP="${github_dir}/ft_ham-integration"
PREMIUM="${github_dir}/ft_ham_premium-integration"
DERIVED="${HOME}/Library/Developer/Xcode/DerivedData/ft_ham-integration"

app_common="$(git -C "${APP}" rev-parse --path-format=absolute --git-common-dir)"
LOCK="${app_common}/integration.lock"
LIST="${app_common}/integration-branches"
LOG_DIR="${app_common}/integration-logs"

say()  { printf '▸ %s\n' "$*"; }
fail() { printf '✖ %s\n' "$1" >&2; exit "${2:-1}"; }

# ---------------------------------------------------------------- arguments
branch=""; do_build=1; do_install=1; list_only=0
for arg in "$@"; do
  case "$arg" in
    --no-install) do_install=0 ;;
    --no-build)   do_build=0; do_install=0 ;;
    --list)       list_only=1 ;;
    -h|--help)    sed -n '2,29p' "$0"; exit 0 ;;
    -*)           fail "Unknown option: $arg" ;;
    *)            [[ -z "$branch" ]] || fail "One branch at a time."; branch="$arg" ;;
  esac
done

if (( list_only )); then
  [[ -f "$LIST" ]] || { echo "Nothing integrated yet."; exit 0; }
  while read -r b; do
    [[ -z "$b" ]] && continue
    if ! git -C "$APP" rev-parse --verify --quiet "refs/heads/$b" >/dev/null; then
      echo "  $b  (branch gone)"
    elif git -C "$APP" merge-base --is-ancestor "refs/heads/$b" refs/heads/develop; then
      echo "  $b  (in develop)"
    elif git -C "$APP" merge-base --is-ancestor "refs/heads/$b" refs/heads/integration; then
      echo "  $b  (pending approval)"
    else
      echo "  $b  (has commits not integrated yet)"
    fi
  done < "$LIST"
  exit 0
fi

if [[ -n "$branch" ]]; then
  case "$branch" in
    feature/*|fix/*|develop) ;;
    main|integration|release/*|hotfix/*|try/*)
      fail "'$branch' is not integrated: only feature/*, fix/* and develop." ;;
    *) fail "'$branch' is not feature/*, fix/* or develop. Rename it or ask the user." ;;
  esac
  git -C "$APP" rev-parse --verify --quiet "refs/heads/$branch" >/dev/null \
    || fail "No local branch '$branch' in ft_ham."
fi

# ---------------------------------------------------------------- lock
# One session at a time merges and builds. A dead holder's lock is taken over.
acquire_lock() {
  local waited=0
  while ! mkdir "$LOCK" 2>/dev/null; do
    local holder; holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
    if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then
      say "Taking over a stale lock from process $holder."
      rm -rf "$LOCK"; continue
    fi
    (( waited == 0 )) && say "Another session is integrating (pid ${holder:-?}). Waiting..."
    (( waited >= 1800 )) && fail "Still locked after 30 min: $LOCK"
    sleep 10; waited=$((waited + 10))
  done
  echo $$ > "$LOCK/pid"
  trap 'rm -rf "$LOCK"' EXIT
}
acquire_lock

# ---------------------------------------------------------------- checks
check_worktree() {
  local dir="$1" name="$2"
  [[ -d "$dir" ]] || fail "Missing worktree $dir."
  [[ "$(git -C "$dir" branch --show-current)" == "integration" ]] \
    || fail "$dir is not on the integration branch."
  if git -C "$dir" rev-parse --verify --quiet MERGE_HEAD >/dev/null; then
    fail "A merge is open in $dir ($name). Resolve it, 'git commit --no-edit', then run this again." 2
  fi
  if [[ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]]; then
    git -C "$dir" status --short --untracked-files=no >&2
    fail "$dir ($name) has uncommitted changes. Integration takes merges only."
  fi
}
check_worktree "$APP" "app"
check_worktree "$PREMIUM" "premium"

# Uncommitted work in the branch's own worktree is not part of the merge.
warn_uncommitted() {
  local repo="$1" b="$2" path=""
  path="$(git -C "$repo" worktree list --porcelain \
    | awk -v ref="refs/heads/$b" '/^worktree /{p=substr($0,10)} $0=="branch " ref {print p}')"
  if [[ -n "$path" && -n "$(git -C "$path" status --porcelain --untracked-files=normal)" ]]; then
    say "Warning: $path has uncommitted changes. Only committed work is integrated."
  fi
}

# ---------------------------------------------------------------- merge
merge_into() {
  local dir="$1" name="$2" b="$3"
  if git -C "$dir" merge-base --is-ancestor "refs/heads/$b" HEAD; then
    say "$name: $b already integrated."
    return 0
  fi
  warn_uncommitted "$dir" "$b"
  say "$name: merging $b..."
  if git -C "$dir" merge --no-ff --no-edit -m "Merge branch '$b' into integration" "refs/heads/$b"; then
    return 0
  fi
  # rerere may have replayed an earlier resolution for every file.
  if [[ -z "$(git -C "$dir" diff --name-only --diff-filter=U)" ]] \
     && ! git -C "$dir" diff --cached | grep -qE '^\+(<<<<<<<|>>>>>>>) '; then
    git -C "$dir" commit --no-edit >/dev/null
    say "$name: conflicts resolved from rerere."
    return 0
  fi
  echo >&2
  git -C "$dir" diff --name-only --diff-filter=U | sed 's/^/  conflict: /' >&2
  fail "$name: merge of $b stopped on conflicts in $dir.
  Resolve them there (keep both sides unless one is clearly obsolete),
  'git -C $dir commit --no-edit', then run this command again." 2
}

record_branch() {
  local b="$1"
  [[ "$b" == "develop" ]] && return 0
  touch "$LIST"
  grep -qxF "$b" "$LIST" || echo "$b" >> "$LIST"
}

if [[ -n "$branch" ]]; then
  merge_into "$APP" "app" "$branch"
  if git -C "$PREMIUM" rev-parse --verify --quiet "refs/heads/$branch" >/dev/null; then
    merge_into "$PREMIUM" "premium" "$branch"
  else
    say "premium: no '$branch' branch, nothing to merge."
  fi
  record_branch "$branch"
fi

say "integration: app $(git -C "$APP" rev-parse --short HEAD), premium $(git -C "$PREMIUM" rev-parse --short HEAD)"
(( do_build )) || exit 0

# ---------------------------------------------------------------- build
mkdir -p "$LOG_DIR" "$DERIVED"

# The local project links rust/wspr_ffi/build/WsprFFI.xcframework (ignored,
# 123 MB). Share the main checkout's copy, as the other worktrees do.
if [[ ! -e "$APP/rust" && -d "$repo_root/rust" ]]; then
  ln -s "$repo_root/rust" "$APP/rust"
fi
log="$LOG_DIR/build-$(date +%Y%m%d-%H%M%S).log"
ls -1t "$LOG_DIR"/build-*.log 2>/dev/null | tail -n +6 | xargs rm -f 2>/dev/null || true

# The team's development profile has no Push capability, so sign with a copy
# of the entitlements without aps-environment. The tracked file is untouched.
entitlements="$DERIVED/ft8_ham.integration.entitlements"
cp "$APP/ft8_ham/ft8_ham.entitlements" "$entitlements"
/usr/libexec/PlistBuddy -c "Delete :aps-environment" "$entitlements" >/dev/null 2>&1 || true

say "Building $CONFIGURATION for device (log: $log)..."
if ! xcodebuild build \
      -project "$APP/ft8_ham.xcodeproj" \
      -scheme "$SCHEME" \
      -configuration "$CONFIGURATION" \
      -destination "generic/platform=iOS" \
      -derivedDataPath "$DERIVED" \
      CODE_SIGN_ENTITLEMENTS="$entitlements" \
      > "$log" 2>&1; then
  grep -E "error:|BUILD FAILED" "$log" | head -30 >&2 || tail -30 "$log" >&2
  fail "Build failed. The merges stay on integration. Fix it on the feature branch
  and run this again with that branch. Full log: $log"
fi

app_path="$DERIVED/Build/Products/${CONFIGURATION}-iphoneos/${SCHEME}.app"
[[ -d "$app_path" ]] || app_path="$(ls -d "$DERIVED/Build/Products/${CONFIGURATION}-iphoneos/"*.app | head -1)"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app_path/Info.plist")"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_path/Info.plist"))"
say "Built $bundle_id $version"
(( do_install )) || exit 0

# ---------------------------------------------------------------- install
if ! xcrun devicectl list devices 2>/dev/null | grep "$DEVICE" | grep -qiE "available|connected"; then
  say "iPhone $DEVICE is not available. Built but not installed."
  say "Run 'scripts/integrate.sh' again when it is connected."
  exit 3
fi
say "Installing on $DEVICE..."
xcrun devicectl device install app --device "$DEVICE" "$app_path" >> "$log" 2>&1 \
  || { tail -20 "$log" >&2; fail "Install failed. Log: $log"; }
xcrun devicectl device process launch --device "$DEVICE" "$bundle_id" >> "$log" 2>&1 \
  || say "Installed, but the launch failed (phone locked?)."
say "Installed integration (app $(git -C "$APP" rev-parse --short HEAD), premium $(git -C "$PREMIUM" rev-parse --short HEAD)) on the iPhone."
