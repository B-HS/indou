# 0007 — Alt+Tab 처럼 전환되지 않음, 빨간 버튼으로 닫아도 앱이 남음

2026-12-13 · macOS 27.2(26B123) · 설치본 0.1.10 코드 대조 + 수정 debug 앱 실기

## 증상

- 트리거를 한 번 눌렀다 떼도 직전에 쓰던 창으로 가지 않는 경우가 많다. 두 창 사이 토글이 어긋난다.
- 스위처에서 빨간 버튼으로 닫은 앱이 창 없는 앱으로 목록 끝에 계속 남는다. 다시 빨간 버튼을 눌러도 안 꺼지는 앱이 있다.

재현 환경의 설정은 트리거 ⌘Tab, 네이티브 ⌘Tab 끔, `showBackgroundApps` 켬, `mouseHoverEnabled` 켬이다.

## 원인

| 구분 | 원인 | 확인 방법 |
|------|------|-----------|
| A | 창별 최근 사용 순서가 Indou 커밋과 앱 활성화만 반영했다. 클릭, Dock, ⌘`, 같은 앱 안의 창 전환은 기록되지 않았다 | 코드 대조 |
| B | Indou 로 한 번 포커스한 창은 그때의 스탬프가 앱 활성화 순서보다 항상 우선했다(`windowFocusOrder[id] ?? appActivationOrder[pid]`). 이후 그 창을 클릭으로 다시 써도 순서가 올라오지 않았다 | 코드 대조 |
| C | 앱이 활성화되면 그 앱의 스탬프 없는 창이 전부 같은 값으로 맨 앞에 올라왔고, 동률과 미기록 창의 순서는 Dictionary 순회 순서였다 | 코드 대조 |
| D | 스위처가 정지한 커서 아래에 뜨면 SwiftUI `onHover(true)` 가 마우스 이동 없이 발생한다. 이전 코드는 이 콜백에서 바로 선택을 바꿨다 | 실기: 패널 표시 25ms 뒤 커서 아래 셀(index 13)로 콜백 발생 |
| E | 첫 선택이 항상 목록 1번이었다. 데스크톱이나 창 없는 앱이 전면이면 현재 창이 목록에 없으므로 가장 최근 창(0번)을 건너뛰었다 | 코드 대조 |
| F | 창 없는 앱 엔트리를 고르면 `NSRunningApplication.activate()` 만 호출했다. 백그라운드 앱의 이 호출은 macOS 27 에서 무시된다 | 실기: `activate()` 는 `true` 를 반환하지만 전면 앱이 그대로 |
| G | 빨간 버튼은 창만 닫았고, 앱 엔트리의 빨간 버튼은 `terminate()` 한 번뿐이었다. 설계 문서의 "재요청 시 `forceTerminate()`" 는 구현돼 있지 않았다 | 실기: 종료 요청을 거부하는 창 없는 앱은 `terminate()` 뒤에도 살아 있음 |
| H | Animations 의 Summon delay 값이 어디에도 쓰이지 않았다 | 코드 대조 |

macOS 27 은 종료한 뒤에도 백그라운드에서 계속 도는 앱을 Dock 의 회색 점과 "Running in Background" 로 표시한다(Apple 지원 문서 125671). 창을 닫아도 앱이 남는 것 자체는 이전부터의 macOS 동작이다.

## 해결

- A·B·C: `WindowFocusTracker` 가 regular 앱마다 `AXObserver` 로 `kAXFocusedWindowChangedNotification` · `kAXMainWindowChangedNotification` 을 받고, 앱 활성화와 옵저버 등록 완료 시점에 그 앱의 포커스 창을 조회한다. 전면 앱의 변화만 `FocusHistory`(IndouKit)에 기록한다. 스위처를 열 때도 전면 앱의 포커스 창을 다시 맨 앞으로 기록한다.
- C: 포커스 기록이 없는 창은 `CGWindowListCopyWindowInfo` 의 화면 앞뒤 순서(`WindowState.stackingRank`), 그다음 창 id 로 정렬한다.
- 커밋 직후에는 선택한 창을 먼저 기록하고, 그 창의 포커스 보고가 오기 전 1초 동안 들어오는 다른 창 보고는 직전 활성화의 지연 도착으로 보고 버린다. 빠른 두 번째 트리거가 원래 창으로 돌아가게 하기 위해서다.
- D: 셀 호버를 `onContinuousHover` 로 받고, 패널 표시 시점의 커서 위치에서 3pt 이상 움직였을 때만 선택한다.
- E: `GridNavigator.initialIndex` 가 현재 창의 위치를 기준으로 계산한다. 현재 창이 목록에 없으면 정방향 첫 선택은 0번이다. 첫 선택은 실제 창 범위 안에서만 계산하므로 역방향으로 열어도 창 없는 앱 엔트리에 떨어지지 않는다.
- F: 앱 엔트리는 `NSWorkspace.openApplication(at:configuration:)` 으로 연다. Dock 클릭과 같이 앱이 앞으로 오고 창을 다시 연다.
- G: 스위처의 닫기(빨간 버튼, W, 우클릭 Close)가 그 앱의 마지막 창을 닫는 경우 창 대신 앱을 종료한다. `general.quitAppWhenLastWindowCloses`(기본 켬)로 끌 수 있고 Finder 는 제외한다. 종료 요청 후 2초가 지나도 살아 있고 화면에 창이 없는 앱에 다시 종료를 요청하면 `forceTerminate()` 한다. 화면에 창이 있으면 저장 확인 중일 수 있으므로 강제하지 않는다.
- H: 첫 표시를 트리거 시점부터 `summonDelayMs` 만큼 늦춘다. 그 전에 모디파이어를 떼면 패널 없이 전환한다.
- 이벤트 탭이 시스템에 의해 꺼졌다 켜지면 현재 모디파이어 상태로 `handleFlagsChanged` 를 다시 호출한다.

## 검증

debug 앱은 설치본과 겹치지 않게 별도 설정(트리거 ⌥Tab)으로 띄웠고, 입력은 `CGEventPost` 합성이다. 도구는 `docs/utils/alt-tab-behavior/` 에 있다.

| 시나리오 | 기대 | 로그 결과 |
|----------|------|-----------|
| 새로 실행한 Dictionary 뒤 Chess 활성화, 탭 1회 | 순서 `[Chess, Dictionary, …]`, Dictionary 로 전환 | `order=[5674, 5670, 1814, …] selected=1`, `commit wid=5670` |
| 바로 다시 탭 | 원래 창으로 복귀 | `current=1814 selected=1`, `commit wid=5569` |
| Indou 밖에서 Dictionary 활성화 후 탭 | 현재 창 Dictionary, Chess 로 전환 | `current=5565 selected=1`, `commit wid=5569` |
| Calculator 실행 후 탭 2회 | 세 번째 창 Dictionary | `current=5577`, `commit wid=5565` |
| 창 없는 앱이 전면일 때 탭 | 가장 최근 창(0번) | `current=0 selected=0`, `commit wid=5565` |
| Calculator 의 유일한 창을 W 로 닫기 | 앱 종료 | `quit pid=20207 force=false`, 프로세스 종료 |
| 정지한 커서 아래에 패널 표시 | 선택 유지 | 표시 25ms 뒤 호버 콜백 발생, 선택은 1번 유지 |
| 그 뒤 실제 마우스 이동 | 호버한 셀 선택 | index 13, 12 선택 |
| 종료를 거부하는 창 없는 앱을 2.6초 간격으로 두 번 닫기 | 두 번째에 강제 종료 | `force=false` 뒤 `force=true`, 프로세스 종료 |

- 표의 창 id 는 두 번의 실행에서 나온 값이다. 1차는 Chess 5569·Dictionary 5565·Calculator 5577, 2차는 Chess 5674·Dictionary 5670 이고 1814 는 Chrome 창이다. 첫 행과 강제 종료는 2차, 나머지는 1차 결과다.
- 첫 실행에서는 새로 실행한 앱의 창이 기록되지 않아 첫 시나리오가 Chrome 창으로 전환됐다. 옵저버 등록 완료 시점의 포커스 창 보고를 추가한 뒤 다시 실행한 결과가 위 표다.
- 사용자가 Chrome 안에서 창을 오간 변화(`wid=5187` → `wid=1814`)도 debug 인스턴스가 기록했다.
- `NSWorkspace.openApplication` 은 창 없는 Chess 를 앞으로 가져오고 창을 다시 열었다. `forceTerminate()` 는 종료를 거부하는 테스트 앱을 끝냈다. 둘 다 스위처 밖 프로브로 확인했다.
- `swift build`, `swift test` 13 suites·63 tests 통과, `scripts/build-app.sh debug` 서명 검증 통과.

## 남은 위험

- 실기 입력은 모두 합성 이벤트이고 debug 인스턴스의 트리거는 ⌥Tab 이었다. 실제 키보드의 ⌘Tab 사용은 사용자 확인이 필요하다.
- 테스트 부채는 `docs/quality-assurance/alt-tab-behavior.md` 에 있다.
