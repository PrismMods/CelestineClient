# 추가 정보

## 설치 스크립트

Celestine Client는 Unity Mod Manager와 MelonLoader를 설치할 때 이 스크립트를 실행합니다. 직접 실행하면 Steam 실행 옵션은 설정되지 않습니다.

| 폴더 | 스크립트 |
|---|---|
| `macos/` | `umm.sh`, `umm-uninstall.sh`, `adofai-melonloader.sh`, `adofai-melonloader-uninstall.sh`. `adofai-umm*.sh`는 2.x 앱용입니다. |
| `linux/` | `adofai-umm.sh`, `adofai-melonloader.sh`와 각각의 제거 스크립트. 게임 폴더를 인자로 받습니다. |
| `windows/` | `adofai-melonloader.ps1`, `adofai-melonloader-uninstall.ps1`. 모든 Steam 라이브러리에서 게임을 찾습니다. |

MelonLoader 스크립트는 `UMMMods/`의 UMM 모드를 불러오는 UMMBridge도 설치합니다(macOS에서는 JALib 모드가 작동하도록 수정한 포크).

`macos/umm.sh`의 Unity Mod Manager 설치 방식은 다음과 같습니다.

- **게임 v2.x (Unity 2022):** Mono에서 UMM의 `Console.exe`로 `UnityEngine.CoreModule.dll`을 패치합니다. Apple Silicon에서는 게임의 arm64 슬라이스도 제거하여 Rosetta에서 실행되게 합니다. 제거 후 슬라이스를 복원하려면 Steam에서 게임 파일 무결성을 검사하십시오.
- **게임 v3.x (Unity 6):** [adof.ai/umm](https://adof.ai/umm)에서 Unity Mod Manager를 내려받고, Doorstop으로 `ADanceOfFireAndIce.app/umm-run.sh`를 거쳐 불러옵니다. Apple Silicon에서는 네이티브로 실행됩니다.

## 소스에서 빌드

```bash
# macOS: build/Celestine Client.app (두 백엔드를 모두 지정하면 유니버설)
app/macos/build.sh [--cmm-arm64 <path>] [--cmm-x64 <path>]

# Linux x64: build/Installer-linux.tar.gz (libgtk-3-dev libwebkit2gtk-4.1-dev 필요)
app/linux/build.sh --amm <path>

# 위에서 지정하는 백엔드 바이너리
cd cli && dart compile exe bin/cmm.dart -o <out>
```

빌드를 설치된 앱처럼 써 보려면(macOS, Apple Silicon): `app/macos/dev.sh test`가 단위 테스트, 빌드, 스모크 테스트를 거쳐 응용 프로그램 폴더의 Celestine Client 자리에 설치합니다(기존 앱은 보관). `app/macos/dev.sh restore`로 기존 앱을 되돌립니다.

## 모드 목록

앱과 `cmm`은 실행할 때 이 저장소의 [mods.json](mods.json)을 가져오므로, 파일을 수정하고 푸시하면 다시 빌드하지 않고 목록이 바뀝니다. 각 항목의 주요 필드는 다음과 같습니다.

| 필드 | 의미 | 기본값 |
|---|---|---|
| `id`, `slug` | 표시 이름과 커맨드 라인에서 쓰는 이름 | `slug`: `id`의 소문자 |
| `url` | 다운로드 | 필수 |
| `urlV2`, `urlMelon` | 게임 v2.x용, MelonLoader용 다운로드 | `url` |
| `v1`, `v2`, `v3` | 해당 게임 버전에서 제공 | `v2`, `v3`: `true`; `v1`: `v3`과 같음 |
| `jalib` | JALib 의존 모드: Celestine, NeoUMM 또는 macOS의 MelonLoader가 필요합니다. JALib이 직접 업데이트하므로 업그레이드 대상에서 제외됩니다. | `false` |
| `repo`, `asset` | `url`의 GitHub 저장소와 파일 이름 패턴(릴리스 목록에 사용) | 없음 |
