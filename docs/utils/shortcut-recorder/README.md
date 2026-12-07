# 단축키 레코더 실기 검증 스크립트

`docs/bug/0006-shortcut-recorder-cmd-tab.md` 검증에 쓴 보조 도구다. 실행하는 터미널에 Accessibility 권한이 필요하고, 합성 ⌘Tab 이 실제 앱·창 전환을 일으킬 수 있다.

| 파일 | 용도 | 사용 |
|------|------|------|
| `ax.swift` | Indou Settings 창 AX 트리 출력, 라벨로 요소 클릭. 클릭 좌표의 AX 요소가 Indou 가 아니면 중단 | `ax dump`, `ax click Shortcuts 0`, `ax click '⌘⇥' 0` |
| `seq.swift` | 사람 입력 간격의 ⌘Tab 합성. `repeat` 는 Tab 반복 keyDown 4회 추가 | `seq quick`, `seq repeat` |
| `symbolic-hotkey.swift` | 네이티브 ⌘Tab(id 1·2) 상태 조회·변경, 선택적으로 ⌘Tab 합성 | `symbolic-hotkey query`, `symbolic-hotkey disable post` |

빌드는 `swiftc -O <파일>.swift -o <스크래치 경로>/<이름>` 으로 하고, 실행 전 `~/Library/Application Support/com.hyunseokbyun.indou/settings.json` 을 백업한 뒤 끝나면 되돌린다.
