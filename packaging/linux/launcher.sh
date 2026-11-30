#!/usr/bin/env bash
# 부팅 때 앱 대신 실행되는 런처.
#  1) 받아 둔 업데이트가 있으면 확인 팝업 후 설치
#  2) 앱 실행
#  3) 새 버전이 실행 직후 비정상 종료하면 이전 버전으로 되돌림
# 여기서는 네트워크를 쓰지 않는다. (다운로드는 check_update.sh)
set -u

# shellcheck source=common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# 새 버전이 이 시간(초) 동안 살아 있으면 정상으로 판단한다.
PROBATION_SEC="${MARK4_PROBATION_SEC:-30}"

notify_error() {
  command -v zenity >/dev/null 2>&1 || return 0
  zenity --error --title="Mark4 Update" --width=500 --timeout=20 --text="$1" >/dev/null 2>&1
}

ask_install() {
  [ "$CONFIRM" = "no" ] && return 0
  if ! command -v zenity >/dev/null 2>&1; then
    log "zenity가 없어 설치 확인을 할 수 없습니다."
    return 1
  fi
  # Later를 누르거나 시간이 지나면 설치하지 않고 다음 부팅 때 다시 묻는다.
  zenity --question --title="Mark4 Update" --width=500 \
    --timeout="$CONFIRM_TIMEOUT" \
    --ok-label="Install" --cancel-label="Later" \
    --text="A new version is available.\n\nInstalled: $2\nNew: $1\n\nInstall now?" >/dev/null 2>&1
}

discard_pending() {
  rm -f "$PENDING/READY" "$PENDING"/mark4_*_arm64.tar.gz
}

# 이 장비에 없는 라이브러리가 필요한 빌드는 설치하지 않는다.
dependencies_ok() {
  command -v ldd >/dev/null 2>&1 || return 0
  local f out
  for f in "$1/mark4" "$1"/lib/*.so; do
    out="$(LD_LIBRARY_PATH="$1/lib" ldd "$f" 2>&1)"
    if grep -q "not found" <<<"$out"; then
      log "라이브러리 확인 실패: $f"
      grep "not found" <<<"$out" >>"$BASE/logs/update.log"
      return 1
    fi
  done
}

fail_install() {
  log "$1 설치 실패: $2"
  echo "$1" >>"$BASE/failed_versions"
  rm -rf "$RELEASES/.staging"
  discard_pending
  notify_error "Update $1 failed.\n$2\nThe current version will be used."
}

install_pending() {
  [ -f "$PENDING/READY" ] || return 0

  local tag cur pkg staging
  tag="$(cat "$PENDING/READY")"
  cur="$(current_version)"
  pkg="$PENDING/$(package_name "$tag")"

  if ! valid_tag "$tag" || [ ! -f "$pkg" ] || ! is_newer "$tag" "$cur"; then
    log "대기 중인 업데이트($tag)를 버립니다."
    discard_pending
    return 0
  fi

  if ! ask_install "$tag" "$cur"; then
    log "$tag 설치를 미룹니다."
    return 0
  fi

  log "$cur -> $tag 설치 시작"
  staging="$RELEASES/.staging"
  rm -rf "$staging"
  mkdir -p "$staging"

  if ! tar -xzf "$pkg" -C "$staging" ||
    [ ! -f "$staging/mark4" ] || [ ! -f "$staging/lib/libapp.so" ]; then
    fail_install "$tag" "The package is broken."
    return 0
  fi
  chmod +x "$staging/mark4"

  if ! dependencies_ok "$staging"; then
    fail_install "$tag" "The package is not compatible with this device."
    return 0
  fi

  rm -rf "${RELEASES:?}/$tag"
  if ! mv "$staging" "$RELEASES/$tag"; then
    fail_install "$tag" "Could not copy files."
    return 0
  fi
  sync

  echo "$cur" >"$BASE/previous"
  echo "$tag" >"$BASE/probation"
  if ! switch_to "$tag"; then
    fail_install "$tag" "Could not switch versions."
    return 0
  fi
  sync

  discard_pending
  log "$tag 설치 완료"
}

# 현재 버전과 바로 이전 버전만 남긴다.
cleanup_old_releases() {
  local cur prev dir name
  cur="$(current_version)"
  prev="$(cat "$BASE/previous" 2>/dev/null)"
  for dir in "$RELEASES"/v*; do
    [ -d "$dir" ] || continue
    name="$(basename "$dir")"
    if [ "$name" != "$cur" ] && [ "$name" != "$prev" ]; then
      rm -rf "${RELEASES:?}/$name"
    fi
  done
}

run_app() {
  local cur prev pid waited status
  cur="$(current_version)"
  prev="$(cat "$BASE/previous" 2>/dev/null)"

  # 방금 설치한 버전이 아니면 그대로 실행
  if [ "$(cat "$BASE/probation" 2>/dev/null)" != "$cur" ] ||
    [ -z "$prev" ] || [ ! -x "$RELEASES/$prev/mark4" ]; then
    exec "$BASE/current/mark4" "$@"
  fi

  "$BASE/current/mark4" "$@" &
  pid=$!
  waited=0
  while [ "$waited" -lt "$PROBATION_SEC" ] && kill -0 "$pid" 2>/dev/null; do
    sleep 1
    waited=$((waited + 1))
  done

  if kill -0 "$pid" 2>/dev/null; then
    log "$cur 정상 실행 확인"
    rm -f "$BASE/probation"
    cleanup_old_releases
    wait "$pid"
    exit $?
  fi

  wait "$pid"
  status=$?
  # 정상 종료(0)나 외부에서 끈 경우(SIGHUP/SIGINT/SIGTERM, 시스템 종료)는 실패로 보지 않는다.
  case "$status" in
    0 | 129 | 130 | 143) exit "$status" ;;
  esac
  if [ "$(systemctl is-system-running 2>/dev/null)" = "stopping" ]; then
    exit "$status"
  fi

  log "$cur 비정상 종료(코드 $status). $prev 로 되돌립니다."
  echo "$cur" >>"$BASE/failed_versions"
  switch_to "$prev"
  rm -f "$BASE/probation"
  sync
  notify_error "Update $cur did not start.\nRestored $prev."
  exec "$BASE/current/mark4" "$@"
}

mkdir -p "$RELEASES" "$PENDING" "$BASE/logs"
install_pending
run_app "$@"
