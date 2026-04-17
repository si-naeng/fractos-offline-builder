#!/usr/bin/env bash
set -euo pipefail

APT_PACKAGES=(
  apt-rdepends
  ca-certificates
  curl
  docker.io
  dpkg-dev
  gzip
  skopeo
  tar
)

if [[ "${EUID}" -ne 0 ]]; then
  SUDO=(sudo)
else
  SUDO=()
fi

echo "Installing offline bundle host prerequisites..."
"${SUDO[@]}" apt-get update
"${SUDO[@]}" apt-get install -y "${APT_PACKAGES[@]}"
echo "Bundle host prerequisites installed."
