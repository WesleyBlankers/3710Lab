"""
Turns program.src.asm (local labels like ".loop:" and "Bcond NE, .loop")
into program.asm (plain numeric Bcond displacements) for assembler.py.

* Inserts a NOP after every LOAD (load-use / load-load hazard guard) unless the
  next instruction is already a NOP or a RET (RET pads itself).
* Computes each Bcond displacement from the *expanded* word counts, using the
  assembler's own expand_instruction()/build_return(), so it matches exactly.
"""
import re
import sys
import assembler as A

NOP_COMMENT = "load hazard guard"


def split_comment(raw):
    m = re.search(r"//|;", raw)
    if not m:
        return raw.rstrip(), ""
    return raw[:m.start()].rstrip(), raw[m.start():].rstrip()


def words_for(label_name, preserve, instr):
    up = instr.strip().upper()
    if up == "RET":
        return len(A.build_return(label_name, 0, preserve))
    parts = instr.replace(",", " ").split()
    if parts[0].upper() == "BCOND" and parts[-1].startswith("."):
        return 1        # becomes one numeric Bcond (the assembler would expand a symbol to 4 words)
    return len(A.expand_instruction(instr))


def localize(src_text):
    raw_lines = src_text.replace("\r", "").split("\n")

    # ---- group into functions --------------------------------------------
    # item kinds: ("text", raw) | ("label", name) | ("instr", code, comment, raw)
    funcs = []            # (name, preserve, [items])
    cur = None
    out_prefix = []       # comment/blank lines before first function
    for raw in raw_lines:
        code, comment = split_comment(raw)
        code = code.strip()
        if not code:
            (cur[2] if cur else out_prefix).append(("text", raw))
            continue
        if code.endswith(":"):
            if code.startswith("."):
                cur[2].append(("label", code[:-1]))
                continue
            parsed = A.parse_label(0, code)
            cur = (parsed[0], parsed[1], [("text", raw)])
            funcs.append(cur)
            continue
        cur[2].append(("instr", code, comment, raw))

    # ---- per function: insert NOPs after LOAD, compute offsets -----------
    out = list(l[1] for l in out_prefix)
    for name, preserve, items in funcs:
        # 1) hazard NOPs
        expanded = []
        for idx, it in enumerate(items):
            expanded.append(it)
            if it[0] == "instr" and it[1].split()[0].upper() == "LOAD":
                # find next instruction
                nxt = None
                for j in range(idx + 1, len(items)):
                    if items[j][0] == "instr":
                        nxt = items[j][1].split()[0].upper()
                        break
                    if items[j][0] == "label":
                        nxt = "LABEL"   # a branch target right after a LOAD: pad
                        break
                if nxt not in ("NOP", "RET"):
                    expanded.append(("instr", "NOP", "// " + NOP_COMMENT, None))
        items = expanded

        # 2) word offsets
        pos = 0
        positions = {}
        starts = []           # word index of each instr item
        for it in items:
            if it[0] == "label":
                positions[it[1]] = pos
                starts.append(None)
            elif it[0] == "instr":
                starts.append(pos)
                pos += words_for(name, preserve, it[1])
            else:
                starts.append(None)

        # 3) emit
        for it, st in zip(items, starts):
            if it[0] == "text":
                out.append(it[1].rstrip())
            elif it[0] == "label":
                continue
            else:
                code, comment = it[1], it[2]
                parts = code.replace(",", " ").split()
                if parts[0].upper() == "BCOND" and parts[2].startswith("."):
                    tgt = parts[2]
                    if tgt not in positions:
                        raise ValueError(f"{name}: undefined local label {tgt}")
                    disp = positions[tgt] - st
                    if not -128 <= disp <= 127:
                        raise ValueError(f"{name}: branch to {tgt} out of range ({disp})")
                    note = f"// -> {tgt}"
                    comment = note + ("  " + comment.lstrip("/ ").strip() if comment else "")
                    code = f"Bcond {parts[1]}, {disp}"
                line = "\t" + code
                if comment:
                    line = line.ljust(40) + comment
                out.append(line)
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    src = open(sys.argv[1]).read()
    open(sys.argv[2], "w").write(localize(src))
    print("wrote", sys.argv[2])
