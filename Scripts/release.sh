#!/bin/zsh
# Publishes a new version of Wingsuit on GitHub, where every Wingsuit that updates itself finds it.
#
#   ./Scripts/release.sh 1.2.0               notes made from the commits since the last release
#   ./Scripts/release.sh 1.2.0 notes.md      notes from a file
#
# Run it in your clone of the GitHub repository, on main, with nothing uncommitted. It sets the version in
# Info.plist (and counts the build number up), builds Wingsuit signed with “Wingsuit Local Signing”, checks
# the signature, zips the app as build/Wingsuit-<version>.zip, commits “Wingsuit <version>”, tags it
# v<version>, pushes main and the tag, and makes a GitHub release with the zip. It never force-pushes.
#
# Wingsuit only installs updates signed with the same identity as itself, so releases must be built on
# the Mac that has “Wingsuit Local Signing” (Scripts/make-signing-identity.sh). It needs the GitHub CLI,
# signed in: gh auth login.
set -euo pipefail

plist="Resources/Info.plist"
identity_name="Wingsuit Local Signing"
remote="origin"

step() { print -r -- "→ $1"; }
fail() { print -r -- "✗ $1" >&2; exit 1; }

# A version such as 1.2.0: one to four whole numbers between dots, written without leading zeros.
is_version() { [[ "$1" =~ '^(0|[1-9][0-9]{0,8})(\.(0|[1-9][0-9]{0,8})){0,3}$' ]]; }

