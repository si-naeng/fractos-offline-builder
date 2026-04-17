# fractos-offline-builder

`fractos2.0` Ansible 저장소의 오프라인 배포 번들을 만드는 도구 모음이다.
메인 코드 저장소와 분리되어 **번들 빌드 도구만** 여기에 둔다.

## 연결 방식

빌드 스크립트는 메인 저장소의 `files/manifests/bundle/*.txt` 를 입력으로 읽는다.
메인 저장소 경로는 아래 중 하나로 전달한다(우선순위 순).

1. `--repo-root <path>` CLI 플래그
2. `FRACTOS_REPO_ROOT` 환경 변수
3. 현재 작업 디렉터리(`PWD`) — `files/manifests/bundle/` 가 존재할 때만

## 사용 예

```bash
# 메인 저장소 체크아웃이 있는 디렉터리에서
cd /path/to/fractos2.0
/path/to/fractos-offline-builder/scripts/build_offline_bundle.sh --include-gpu
# → build/offline-bundle/ 아래에 번들 생성

# 또는 경로를 명시적으로 지정
/path/to/fractos-offline-builder/scripts/build_offline_bundle.sh \
  --repo-root /path/to/fractos2.0 \
  --output /data/fractos-offline \
  --include-gpu --auto-pull-chart-images

# 검증
/path/to/fractos-offline-builder/scripts/verify_offline_bundle.sh /data/fractos-offline
```

## 사전 준비

호스트에 아래 도구가 설치되어 있어야 한다.

```bash
sudo scripts/install_bundle_host_prereqs.sh
sudo scripts/configure_bundle_package_repos.sh v1.34   # k8s 버전 문자열
```

추가로 `helm` (빌드 스크립트가 chart pull 용으로 사용) 과 `kubeadm` (control-plane
이미지 자동 생성용) 을 host 에 설치해 둔다.

## 구성 파일

- `scripts/build_offline_bundle.sh` — 번들 수집 본 스크립트. apt/helm/images/OCI/binaries 순차 수집.
- `scripts/verify_offline_bundle.sh` — 완성된 번들 디렉터리 기본 구조 점검.
- `scripts/install_bundle_host_prereqs.sh` — 번들 수집 호스트에 필요한 패키지 설치(`docker.io skopeo apt-rdepends ...`).
- `scripts/configure_bundle_package_repos.sh` — Docker CE / Kubernetes apt 저장소 등록.

## Makefile

```bash
# PWD 모드 (메인 저장소 루트에서 실행)
make dry-run
make bundle OUTPUT=/data/fractos-offline
make verify BUNDLE=/data/fractos-offline

# 경로 지정 모드
make dry-run REPO_ROOT=/path/to/fractos2.0
```
