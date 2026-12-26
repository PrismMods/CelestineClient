# Celestine Client

[English](README.md) | 한국어

Celestine Client는 [A Dance of Fire and Ice](https://store.steampowered.com/app/977950/A_Dance_of_Fire_and_Ice/)(ADOFAI)용 모드 매니저입니다. 모드 로더([Celestine](https://github.com/PrismMods/Celestine), [MelonLoader](https://melonwiki.xyz/), [Unity Mod Manager](https://www.nexusmods.com/site/mods/21), [NeoUMM](https://github.com/modlist-org/NeoUMM))를 설치하고, 모드를 관리하고, 게임을 실행합니다. 앱, 터미널 메뉴, `cmm` 명령어로 사용할 수 있습니다.

**문서: [prismmods.github.io/celestine/docs](https://prismmods.github.io/celestine/docs/)**

게임 2.x와 3.x 버전을 지원하며, macOS 12 이상(Apple Silicon, Intel)과 Linux x64에서 실행됩니다. 주로 Mac에서 테스트했으며, Linux는 Arch Linux에서 1차 테스트를 마쳤습니다. Windows용 빌드는 아직 제공되지 않습니다.

## 설치

[최신 릴리스](https://github.com/PrismMods/CelestineClient/releases/latest)에서 파일을 내려받고 [설치 안내](https://prismmods.github.io/celestine/docs/install/)를 따르십시오. `cmm` 명령어는 [명령줄 설치](https://prismmods.github.io/celestine/docs/install/#install-the-command-line)와 [명령어 목록](https://prismmods.github.io/celestine/docs/cli/)을 참고하십시오.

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

## 소스에서 빌드

[INFO.kr.md](INFO.kr.md)를 참고하십시오.

## 참고 사항

- **비공식 프로젝트.** Celestine Client는 7th Beat Games가 만들지 않았으며, 7th Beat Games와 제휴 관계가 없습니다.
- **안정성.** 모드와 모드 로더는 게임 충돌이나 불안정을 일으킬 수 있습니다. 게임이 업데이트되면 모드 로더를 제거하고, 사용하는 모드가 새 버전을 지원할 때 다시 설치하시기 바랍니다. 문제가 생기면 모드 없이 실행해 보거나, 모드 로더를 다시 설치하거나, 모드 개발자에게 문의하시기 바랍니다.
- **AI 사용 비중 높음(Major AI use).** 이 프로젝트의 코드, 문구, 그래픽 상당 부분은 AI 도구로 작성되었습니다. 방향 설정, 검토, 테스트는 사람이 합니다.
