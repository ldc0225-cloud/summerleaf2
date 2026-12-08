"""Opt-in frame timings for the Android test build. No network or game-save access."""
import math
import os
import platform
import statistics
import time
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path


class PerfCapture:
    stages = frozenset(("bg", "obj_update", "obj_pool_sort", "obj_draw",
                        "screen_fx", "event", "rotate3d_bg", "present", "render_cpu", "flip"))
    max_samples = 7200

    def __init__(self, limit_seconds=60):
        self.limit_seconds = limit_seconds
        self.active = False
        self.stage_ms = {}

    def start(self, now=None):
        self.started = time.perf_counter() if now is None else now
        self.active = True
        self.samples = []
        self.previous = None
        self.stage_ms.clear()
        self.interruptions = 0

    def add_stage(self, name, ms):
        if name in self.stages:
            self.stage_ms[name] = self.stage_ms.get(name, 0.0) + ms

    def frame(self, now, context, *, paused=False):
        """Call after flip. Raw intervals include FPS pacing and are never clamped."""
        if paused:
            self.previous = None
        else:
            previous, self.previous = self.previous, (now, context)
            if previous is not None and previous[1] == context and now - self.started >= 1:
                dt = now - previous[0]
                if 0 < dt <= 2:
                    self.samples.append((context, dt * 1000.0, dict(self.stage_ms)))
                elif dt > 2:
                    self.interruptions += 1
        return now - self.started >= self.limit_seconds or len(self.samples) >= self.max_samples

    @staticmethod
    def _stats(values):
        values = sorted(values)
        return (statistics.median(values), values[math.ceil(len(values) * .95) - 1], values[-1])

    def finish(self, device):
        self.active = False
        if not self.samples:
            return ""
        groups = defaultdict(list)
        for context, interval, stage_ms in self.samples:
            groups[context].append((interval, stage_ms))
        lines = [
            "JjangGame performance log v1",
            f"UTC: {datetime.now(timezone.utc).isoformat(timespec='seconds')}",
            f"Device: {device}",
            "Build: perf-lite (no MP3) / visible-shear",
            "Frame interval: raw monotonic clock, flip to flip (includes pacing).",
            "First second, settings windows, context-change intervals, and gaps >2 s excluded.",
            f"Gaps >2 s excluded: {self.interruptions}",
            "present is included in render_cpu. flip is separate. Timings are in ms.",
        ]
        for context, rows in groups.items():
            intervals = [r[0] for r in rows]
            med, p95, worst = self._stats(intervals)
            total = sum(intervals)
            lines.extend((
                "",
                str(context),
                f"frames={len(rows)} seconds={total/1000:.2f} fps={len(rows)*1000/total:.2f}",
                f"frame_ms median={med:.2f} p95={p95:.2f} max={worst:.2f}",
                "over_budget " + " ".join(
                    f"{rate}fps={sum(v > 1000/rate for v in intervals)}/{len(rows)}"
                    for rate in (60, 30, 20)
                ),
            ))
            for stage in sorted(self.stages):
                vals = [ms[stage] for _, ms in rows if stage in ms]
                if vals:
                    a, b, c = self._stats(vals)
                    lines.append(f"{stage} n={len(vals)} median={a:.2f} p95={b:.2f} max={c:.2f}")
        return "\n".join(lines) + "\n"


def device_description(android):
    if android:
        try:
            from jnius import autoclass
            build = autoclass("android.os.Build")
            version = autoclass("android.os.Build$VERSION")
            return f"{build.MANUFACTURER} {build.MODEL} / Android API {version.SDK_INT}"
        except Exception:
            pass
    return f"{platform.system()} {platform.machine()}"


def _android_download(filename, content):
    from jnius import autoclass

    version = autoclass("android.os.Build$VERSION")
    if int(version.SDK_INT) < 29:
        raise RuntimeError("MediaStore Downloads requires Android 10")
    activity = autoclass("org.kivy.android.PythonActivity").mActivity
    resolver = activity.getContentResolver()
    downloads = autoclass("android.provider.MediaStore$Downloads")
    values_cls = autoclass("android.content.ContentValues")
    values = values_cls()
    values.put("_display_name", filename)
    values.put("mime_type", "text/plain")
    values.put("relative_path", "Download/")
    values.put("is_pending", "1")  # ContentValues.getAsInteger also accepts numeric strings.
    uri = resolver.insert(downloads.EXTERNAL_CONTENT_URI, values)
    if uri is None:
        raise OSError("Downloads provider could not create the file")
    try:
        stream = resolver.openOutputStream(uri, "w")
        if stream is None:
            raise OSError("Downloads provider could not open the file")
        try:
            writer = autoclass("java.io.OutputStreamWriter")(stream, "UTF-8")
            writer.write(content)
            writer.flush()
        finally:
            stream.close()
        values = values_cls()
        values.put("is_pending", "0")
        if resolver.update(uri, values, None, None) != 1:
            raise OSError("Downloads provider could not publish the file")
    except Exception:
        resolver.delete(uri, None, None)
        raise


def write_capture(content, android):
    """Return the saved location, or raise if no copy could be saved."""
    if not content:
        return None
    filename = datetime.now(timezone.utc).strftime("jjang-perf-%Y%m%d-%H%M%S-%f.txt")
    if android:
        try:
            _android_download(filename, content)
            return "downloads", filename
        except Exception as exc:
            print(f"[PERF_CAPTURE] Android export failed: {exc}")
    root = Path(os.environ.get("ANDROID_PRIVATE") or ".") if android else Path(".")
    folder = root / "logs"
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / filename
    path.write_text(content, encoding="utf-8")
    print(f"[PERF_CAPTURE] saved {path}")
    return ("private" if android else "local"), str(path)
