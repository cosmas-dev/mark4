#!/usr/bin/env bash
# 장비마다 한 번만 실행하는 초기 설치. 다시 실행하면 스크립트만 최신으로 바꾼다.
#
#   bash setup_updater.sh [--app-dir <지금 앱 폴더>] [--version vX.Y.Z]
#
# 자동 실행 설정은 건드리지 않는다. 대신 기존 실행 파일 자리(<앱 폴더>/mark4)에
# launcher.sh를 부르는 작은 스크립트를 둔다. 원래 폴더는 <앱 폴더>.orig 로 남긴다.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SRC/common.sh"

APP_DIR="$HOME/Desktop/bundle"
VERSION="v0.0.0" # 지금 설치된 앱의 버전. 기본값이면 어떤 릴리스든 새 버전으로 본다.

die() {
  echo "오류: $*" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --app-dir) APP_DIR="${2:?}"; shift 2 ;;
    --version) VERSION="${2:?}"; shift 2 ;;
    *) die "알 수 없는 옵션: $1" ;;
  esac
done
APP_DIR="${APP_DIR%/}"
valid_tag "$VERSION" || die "버전은 v1.2.3 형식이어야 합니다: $VERSION"

[ "$(id -u)" -ne 0 ] || die "sudo 없이, 앱을 실행하는 사용자(cosmas)로 실행하세요."
[ "$(uname -m)" = "aarch64" ] || die "64비트(aarch64) 라즈베리파이 전용입니다. 현재: $(uname -m)"

missing=()
for cmd in curl python3 zenity sha256sum tar systemctl; do
  command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done
[ ${#missing[@]} -eq 0 ] ||
  die "필요한 프로그램이 없습니다: ${missing[*]}  (예: sudo apt install curl zenity)"

mkdir -p "$RELEASES" "$PENDING" "$BASE/logs"

# 1) 업데이트 스크립트 설치
for f in common.sh launcher.sh check_update.sh; do
  cp "$SRC/$f" "$BASE/$f"
  chmod 755 "$BASE/$f"
done

# 2) 지금 앱을 첫 버전으로 옮기고, 원래 자리에는 런처 호출 스크립트를 둔다.
if [ -z "$(current_version)" ]; then
  [ -f "$APP_DIR/mark4" ] && [ -f "$APP_DIR/lib/libapp.so" ] ||
    die "빌드된 앱을 찾을 수 없습니다: $APP_DIR  (--app-dir로 지정)"
  [ ! -e "$APP_DIR.orig" ] || die "$APP_DIR.orig 가 이미 있습니다. 확인 후 이름을 바꿔 주세요."

  rm -rf "${RELEASES:?}/$VERSION"
  cp -a "$APP_DIR" "$RELEASES/$VERSION"
  chmod +x "$RELEASES/$VERSION/mark4"
  switch_to "$VERSION"

  mv "$APP_DIR" "$APP_DIR.orig"
  mkdir -p "$APP_DIR"
  {
    echo '#!/usr/bin/env bash'
    echo '# setup_updater.sh가 만든 파일. 자동 업데이트 런처를 실행한다.'
    printf 'export MARK4_HOME=%q\n' "$BASE"
    echo 'exec "$MARK4_HOME/launcher.sh" "$@"'
  } >"$APP_DIR/mark4"
  chmod +x "$APP_DIR/mark4"
  echo "앱 설치: $RELEASES/$VERSION (원본 보관: $APP_DIR.orig)"
else
  echo "이미 설치되어 있어 스크립트만 갱신했습니다. (버전: $(current_version))"
fi

# 3) 설정 파일 (이미 있으면 유지)
if [ ! -f "$CONF" ]; then
  (
    umask 077
    {
      echo "# 업데이트를 받을 GitHub 저장소"
      printf 'REPO=%q\n' "$REPO"
      echo "# 비공개 저장소일 때만 필요. 이 저장소의 Contents 읽기 전용 토큰"
      printf 'GITHUB_TOKEN=%q\n' "$GITHUB_TOKEN"
      echo "# yes: 설치 전에 팝업으로 확인 / no: 확인 없이 설치"
      echo "CONFIRM=yes"
      echo "# 팝업에 응답이 없으면 이 시간(초) 뒤 '나중에'로 처리"
      echo "CONFIRM_TIMEOUT=60"
    } >"$CONF"
  )
fi
chmod 600 "$CONF"

# 4) 새 버전 확인 타이머 (사용자 systemd, sudo 불필요)
UNIT_DIR="$HOME/.config/systemd/user"
mkdir -p "$UNIT_DIR"
cat >"$UNIT_DIR/mark4-update.service" <<EOF
[Unit]
Description=Download Mark4 updates

[Service]
Type=oneshot
Environment="MARK4_HOME=$BASE"
ExecStart="$BASE/check_update.sh"
EOF
cp "$SRC/mark4-update.timer" "$UNIT_DIR/mark4-update.timer"

systemctl --user daemon-reload
systemctl --user enable --now mark4-update.timer

cat <<EOF

설치가 끝났습니다. 장비를 재부팅해 주세요.
  설정:      $CONF
  로그:      $BASE/logs/update.log
  지금 확인: $BASE/check_update.sh
EOF
