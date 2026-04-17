#!/usr/bin/env bash
set -euo pipefail

# Bundle builder for fractos2.0 offline deployments.
# Reads image/chart/apt manifests from <repo-root>/files/manifests/bundle/.
#
# Repo root resolution order:
#   1. --repo-root <path>
#   2. ${FRACTOS_REPO_ROOT}
#   3. ${PWD} if it contains files/manifests/bundle/

REPO_ROOT=""
OUTPUT_ROOT=""
INCLUDE_GPU=0
DRY_RUN=0
SKIP_APT=0
SKIP_BINARIES=0
SKIP_CHARTS=0
SKIP_IMAGES=0
SKIP_OCI_ARTIFACTS=0
AUTO_PULL_CHART_IMAGES=0

FRACTOS_K8S_VERSION="${FRACTOS_K8S_VERSION:-v1.34.6}"

usage() {
  cat <<'EOF'
Usage: build_offline_bundle.sh [options]

Options:
  --repo-root PATH         Path to a fractos2.0 checkout containing
                           files/manifests/bundle/ (overrides $FRACTOS_REPO_ROOT / $PWD)
  --output PATH            Output bundle root (default: <repo-root>/build/offline-bundle)
  --include-gpu           Include GPU package and image manifests
  --skip-apt              Skip apt package collection
  --skip-binaries         Skip binary collection
  --skip-charts           Skip Helm chart collection
  --skip-images           Skip image collection
  --skip-oci-artifacts    Skip OCI artifact collection
  --auto-pull-chart-images
                          Pull image references extracted from rendered charts
  --dry-run               Print planned work without downloading artifacts
  --help                  Show help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-root)
      REPO_ROOT="$2"
      shift 2
      ;;
    --output)
      OUTPUT_ROOT="$2"
      shift 2
      ;;
    --include-gpu)
      INCLUDE_GPU=1
      shift
      ;;
    --skip-apt)
      SKIP_APT=1
      shift
      ;;
    --skip-binaries)
      SKIP_BINARIES=1
      shift
      ;;
    --skip-charts)
      SKIP_CHARTS=1
      shift
      ;;
    --skip-images)
      SKIP_IMAGES=1
      shift
      ;;
    --skip-oci-artifacts)
      SKIP_OCI_ARTIFACTS=1
      shift
      ;;
    --auto-pull-chart-images)
      AUTO_PULL_CHART_IMAGES=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "${REPO_ROOT}" ]]; then
  if [[ -n "${FRACTOS_REPO_ROOT:-}" ]]; then
    REPO_ROOT="${FRACTOS_REPO_ROOT}"
  elif [[ -d "${PWD}/files/manifests/bundle" ]]; then
    REPO_ROOT="${PWD}"
  else
    echo "error: repo root not specified." >&2
    echo "use --repo-root <path>, set FRACTOS_REPO_ROOT, or run from a fractos2.0 checkout." >&2
    exit 2
  fi
fi
REPO_ROOT="$(cd "${REPO_ROOT}" && pwd)"
MANIFEST_ROOT="${REPO_ROOT}/files/manifests/bundle"
if [[ ! -d "${MANIFEST_ROOT}" ]]; then
  echo "error: manifest root not found: ${MANIFEST_ROOT}" >&2
  exit 2
fi
if [[ -z "${OUTPUT_ROOT}" ]]; then
  OUTPUT_ROOT="${REPO_ROOT}/build/offline-bundle"
fi

BUNDLE_BIN_DIR="${OUTPUT_ROOT}/bin"
BUNDLE_HELM_DIR="${OUTPUT_ROOT}/helm"
BUNDLE_IMAGE_DIR="${OUTPUT_ROOT}/images"
BUNDLE_OCI_ARTIFACT_DIR="${OUTPUT_ROOT}/artifacts/oci"
BUNDLE_MANIFEST_DIR="${OUTPUT_ROOT}/manifests"
BUNDLE_APT_DIR="${OUTPUT_ROOT}/packages/apt"
BUNDLE_TOOL_DIR="${OUTPUT_ROOT}/packages/tools"
GENERATED_IMAGE_MANIFEST="${BUNDLE_MANIFEST_DIR}/chart-images.generated.txt"

