import sys
import random
import sim

CODE_WORDS = sum(1 for l in open("program.mem"))
OBJ = 2048
G = dict(DB_STATE=2304, DB_LOCK=2305, LIVES=2306, STATE=2307, RNG=2308, SPAWN=2309, INVULN=2310, LOCK=2311)
BTN, RIGHT, LEFT, DOWN, UP = 1, 2, 4, 8, 16
SIZES = {1: 51, 2: 11, 3: 81, 4: 51, 5: 31, 7: 21, 8: 81, 9: None}


SUB_REV = False      # set by the runner: simulate a CPU whose SUB computes Rsrc - Rdest


class Game:
    def __init__(self, movi_signed=True, sub_reversed=None, memfile="game.mem"):
        if sub_reversed is None:
            sub_reversed = SUB_REV
        mem = sim.load_mem(memfile)
        self.cpu = sim.CPU(mem, CODE_WORDS, movi_signed, sub_reversed)
        self.cpu.r[15] = 0
        # run until the first FRAME so that reset_game has executed
        self.cpu.run_frame(0)
        self.sp_at_frame = self.cpu.r[15]
        self.frame = 0

    def step(self, periph=0, n=1):
        for _ in range(n):
            self.cpu.run_frame(periph)
            self.frame += 1
            assert self.cpu.r[15] == self.sp_at_frame, f"stack pointer drifted: {self.cpu.r[15]:#x}"
            self.check()

    def m(self, a):
        return self.cpu.mem[a]

    def g(self, name):
        return self.m(G[name])

    def obj(self, slot):
        b = OBJ + 4 * slot
        x, y = self.m(b + 1), self.m(b + 2)
        return dict(id=self.m(b), x=sim.sext16(x), y=sim.sext16(y), glyph=self.m(b + 3),
                    dx=sim.sext16(self.m(b + 104)), dy=sim.sext16(self.m(b + 105)),
                    t=self.m(b + 106), a=self.m(b + 107), base=b)

    def pool(self, ids):
        return [self.obj(s) for s in range(5, 25) if self.obj(s)["id"] in ids]

    def check(self):
        assert self.m(OBJ + 100) == 6, "EOF marker overwritten"
        for s in range(25):
            o = self.obj(s)
            assert o["id"] in (0, 1, 2, 3, 4, 5, 7, 8, 9), f"slot {s} has bad id {o['id']}"
            if o["id"]:
                assert o["glyph"] in self.glyph_addrs(), f"slot {s} has bad glyph address {o['glyph']}"
        assert 0 <= self.g("LIVES") <= 3
        assert self.g("RNG") != 0

    def glyph_addrs(self):
        return {self.m(2320 + i) for i in range(13)}

    def glyph_idx(self, addr):
        return [self.m(2320 + i) for i in range(13)].index(addr)

    def put(self, slot, id_, x, y, gidx, dx=0, dy=0, t=0, a=0):
        b = OBJ + 4 * slot
        mem = self.cpu.mem
        mem[b], mem[b + 1], mem[b + 2] = id_, x & 0xFFFF, y & 0xFFFF
        mem[b + 3] = mem[2320 + gidx]
        mem[b + 104], mem[b + 105] = dx & 0xFFFF, dy & 0xFFFF
        mem[b + 106], mem[b + 107] = t, a

    def clear_pool(self):
        for s in range(5, 25):
            self.cpu.mem[OBJ + 4 * s] = 0

    def stop_spawner(self):
        self.cpu.mem[G["SPAWN"]] = 60000


def ok(name):
    print("  PASS", name)


