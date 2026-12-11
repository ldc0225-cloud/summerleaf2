"""Make the quiet original placeholder WAVs (stdlib only).
Defaults to skipping every existing file, including user-recorded replacements.
"""
from array import array
from math import cos, exp, pi, sin
from pathlib import Path
from random import Random
import sys
import wave

RATE = 22050
OUT = Path(__file__).resolve().parents[2] / "assets/sounds/game_sfx"
# time, duration, start/end frequency, soft noise mix, relative amplitude
CUES = {
    "ui_select": [(0, .09, 440, 490, .05, 1)],
    "ui_close": [(0, .12, 420, 275, .07, 1)],
    "dialogue_next": [(0, .07, 540, 485, .04, 1)],
    "item_pickup": [(0, .12, 440, 470, .04, .8), (.08, .16, 640, 655, .03, 1)],
    "item_place": [(0, .13, 250, 145, .22, 1)],
    "bump": [(0, .17, 200, 95, .24, 1)],
    "splash": [(0, .35, 680, 145, .72, 1), (.07, .23, 540, 200, .53, .5), (.15, .22, 740, 280, .45, .25)],
    "water_drop": [(0, .14, 550, 230, .42, 1), (.08, .09, 460, 225, .35, .25)],
    "pour": [(0, .32, 780, 260, .86, .7), (.12, .38, 540, 195, .86, .8), (.27, .18, 690, 310, .65, .38)],
    "whoosh": [(0, .22, 180, 670, .68, 1)],
    "fish_bite": [(0, .13, 520, 750, .08, 1), (.09, .15, 725, 490, .15, .76)],
    "fish_tug": [(0, .15, 290, 440, .32, 1), (.10, .11, 410, 245, .25, .46)],
    "fish_catch": [(0, .19, 460, 170, .47, .85), (.10, .18, 515, 545, .03, .85), (.24, .24, 695, 695, .02, 1)],
    "fish_escape": [(0, .15, 570, 270, .38, .90), (.12, .16, 440, 220, .49, .64), (.24, .20, 380, 135, .63, .35)],
    "game_start": [(0, .14, 465, 465, .06, .8), (.105, .17, 620, 625, .04, 1)],
    "game_finish": [(0, .19, 392, 395, .03, .72), (.14, .21, 494, 495, .025, .86), (.29, .28, 587, 585, .02, 1)],
    "game_try_again": [(0, .18, 430, 425, .055, .76), (.13, .24, 350, 338, .03, 1)],
    "bat_hit": [(0, .13, 365, 154, .36, 1)],
    "weed_pull": [(0, .15, 225, 430, .63, 1)],
}


def generate(notes, rng):
    samples = [0.0] * (round(max(off + dur for off, dur, *_ in notes) * RATE) + 1)
    for off, dur, start, end, roughness, strength in notes:
        phase = noise = 0.0
        at = round(off * RATE)
        for i in range(round(dur * RATE)):
            t = i / RATE
            ratio = t / dur
            phase += 2 * pi * (start + (end - start) * ratio) / RATE
            noise += (rng.uniform(-1, 1) - noise) * .16
            fade_in = .5 - .5 * cos(pi * min(1, t / (.013 if roughness > .6 else .007)))
            envelope = fade_in * exp(-2.25 * ratio) * (.5 + .5 * cos(pi * ratio))
            tone = sin(phase) + .13 * sin(phase * 2.01)
            samples[at + i] += strength * envelope * ((1 - roughness) * tone + roughness * 2.0 * noise)
    scale = .54 * 32767 / max(abs(s) for s in samples)
    result = array("h", (round(s * scale) for s in samples))
    if sys.byteorder != "little":
        result.byteswap()
    return result.tobytes()


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for key, notes in CUES.items():
        path = OUT / (key + ".wav")
        if path.exists():
            continue
        with wave.open(str(path), "wb") as stream:
            stream.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
            stream.writeframes(generate(notes, Random(key)))


if __name__ == "__main__":
    main()
