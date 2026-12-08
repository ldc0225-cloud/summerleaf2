import ast, os, pathlib, subprocess, sys, time, statistics, random

ROOT = pathlib.Path(__file__).resolve().parents[1]
os.chdir(ROOT)
sys.path.insert(0, str(ROOT))
BASE = sys.argv[1] if len(sys.argv) > 1 else "e858827a83408444986ebc2fd15ae2396974592f"
os.environ['SDL_VIDEODRIVER']='dummy'; os.environ['SDL_AUDIODRIVER']='dummy'
import pygame
import engine, main
pygame.init(); pygame.display.set_mode((720,720))
def baseline(file, name, module):
 src=subprocess.check_output(['git','show',f'{BASE}:{file}']).decode()
 node=next(n for n in ast.parse(src).body if isinstance(n,ast.FunctionDef) and n.name==name)
 ctx=vars(module).copy()
 exec(compile(ast.Module(body=[node],type_ignores=[]),file,'exec'),ctx)
 return ctx[name],ctx
orig_present,_=baseline('main.py','_present_draw_surf_to_screen',main)
orig_scale,ctx=baseline('engine.py','get_cached_scaled_sprite',engine)
ctx['_sprite_cache_get']=lambda k:cache.get(k)
ctx['_sprite_cache_put']=lambda k,s:cache.__setitem__(k,s)
cache={}
rng=random.Random(524)
def frame(size,alpha=False):
 return pygame.image.frombytes(rng.randbytes(size[0]*size[1]*(4 if alpha else 3)),size,'RGBA' if alpha else 'RGB').convert_alpha() if alpha else pygame.image.frombytes(rng.randbytes(size[0]*size[1]*3),size,'RGB').convert()
pixels=lambda s:pygame.image.tobytes(s,'RGBA')
backend=pygame.transform.get_smoothscale_backend()
n=0
for wh in [(720,720),(720,630),(721,540),(640,480),(240,180)]:
 for vw,vh in [(max(1,wh[0]-7),max(1,wh[1]-9)),wh,(wh[0],wh[1]-20),(wh[0]-48,wh[1])]:
  for smooth in [False,True]:
   for alpha in [False,True]:
    main.CONFIG.update(_DISPLAY_FIT_ENABLED=True,_DISPLAY_SCALED_W=vw,_DISPLAY_SCALED_H=vh,_DISPLAY_OFFSET_X=(wh[0]-vw)//2,_DISPLAY_OFFSET_Y=(wh[1]-vh)//2,_DISPLAY_PRESENT_SMOOTH=smooth)
    src=frame((320,240),alpha); sa=pygame.Surface(wh); sb=pygame.Surface(wh)
    orig_present(sa,src,scale_factor=2,present_tmp=[None]); main._present_draw_surf_to_screen(sb,src,scale_factor=2,present_tmp=[None])
    assert pixels(sa)==pixels(sb),(wh,vw,vh,smooth,alpha,sa.get_pitch())
    n+=1
print('present parity',n)
pygame.transform.set_smoothscale_backend('GENERIC')
# Also use the portable backend to cover the non-SSE destination-pitch path.
for sw, sh in ((671, 509), (720, 540), (720, 220)):
    main.CONFIG.update(_DISPLAY_FIT_ENABLED=True,_DISPLAY_SCALED_W=sw,_DISPLAY_SCALED_H=sh,_DISPLAY_OFFSET_X=(720-sw)//2,_DISPLAY_OFFSET_Y=(630-sh)//2,_DISPLAY_PRESENT_SMOOTH=True)
    src=frame((320,240)); a=pygame.Surface((720,630)); b=a.copy()
    orig_present(a,src,scale_factor=2,present_tmp=[None])
    main._present_draw_surf_to_screen(b,src,scale_factor=2,present_tmp=[None])
    assert pixels(a)==pixels(b), 'portable smoothscale destination pitch'
pygame.transform.set_smoothscale_backend(backend)
items=[frame((w,h),a) for w,h in [(16,23),(43,51),(96,103)] for a in (False,True)]
n=0
for step in (0,.05):
 for smooth in (False,True):
  engine.CONFIG.update(SPRITE_SCALE_STEP=step,SPRITE_SCALE_SMOOTH=smooth)
  for img in items:
   for _ in range(150):
    z=rng.choice([1,1.2, .65, rng.uniform(.22,2.5)]); q=rng.choice([None,1,rng.uniform(.37,1.05)]); tilt=rng.choice([0,1,rng.random()])
    a=orig_scale(img,z,q,tilt);b=engine.get_cached_scaled_sprite(img,z,q,tilt)
    assert a.get_size()==b.get_size() and pixels(a)==pixels(b),(z,q,tilt,a.get_size(),b.get_size())
    n+=1
print('sprite parity',n)
for smooth in (False,True):
 main.CONFIG.update(_DISPLAY_FIT_ENABLED=True,_DISPLAY_SCALED_W=720,_DISPLAY_SCALED_H=540,_DISPLAY_OFFSET_X=0,_DISPLAY_OFFSET_Y=90,_DISPLAY_PRESENT_SMOOTH=smooth)
 for f in (orig_present,main._present_draw_surf_to_screen):
  sc=pygame.Surface((720,720)); src=frame((320,240)); buf=[None]; t=[]
  for i in range(300):
   p=time.perf_counter_ns(); f(sc,src,scale_factor=2,present_tmp=buf); t.append((time.perf_counter_ns()-p)/1e6)
  print('fit:',smooth,f is orig_present,round(statistics.median(t[30:]),4))

# Equal output geometry should not keep scaling the same source as camera tilt changes.
for f in (orig_scale, engine.get_cached_scaled_sprite):
    cache.clear()
    engine._SPRITE_SCALE_CACHE.clear()
    engine._SPRITE_SCALE_CACHE_MB = 0.0
    engine.CONFIG.update(SPRITE_SCALE_STEP=0,SPRITE_SCALE_SMOOTH=False)
    img = items[-1]
    t = time.perf_counter()
    for i in range(960):
        f(img, 1.21, .45 + i * .0005, 1.0)
    print("same geometry:", f is orig_scale, len(cache) + len(engine._SPRITE_SCALE_CACHE),
          round((time.perf_counter() - t)*1000, 2), "ms")
