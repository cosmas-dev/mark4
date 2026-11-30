#!/usr/bin/env bash
# 새 버전을 받아 검증한 뒤 pending/ 에 둔다. 설치는 다음 부팅 때 launcher.sh가 한다.
#
#   check_update.sh                       GitHub Release 확인 (systemd 타이머가 실행)
#   check_update.sh --from <파일.tar.gz>  인터넷 없는 장비: USB의 파일 사용
#                                         (같은 폴더에 <파일>.sha256 필요)
set -euo pipefail

# shellcheck source=common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

API_URL="${MARK4_API_URL:-https://api.github.com}"
DOWNLOAD="$PENDING/.download"

cleanup() { rm -rf "$DOWNLOAD"; }

die() {
  log "$*"
  exit 1
}

# fetch <URL> <저장 파일> <Accept 헤더>
fetch() {
  local auth=()
  if [ -n "$GITHUB_TOKEN" ]; then
    # 토큰이 프로세스 목록에 보이지 않도록 파일로 전달한다.
    (umask 077 && printf 'Authorization: Bearer %s\n' "$GITHUB_TOKEN" >"$DOWNLOAD/auth")
    auth=(-H "@$DOWNLOAD/auth")
  fi
  curl -fsSL --connect-timeout 20 --max-time 1800 --retry 2 \
    -H "Accept: $3" ${auth[@]+"${auth[@]}"} -o "$2" "$1"
}

# 검증이 끝난 $DOWNLOAD의 패키지를 설치 대기 상태로 만든다.
stage() {
  local tag="$1" name
  name="$(package_name "$tag")"

  (cd "$DOWNLOAD" && sha256sum -c "$name.sha256" >/dev/null 2>&1) ||
    die "$tag 체크섬이 맞지 않습니다. 파일이 손상되었을 수 있습니다."

  rm -f "$PENDING/READY" "$PENDING"/mark4_*_arm64.tar.gz
  mv "$DOWNLOAD/$name" "$PENDING/$name"
  sync
  echo "$tag" >"$PENDING/READY.tmp"
  mv "$PENDING/READY.tmp" "$PENDING/READY"
  sync
  log "$tag 준비 완료. 다음에 전원을 켤 때 설치합니다."
}

already_pending() {
  [ "$(cat "$PENDING/READY" 2>/dev/null)" = "$1" ] &&
    [ -f "$PENDING/$(package_name "$1")" ]
}

from_file() {
  local src="$1" name tag cur
  [ -f "$src" ] || die "파일이 없습니다: $src"
  [ -f "$src.sha256" ] || die "체크섬 파일이 없습니다: $src.sha256"

  name="$(basename "$src")"
  tag="${name#mark4_}"
  tag="${tag%_arm64.tar.gz}"
  valid_tag "$tag" && [ "$name" = "$(package_name "$tag")" ] ||
    die "파일 이름이 mark4_vX.Y.Z_arm64.tar.gz 형식이 아닙니다: $name"

  cur="$(current_version)"
  is_newer "$tag" "$cur" || die "$tag 는 설치된 버전($cur)보다 새 버전이 아닙니다."

  cp "$src" "$src.sha256" "$DOWNLOAD/"
  # 직접 넣은 파일은 이전에 실패한 버전이라도 다시 시도한다.
  if is_failed_version "$tag"; then
    grep -vxF "$tag" "$BASE/failed_versions" >"$BASE/failed_versions.tmp" || true
    mv "$BASE/failed_versions.tmp" "$BASE/failed_versions"
  fi
  stage "$tag"
}

from_github() {
  local info tag pkg_url sha_url cur name

  fetch "$API_URL/repos/$REPO/releases/latest" "$DOWNLOAD/release.json" \
    "application/vnd.github+json" ||
    die "릴리스를 확인할 수 없습니다. (인터넷 연결, 저장소 이름, 토큰 확인)"

  info="$(python3 -I - "$DOWNLOAD/release.json" <<'PY'
import json, sys
release = json.load(open(sys.argv[1], encoding="utf-8"))
tag = release.get("tag_name", "")
assets = {a["name"]: a["url"] for a in release.get("assets", [])}
name = "mark4_%s_arm64.tar.gz" % tag
print(tag)
print(assets.get(name, ""))
print(assets.get(name + ".sha256", ""))
PY
)" || die "릴리스 정보를 읽을 수 없습니다."

  { read -r tag; read -r pkg_url; read -r sha_url; } <<<"$info" || true

  valid_tag "$tag" || die "알 수 없는 버전 이름입니다: $tag"
  cur="$(current_version)"
  if ! is_newer "$tag" "$cur"; then
    log "최신 버전입니다. (설치: $cur, 릴리스: $tag)"
    return 0
  fi
  if is_failed_version "$tag"; then
    log "$tag 는 이전에 설치에 실패해서 건너뜁니다."
    return 0
  fi
  if already_pending "$tag"; then
    log "$tag 는 이미 받아 두었습니다."
    return 0
  fi
  [ -n "${pkg_url:-}" ] && [ -n "${sha_url:-}" ] ||
    die "$tag 릴리스에 설치 파일이 없습니다."

  name="$(package_name "$tag")"
  log "$tag 다운로드 중"
  fetch "$pkg_url" "$DOWNLOAD/$name" "application/octet-stream" || die "다운로드 실패"
  fetch "$sha_url" "$DOWNLOAD/$name.sha256" "application/octet-stream" || die "다운로드 실패"
  stage "$tag"
}

mkdir -p "$PENDING"
[ -n "$(current_version)" ] || die "설치되어 있지 않습니다. setup_updater.sh를 먼저 실행하세요."
cleanup
mkdir -p "$DOWNLOAD"
trap cleanup EXIT

case "${1:-}" in
  "") from_github ;;
  --from) from_file "${2:?파일 경로가 필요합니다}" ;;
  *) die "사용법: check_update.sh [--from <파일.tar.gz>]" ;;
esac
