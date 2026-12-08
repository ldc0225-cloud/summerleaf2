"""Build the x64 portable Windows lite folder and a distributable ZIP."""
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TITLE = "JjangGame-Lite"
EXT = {".png", ".jpg", ".jpeg", ".ttf", ".otf", ".ttc", ".wav", ".json"}
CONFIG_FILES = (
    "world_data.json", "events.json", "char_defs.json", "object_defs.json",
    "save_data.json", "minigame_records.json", "ui.state.json", "ui_font_settings.json",
)
DIST = ROOT / "dist"
PACKAGE = DIST / TITLE


def main():
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    subprocess.run([
        sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean",
        "--onedir", "--windowed", "--contents-directory", ".",
        "--name", TITLE, "--paths", str(ROOT),
        str(ROOT / "tools/windows_lite_launcher.py"),
    ], cwd=ROOT, check=True)
    for src in (ROOT / "assets").rglob("*"):
        if src.is_file() and src.suffix.lower() in EXT:
            dst = PACKAGE / src.relative_to(ROOT)
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
    for name in CONFIG_FILES:
        shutil.copy2(ROOT / name, PACKAGE / name)
    (PACKAGE / "Read-me.txt").write_text(
        "짱겜 Windows 64비트 라이트 버전\n\n"
        "ZIP 전체를 압축 해제한 뒤 JjangGame-Lite.exe를 실행하세요.\n"
        "assets 폴더와 동봉된 파일은 EXE와 함께 그대로 두세요.\n"
        "MP3는 들어 있지 않습니다.\n"
        "성능 기록: 게임의 설정 → 성능 기록 시작 → 기록 끝내고 저장.\n"
        "기록 파일은 이 폴더의 logs/jjang-perf-*.txt입니다.\n",
        encoding="utf-8-sig",
    )
    smoke = DIST / "win-smoke"
    if smoke.exists():
        shutil.rmtree(smoke)
    shutil.copytree(PACKAGE, smoke)
    try:
        subprocess.run([str(smoke / (TITLE + ".exe")), "--bundle-smoke-test"],
                       cwd=DIST, check=True, timeout=30)
    finally:
        for name in ("launcher.log", "launcher-error.log", "runtime.log"):
            path = smoke / "logs" / name
            if path.is_file():
                print(name + ":\n" + path.read_text(encoding="utf-8", errors="replace")[-4000:])
    print((smoke / "logs/bundle-smoke-ok.txt").read_text(encoding="utf-8"))
    assert not any(p.suffix.lower() == ".mp3" for p in PACKAGE.rglob("*"))
    out = shutil.make_archive(str(DIST / "JjangGame-Lite-Windows-x64"), "zip", DIST, TITLE)
    print(f"{out} ({Path(out).stat().st_size} bytes)")


if __name__ == "__main__":
    main()
