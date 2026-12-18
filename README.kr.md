# Celestine Client

[English](README.md) | 한국어

Celestine Client는 [A Dance of Fire and Ice](https://store.steampowered.com/app/977950/A_Dance_of_Fire_and_Ice/)(ADOFAI)용 작은 모드 매니저입니다. 모드 로더([Celestine](https://github.com/PrismMods/Celestine), [MelonLoader](https://melonwiki.xyz/), [Unity Mod Manager](https://www.nexusmods.com/site/mods/21), [NeoUMM](https://github.com/modlist-org/NeoUMM))를 설치하고 모드를 관리합니다. 게임 2.x와 3.x 버전에서 쓸 수 있습니다. 앱 크기는 macOS 약 16 MB, Linux 약 8 MB입니다.

macOS와 Linux에서 게임 v3.x 이상의 기본 로더는 Celestine입니다.

> [!Note]
> Windows 지원은 현재 개발 중이며, 아직 Windows용 빌드는 제공되지 않습니다.

> [!Note]
> JipperResourcePack, PACL, BetterCalibration 등 JALib을 사용하는 모드는 macOS(Apple Silicon 포함)의 Celestine과 MelonLoader에서 지원됩니다.

## 기능

| 기능 | 설명 |
|---|---|
| 게임 실행 | 홈 탭에서 ADOFAI를 실행합니다. 로더 문제와 업데이트도 여기에 표시됩니다. Steam 없이도 실행할 수 있지만, 이때는 창작마당 탐색, 도전 과제, 클라우드 저장을 쓸 수 없습니다. |
| 모드 로더 | Celestine, MelonLoader, Unity Mod Manager, NeoUMM을 설치합니다. 나중에 바꿀 수 있고, 모드는 새 로더가 읽는 폴더로 옮겨집니다. |
| 모드 찾기 | modlist.org, TUF, 자체 `mods.json`의 모드를 한 목록에서 검색하고 분류, 정렬합니다. |
| 모드 설치와 제거 | 게임 버전에 맞는 파일을 골라 설치합니다. 여러 모드를 한 번에 끄거나 제거할 수 있습니다. 꺼 둔 모드의 파일과 설정은 그대로 남습니다. |
| 업데이트 | 모드를 하나씩 또는 한꺼번에 업데이트합니다. 이전 버전이나 베타로 바꿀 수도 있습니다. |
| 게임 버전 | 모드가 지금 게임 버전에서 되는지, 안 되면 어떤 버전이나 Steam 브랜치가 필요한지 표시합니다. 인스턴스 탭에서 Steam 브랜치(내 Steam 계정에 있으면 알파와 AWC 브랜치도)와, macOS에서는 이전 출시 버전으로 게임을 바꿀 수 있습니다. Steam이 로그인된 내 계정으로 직접 내려받으므로 따로 로그인하거나 휴대폰을 쓸 필요가 없습니다. 게임 파일은 저희가 올려 두지 않습니다. macOS에서는 내려받은 버전이 인스턴스로 남아 다시 쓸 수 있고, 인스턴스마다 모드, 보관된 모드, 로더와 해당 설정을 담은 프로필이 따로 있습니다. 저장 데이터는 공유됩니다. 편집으로 인스턴스의 모드와 로더를 관리하고, 프로필 복사로 이름을 붙인 사본을 만들 수 있습니다. 전환하기 전에 게임을 닫고 대기 중인 변경을 마쳐야 합니다. Steam이 실행 옵션을 바꾸려고 다시 시작될 수 있습니다. |
| 되돌리기 | 최근 변경을 보고 되돌립니다. 영구 삭제한 모드는 되돌릴 수 없습니다. |
| 게임 중 변경 | 게임이 켜져 있으면 변경은 게임을 닫은 뒤 적용됩니다. 앱에서 게임을 다시 시작할 수도 있습니다. |
| 문제 해결 | 빠진 로더 파일, 중복된 모드, 로더와 맞지 않는 모드 등을 찾고 고칠 수 있는 것은 고칩니다. 지난 실행에서 불러오지 못한 모드도 표시합니다. |
| 문제 보고 | 개인 정보를 뺀 로그와 설정 정보를 개발자에게 보냅니다. |
| 설정 | 언어, 라이트/다크 테마, 애니메이션 속도, 게임 중 앱 숨기기. Celestine이 있으면 로딩 화면과 시작할 때 메뉴 열기도 설정합니다. |
| 앱, 터미널, 커맨드 라인 | 셋 다 같은 모드와 로더를 관리합니다. 앱은 영어와 한국어를 지원합니다. |
| 플랫폼 | macOS 12 이상(Apple Silicon, Intel), Linux x64. 주로 Mac에서 테스트했으며, Linux는 Arch Linux에서 1차 테스트를 마쳤습니다. |

## Celestine

[Celestine](https://github.com/PrismMods/Celestine)은 직접 만든 ADOFAI 모드 로더이며 macOS와 Linux에서 쓸 수 있습니다.

- Unity Mod Manager 모드와 MelonLoader 모드를 하나의 `Mods` 폴더에서 함께 불러옵니다.
- 게임 내 메뉴(Ctrl + F10)에서 모든 모드와 설정을 보고, 모드를 켜고 끕니다.
- 게임을 시작할 때 어떤 모드를 불러오는 중인지 표시합니다.
- 모드를 시작하다 게임이 충돌하면 그 모드를 끕니다. 모드를 불러오지 못한 이유도 알려 줍니다.
- Apple Silicon에서 네이티브로 실행됩니다.

## 로더 비교

| | Celestine | MelonLoader | Unity Mod Manager | BepInEx 5 | NeoUMM |
|---|:-:|:-:|:-:|:-:|:-:|
| 다운로드 가능 | macOS, Linux | ✓ | ✓ | ✓ | ✓ |
| 다른 Unity 게임 지원 | X | ✓ | ✓ | ✓ | ✓ |
| UMM 모드 로드 | ✓ | 플러그인 | ✓ | 플러그인 | ✓ |
| MelonLoader 모드 로드 | ✓ | ✓ | X | 플러그인 | ✓ |
| BepInEx 플러그인 로드 | X | X | X | ✓ | ✓ |
| 게임 내 모드 메뉴 | ✓ | 플러그인 | ✓ | 플러그인 | ✓ |
| 게임에서 모드 켜기/끄기 | ✓ | X | ✓ | X | ✓ |
| 재시작 없이 모드 다시 불러오기 | ✓ | ? | ✓ | 플러그인 | ✓ |
| 게임에서 모드 업데이트 표시 | ✓ | ? | ✓ | ? | ✓ |
| 게임에서 모드 설치 | X | X | X | X | ✓ |
| 오류 추적 및 권장 조치 | ✓ | ? | X | ? | X |
| 메뉴에서 게임 재시작 | ✓ | X | X | X | X |
| Steam 없이 창작마당 레벨 사용 | ✓ | X | X | X | X |
| Apple Silicon 네이티브 | ✓ | 다음 버전 | 0.34.0 이상 | 5.4.23.6 이상 | ✓ |

- X: 지원 안 함. ?: 확인하지 못함.
- 플러그인: 별도 플러그인 필요. 일부는 오래되었습니다. BepInEx에서 UMM 모드를 불러오는 플러그인은 2019년 것이고, MelonLoader 모드용 플러그인은 MelonLoader 0.5.7을 지원합니다.
- 다시 불러오기는 이를 허용하는 모드에서만 됩니다.
- MelonLoader 0.7.3에는 Apple Silicon 빌드가 없습니다. 변경 내역에는 0.7.4부터 지원한다고 나와 있습니다.
- NeoUMM의 메뉴는 BepInEx 플러그인을 설정 없이 목록에만 표시합니다.

2026년 12월에 각 프로젝트의 코드, 릴리스, 문서를 확인했습니다.

## 다운로드

https://github.com/PrismMods/CelestineClient/releases/latest

- **macOS:** Apple Silicon(M1 이후) Mac은 `Installer-macos-apple-silicon.zip`, Intel 프로세서 Mac은 `Installer-macos-intel.zip`을 받으세요. **Apple 메뉴 > 이 Mac에 관하여**에 **칩**이 보이면 Apple Silicon, **프로세서**가 보이면 Intel입니다. 둘 다 `Celestine Client.app`이 들어 있습니다.
- **Linux (x64):** `Installer-linux.tar.gz`. 원하는 폴더에 압축을 풀고 `adofai-mod-installer/adofai_mod_installer`를 실행하세요. 처음 실행하면 앱 메뉴에 추가됩니다. GTK 3과 WebKitGTK 4.1이 필요합니다([요구 사항](#요구-사항) 참고).

## 커맨드 라인

`cmm` 명령어 설치:

```
curl -fsSL https://raw.githubusercontent.com/PrismMods/CelestineClient/main/cli/install.sh | bash
```

제거(설정을 유지하려면 `bash` 뒤에 `-s -- --keep-config`를 추가하세요. 모드 로더, 모드, 앱은 제거되지 않습니다):

```
curl -fsSL https://raw.githubusercontent.com/PrismMods/CelestineClient/main/cli/uninstall.sh | bash
```

| 명령어 | 설명 |
|---|---|
| `cmm install` | 기본 로더 설치 (이미 설치되어 있으면 상태 표시) |
| `cmm install --ml` / `--native` / `--rosetta` | MelonLoader / UMM 네이티브 / UMM Rosetta 설치 |
| `cmm install --celestine` | Celestine 설치 (macOS, Linux) |
| `cmm install --neoumm` | [NeoUMM](https://github.com/modlist-org/NeoUMM) 설치 (공식 릴리스에서 받은 자체 설치 프로그램 사용) |
| `cmm install --umm` | 기존 패치 방식으로 UMM 설치 (`--rosetta`와 같음, Apple Silicon Mac에서만 Rosetta 사용) |
| `cmm reinstall` | 현재 로더 재설치 |
| `cmm reinstall --<method>` | 다른 방식으로 재설치 |
| `cmm uninstall` | 로더 제거 |
| `cmm default [method]` | 기본 로더 확인 또는 설정 |
| `cmm status` | 게임, 로더, 모드 개수 확인 |
| `cmm doctor` (`--fix`) | 설치 상태 점검 (`--fix`는 가능한 문제를 해결) |
| `cmm list` / `-l` | 설치된 모드 목록 |
| `cmm search [text]` / `-s` | 모드 검색 (텍스트 없이 실행하면 모든 모드와 버전, 게임 버전 표시) |
| `cmm install --mod <mod>` / `mi` | 모드 설치 |
| `cmm mr <mod>` (`--keep`) | 모드 제거 (`--keep`은 설정 유지) |
| `cmm restore <name>` | `--keep`으로 제거한 모드를 다시 켜기 |
| `cmm upgrade` | 설치된 모든 모드 업그레이드 |
| `cmm upgrade <slug>` | 모드 하나 업그레이드 |
| `cmm history` | 되돌릴 수 있는 변경 목록 |
| `cmm revert <번호>` | 목록의 변경과 그 이후 변경 되돌리기 |
| `cmm pending` | 게임 종료를 기다리는 변경 표시 |
| `cmm pending apply` (`--wait` / `--restart`) | 대기 중인 변경 적용 (`--wait`는 게임이 종료될 때까지 대기, `--restart`는 게임 재시작) |
| `cmm pending clear` | 대기 중인 변경 취소 |
| `cmm quit` | 게임 종료 |
| `cmm failed` | 마지막 실행에서 불러오지 못한 모드 목록 |
| `cmm report` (`--note <text>`) | 문제 보고 전송 |
| `cmm update` | CLI, TUI, GUI 앱(응용 프로그램 폴더, Linux는 앱 메뉴에 있는 것)을 최신 릴리스로 업데이트 |
| `cmm auto-update [on\|off]` | 자동 업데이트 확인 또는 설정 (기본값은 켜짐: 하루에 한 번 명령 실행 전에 확인) |

`cmmtui`는 터미널 UI를 열고(`c`를 누르면 업데이트 확인), `cmmgui`는 앱을 엽니다. `-y`를 붙이면 확인 절차를 건너뜁니다. Linux(x64)에서는 Celestine, MelonLoader, NeoUMM, UMM(`--umm`)을 지원하며, UMM에는 `mono`와 `expect`가 필요합니다(예: `sudo apt install mono-complete expect`).

## 문제 보고

**문제 보고** 버튼은 다음 정보를 전송합니다.

- 작성한 내용과 Discord 이름(선택 사항)
- 앱 버전, 운영 체제, CPU 아키텍처
- 게임 버전과 폴더 경로, 로더, Steam 실행 옵션
- 비활성화된 모드를 포함한 설치된 모드와 대기 중인 변경
- 최근 변경 10개
- 최근 `Player.log`와 로더 로그

전송 전에 홈 폴더, 사용자 이름, Steam ID는 제거됩니다. **보낼 내용**에서 전송 전에 전체 보고서를 확인할 수 있습니다. 전송에 실패하면 **보고서를 파일로 저장**으로 파일을 저장해 다른 방법으로 전달할 수 있습니다.

## 참고 사항

- **비공식 프로젝트.** Celestine Client는 7th Beat Games가 만들지 않았으며, 7th Beat Games와 제휴 관계가 없습니다.
- **안정성.** 모드와 모드 로더는 게임 충돌이나 불안정을 일으킬 수 있습니다. 게임이 업데이트되면 모드 로더를 제거하고, 사용하는 모드가 새 버전을 지원할 때 다시 설치하시기 바랍니다. 문제가 생기면 모드 없이 실행해 보거나, 모드 로더를 다시 설치하거나, 모드 개발자에게 문의하시기 바랍니다.
- **AI 사용 비중 높음(Major AI use).** 이 프로젝트의 코드, 문구, 그래픽 상당 부분은 AI 도구로 작성되었습니다. 방향 설정, 검토, 테스트는 사람이 합니다.

## 요구 사항

- macOS 12 이상(Apple Silicon 또는 Intel), Steam으로 설치된 ADOFAI. 앱이 모든 Steam 라이브러리에서 게임을 찾으며, 찾지 못하면 앱에서 게임 폴더를 직접 선택할 수 있습니다.
- GTK 3과 WebKitGTK 4.1(2.40 이상)이 설치된 Linux x64: Debian과 Ubuntu는 `libwebkit2gtk-4.1-0`, Fedora는 `webkit2gtk4.1`, Arch는 `webkit2gtk-4.1`

Celestine Client는 주로 Mac에서 테스트했습니다. Linux(x64)는 Arch Linux에서 1차 테스트를 마쳤습니다.

`cmm` 명령어는 필요에 따라 `mono`, `expect`, `wget`을 설치합니다(macOS에서는 [Homebrew](https://brew.sh) 사용).

[추가 정보](INFO.kr.md)