# Whether version $1 is newer than version $2, number by number; 1.2 and 1.2.0 are the same.
is_newer() {
  local -a new old
  new=("${(@s:.:)1}")
  old=("${(@s:.:)2}")
  local i a b count=$(( ${#new} > ${#old} ? ${#new} : ${#old} ))
  for (( i = 1; i <= count; i++ )); do
    a=$(( 10#${new[i]:-0} ))
    b=$(( 10#${old[i]:-0} ))
    (( a > b )) && return 0
    (( a < b )) && return 1
  done
  return 1
}

plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null; }

# MARK: What it needs

(( $# >= 1 && $# <= 2 )) || fail "Usage: ./Scripts/release.sh <version> [notes-file], for example ./Scripts/release.sh 1.2.0"
version="${1#v}"
notes_file="${2:-}"
is_version "$version" || fail "“$1” isn’t a version. Use one such as 1.2.0."
# A notes file is found from where the script was run, before it moves to the top of the repository.
if [[ -n "$notes_file" ]]; then
  [[ -f "$notes_file" && -s "$notes_file" ]] || fail "The notes file “$notes_file” is missing or empty."
  notes_file="${notes_file:A}"
fi
cd "$(dirname "$0")/.."

step "Checking that everything is ready…"
command -v gh >/dev/null || fail "The GitHub CLI (gh) isn’t installed. Install it, then sign in with: gh auth login"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || fail "Run this in your clone of Wingsuit’s GitHub repository."
git remote get-url "$remote" >/dev/null 2>&1 || fail "This clone has no “$remote” remote, so there is nowhere to publish to."
[[ "$(git symbolic-ref --quiet --short HEAD || true)" == "main" ]] || fail "Switch to the main branch first."
[[ -z "$(git status --porcelain)" ]] || fail "There are uncommitted changes. Commit or put them aside first."

current="$(plist_value CFBundleShortVersionString)" || fail "Couldn’t read the version in $plist."
build_number="$(plist_value CFBundleVersion)" || fail "Couldn’t read the build number in $plist."
[[ "$build_number" =~ '^[0-9]{1,9}$' ]] || fail "The build number in $plist, “$build_number”, isn’t a whole number."
is_version "$current" || fail "The version in $plist, “$current”, isn’t a version."
is_newer "$version" "$current" || fail "$version isn’t newer than $current, the version in $plist."

repository="$(plist_value WingsuitUpdateRepository)" || fail "$plist doesn’t say which repository updates come from (WingsuitUpdateRepository)."

gh auth status >/dev/null 2>&1 || fail "The GitHub CLI isn’t signed in. Sign in with: gh auth login"
github_repository="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null)" \
  || fail "Couldn’t find this clone’s repository on GitHub."
[[ "${github_repository:l}" == "${repository:l}" ]] \
  || fail "This clone is $github_repository, but Wingsuit looks for updates in $repository ($plist)."
visibility="$(gh repo view --json visibility --jq .visibility 2>/dev/null || true)"
if [[ "$visibility" != "PUBLIC" ]]; then
  print -r -- "! $github_repository isn’t public, so Wingsuit can’t see this release until it is." >&2
fi

identities="$(security find-identity -p codesigning 2>/dev/null || true)"
[[ "$identities" == *"\"$identity_name\""* ]] \
  || fail "“$identity_name” isn’t on this Mac. Wingsuit only installs updates signed with it: make it with ./Scripts/make-signing-identity.sh."

tag="v$version"
git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null && fail "The tag $tag already exists here."
step "Looking at GitHub…"
git fetch --quiet "$remote" main --tags || fail "Couldn’t fetch from $remote."
[[ -z "$(git ls-remote --tags "$remote" "refs/tags/$tag")" ]] || fail "The tag $tag already exists on GitHub."
[[ "$(git rev-list --count "HEAD..$remote/main")" == 0 ]] || fail "GitHub’s main has commits this clone doesn’t. Pull them first."
previous_tag="$(git describe --tags --abbrev=0 --match 'v[0-9]*' HEAD 2>/dev/null || true)"

# MARK: The version

new_build=$(( 10#$build_number + 1 ))
committed=""
made_notes=""
# However it ends, short of the commit, Info.plist is as it was, also once it was staged for the commit;
# and notes made up here go. zsh skips the EXIT trap when it is interrupted, so Control-C and the like
# leave through it.
clean_up() {
  if [[ -z "$committed" ]]; then git checkout --quiet HEAD -- "$plist" 2>/dev/null || true; fi
  if [[ -n "$made_notes" ]]; then /bin/rm -f -- "$made_notes"; fi
}
trap clean_up EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

step "Setting the version to $version (build $new_build)…"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $new_build" "$plist"
plutil -lint -s "$plist" || fail "$plist isn’t valid any more."

# MARK: Building and checking

step "Building Wingsuit $version…"
unset WINGSUIT_AD_HOC
./Scripts/build.sh

app="build/Wingsuit.app"
step "Checking the signature…"
signature="$(codesign --display --verbose=2 "$app" 2>&1 || true)"
[[ "$signature" == *"Authority=$identity_name"* && "$signature" != *"Signature=adhoc"* ]] \
  || fail "The build wasn’t signed with “$identity_name”, so no Wingsuit would install it. Nothing was published."
codesign --verify --strict --deep "$app" || fail "The build’s signature doesn’t check out. Nothing was published."
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]] \
  || fail "The build isn’t version $version. Nothing was published."

zip="build/Wingsuit-$version.zip"
step "Zipping it as $zip…"
rm -f "$zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
unpacked="$(mktemp -d)"
ditto -x -k "$zip" "$unpacked" && codesign --verify --strict "$unpacked/Wingsuit.app" \
  || { /bin/rm -rf -- "${unpacked:?}"; fail "The zip doesn’t unpack to a Wingsuit whose signature checks out. Nothing was published."; }
/bin/rm -rf -- "${unpacked:?}"

# MARK: The notes

if [[ -z "$notes_file" ]]; then
  notes_file="$(mktemp)"
  made_notes="$notes_file"
  {
    print -r -- "Wingsuit $version."
    print -r -- ""
    if [[ -n "$previous_tag" ]]; then
      print -r -- "Changes since ${previous_tag#v}:"
      print -r -- ""
      git log --no-merges --pretty='- %s' "$previous_tag..HEAD"
    else
      print -r -- "The first release that Wingsuit can update itself from."
    fi
  } > "$notes_file"
fi

# MARK: Publishing

step "Committing “Wingsuit $version”…"
git add -- "$plist"
git commit --quiet -m "Wingsuit $version"
committed="yes"
step "Tagging $tag…"
git tag -a "$tag" -m "Wingsuit $version"
step "Pushing main and $tag to $remote…"
git push "$remote" main || fail "Couldn’t push main. The commit and the tag $tag are only here: push them yourself, then run: gh release create $tag $zip --title \"Wingsuit $version\" --notes-file <notes>"
git push "$remote" "refs/tags/$tag" || fail "Couldn’t push the tag $tag. Push it yourself (git push $remote $tag), then run: gh release create $tag $zip --title \"Wingsuit $version\" --notes-file <notes>"
step "Making the GitHub release…"
gh release create "$tag" "$zip" --verify-tag --title "Wingsuit $version" --notes-file "$notes_file" \
  || fail "Couldn’t make the release. The tag is on GitHub: run gh release create $tag $zip --title \"Wingsuit $version\" --notes-file <notes>"

print -r -- "✓ Wingsuit $version is published. Every Wingsuit that updates itself installs it within a few hours."
