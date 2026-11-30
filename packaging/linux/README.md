# Mark4 자동 업데이트

태그를 push하면 GitHub Actions가 앱을 빌드해 Release에 올리고,
장비가 받아 두었다가 **다음에 전원을 켤 때** 확인 팝업 후 설치합니다.

## 1. 새 버전 배포 (개발자)

코드를 커밋하고 push한 뒤, 버전 태그를 올립니다.

```bash
git tag v1.0.0
```

```bash
git push origin v1.0.0
```

- 태그는 `v숫자.숫자.숫자` 형식만 빌드됩니다.
- 이전보다 높은 번호여야 장비가 설치합니다.
- GitHub 저장소의 Actions 탭에서 성공을 확인합니다. Release에 파일 3개가 생깁니다.

## 2. 장비 초기 설치 (장비마다 한 번)

Release의 `mark4-updater.tar.gz`를 장비로 옮긴 뒤:

```bash
tar -xzf mark4-updater.tar.gz
```

```bash
bash linux/setup_updater.sh --app-dir /home/cosmas/Desktop/bundle
```

- `sudo` 없이 `cosmas` 사용자로 실행합니다.
- 필요한 프로그램이 없다고 나오면: `sudo apt install curl zenity`
- 설치 후 재부팅합니다. 자동 실행 설정은 바꿀 필요가 없습니다.

### 비공개 저장소라면

GitHub → Settings → Developer settings → Fine-grained tokens에서
이 저장소만 선택하고 **Contents: Read-only** 권한의 토큰을 만든 뒤,
장비의 `/home/cosmas/mark4/update.conf`에 넣습니다.

```
GITHUB_TOKEN=여기에_토큰
```

토큰이 만료되면 업데이트가 멈추므로 만료일을 기록해 두세요.

## 3. 현장 담당자가 하는 일

전원을 켰을 때 "A new version is available" 팝업이 나오면 **Install**을 누릅니다.
**Later**를 누르거나 60초 동안 두면 이번에는 건너뛰고 다음에 다시 묻습니다.

## 4. 인터넷이 없는 장비

Release에서 `mark4_v1.0.0_arm64.tar.gz`와 `.sha256` 두 파일을 USB에 담아:

```bash
/home/cosmas/mark4/check_update.sh --from /media/cosmas/USB이름/mark4_v1.0.0_arm64.tar.gz
```

그다음 재부팅하면 설치 팝업이 나옵니다.

## 문제 해결

| 확인할 것 | 방법 |
|---|---|
| 로그 | `cat /home/cosmas/mark4/logs/update.log` |
| 설치된 버전 | `readlink /home/cosmas/mark4/current` |
| 지금 새 버전 확인 | `/home/cosmas/mark4/check_update.sh` |
| 타이머 상태 | `systemctl --user list-timers mark4-update.timer` |

- 새 버전이 30초 안에 비정상 종료하면 이전 버전으로 자동 복구하고,
  그 버전은 `failed_versions`에 기록해 다시 받지 않습니다. 고친 뒤 **더 높은 번호**로 배포하세요.
- 화면이 멈추거나 검게만 나오고 종료되지 않는 오류는 자동으로 감지하지 못합니다.
- 검사 기록과 이미지는 앱 폴더 밖에 저장되므로 업데이트해도 유지됩니다.
- 초기 설치 후에는 `Desktop/bundle`에 새 빌드를 직접 복사하지 마세요. 런처 스크립트가 덮어써져 자동 업데이트가 끊깁니다.
- 업데이트 스크립트 자체는 자동으로 갱신되지 않습니다. 바뀌면 `setup_updater.sh`를 다시 실행합니다.

### 자동 업데이트를 해제하려면

```bash
systemctl --user disable --now mark4-update.timer
```

```bash
rm -r /home/cosmas/Desktop/bundle && mv /home/cosmas/Desktop/bundle.orig /home/cosmas/Desktop/bundle
```

`bundle.orig`는 초기 설치 당시의 앱입니다.
