#!/usr/bin/env bash
# 배포 서버(Ubuntu 26.04, amd64)에 Docker Engine, kind, kubectl을 설치한다 (decisions/012)
# 버전과 체크섬을 고정한다. 여러 번 실행해도 된다.
# 사용법: sudo bash infra/server/install.sh
set -euo pipefail

DOCKER_VERSION='5:29.10.2-1~ubuntu.26.04~resolute'
CONTAINERD_VERSION='2.4.3-1~ubuntu.26.04~resolute'
COMPOSE_VERSION='5.8.1-1~ubuntu.26.04~resolute'
DOCKER_KEY_SHA256=1500c1f56fa9e26b9b8f42452a553675796ade0807cdce11975eb98170b3a570
KIND_VERSION=v0.33.0
KIND_SHA256=aee6151561422756b764a4ae28e7f44cda5af5a9eead3cc9985112b1de8d8e0d
# kind 0.33의 기본 노드(Kubernetes 1.37)와 같은 마이너 버전을 쓴다
KUBECTL_VERSION=v1.37.4
KUBECTL_SHA256=dbb78632a3ce9f64c5dbe98bf4200d3063ef67f806745cdf95caf0e1497f4ca8

if [[ $EUID -ne 0 ]]; then
  echo "sudo로 실행하세요." >&2
  exit 1
fi
. /etc/os-release
if [[ "$VERSION_CODENAME" != resolute || "$(dpkg --print-architecture)" != amd64 ]]; then
  echo "Ubuntu 26.04 amd64에서만 확인한 스크립트입니다." >&2
  exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# 내려받은 파일의 체크섬이 다르면 멈춘다
download() { # 주소 체크섬 파일이름
  curl -fsSL --retry 3 -o "$tmp/$3" "$1"
  echo "$2  $tmp/$3" | sha256sum -c -
}

download https://download.docker.com/linux/ubuntu/gpg "$DOCKER_KEY_SHA256" docker.asc
download "https://github.com/kubernetes-sigs/kind/releases/download/${KIND_VERSION}/kind-linux-amd64" "$KIND_SHA256" kind
download "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" "$KUBECTL_SHA256" kubectl

install -d -m 0755 /etc/apt/keyrings
install -m 0644 "$tmp/docker.asc" /etc/apt/keyrings/docker.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
  > /etc/apt/sources.list.d/docker.list

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y \
  "docker-ce=${DOCKER_VERSION}" "docker-ce-cli=${DOCKER_VERSION}" \
  "containerd.io=${CONTAINERD_VERSION}" "docker-compose-plugin=${COMPOSE_VERSION}" docker-buildx-plugin
systemctl enable --now docker

install -m 0755 "$tmp/kind" /usr/local/bin/kind
install -m 0755 "$tmp/kubectl" /usr/local/bin/kubectl

# docker 그룹은 사실상 관리자 권한이다. 혼자 쓰는 서버라 허용한다. 다시 로그인하면 적용된다
if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]]; then
  usermod -aG docker "$SUDO_USER"
fi

docker --version
docker compose version
kind version
kubectl version --client
