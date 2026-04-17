#!/usr/bin/env bash
set -euo pipefail

K8S_MINOR="${1:-v1.34}"

if [[ "${EUID}" -ne 0 ]]; then
  SUDO=(sudo)
else
  SUDO=()
fi

"${SUDO[@]}" mkdir -p /etc/apt/keyrings

curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" \
  | "${SUDO[@]}" gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

printf 'deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/%s/deb/ /\n' "${K8S_MINOR}" \
  | "${SUDO[@]}" tee /etc/apt/sources.list.d/kubernetes.list >/dev/null

curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  | "${SUDO[@]}" gpg --dearmor -o /etc/apt/keyrings/docker.gpg

ARCH="$(dpkg --print-architecture)"
. /etc/os-release
CODENAME="${UBUNTU_CODENAME:-$VERSION_CODENAME}"

printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu %s stable\n' "${ARCH}" "${CODENAME}" \
  | "${SUDO[@]}" tee /etc/apt/sources.list.d/docker.list >/dev/null

"${SUDO[@]}" apt-get update
echo "Bundle package repositories configured for Kubernetes ${K8S_MINOR} and Docker."