log() {
  printf '[bundle] %s\n' "$*"
}

warn() {
  printf '[bundle][warn] %s\n' "$*" >&2
}

run() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Required command not found: $1" >&2
    exit 1
  }
}

prepare_dirs() {
  run mkdir -p "${BUNDLE_BIN_DIR}" "${BUNDLE_HELM_DIR}" "${BUNDLE_IMAGE_DIR}" "${BUNDLE_OCI_ARTIFACT_DIR}" "${BUNDLE_MANIFEST_DIR}" "${BUNDLE_APT_DIR}" "${BUNDLE_TOOL_DIR}"
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    rm -rf "${BUNDLE_MANIFEST_DIR}/bundle-source"
    cp -R "${MANIFEST_ROOT}" "${BUNDLE_MANIFEST_DIR}/bundle-source"
  fi
}

collect_apt_packages() {
  [[ "${SKIP_APT}" -eq 1 ]] && return 0

  if [[ "${DRY_RUN}" -eq 0 ]]; then
    need_cmd apt-get
    need_cmd dpkg-scanpackages
  fi

  local package_files=("${MANIFEST_ROOT}/apt-packages.core.txt")
  if [[ "${INCLUDE_GPU}" -eq 1 ]]; then
    package_files+=("${MANIFEST_ROOT}/apt-packages.gpu.txt")
  fi

  local packages=()
  local file
  local line
  for file in "${package_files[@]}"; do
    while IFS= read -r line; do
      [[ -z "${line}" || "${line}" =~ ^# ]] && continue
      packages+=("${line}")
    done < "${file}"
  done

  if [[ "${#packages[@]}" -eq 0 ]]; then
    log "No apt packages defined, skipping."
    return 0
  fi

  local expanded=("${packages[@]}")
  if command -v apt-rdepends >/dev/null 2>&1; then
    local tmp_deps
    tmp_deps="$(mktemp)"
    for line in "${packages[@]}"; do
      apt-rdepends "${line}" 2>/dev/null \
        | awk '/^[[:alnum:]][[:alnum:].+:-]*$/{print $1}' >> "${tmp_deps}" || true
    done
    mapfile -t expanded < <(sort -u "${tmp_deps}")
    rm -f "${tmp_deps}"
  else
    log "apt-rdepends not found, downloading only direct package list."
  fi

  local filtered=()
  local candidate
  for line in "${expanded[@]}"; do
    candidate="$(apt-cache policy "${line}" 2>/dev/null | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*//p' | tail -n 1)"
    if [[ -n "${candidate}" && "${candidate}" != "(none)" ]]; then
      filtered+=("${line}")
    else
      warn "Skipping package without apt candidate on this collection host: ${line}"
    fi
  done
  expanded=("${filtered[@]}")

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log "Would download apt packages: ${expanded[*]}"
    return 0
  fi

  (
    cd "${BUNDLE_APT_DIR}"
    apt-get download "${expanded[@]}"
    dpkg-scanpackages . /dev/null | gzip -9c > Packages.gz
  )
}

collect_binaries() {
  [[ "${SKIP_BINARIES}" -eq 1 ]] && return 0

  need_cmd curl
  need_cmd tar

  local line name url member mode tmp_dir archive_path dest_path
  while IFS='|' read -r name url member mode; do
    [[ -z "${name}" || "${name}" =~ ^# ]] && continue
    dest_path="${BUNDLE_BIN_DIR}/${name}"
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log "Would download binary ${name} from ${url}"
      continue
    fi

    tmp_dir="$(mktemp -d)"
    archive_path="${tmp_dir}/archive"
    curl -LfsS "${url}" -o "${archive_path}"
    if [[ -n "${member}" ]]; then
      tar -xf "${archive_path}" -C "${tmp_dir}"
      install -m "${mode}" "${tmp_dir}/${member}" "${dest_path}"
    else
      install -m "${mode}" "${archive_path}" "${dest_path}"
    fi
    rm -rf "${tmp_dir}"
  done < "${MANIFEST_ROOT}/binaries.txt"
}

collect_tool_packages() {
  local line name url mode dest_path tmp_path
  while IFS='|' read -r name url mode; do
    [[ -z "${name}" || "${name}" =~ ^# ]] && continue
    dest_path="${BUNDLE_TOOL_DIR}/${name}"
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log "Would download tool package ${name} from ${url}"
      continue
    fi

    tmp_path="$(mktemp)"
    curl -LfsS "${url}" -o "${tmp_path}"
    install -m "${mode}" "${tmp_path}" "${dest_path}"
    rm -f "${tmp_path}"
  done < "${MANIFEST_ROOT}/tool-packages.txt"
}

helm_bin() {
  if [[ -x "${BUNDLE_BIN_DIR}/helm" ]]; then
    printf '%s\n' "${BUNDLE_BIN_DIR}/helm"
  elif command -v helm >/dev/null 2>&1; then
    command -v helm
  else
    printf '%s\n' ""
  fi
}

collect_charts() {
  [[ "${SKIP_CHARTS}" -eq 1 ]] && return 0

  local helm_cmd=""
  declare -A repo_initialized=()
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    helm_cmd="$(helm_bin)"
    [[ -n "${helm_cmd}" ]] || {
      echo "Helm binary is required to collect charts." >&2
      exit 1
    }
  fi

  local enabled target_name repo_url chart_name version repo_alias pulled_chart_archive
  while IFS='|' read -r enabled target_name repo_url chart_name version; do
    [[ -z "${enabled}" || "${enabled}" =~ ^# ]] && continue
    [[ "${enabled}" != "1" ]] && continue
    if [[ "${version}" == *"<fill-me>"* || -z "${version}" ]]; then
      echo "Chart ${target_name} has no fixed version in charts.txt" >&2
      exit 1
    fi
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log "Would pull chart ${chart_name} ${version} from ${repo_url}"
      continue
    fi
    repo_alias="fractos-${target_name}"
    if [[ -z "${repo_initialized[${repo_url}]:-}" ]]; then
      "${helm_cmd}" repo add "${repo_alias}" "${repo_url}" >/dev/null 2>&1 || "${helm_cmd}" repo add --force-update "${repo_alias}" "${repo_url}" >/dev/null 2>&1
      "${helm_cmd}" repo update "${repo_alias}" >/dev/null 2>&1
      repo_initialized["${repo_url}"]="${repo_alias}"
    else
      repo_alias="${repo_initialized[${repo_url}]}"
    fi
    "${helm_cmd}" pull \
      "${repo_alias}/${chart_name}" \
      --version "${version}" \
      --destination "${BUNDLE_HELM_DIR}"
    pulled_chart_archive="${BUNDLE_HELM_DIR}/${chart_name}-${version}.tgz"
    if [[ -e "${pulled_chart_archive}" ]]; then
      ln -sfn "$(basename "${pulled_chart_archive}")" "${BUNDLE_HELM_DIR}/${target_name}"
    fi
  done < "${MANIFEST_ROOT}/charts.txt"
}

generate_kubeadm_images() {
  local output_file="$1"
  if command -v kubeadm >/dev/null 2>&1; then
    kubeadm config images list --kubernetes-version "${FRACTOS_K8S_VERSION}" >> "${output_file}"
  else
    log "kubeadm not found on collection host; skipping auto-generated control-plane images."
  fi
}

generate_chart_images() {
  local helm_cmd chart
  helm_cmd="$(helm_bin)"
  [[ -n "${helm_cmd}" ]] || return 0

  : > "${GENERATED_IMAGE_MANIFEST}"
  shopt -s nullglob
  for chart in "${BUNDLE_HELM_DIR}"/*.tgz; do
    "${helm_cmd}" template bundle "${chart}" 2>/dev/null \
      | sed -n -E "s/.*image:[[:space:]]*[\"']?([^\"'[:space:]]+).*/\1/p" \
      >> "${GENERATED_IMAGE_MANIFEST}" || true
  done
  shopt -u nullglob
  sort -u -o "${GENERATED_IMAGE_MANIFEST}" "${GENERATED_IMAGE_MANIFEST}"
}

image_backend() {
  if command -v skopeo >/dev/null 2>&1; then
    printf '%s\n' "skopeo"
  elif command -v docker >/dev/null 2>&1; then
    printf '%s\n' "docker"
  else
    printf '%s\n' ""
  fi
}

save_image() {
  local backend="$1"
  local image="$2"
  local target="$3"

  case "${backend}" in
    skopeo)
      skopeo copy --insecure-policy "docker://${image}" "docker-archive:${target}:${image}"
      ;;
    docker)
      docker pull "${image}"
      docker save -o "${target}" "${image}"
      ;;
    *)
      echo "No supported image backend found. Install skopeo or docker." >&2
      exit 1
      ;;
  esac
}

collect_images() {
  [[ "${SKIP_IMAGES}" -eq 1 ]] && return 0

  local backend=""
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    backend="$(image_backend)"
    [[ -n "${backend}" ]] || {
      echo "Image collection requires skopeo or docker." >&2
      exit 1
    }
  fi

  local temp_manifest
  temp_manifest="$(mktemp)"
  cat "${MANIFEST_ROOT}/images.core.txt" > "${temp_manifest}"
  if [[ "${INCLUDE_GPU}" -eq 1 ]]; then
    cat "${MANIFEST_ROOT}/images.gpu.txt" >> "${temp_manifest}"
  fi
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    generate_kubeadm_images "${temp_manifest}"
  else
    log "Would auto-generate Kubernetes control-plane images when kubeadm is present."
  fi
  if [[ "${SKIP_CHARTS}" -eq 0 ]]; then
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      generate_chart_images
      if [[ "${AUTO_PULL_CHART_IMAGES}" -eq 1 && -f "${GENERATED_IMAGE_MANIFEST}" ]]; then
        cat "${GENERATED_IMAGE_MANIFEST}" >> "${temp_manifest}"
      fi
    elif [[ "${AUTO_PULL_CHART_IMAGES}" -eq 1 ]]; then
      log "Would extract image references from downloaded charts."
    fi
  fi

  mapfile -t images < <(grep -vE '^\s*(#|$)' "${temp_manifest}" | sort -u)
  rm -f "${temp_manifest}"

  local image file_name
  for image in "${images[@]}"; do
    file_name="$(printf '%s' "${image}" | sed 's#[@/:]#_#g').tar"
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log "Would save image ${image}"
    else
      save_image "${backend}" "${image}" "${BUNDLE_IMAGE_DIR}/${file_name}"
    fi
  done
}

collect_oci_artifacts() {
  [[ "${SKIP_OCI_ARTIFACTS}" -eq 1 ]] && return 0
  [[ -f "${MANIFEST_ROOT}/oci-artifacts.core.txt" ]] || return 0

  if [[ "${DRY_RUN}" -eq 0 ]]; then
    need_cmd skopeo
  fi

  mapfile -t artifacts < <(grep -vE '^\s*(#|$)' "${MANIFEST_ROOT}/oci-artifacts.core.txt" | sort -u)

  local artifact file_name archive_ref
  for artifact in "${artifacts[@]}"; do
    file_name="$(printf '%s' "${artifact}" | sed 's#[@/:]#_#g').ociarchive"
    archive_ref="$(printf '%s' "${artifact##*/}" | sed 's#[@/:]#-#g')"
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log "Would save OCI artifact ${artifact}"
    else
      skopeo copy --insecure-policy "docker://${artifact}" "oci-archive:${BUNDLE_OCI_ARTIFACT_DIR}/${file_name}:${archive_ref}"
    fi
  done
}

main() {
  prepare_dirs
  collect_binaries
  collect_tool_packages
  collect_charts
  collect_apt_packages
  collect_images
  collect_oci_artifacts
  log "Bundle workflow completed for ${OUTPUT_ROOT}"
}

main
