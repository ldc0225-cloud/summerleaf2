"""Measure one authored market path with Pygame's actual player/mask logic."""
from pathlib import Path
import copy
import json
import math
import os
import sys

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root))
os.chdir(root)
os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
os.environ.setdefault("SDL_AUDIODRIVER", "dummy")
import pygame
from data import CHAR_ASSETS, CONFIG
from engine import MaskWalkingCharacter

pygame.init()
pygame.display.set_mode((1, 1))
room = json.load(open("world_data.json", encoding="utf-8-sig"))["bg_jjangpu"]
mask = pygame.image.load(str(root / "assets" / "images" / "bg" / room["mask_img"])).convert_alpha()
p = MaskWalkingCharacter("summer_k", [720, 2000], copy.deepcopy(CHAR_ASSETS["summer_k"]))
p.set_new_target(850, 2000, mask, [], [])
ticks = int(CONFIG["FIXED_TIMESTEP_HZ"])
for _ in range(ticks):
    p.move(mask, [], [])
    pygame.time.delay(1)  # The asynchronous route planner has a millisecond budget.
walked = math.dist((720, 2000), p.pos)
print(f"PYGAME_PACE {walked:.2f} world px in {ticks} simulation ticks")
assert abs(walked - 75.0) <= 1.6, (walked, p.pos)
pygame.quit()
