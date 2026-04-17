#!/usr/bin/env bash
set -euo pipefail

BUNDLE_ROOT="${1:-}"

if [[ -z "${BUNDLE_ROOT}" ]]; then
  echo "Usage: verify_offline_bundle.sh <bundle-root>" >&2
  exit 1
fi

required_dirs=(
  "${BUNDLE_ROOT}"
  "${BUNDLE_ROOT}/bin"
  "${BUNDLE_ROOT}/helm"
  "${BUNDLE_ROOT}/images"
  "${BUNDLE_ROOT}/artifacts"
  "${BUNDLE_ROOT}/artifacts/oci"
  "${BUNDLE_ROOT}/manifests"
  "${BUNDLE_ROOT}/packages"
  "${BUNDLE_ROOT}/packages/apt"
  "${BUNDLE_ROOT}/packages/tools"
)

missing=()
for dir in "${required_dirs[@]}"; do
  [[ -d "${dir}" ]] || missing+=("${dir}")
done

if [[ "${#missing[@]}" -gt 0 ]]; then
  echo "Missing required bundle directories:" >&2
  printf '  - %s\n' "${missing[@]}" >&2
  exit 1
fi

if [[ ! -x "${BUNDLE_ROOT}/bin/helm" ]]; then
  echo "Required Helm binary missing or not executable: ${BUNDLE_ROOT}/bin/helm" >&2
  exit 1
fi

if [[ -f "${BUNDLE_ROOT}/packages/apt/Packages.gz" ]]; then
  echo "APT index present: ${BUNDLE_ROOT}/packages/apt/Packages.gz"
else
  echo "APT index missing: ${BUNDLE_ROOT}/packages/apt/Packages.gz" >&2
fi

printf 'Bundle verification summary\n'
printf '  bin files: %s\n' "$(find "${BUNDLE_ROOT}/bin" -maxdepth 1 -type f | wc -l)"
printf '  helm binary: %s\n' "${BUNDLE_ROOT}/bin/helm"
printf '  charts: %s\n' "$(find "${BUNDLE_ROOT}/helm" -maxdepth 1 -type f | wc -l)"
printf '  image archives: %s\n' "$(find "${BUNDLE_ROOT}/images" -maxdepth 1 -type f | wc -l)"
printf '  oci artifacts: %s\n' "$(find "${BUNDLE_ROOT}/artifacts/oci" -maxdepth 1 -type f | wc -l)"
printf '  apt packages: %s\n' "$(find "${BUNDLE_ROOT}/packages/apt" -maxdepth 1 -name '*.deb' | wc -l)"
