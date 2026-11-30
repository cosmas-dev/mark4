# launcher.sh, check_update.sh, setup_updater.sh가 함께 쓰는 함수. 단독 실행하지 않는다.

BASE="${MARK4_HOME:-$HOME/mark4}"
CONF="$BASE/update.conf"
RELEASES="$BASE/releases"
PENDING="$BASE/pending"

# update.conf 기본값
REPO="cosmas-dev/mark4"
GITHUB_TOKEN=""
CONFIRM="yes"
CONFIRM_TIMEOUT=60
# shellcheck disable=SC1090
if [ -f "$CONF" ]; then . "$CONF"; fi

log() {
  mkdir -p "$BASE/logs"
  printf '%s [%s] %s\n' "$(date '+%F %T')" "$(basename "$0")" "$*" |
    tee -a "$BASE/logs/update.log" >&2
}

valid_tag() {
  [[ "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

# is_newer A B : A가 B보다 높은 버전이면 성공
is_newer() {
  [ "$1" != "$2" ] &&
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" = "$1" ]
}

current_version() {
  if [ -L "$BASE/current" ]; then basename "$(readlink "$BASE/current")"; fi
}

package_name() {
  echo "mark4_${1}_arm64.tar.gz"
}

is_failed_version() {
  [ -f "$BASE/failed_versions" ] && grep -qxF "$1" "$BASE/failed_versions"
}

# current 바로가기를 releases/<버전>으로 바꾼다.
# rename은 원자적이라, 도중에 전원이 꺼져도 이전 버전이나 새 버전 중 하나를 가리킨다.
switch_to() {
  ln -sfn "releases/$1" "$BASE/current.new" &&
    python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' \
      "$BASE/current.new" "$BASE/current"
}
