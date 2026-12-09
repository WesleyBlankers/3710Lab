"""
Instruction-level simulator for the EECS 427 16-bit CPU, decoding the *assembled*
game.mem (so it tests exactly what goes into the BRAM).

Strict checks (raise AssertionError):
  * Bcond/JCOND with a condition other than UC must directly follow CMP/CMPI.
  * An instruction must not read a register loaded by the LOAD right before it.
  * Only EQ / NE / UC conditions are accepted.
  * Writes into the program area are errors.
"""
import re

MASK = 0xFFFF


def sext8(v):
    return v - 256 if v & 0x80 else v


def sext16(v):
    return v - 65536 if v & 0x8000 else v


def load_mem(path):
    mem = [0] * 65536
    addr = 0
    for ln in open(path).read().replace("\r", "").split("\n"):
        code = ln.split("//")[0].strip()
        if not code:
            continue
        if code.startswith("@"):
            addr = int(code[1:], 16)
            continue
        mem[addr] = int(code.replace("_", ""), 2)
        addr += 1
    return mem


class Halt(Exception):
    pass


class CPU:
    def __init__(self, mem, code_words, movi_signed=True, sub_reversed=False):
        self.mem = list(mem)
        self.r = [0] * 16
        self.pc = 0
        self.zero = False
        self.prev_cmp = False
        self.prev_load = None         # register loaded by the previous instruction
        self.code_words = code_words
        self.movi_signed = movi_signed
        self.sub_reversed = sub_reversed   # True: SUB Rsrc,Rdest computes Rsrc - Rdest (non-standard)
        self.periph = 0
        self.steps = 0
        self.frame_steps = 0
        self.max_frame_steps = 0
        self.frames = 0

    # ------------------------------------------------------------------
    def reads(self, w):
        """Registers read by instruction w (for the load-use check)."""
        op = w >> 12
        rd, rs = (w >> 8) & 15, w & 15
        ext = (w >> 4) & 15
        if w == 0 or (op == 0 and ext == 0b1100):
            return set()
        if op == 0:
            return {rd, rs} if ext != 0b1101 else {rs}          # MOV reads only src
        if op in (1, 2, 3, 5, 9, 0xB):
            return {rd}
        if op == 0xD:
            return set()
        if op == 8:
            if ext in (0b1111, 0b1010):
                return set()
            return {rd}                                         # LSHI
        if op == 4:
            if ext == 0:
                return {rs}                                     # LOAD
            if ext == 0b0100:
                return {rd, rs}                                 # STOR
            if ext == 0b1000 or ext == 0b1100:
                return {rs}                                     # JAL / JCOND
        return set()

    # ------------------------------------------------------------------
    def step(self):
        pc = self.pc
        w = self.mem[pc]
        r = self.r
        op = w >> 12
        rd, rs = (w >> 8) & 15, w & 15
        ext = (w >> 4) & 15
        imm = w & 0xFF
        self.steps += 1
        self.frame_steps += 1

        # hazard: previous LOAD result read right away
        if self.prev_load is not None and self.prev_load in self.reads(w):
            raise AssertionError(f"load-use hazard at pc={pc}: R{self.prev_load} read right after its LOAD")
        loaded = None
        is_cmp = False
        next_pc = pc + 1

        if w == 0:
            raise Halt(f"WAIT at pc={pc}")
        elif op == 0:
            if ext == 0b1100:
                pass                                           # NOP
            else:
                a, b = r[rd], r[rs]
                if ext == 0b0101:
                    r[rd] = (a + b) & MASK
                elif ext == 0b1001:
                    r[rd] = ((b - a) if self.sub_reversed else (a - b)) & MASK
                elif ext == 0b0001:
                    r[rd] = a & b
                elif ext == 0b0010:
                    r[rd] = a | b
                elif ext == 0b0011:
                    r[rd] = a ^ b
                elif ext == 0b1101:
                    r[rd] = b
                elif ext == 0b1011:                            # CMP Rsrc, Rdest
                    self.zero = ((a - b) & MASK) == 0
                    is_cmp = True
                else:
                    raise AssertionError(f"unsupported reg-reg ext {ext:04b} at pc={pc}")
        elif op == 1:
            r[rd] = r[rd] & imm
        elif op == 2:
            r[rd] = r[rd] | imm
        elif op == 3:
            r[rd] = r[rd] ^ imm
        elif op == 5:
            r[rd] = (r[rd] + sext8(imm)) & MASK
        elif op == 9:
            r[rd] = (r[rd] - sext8(imm)) & MASK
        elif op == 0xB:
            self.zero = ((r[rd] - sext8(imm)) & MASK) == 0
            is_cmp = True
        elif op == 0xD:
            r[rd] = (sext8(imm) & MASK) if self.movi_signed else imm
        elif op == 8:
            if ext == 0b1111:                                  # FRAME
                self.max_frame_steps = max(self.max_frame_steps, self.frame_steps)
                self.frame_steps = 0
                self.frames += 1
                self.pc = pc + 1
                self.prev_load = None
                self.prev_cmp = False
                return "FRAME"
            elif ext == 0b1010:                                # PERF
                r[12] = self.periph & MASK
            elif (ext >> 1) == 0:                              # LSHI
                n = w & 0x1F
                n = n - 32 if n & 0x10 else n
                r[rd] = ((r[rd] << n) & MASK) if n >= 0 else (r[rd] >> -n)
            else:
                raise AssertionError(f"unsupported shift ext {ext:04b} at pc={pc}")
        elif op == 4:
            if ext == 0b0000:                                  # LOAD
                r[rd] = self.mem[r[rs]]
                loaded = rd
            elif ext == 0b0100:                                # STOR
                a = r[rs]
                if a < self.code_words:
                    raise AssertionError(f"write into program area addr={a} at pc={pc}")
                self.mem[a] = r[rd]
            elif ext == 0b1000:                                # JAL
                tgt = r[rs]
                r[rd] = pc + 1
                next_pc = tgt
            elif ext == 0b1100:                                # JCOND
                cond = rd
                if self.cond_true(cond, pc):
                    next_pc = r[rs]
            else:
                raise AssertionError(f"unsupported special ext {ext:04b} at pc={pc}")
        elif op == 0xC:                                        # BCOND
            if self.cond_true(rd, pc):
                next_pc = (pc + sext8(imm)) & MASK
        else:
            raise AssertionError(f"unsupported opcode {op:04b} at pc={pc}")

        self.prev_load = loaded
        self.prev_cmp = is_cmp
        self.pc = next_pc
        return None

    def cond_true(self, cond, pc):
        if cond == 0b1110:
            return True
        if cond not in (0b0000, 0b0001):
            raise AssertionError(f"condition {cond:04b} not expected at pc={pc}")
        if not self.prev_cmp:
            raise AssertionError(f"conditional branch at pc={pc} does not directly follow CMP/CMPI")
        return self.zero if cond == 0 else not self.zero

    # ------------------------------------------------------------------
    def run_frame(self, periph, limit=2_000_000):
        """Runs until the next FRAME instruction is *reached* (one game frame)."""
        self.periph = periph
        n = 0
        while True:
            res = self.step()
            n += 1
            if res == "FRAME":
                return
            if n > limit:
                raise AssertionError("frame did not finish (infinite loop?)")