def run_all(movi_signed):
    print(f"    --- MOVI {'sign' if movi_signed else 'zero'}-extended ---")

    # ------------------------------------------------------------ boot
    g = Game(movi_signed)
    s0 = g.obj(0)
    assert (s0["id"], s0["x"], s0["y"]) == (1, 320, 420), s0
    assert g.glyph_idx(s0["glyph"]) == 10
    hearts = [g.obj(i) for i in (1, 2, 3)]
    assert [h["id"] for h in hearts] == [7, 7, 7]
    assert [(h["x"], h["y"]) for h in hearts] == [(20, 20), (46, 20), (72, 20)]
    assert all(g.glyph_idx(h["glyph"]) == 11 for h in hearts)
    assert g.obj(4)["id"] == 0 and g.glyph_idx(g.obj(4)["glyph"]) == 12
    assert g.g("LIVES") == 3 and g.g("STATE") == 0
    ok("boot: ship, 3 hearts, hidden banner, EOF marker")

    # ------------------------------------------------------------ movement
    g.stop_spawner()
    g.step(RIGHT, 10)
    assert g.obj(0)["x"] == 330, g.obj(0)
    g.step(LEFT | UP, 5)
    assert (g.obj(0)["x"], g.obj(0)["y"]) == (325, 415), g.obj(0)
    g.step(DOWN, 5)
    assert g.obj(0)["y"] == 420
    g.step(LEFT, 400)
    assert g.obj(0)["x"] == 25, g.obj(0)       # left clamp
    g.step(RIGHT, 700)
    assert g.obj(0)["x"] == 614, g.obj(0)      # right clamp
    g.step(UP, 500)
    assert g.obj(0)["y"] == 25, g.obj(0)       # top clamp
    g.step(DOWN, 700)
    assert g.obj(0)["y"] == 454, g.obj(0)      # bottom clamp
    ok("movement and screen clamping")

    # ------------------------------------------------------------ debouncing
    g = Game(movi_signed)
    g.stop_spawner()
    g.step(BTN, 60)                                  # hold for a full second
    bullets = g.pool({2})
    assert len(bullets) == 1, f"holding the button spawned {len(bullets)} bullets"
    ok("debounce: holding the button for 60 frames fires exactly 1 bullet")

    g = Game(movi_signed)
    g.stop_spawner()
    g.step(BTN, 10)
    g.step(0, 10)
    g.step(BTN, 10)
    assert len(g.pool({2})) == 2
    ok("debounce: release and press again fires a second bullet")

    g = Game(movi_signed)
    g.stop_spawner()
    for p in (BTN, 0, BTN, BTN, BTN, BTN, BTN, BTN, BTN, BTN):  # glitch inside the lockout, ends pressed
        g.step(p)
    assert len(g.pool({2})) == 1, len(g.pool({2}))
    ok("debounce: bounce within the 3 frame lockout fires 1 bullet")

    g = Game(movi_signed)
    g.stop_spawner()
    for p in (BTN, 0, BTN, 0, BTN, 0, 0, 0, 0, 0):             # bounce, settles released
        g.step(p)
    assert len(g.pool({2})) == 1, len(g.pool({2}))
    ok("debounce: bouncing press that settles released still fires only once")

    # ------------------------------------------------------------ bullet flight / freeing at top
    g = Game(movi_signed)
    g.stop_spawner()
    g.step(BTN)
    b = g.pool({2})[0]
    assert (b["x"], b["y"]) == (320, 420 - 36 - 0) or (b["x"], b["y"]) == (320, 380), b
    assert b["dy"] == -4 and g.glyph_idx(b["glyph"]) == 0
    y0, f0 = b["y"], g.frame
    while g.pool({2}):
        g.step(0)
        assert g.frame - f0 < 200
    frames = g.frame - f0
    assert 90 <= frames <= 100, frames           # (380 + 5) / 4 frames
    ok(f"bullet flies up 4 px/frame and its slot is freed at the top after {frames} frames")

    # ------------------------------------------------------------ bullet hits large asteroid
    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 3, 320, 200, 1, dx=0, dy=1, a=0)       # large asteroid straight above the ship
    g.step(BTN)
    for _ in range(80):
        g.step(0)
        if not g.pool({2}):
            break
    assert not g.pool({2}), "bullet should have been freed on impact"
    mediums = g.pool({4})
    expl = g.pool({9})
    assert len(mediums) == 2 and len(expl) == 1, (mediums, expl)
    assert sorted(m["dx"] for m in mediums) == [-1, 1 & 0xFFFF] or sorted(m["dx"] for m in mediums) == [-1, 1]
    assert all(g.glyph_idx(m["glyph"]) == 2 and m["a"] == 1 for m in mediums), mediums
    assert abs(mediums[0]["x"] - mediums[1]["x"]) == 56, mediums
    assert g.glyph_idx(expl[0]["glyph"]) == 4 and expl[0]["t"] > 12
    ok("bullet hits large asteroid: bullet freed, 2 medium asteroids + explosion")

    # explosion animation and cleanup
    frames_e = 0
    seen2 = False
    while g.pool({9}):
        g.step(0)
        frames_e += 1
        e = g.pool({9})
        if e and g.glyph_idx(e[0]["glyph"]) == 5:
            seen2 = True
        assert frames_e < 40
    assert seen2 and 20 <= frames_e <= 24, (seen2, frames_e)
    ok("explosion plays frame 1 then frame 2, then frees its slot")

    # ------------------------------------------------------------ chain: medium -> small -> gone
    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 4, 320, 200, 2, dx=0, dy=0, a=1)       # medium asteroid, stationary
    g.step(BTN)
    for _ in range(60):
        g.step(0)
        if not g.pool({2}):
            break
    smalls = g.pool({5})
    assert len(smalls) == 2 and all(g.glyph_idx(s["glyph"]) == 3 and s["a"] == 2 for s in smalls), smalls
    assert abs(smalls[0]["x"] - smalls[1]["x"]) == 28
    ok("bullet hits medium asteroid: 2 small asteroids")

    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 5, 320, 200, 3, dx=0, dy=0, a=2)       # small asteroid
    g.step(BTN)
    for _ in range(60):
        g.step(0)
        if not g.pool({2}):
            break
    assert not g.pool({5}) and not g.pool({3, 4}), "small asteroid must not split"
    assert len(g.pool({9})) == 1 and g.glyph_idx(g.pool({9})[0]["glyph"]) == 8
    ok("bullet hits small asteroid: it just explodes (no split)")

    # a bullet that misses (asteroid far to the side) is not consumed
    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 3, 100, 200, 1, a=0)
    g.step(BTN, 1)
    g.step(0, 30)
    assert len(g.pool({2})) == 1 and len(g.pool({3})) == 1
    ok("bullet passing beside an asteroid does not hit it")

    # ------------------------------------------------------------ explosion pieces do not collide
    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 9, 320, 300, 4, t=24, a=0)
    g.put(6, 2, 320, 300, 0, dy=-4)
    g.step(0)
    assert len(g.pool({2})) == 1
    ok("explosions are not hit by bullets")

    # ------------------------------------------------------------ asteroid leaves the screen
    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 3, 320, 500, 1, dy=2)
    n = 0
    while g.pool({3}):
        g.step(0)
        n += 1
        assert n < 100
    assert 20 <= n <= 30, n
    ok("asteroid is freed after leaving the bottom")
    g.put(5, 3, 0 - 80, 100, 1, dx=-2, dy=0)
    n = 0
    while g.pool({3}):
        g.step(0)
        n += 1
        assert n < 100
    ok("asteroid is freed after leaving the left side")

    # ------------------------------------------------------------ ship collision / lives
    g = Game(movi_signed)
    g.stop_spawner()
    g.put(5, 3, 320, 330, 1, dy=1, a=0)
    f = 0
    while g.g("LIVES") == 3:
        g.step(0)
        f += 1
        assert f < 200
    assert g.g("LIVES") == 2 and g.obj(3)["id"] == 0 and g.obj(2)["id"] == 7 and g.obj(1)["id"] == 7
    assert g.g("INVULN") > 80
    assert len(g.pool({3})) == 0 and len(g.pool({9})) == 1 and len(g.pool({4})) == 0, "ship-hit asteroid must be destroyed, not split"
    ok("ship hit: life lost, rightmost heart hidden, asteroid destroyed")

    # invulnerability: another asteroid straight onto the ship does nothing for a while
    g.put(6, 3, 320, 420, 1, dy=0, a=0)
    g.step(0, 10)
    assert g.g("LIVES") == 2
    blink = set()
    for _ in range(16):
        g.step(0)
        blink.add(g.obj(0)["id"])
    assert blink == {0, 1}, blink
    ok("invulnerability: no damage while blinking")
    while g.g("INVULN"):
        g.step(0)
    g.step(0, 2)
    assert g.g("LIVES") == 1 and g.obj(2)["id"] == 0 and g.obj(1)["id"] == 7
    ok("second hit after invulnerability: second heart hidden")

    # ------------------------------------------------------------ game over and restart
    while g.g("INVULN"):
        g.step(0)
    g.put(6, 3, int(g.obj(0)["x"]), int(g.obj(0)["y"]), 1, dy=0, a=0)
    g.step(0, 3)
    assert g.g("LIVES") == 0 and g.g("STATE") == 1
    assert g.obj(1)["id"] == 0 and g.obj(0)["id"] == 0 and g.obj(4)["id"] == 8
    ok("third hit: game over, ship hidden, banner shown")
    g.step(0, 30)
    assert not g.pool({9}), "explosions must finish animating during game over"
    g.step(BTN, 20)                                  # still locked out: held button must not restart
    assert g.g("STATE") == 1
    g.step(0, 100)
    assert g.g("STATE") == 1
    g.step(BTN, 1)
    assert g.g("STATE") == 0, "fire press after the lockout must restart"
    assert g.g("LIVES") == 3 and all(g.obj(i)["id"] == 7 for i in (1, 2, 3)) and g.obj(4)["id"] == 0
    assert g.obj(0)["id"] == 1 and (g.obj(0)["x"], g.obj(0)["y"]) == (320, 420)
    assert not g.pool({2, 3, 4, 5, 9})
    ok("game over: restart on a new fire press after the lockout; board reset")

    # ------------------------------------------------------------ pool full
    g = Game(movi_signed)
    g.stop_spawner()
    for s in range(5, 25):
        g.put(s, 3, 100 + 25 * (s % 20), 100, 1, dy=0, a=0)
    g.step(BTN, 5)
    assert not g.pool({2})
    assert g.m(OBJ + 100) == 6
    for s in range(5, 25):
        pass
    ok("pool full: firing is ignored, EOF marker intact")

    # ------------------------------------------------------------ spawner
    g = Game(movi_signed)
    g.step(0, 61)
    assert len(g.pool({3})) == 1, g.pool({3})
    a = g.pool({3})[0]
    assert 60 <= a["x"] <= 568 and a["y"] <= -40 + 2 and a["dy"] in (1, 2) and a["dx"] in (0, 1, 0xFFFF, -1), a
    ok(f"spawner: first large asteroid at x={a['x']} dx={a['dx']} dy={a['dy']} after 60 frames")

    # ------------------------------------------------------------ soak test with random input
    rnd = random.Random(1234)
    g = Game(movi_signed)
    held, restarts, maxbul, kills, losses = 0, 0, 0, 0, 0
    prev_lives, prev_state = 3, 0
    for f in range(12000):
        if f % 7 == 0:
            held = rnd.choice([0, 0, BTN, BTN | RIGHT, BTN | LEFT, UP, DOWN, RIGHT, LEFT, BTN | UP])
        # chase the nearest asteroid horizontally to provoke hits
        ast = g.pool({3, 4, 5})
        p = held
        if ast and rnd.random() < 0.7:
            tgt = min(ast, key=lambda o: abs(o["x"] - g.obj(0)["x"]))
            p = (p & ~(RIGHT | LEFT)) | (RIGHT if tgt["x"] > g.obj(0)["x"] else LEFT)
            p |= BTN if (f // 6) % 2 else 0
        g.step(p)
        maxbul = max(maxbul, len(g.pool({2})))
        if g.g("STATE") == 1 and prev_state == 0:
            restarts += 1
        if g.g("LIVES") < prev_lives:
            losses += 1
        prev_lives, prev_state = g.g("LIVES"), g.g("STATE")
    print(f"  soak: 12000 frames, max {g.cpu.max_frame_steps} instructions in one frame, "
          f"{losses} lives lost, {restarts} game overs, max {maxbul} bullets at once")
    ok("soak test: invariants held for 12000 frames")
    return g.cpu.max_frame_steps


if __name__ == "__main__":
    worst = 0
    for rev in (False, True):
        SUB_REV = rev
        for movi_signed in (True, False):
            print(f"=== SUB {'REVERSED (Rsrc - Rdest)' if rev else 'standard (Rdest - Rsrc)'} ===")
            worst = max(worst, run_all(movi_signed))
    print("max instructions in a frame:", worst)
