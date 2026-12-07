# 0006 — 단축키 레코더에서 ⌘Tab 녹화 시 실제 화면 전환

2026-12-07 · macOS 27.2(26B123) 실기 A/B, 설치본 0.1.10 대 수정 debug 앱

## 증상

Settings → Shortcuts 에서 Trigger 칸을 눌러 "Type a shortcut…" 상태로 만든 뒤 ⌘Tab 을 누르면 다른 앱·창으로 실제 전환되고 원하는 단축키가 설정되지 않는다.

## 원인

녹화 중 `SwitcherController.handleKeyDown` 은 모든 키를 통과시키고, 녹화가 끝나는 즉시 전역 트리거 감지를 다시 연다. 이 구조에서 두 경로로 전환이 일어난다.

| 구분 | 조건 | 경로 | 결과 |
|------|------|------|------|
| A | "Disable native ⌘Tab while running" 꺼짐(기본값) | 통과된 ⌘Tab 을 Dock 의 symbolic hotkey(id 1·2)가 처리 | macOS 앱 전환, 레코더는 무장 상태로 남아 녹화 실패 |
| B | 설정과 무관 | 첫 Tab keyDown 이 녹화되면 `isRecordingShortcut=false`. ⌘를 누른 채 들어오는 Tab 반복 입력이나 두 번째 Tab 이 방금 녹화한 ⌘Tab 트리거와 일치 | Indou 스위처가 열리고 ⌘를 떼는 순간 커밋되어 다른 창으로 전환 |

B 는 키 반복이 빠를수록 잘 일어난다. 재현 환경은 `InitialKeyRepeat=15`(225ms), `KeyRepeat=2` 이다. 기존 트리거가 이미 ⌘⇥ 이면 녹화 결과가 같아 보여 "설정이 안 된다"로 인식된다.

## 해결

`Sources/Indou/Switcher/SwitcherController.swift`

- `isRecordingShortcut` 이 켜져 있는 동안 네이티브 ⌘Tab·⌘⇧Tab 을 `NativeHotkeyResolver` 로 일시 비활성화한다(A).
- 녹화가 끝날 때 트리거 모디파이어가 눌려 있고 이벤트 탭이 동작 중이면 `isAwaitingRecordedModifierRelease` 를 켠다. 이 동안 모디파이어가 있는 keyDown 은 삼키고 네이티브 ⌘Tab 도 계속 비활성화한다. `.flagsChanged` 로 모디파이어가 모두 떼어지거나 모디파이어 없는 keyDown 이 오면 해제하고 설정값을 다시 적용한다(B).
- 앱 종료 시 복원은 설정값 대신 실제로 비활성화해 둔 상태(`isNativeCommandTabSuppressed`)를 기준으로 한다. 녹화 중 종료해도 ⌘Tab 이 꺼진 채 남지 않는다.

## 검증

합성 키 입력은 `CGEventPost(.cghidEventTap)` 로 보냈고, 보조 스크립트는 `docs/utils/shortcut-recorder/` 에 있다. 클릭은 대상 좌표의 AX 요소가 Indou 창일 때만 실행한다.

| 실행 | 빌드 | 네이티브 ⌘Tab 끄기 | 입력 | 녹화 결과 | 전면 앱 | Indou 커밋 로그 |
|------|------|------|------|------|------|------|
| 1 | 0.1.10 | 켜짐 | ⌘Tab 빠르게 | ⌘⇥ 기록 | Indou 유지 | 없음 |
| 2 | 0.1.10 | 켜짐 | ⌘Tab + Tab 반복 4회 | ⌘⇥ 기록 | Spotify 로 전환 | `hold released → commit` |
| 3 | 0.1.10 | 꺼짐 | ⌘Tab 빠르게 | 미기록(무장 유지) | iTerm2 로 전환 | 없음 |
| 4 | 수정본 | 켜짐 | ⌘Tab + Tab 반복 4회 | ⌘⇥ 기록 | Indou 유지 | 없음 |
| 5 | 수정본 | 켜짐 | 녹화 후 일반 ⌘Tab | 해당 없음 | 스위처 동작 | `hold released → commit` |
| 6 | 수정본 | 꺼짐 | ⌘Tab + Tab 반복 4회 | ⌘⇥ 기록 | Indou 유지 | 없음 |

- 실행 6 에서 `CGSIsSymbolicHotKeyEnabled(1)` 은 녹화 전 `true`, 녹화 중 `false`, ⌘ 해제 후 `true` 였다.
- 같은 OS 에서 `CGSSetSymbolicHotKeyEnabled(1·2, false)` 가 실제 Dock 전환을 막는 것도 Indou 종료 상태 A/B 로 확인했다(켜짐: Chrome→Messages 전환, 꺼짐: 전환 없음).
- `swift build`, `swift test` 11 suites·53 tests 통과, `scripts/build-app.sh debug` 서명 검증 통과.
- `v0.2.0` 으로 prod 릴리스했다(`47f08dc`, release run `47798203042`).

## 남은 위험

- 실기 입력은 합성 이벤트로만 확인했다. 실제 키보드의 반복 입력은 사용자 확인이 필요하다.
- 테스트 부채는 `docs/quality-assurance/shortcut-recorder.md` 에 있다.
