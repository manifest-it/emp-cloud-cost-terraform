#!/usr/bin/env bash
set -euo pipefail

root=${1:?Terraform root directory is required}
if [[ ! -s "$root/.terraform.lock.hcl" ]]; then
  printf 'Missing provider lock file in %s\n' "$root" >&2
  exit 1
fi

work_dir=$(mktemp -d "${RUNNER_TEMP:?Runner temp directory is required}/terraform-mirror.XXXXXX")
trap 'rm -rf -- "$work_dir"' EXIT
mirror="$work_dir/providers"

terraform -chdir="$root" get -no-color
terraform -chdir="$root" providers mirror -lock-file=true "$mirror"

cat > "$work_dir/terraform.rc" <<CONFIG
provider_installation {
  filesystem_mirror {
    path = "$mirror"
  }
}
CONFIG

checksum_dir="$RUNNER_TEMP/provider-checksums"
mkdir -p "$checksum_dir"
(
  cd "$mirror"
  shopt -s globstar nullglob
  packages=(**/*.zip)
  if (( ${#packages[@]} == 0 )); then
    printf 'Provider mirror contains no packages for %s\n' "$root" >&2
    exit 1
  fi
  shasum -a 256 "${packages[@]}" > "$checksum_dir/${root//\//-}.sha256"
)

# Install only from this run's mirror and verify against the committed lock file.
env -u TF_PLUGIN_CACHE_DIR TF_CLI_CONFIG_FILE="$work_dir/terraform.rc" \
  terraform -chdir="$root" init -backend=false -input=false -lockfile=readonly
