# 짱겜 Godot 런타임

기존 짱겜을 보존한 채 옮기는 별도 Godot 4 프로젝트. 640×480 기준 카메라와 Compatibility 렌더러를 사용한다. 기본 2배 줌은 월드 320×240 범위를 1:1로 그리고, 2배 미만의 넓은 장면만 640×480으로 그린다. UI는 320×240 좌표를 유지한다. **Pygame의 `main.py`, `engine.py`, 에디터 저장 형식은 변경하지 않는다.**

## 실행 및 편집

- 맵·배치·충돌 구역은 기존 `editor.py`에서, 이벤트는 `studio.py`에서 편집한다. 원본은 저장소 루트의 `world_data.json`, `events.json`, `char_defs.json`, `object_defs.json`, `fishing_ponds.json`, `bullfrog_defaults.json`, `lotus_cross_defaults.json`, `swing_defaults.json`, `baseball_defaults.json`과 `assets/`이다. `godot_game/content/`는 빌드용 사본이라 직접 편집하지 않는다.
- 씬 전체를 그때그때 확인할 때는 원본을 읽는 Godot 실행 또는 Studio 미리보기를 사용한다. 편집한 파일을 기기 설치판에 넣으려면 새 APK가 필요하다. 조작·전투·미니게임 규칙처럼 JSON에 없는 기능은 Godot 런타임 코드가 담당한다.
- 저장소 루트에서 `godot --path godot_game`을 실행하면 배경/이벤트 파일을 기존 저장소에서 읽는다. 스테이징한 내용이 있다면 그 버전이 기본이다. 항상 최신 편집기 저장 파일을 읽으려면 `godot --path godot_game -- --source-tree`를 사용한다.
- 이벤트 Studio에서 기존 **F5**는 Pygame 재생, **Shift+F5**는 Godot 미리보기. Godot 경로를 찾지 못하면 `JJANG_GODOT_BIN`에 실행 파일 경로를 지정한다. 선택한 맵, 시작 좌표, 진행도 값이 전달된다. 미리보기는 Godot 본편 세이브를 읽지도 쓰지도 않는다.
- 필드 바닥을 터치하면 장애물을 피해 이동하고, 이벤트 박스에 들어가면 원본 버튼 아이콘이 표시된다. 박스나 아이콘을 터치하면 이벤트가 시작된다. 화면 방향키·A/B 버튼과 필드 직접 점프는 없다. 점프는 이벤트와 미니게임에서만 실행된다. 레이싱은 왼쪽·오른쪽 코스를 터치해 차선을 바꾼다.
- Godot판 세이브는 별도 `user://jjang-godot-save-v1.json`. Pygame판 저장 파일은 건드리지 않으며 아직 가져오기 기능은 없다. 설정에서 처음부터 다시 시작할 때 확인을 거치며, 이야기 진행만 초기화하고 미니게임 기록과 음악·화면 설정은 유지한다.
- **부드럽게 표현**은 320×240 화면 텍스처의 필터만 바꾼다. CPU의 픽셀 재보간은 하지 않는다. 타이틀과 인트로에서도 설정을 열어 ‘부드럽게 표현’과 성능 기록을 켤 수 있다. 기록은 앱 내부에 저장되며, 설정의 **최근 성능 기록 복사**로 채팅에 붙여 넣을 수 있다. 개발 실행 옵션 `--perf-auto`로 게임을 켤 때부터 기록할 수도 있다.

## 스테이징과 테스트 (APK 없이)

1. `python godot_game/tools/stage_content.py`로 편집기 원본을 읽어 Lite용 리소스 사본과 애니메이션 매니페스트를 만든다. `--full-audio`를 지정한 경우에만 MP3/Ogg를 포함한다.
2. `godot --headless --path godot_game --editor --import`로 정식 리소스를 임포트한다.
3. Linux 예시: `JJANG_GODOT_TEST_SAVE=/tmp/jjang-smoke-fresh.json godot --headless --fixed-fps 60 --path godot_game --script res://tests/runtime_smoke.gd`. 기존에 없던 임시 테스트 파일을 지정한다. 일반 실행의 세이브에 영향이 없다. 디스플레이가 있는 환경에서 `--headless`를 빼고 `JJANG_GODOT_SCREENSHOTS`에 존재하는 디렉터리를 지정하면 실제 화면 비교도 한다.

