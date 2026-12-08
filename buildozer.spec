[app]
title = Summerleaf2 Perf Test
package.name = summerleaf2perftest
package.domain = org.test
source.dir = .
source.include_exts = py,png,jpg,jpeg,ttf,otf,ttc,wav,mp3,json
# APK에 빌드용 레시피 폴더가 들어가지 않게 제외
source.exclude_dirs = p4a-recipes,.git,__pycache__,bin,.buildozer,tools,_corrupt_backup
# PC 전용 이야기 스튜디오 (PySide6). 게임에 Qt 를 넣지 않는다.
source.exclude_patterns = studio.py
version = 0.1
# Mode7 바닥 샘플: PC는 summerleaf_fast.pyd (native/summerleaf_fast.c).
# 모듈이 없으면 numpy, 안드로이드는 아직 numpy 없이 파이썬 픽셀 루프.
# numpy 패키징은 p4a에서 반복 실패 → requirements 에서는 제외.
# C 모듈의 안드로이드 .so 는 다음 빌드에서 native/ 를 넣기 전까지 폴백이다.
requirements = python3==3.10.12,hostpython3==3.10.12,pygame,sdl2_image,sdl2_mixer,sdl2_ttf,pyjnius
orientation = landscape
osx.kivy_version = 2.1.0
fullscreen = 1
android.archs = armeabi-v7a, arm64-v8a
android.allow_backup = True
android.ndk = 25b
# 네이티브 로딩 화면(SDL/p4a "Loading…"):
# - 이미지로 바꾸려면 PNG를 프로젝트에 두고 아래 주석을 해제·경로 수정 후 재빌드
#   예: assets/images/ui/presplash.png  (권장: 세로/가로 기기 모두 보이게 단순한 타이틀)
# presplash.filename = %(source.dir)s/assets/images/ui/presplash.png
# 이미지가 없을 때 / 레터박스 배경색
android.presplash_color = #000000
# Android RAM/캐시 튜닝: data.py 의 ANDROID_RAM_PROFILE_* (기본 3GB). 빌드 전 수정 후 재빌드.

[buildozer]
log_level = 2
warn_on_root = 1
