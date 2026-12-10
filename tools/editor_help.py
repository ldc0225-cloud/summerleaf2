"""Short, in-editor guidance for the map editor's real workflow."""
from __future__ import annotations

MODE_HELP = {
    "MAP": (
        "맵 편집: 위에서 맵을 선택하고, 화면에서 오브젝트나 이벤트 박스를 선택하세요.",
        "NPC 맵 설정 → 기본설정에서 등장 조건과 멈췄을 때 자세를 정합니다.",
    ),
    "EVENT": (
        "이벤트 편집: 목록에서 스텝을 고르고 맵에서 동작 위치를 찍을 수 있습니다.",
        "여기에 보이는 위치는 배치 참고용입니다. 대기·분기·화면 연출은 Godot에서 확인하세요.",
    ),
    "FLOW": (
        "연결 보기: 오브젝트·NPC·박스가 어느 이벤트를 호출하는지 확인하는 화면입니다.",
        "이벤트 비교·수정은 F6으로 스튜디오를 열고 ‘검증’ 또는 ‘시각화’를 쓰세요.",
    ),
    "BASEBALL": (
        "야구 편집: 타격 위치와 점수 구역을 확인하고 S로 저장합니다.",
        "카메라나 타격 연출은 저장 후 Godot에서 야구장 입장 이벤트로 확인하세요.",
    ),
    "RACING": (
        "레이싱 편집: 코스 경로와 설정을 편집하고 S로 저장합니다.",
        "곡선 위 실제 주행과 화면 투영은 Godot 레이싱 입장 이벤트에서 확인하세요.",
    ),
}


def draw_map_help(screen, font, title_font, mode):
    import pygame

    w, h = screen.get_size()
    veil = pygame.Surface((w, h), pygame.SRCALPHA)
    veil.fill((12, 15, 22, 194))
    screen.blit(veil, (0, 0))
    panel = pygame.Rect(0, 0, max(220, min(770, w - 32)), max(180, min(310, h - 30)))
    panel.center = (w // 2, h // 2)
    pygame.draw.rect(screen, (28, 35, 50), panel, border_radius=10)
    pygame.draw.rect(screen, (91, 135, 174), panel, width=2, border_radius=10)
    x, y = panel.x + 19, panel.y + 15
    screen.blit(title_font.render("맵 에디터 사용 도움말", True, (250, 246, 235)), (x, y))
    y += 34
    lines = (*MODE_HELP.get(mode, MODE_HELP["MAP"]), "",
        "S 또는 Ctrl+S  저장하고 다음 도구를 열 준비를 합니다.",
        "F6  선택한 NPC·이벤트 박스·이벤트를 기존 Studio 창에서 엽니다.",
        "Shift+F5  스튜디오에서 선택한 장면만 Godot으로 검수합니다.",
        "두 편집기와 GitHub 동기화 중에는 같은 파일을 동시에 수정하지 마세요.",
        "", "F1 또는 Esc  닫기")
    for line in lines:
        if y + font.get_height() + 7 > panel.bottom:
            break
        screen.blit(font.render(line, True, (219, 230, 246)), (x, y),
                    area=pygame.Rect(0, 0, panel.width - 38, font.get_height() + 4))
        y += 23