설치에 필요한 데이터가 실제 패키지에 들어가는지도 APK 없이 확인할 수 있다. 위의 스테이징 및 임포트 후 저장소 루트에서 다음을 실행한다. Android 프리셋을 쓰되 APK가 아니라 데이터 팩만 만든다.

```sh
out=$(mktemp -d)
project="$PWD/godot_game"
godot --headless --path "$project" --export-pack "Android Lite Preview" "$out/jjang-preview.pck"
cp "$project/tests/runtime_smoke.gd" "$out/"
(
  cd "$out" && JJANG_GODOT_REQUIRE_PACK=1 JJANG_GODOT_TEST_SAVE="$out/jjang-smoke-packed.json" \
    godot --headless --fixed-fps 60 --main-pack "$out/jjang-preview.pck" --script "$out/runtime_smoke.gd"
)
```

같은 방법으로 `tests/fishing_smoke.gd`를 실행하면 원본 낚시 구역, 선택 분기, 투척·입질·연타와 실패, 끝내기 및 동행 복귀를 확인한다.

같은 방법으로 `tests/bullfrog_smoke.gd`를 실행하면 연못 입장과 실전 조작, 반격, 원본 승리·패배 분기, 저장 및 중도 복귀를 확인한다. `tests/bullfrog_arena_smoke.gd`는 판정과 병렬 낙하 계획을 확인한다.

`tests/lotus_smoke.gd`는 연꽃잎 징검다리 양방향, 방향패드·클릭, 낙하 판정, 강가 저장 및 동행 복귀를 검증한다.

`tests/swing_smoke.gd`는 그네 탑승, 연타, 정점에서 누르고 떼는 점프, 자동 하차와 동행을 검증한다.

`tests/baseball_rules_smoke.gd`는 야구장 마스크·팬스·점수 구역을, `tests/baseball_smoke.gd`는 원본 입장부터 1인 기록, NPC 대결, 2인 번갈아·모아서, 스토리 승패·데모 재시작, 수비·포구·펜스, 난이도 저장과 퇴장을 검증한다.

`tests/race_path_smoke.gd`는 에디터의 기존 세 레이싱 경로에서 곡선의 위치와 방향, 코너 예측을 Pygame과 비교한다. `tests/mode7_smoke.gd`는 Mode 7 지면과 스프라이트의 좌표를 비교한다. 디스플레이 환경에서 `JJANG_MODE7_SCREENSHOT`을 지정하면 원본 서킷과 차선을 렌더링한다. `tests/race_drive_smoke.gd`는 자벌레 가속, 차선 이동·점유, 완주 시각을 검증한다. `tests/racing_smoke.gd`는 원본 입장 이벤트, 기록·경쟁 선택, 완주·기록 저장, 중도 취소와 원래 맵 복귀를 확인한다. `tests/race_extras_smoke.gd`는 원본 포인트와 난이도를 대상으로 아이템·날씨·청정 구간·슬립스트림·추돌을 검증한다.

`tests/one_tap_smoke.gd`는 원본 이벤트 박스와 오브젝트에 한 번 탭해 들어가는 흐름을, `tests/field_route_smoke.gd`는 터치 이동 경로를, `tests/restart_story_smoke.gd`는 격리 저장 파일의 재시작을 검증한다. `tests/cloud_shadows_smoke.gd`는 원본 구름 PNG가 밝은 구름이 아니라 어두운 그림자로 그려지는지, `tests/field_screen_fx_smoke.gd`는 실내 비네팅과 연못의 비가 맵 설정을 따르는지 확인한다.

`tests/npc_talk_smoke.gd`는 실제 짱푸·연못에서 NPC를 한 번 탭했을 때의 대화와 방향 전환, 대화 중 이동 일시정지, 연못의 결과별 대사를 확인한다.

`tests/zoom_detail_smoke.gd`는 실제 맵에서 타입별 축소 숨김, 줌 전환, 장식 애니메이션 중단·복구와 조작 대상 보호를 확인한다. 사용법은 [맵 에디터 안내](../EDITOR_MANUAL.md#46-npc오브젝트-설정-모달-초보자용-요약)의 **줌아웃할 때 작은 장식만 숨기기**를 참고한다.

Android용 프리셋은 별도 패키지 이름의 ARM64 미리보기다. 라이트 APK를 만들 때는 Android SDK·Godot 내보내기 템플릿과 같은 테스트용 서명 키를 사용한다. 이 브랜치는 Pygame APK 워크플로가 자동으로 돌지 않는 작업 브랜치다.

[현재 옮긴 범위와 남은 작업](../docs/godot-migration-status.md)
