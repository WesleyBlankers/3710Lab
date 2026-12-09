import sys
from test_game import *
def dump(g, path):
    with open(path, "w") as f:
        for v in g.cpu.mem: f.write(format(v, "016b") + "\n")

g = Game(True); g.stop_spawner()
# live scene: play a little so that the ship/bullets come from the real code
g.step(RIGHT, 40)
g.step(BTN | UP, 3); g.step(0, 12); g.step(BTN, 1); g.step(0, 10)
g.put(5+8, 3, 150, 160, 1, a=0)             # large asteroid
g.put(5+9, 4, 420, 120, 2, a=1)             # medium
g.put(5+10, 5, 520, 260, 3, a=2)            # small
g.put(5+11, 9, 300, 230, 4, t=24, a=0)      # large explosion frame 1
g.put(5+12, 9, 560, 90, 7, t=10, a=1)       # medium explosion frame 2
g.put(5+13, 9, 60, 300, 8, t=24, a=2)       # small explosion frame 1
g.step(0, 1)
for i in (1, 2, 3):                        # lose one heart for the picture
    pass
g.cpu.mem[OBJ + 4*3] = 0
dump(g, "scene1.txt")
g.cpu.mem[G["STATE"]] = 1; g.step(0, 1)     # game over screen via real code path? (STATE set directly)
