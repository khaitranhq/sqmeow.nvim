#!/usr/bin/env bash
set -euo pipefail

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

version_component='(0|[1-9][0-9]*)'
if [[ $# != 1 || ! $1 =~ ^$version_component\.$version_component\.$version_component$ ]]; then
  die "Usage: $0 MAJOR.MINOR.PATCH"
fi

version=$1
tag="v$version"
echo "Checking prerequisites for release $tag..."
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
branch_ref=$(git symbolic-ref --quiet HEAD) || die 'Check out a branch first.'
status=$(git status --porcelain)
[[ -z $status ]] || die 'Commit or stash local changes first.'
git show-ref --verify --quiet "refs/tags/$tag" && die "Tag $tag already exists locally."

remote=${RELEASE_REMOTE:-origin}
origin=$(git remote get-url --push -- "$remote")
if [[ $origin =~ ^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$ ]]; then
  repo=${BASH_REMATCH[2]%.git}
else
  die "The $remote push URL must point to a GitHub repository."
fi
expected_repo=${RELEASE_REPO:-khaitranhq/sqmeow.nvim}
[[ ${repo,,} == "${expected_repo,,}" ]] || die "$remote points to $repo, not $expected_repo. Set RELEASE_REMOTE to the release remote or set RELEASE_REPO=$repo to explicitly release to that repository."
remote_tag=$(git ls-remote --refs -- "$origin" "refs/tags/$tag")
[[ -z $remote_tag ]] || die "Tag $tag already exists on $remote."
command -v mise >/dev/null || die 'mise is required.'
gh auth status --hostname github.com

echo "Updating the workspace version to $version and refreshing Cargo.lock..."
sed -i.bak -E '/^\[workspace\.package\]$/,/^\[/s/^(version[[:space:]]*=[[:space:]]*)"[^"]+"/\1"'"$version"'"/' Cargo.toml
rm -- Cargo.toml.bak
git diff --quiet -- Cargo.toml && die 'No workspace version change in Cargo.toml.'
mise exec -- cargo update --workspace

echo "Creating the release commit and tag $tag..."
git add -- Cargo.toml Cargo.lock
git commit -m "chore(release): $tag"
git tag "$tag"
push=(git push --atomic -- "$remote" "refs/tags/$tag:$branch_ref" "refs/tags/$tag")
dispatch=(gh workflow run release.yml --repo "github.com/$repo" --ref "$tag" -f "tag=$tag")
echo "Pushing ${branch_ref#refs/heads/} and $tag to $remote ($repo)..."
if ! "${push[@]}"; then
  printf 'Release committed and tagged locally. If the push can be retried, run these commands:\n  ' >&2
  printf '%q ' "${push[@]}" >&2
  printf '&& ' >&2
  printf '%q ' "${dispatch[@]}" >&2
  printf '\n' >&2
  exit 1
fi
echo "Dispatching the GitHub release workflow for $tag..."
if ! "${dispatch[@]}"; then
  printf 'Release pushed. Check Actions before retrying dispatch:\n' >&2
  printf '  ' >&2
  printf '%q ' "${dispatch[@]}" >&2
  printf '\n' >&2
  exit 1
fi
echo "Release workflow dispatched for $tag: https://github.com/$repo/actions/workflows/release.yml"
