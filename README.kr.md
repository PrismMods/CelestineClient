# Celestine Client

ADOFAI용 모드 로더와 모드를 설치해 주는 작은 네이티브 앱입니다 (macOS 약 16 MB, Linux 약 8 MB).

[English](README.md) | 한국어

[A Dance of Fire and Ice](https://store.steampowered.com/app/977950/A_Dance_of_Fire_and_Ice/)용 Celestine(v3.x+ 기본 로더, 공개 다운로드가 나오기 전까지는 MelonLoader), [MelonLoader](https://melonwiki.xyz/), [Unity Mod Manager](https://www.nexusmods.com/site/mods/21) (UMM)의 가벼운 모드 매니저입니다. 레거시 Unity 2022 빌드 (v2.x)와 현재 Unity 6 빌드 (v3.x+) 모두를 지원합니다.

> [!Note]
> JALib을 필요로 하는 모드 (지퍼 리소스펙, PACL, BetterCalibration, 등)는 macOS의 MelonLoader에서 지원됩니다 (Apple Silicon 포함).

## 자동설치기 다운로드

https://github.com/sbrothers7/CelestineClient/releases/latest

- macOS: `Installer-macos.zip` (`Celestine Client.app`)
- Linux (x64): `Installer-linux.tar.gz`. 원하는 곳에 압축을 풀고 `adofai-mod-installer/adofai_mod_installer`를 실행하세요. 처음 실행하면 앱 메뉴에 추가됩니다. GTK 3과 WebKitGTK 4.1이 필요합니다 (요구 사항 참고).

## 커맨드 라인 (final)

```
curl -fsSL https://raw.githubusercontent.com/sbrothers7/CelestineClient/v3/cli/install.sh | bash
```

final을 제거하려면 (설정을 유지하려면 `bash` 뒤에 `-s -- --keep-config`를 붙이세요. 모드 로더, 모드, GUI 앱은 그대로 남습니다):

```
curl -fsSL https://raw.githubusercontent.com/sbrothers7/CelestineClient/v3/cli/uninstall.sh | bash
```

| 명령어 | 설명 |
|---|---|
| `cmm install` | 기본 로더 설치 (이미 설치되어 있으면 상태 표시) |
| `cmm install --ml` / `--native` / `--rosetta` | MelonLoader / UMM 네이티브 / UMM Rosetta 설치 |
| `cmm install --celestine` | Celestine 설치 (공개 다운로드가 없는 동안에는 게임 폴더에 있는 사본 사용) |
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
| `cmm upgrade` | 설치된 모든 모드 업그레이드 |
| `cmm upgrade <slug>` | 모드 하나 업그레이드 |
| `cmm update` | CLI, TUI, GUI 앱(응용 프로그램 폴더, Linux는 앱 메뉴에 있는 것)을 최신 릴리스로 업데이트 |
| `cmm auto-update [on\|off]` | 자동 업데이트 확인 또는 설정 (기본값은 켜짐: 하루에 한 번 명령 실행 전에 확인) |

`cmmtui`는 터미널 UI를, `cmmgui`는 Celestine Client 앱을 엽니다 (터미널 UI에서 `c`를 누르면 업데이트를 확인합니다). `-y`를 붙이면 확인을 건너뜁니다. Linux(x64)에서는 네이티브 빌드에서 Celestine, MelonLoader 또는 UMM(`--umm`)을 지원하며, UMM에는 `mono`와 `expect`가 필요합니다 (예: `sudo apt install mono-complete expect`).


## 문제 보고 버튼

문제 보고 버튼은 다음을 전송합니다:

- 작성한 내용과 선택 사항인 Discord 이름
- 앱 버전, OS, CPU 아키텍처
- 게임 버전과 폴더 경로, 로더, Steam 실행 옵션
- 설치된 모드 (비활성화된 모드 포함)와 대기 중인 작업
- 최근 변경 내역 10개
- 최근 `Player.log`와 로더 로그

전송하기 전에 홈 폴더, 사용자 이름, Steam ID는 가려집니다. 보내기를 누르기 전에 "보낼 내용"에서 모든 내용을 확인할 수 있습니다. 전송에 실패하면 "보고서를 파일로 저장"으로 파일로 보관해 다른 방법으로 전달할 수 있습니다.

## 알아 두세요

- **비공식 프로젝트.** Celestine Client 프로젝트는 7th Beat Games가 만들지 않았으며, 제휴 관계도 없습니다.
- **안정성.** 모드와 모드 로더는 게임을 튕기게 하거나 불안정하게 만들 수 있습니다. 게임이 업데이트되면 모드 로더를 제거하고, 사용하는 모드가 새 버전을 지원할 때 다시 설치하세요.
- **AI 사용 비중 높음(Major AI use).** 이 프로젝트의 코드, 문구, 그래픽 상당 부분을 AI 도구로 작성했습니다. 방향 결정, 검토, 테스트는 사람이 합니다.

## 요구 사항

- macOS 12 이상 (Apple Silicon 및 Intel), 기본 경로(`~/Library/Application Support/Steam/steamapps/common/A Dance of Fire and Ice`)에 설치된 Steam 버전 ADOFAI
- GTK 3과 WebKitGTK 4.1 (2.40 이상)이 있는 Linux x64: Debian/Ubuntu는 `libwebkit2gtk-4.1-0`, Fedora는 `webkit2gtk4.1`, Arch는 `webkit2gtk-4.1`

`cmm` 명령어는 필요한 `mono`, `expect`, `wget`을 자동으로 설치합니다 (macOS에서는 [Homebrew](https://brew.sh) 사용).

[추가 정보](INFO.kr.md)
