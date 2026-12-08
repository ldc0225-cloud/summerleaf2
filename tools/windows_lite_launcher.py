"""Portable Windows launcher. All saves/logs remain beside the executable."""
import os
from pathlib import Path
import sys
import traceback


def run():
    root = Path(sys.executable).resolve().parent if getattr(sys, "frozen", False) else Path(__file__).resolve().parents[1]
    os.chdir(root)
    if not getattr(sys, "frozen", False):
        sys.path.insert(0, str(root))
    smoke = "--bundle-smoke-test" in sys.argv
    if smoke:
        sys.argv.remove("--bundle-smoke-test")
        os.environ["SDL_VIDEODRIVER"] = "dummy"
        os.environ["SDL_AUDIODRIVER"] = "dummy"
    logs = root / "logs"
    logs.mkdir(exist_ok=True)
    if sys.stdout is None or sys.stderr is None:
        stream = (logs / "launcher.log").open("w", encoding="utf-8", buffering=1)
        if sys.stdout is None:
            sys.stdout = stream
        if sys.stderr is None:
            sys.stderr = stream
    try:
        import main
        if smoke:
            _smoke(main, logs)
        else:
            main.main()
    except Exception:
        (logs / "launcher-error.log").write_text(traceback.format_exc(), encoding="utf-8")
        if smoke:
            raise SystemExit(1)
        raise


def _smoke(main, logs):
    import pygame
    from perf_capture import PerfCapture, write_capture

    assert not any(p.suffix.lower() == ".mp3" for p in Path("assets").rglob("*"))
    assert Path("world_data.json").is_file() and Path("events.json").is_file()
    assert Path("assets/images/bg/bg_jjangpu2.png").is_file()
    flip = pygame.display.flip
    frames = 0

    def capture_flip():
        nonlocal frames
        flip()
        frames += 1
        if frames == 40:
            pygame.image.save(pygame.display.get_surface(), str(logs / "smoke-frame.png"))
            pygame.event.post(pygame.event.Event(pygame.QUIT))

    pygame.display.flip = capture_flip
    main.main()
    assert frames >= 40
    capture = PerfCapture()
    capture.start(now=0)
    capture.frame(1.0, "windows-smoke")
    capture.frame(1.1, "windows-smoke")
    kind, path = write_capture(capture.finish("Windows x64 smoke test"), False)
    assert kind == "local"
    assert "p95=100.00" in Path(path).read_text(encoding="utf-8")
    (logs / "bundle-smoke-ok.txt").write_text(f"{frames} flips; no MP3; perf log saved\n", encoding="utf-8")


if __name__ == "__main__":
    run()
