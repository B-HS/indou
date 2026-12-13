# Alt+Tab 동작 실기 검증 스크립트

`docs/bug/0007-alt-tab-order-and-background-quit.md` 검증에 쓴 보조 도구다. 실행하는 터미널에 Accessibility 권한이 필요하다. 합성 입력이 실제 창 전환·앱 종료를 일으키므로 다른 작업을 하지 않을 때 실행한다.

| 파일 | 용도 |
|------|------|
| `drive.swift` | ⌥Tab 합성. `tap [n]` 빠른 탭 n회, `close` 열고 W 로 닫은 뒤 Esc, `forcequit` 마지막 항목으로 가서 W 를 2.6초 간격으로 두 번, `hover` 커서를 화면 중앙에 둔 채 열고 0.9초 뒤 실제 이동 |
| `widinfo.swift` | 화면 z-order 순서의 창 id·소유 앱 출력. 인자로 창 id 를 주면 그 창만 |
| `axclose.swift` | pid 의 모든 창을 AX 닫기 버튼으로 닫아 창 없는 앱 상태를 만든다 |
| `act.swift` | pid 에 `activate` · `open` · `terminate` · `force` · `hide` 를 보내고 전후 전면 앱 출력 |
| `stubborn.swift` | 종료 요청을 거부하는 창 없는 regular 앱. 실행 파일 이름을 `힣StubbornTest` 로 두면 앱 엔트리 정렬에서 맨 뒤에 온다 |
| `scenario.sh` | 위 도구로 8개 시나리오를 순서대로 실행하고 Indou 로그와 대조할 값을 출력 |

## 실행 순서

1. 도구를 `swiftc -O <파일>.swift -o <스크래치 경로>/<이름>` 으로 빌드한다.
2. 설치본과 트리거가 겹치지 않도록 설정 사본에서 트리거를 ⌥Tab 으로 바꾸고 `disableNativeCmdTab` 은 현재 시스템 상태와 같게 둔다.
3. `scripts/build-app.sh debug` 로 만든 앱을 `open -n --env CFFIXED_USER_HOME=<설정 사본의 홈> .build/Indou.app` 으로 띄운다. 이 환경변수가 설정 파일 위치를 사본 쪽으로 돌린다.
4. `/usr/bin/log stream --level debug --predicate 'subsystem == "com.hyunseokbyun.indou"' > <로그 파일>` 을 띄운다. zsh 에서 `log` 는 셸 내장 명령이라 전체 경로를 써야 한다.
5. `scenario.sh <도구 경로> <로그 파일> <끝난 뒤 앞으로 되돌릴 앱의 bundle id>` 를 실행한다.
6. debug 인스턴스는 `kill -9` 로 끝낸다. 정상 종료하면 네이티브 ⌘Tab 을 다시 켜서 설치본의 설정과 어긋난다.
