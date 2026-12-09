"""
Compiler + assembler for the EECS 427 16-bit RISC processor.

Pipeline:
    program.asm --compiler()--> program_expanded.asm --assemble_program()--> program.mem

Calling convention
    R15 = stack pointer (grows downward)
    R14 = link register (JAL puts the address of the NEXT instruction here)
    R13 = scratch register used by CALL to build the 16-bit target address

    CALL f      ->  build address of f in R13, JAL R14, R13
    BCOND NE, f ->  build address of f in R13, JCOND NE, R13
    JCOND NE, f ->  build address of f in R13, JCOND NE, R13
    f prologue  ->  push R14, then push every register in f's preserve list
    f epilogue  ->  pop preserved registers (reverse order), pop R14, JCOND UC, R14
    main        ->  never returns; RET (or falling off the end) becomes WAIT (halt)
"""

import re
import sys

# ----------------------------------------------------------------------
# Configuration
# ----------------------------------------------------------------------
SP = "R15"            # stack pointer
LR = "R14"            # link register
SCRATCH = "R13"       # CALL scratch register

INIT_STACK = True     # main sets SP before running; set False if hardware does it
STACK_TOP = 0x0000    # first push lands at STACK_TOP - 1 (0x0000 wraps to 0xFFFF)
RESERVED_WORDS = 2048 # top of the address space reserved (not usable by code)

# Hazard guards for the return sequence (each pad is one WAIT = 1-cycle no-op).
# RET_PAD_BEFORE: WAITs before the epilogue's first LOAD. Guards a LOAD that
#                 directly follows another LOAD (e.g. function ends in LOAD).
# RET_PAD_AFTER:  WAITs between "LOAD R14" and "JCOND UC, R14" (load-to-use).
# Set both to 0 to get the original, unpadded epilogue.
RET_PAD_BEFORE = 1
RET_PAD_AFTER = 1

REGISTERS = {f"R{i}": i for i in range(16)}

# ----------------------------------------------------------------------
# ISA tables (taken from the EECS 427 ISA)
# ----------------------------------------------------------------------

# Opcode bits 15-12
OPCODESMSB = {
    # Register-register (opcode 0000, extension in bits 7-4)
    "ADD": 0b0000, "ADDU": 0b0000, "ADDC": 0b0000,
    "SUB": 0b0000, "SUBC": 0b0000, "MUL": 0b0000,
    "AND": 0b0000, "OR": 0b0000, "XOR": 0b0000,
    "MOV": 0b0000, "CMP": 0b0000, "WAIT": 0b0000,

    # Shifts
    "LSH": 0b1000, "ASHU": 0b1000, "LSHI": 0b1000, "ASHUI": 0b1000,

    # Immediate instructions
    "ANDI": 0b0001, "ORI": 0b0010, "XORI": 0b0011,
    "ADDI": 0b0101, "ADDUI": 0b0110, "ADDCI": 0b0111,
    "SUBI": 0b1001, "SUBCI": 0b1010, "CMPI": 0b1011,
    "MOVI": 0b1101, "MULI": 0b1110, "LUI": 0b1111,

    # Branch
    "BCOND": 0b1100,

    # Special (opcode 0100)
    "LOAD": 0b0100, "STOR": 0b0100, "LPR": 0b0100, "SPR": 0b0100,
    "SNXB": 0b0100, "ZRXB": 0b0100,
    "SCOND": 0b0100, "JCOND": 0b0100, "JAL": 0b0100,
    "TBIT": 0b0100, "TBITI": 0b0100,
    "DI": 0b0100, "EI": 0b0100, "EXCP": 0b0100, "RETX": 0b0100,
    "FRAME": 0b1000,
    "PERF": 0b1000,
    "NOP":  0b0000,
}

# Opcode extension, bits 7-4 (immediate-type instructions have none)
OPCODESLSB = {
    "WAIT": 0b0000,
    "AND": 0b0001, "OR": 0b0010, "XOR": 0b0011,
    "ADD": 0b0101, "ADDU": 0b0110, "ADDC": 0b0111,
    "SUB": 0b1001, "SUBC": 0b1010, "CMP": 0b1011,
    "MOV": 0b1101, "MUL": 0b1110,

    # Shifts: LSHI/ASHUI use bits 7-5 as the sub-opcode, bit 4 is the sign
    "LSH": 0b0100, "ASHU": 0b0110,
    "LSHI": 0b0000, "ASHUI": 0b0010,

    "LOAD": 0b0000, "LPR": 0b0001, "SNXB": 0b0010, "DI": 0b0011,
    "STOR": 0b0100, "SPR": 0b0101, "ZRXB": 0b0110, "EI": 0b0111,
    "JAL": 0b1000, "RETX": 0b1001, "TBIT": 0b1010, "EXCP": 0b1011,
    "JCOND": 0b1100, "SCOND": 0b1101, "TBITI": 0b1110,
    "FRAME": 0b1111,
    "PERF": 0b1010,
    "NOP":  0b1100,
}

COND_CODES = {
    "EQ": 0b0000, "NE": 0b0001, "CS": 0b0010, "CC": 0b0011,
    "HI": 0b0100, "LS": 0b0101, "GT": 0b0110, "LE": 0b0111,
    "FS": 0b1000, "FC": 0b1001, "LO": 0b1010, "HS": 0b1011,
    "LT": 0b1100, "GE": 0b1101, "UC": 0b1110, "NEVER": 0b1111,
}

# Mnemonic aliases
ALIASES = {"ALSH": "ASHU"}

# Instruction groups by operand layout
NO_OPERAND = {"WAIT", "DI", "EI", "RETX", "FRAME", "PERF", "NOP"}
REG_SRC_DEST = {  # OP Rsrc, Rdest  -> Rdest in bits 11-8, Rsrc in bits 3-0
    "ADD", "ADDU", "ADDC", "SUB", "SUBC", "MUL", "AND", "OR", "XOR",
    "MOV", "CMP", "LSH", "ASHU", "SNXB", "ZRXB",
}
IMMEDIATE = {     # OP Imm, Rdest -> 8-bit immediate in bits 7-0
    "ADDI", "ADDUI", "ADDCI", "SUBI", "SUBCI", "MULI",
    "ANDI", "ORI", "XORI", "MOVI", "LUI", "CMPI",
}
SHIFT_IMMEDIATE = {"LSHI", "ASHUI"}
FIELD_PAIR = {    # OP first, second -> first in bits 11-8, second in bits 3-0
    "LOAD",       # LOAD Rdest, Raddr
    "STOR",       # STOR Rsrc,  Raddr
    "LPR",        # LPR  Rsrc,  Rproc
    "SPR",        # SPR  Rproc, Rdest
}


# ----------------------------------------------------------------------
# Assembler
# ----------------------------------------------------------------------

def strip_comment(line):
    """Removes // and ; comments and surrounding whitespace."""
    return re.split(r"//|;", line)[0].strip()


def parse_register(reg_str):
    """Converts a register name to its number. Example: R4 -> 4"""
    clean = reg_str.strip(",").upper()
    if clean in REGISTERS:
        return REGISTERS[clean]
    raise ValueError(f"Invalid register: {reg_str}")


def parse_condition(text):
    cond = text.upper()
    if cond not in COND_CODES:
        raise ValueError(f"Unknown condition code '{text}'")
    return COND_CODES[cond]


def parse_immediate(text, low, high):
    value = int(text, 0)
    if not low <= value <= high:
        raise ValueError(f"Immediate {value} out of range ({low} to {high})")
    return value


def expect(mnemonic, operands, count):
    if len(operands) != count:
        raise ValueError(
            f"{mnemonic} expects {count} operand(s), got {len(operands)}"
        )


def encode_instruction(mnemonic, ops):
    """Returns the 16-bit machine word for one instruction."""
    msb = OPCODESMSB[mnemonic]
    lsb = OPCODESLSB.get(mnemonic, 0)

    # WAIT, DI, EI, RETX
    if mnemonic in NO_OPERAND:
        expect(mnemonic, ops, 0)
        return (msb << 12) | (lsb << 4)

    # OP Rsrc, Rdest
    if mnemonic in REG_SRC_DEST:
        expect(mnemonic, ops, 2)
        rsrc = parse_register(ops[0])
        rdest = parse_register(ops[1])
        return (msb << 12) | (rdest << 8) | (lsb << 4) | rsrc

    # OP Imm, Rdest (8-bit immediate)
    if mnemonic in IMMEDIATE:
        expect(mnemonic, ops, 2)
        imm = parse_immediate(ops[0], -128, 255) & 0xFF
        rdest = parse_register(ops[1])
        return (msb << 12) | (rdest << 8) | imm

    # LSHI / ASHUI Imm, Rdest (5-bit two's complement amount: sign + 4 bits)
    if mnemonic in SHIFT_IMMEDIATE:
        expect(mnemonic, ops, 2)
        imm5 = parse_immediate(ops[0], -15, 15) & 0x1F
        rdest = parse_register(ops[1])
        return (msb << 12) | (rdest << 8) | (lsb << 4) | imm5

    # LOAD / STOR / LPR / SPR
    if mnemonic in FIELD_PAIR:
        expect(mnemonic, ops, 2)
        first = parse_register(ops[0])
        second = parse_register(ops[1])
        return (msb << 12) | (first << 8) | (lsb << 4) | second

    # TBIT Roffset, Rsrc
    if mnemonic == "TBIT":
        expect(mnemonic, ops, 2)
        roffset = parse_register(ops[0])
        rsrc = parse_register(ops[1])
        return (msb << 12) | (rsrc << 8) | (lsb << 4) | roffset

    # TBITI Imm, Rsrc (offset 0 to 15)
    if mnemonic == "TBITI":
        expect(mnemonic, ops, 2)
        offset = parse_immediate(ops[0], 0, 15)
        rsrc = parse_register(ops[1])
        return (msb << 12) | (rsrc << 8) | (lsb << 4) | offset

    # BCOND cond, disp (8-bit two's complement displacement)
    if mnemonic == "BCOND":
        expect(mnemonic, ops, 2)
        cond = parse_condition(ops[0])
        disp = parse_immediate(ops[1], -128, 127) & 0xFF
        return (msb << 12) | (cond << 8) | disp

    # JCOND cond, Rtarget
    if mnemonic == "JCOND":
        expect(mnemonic, ops, 2)
        cond = parse_condition(ops[0])
        rtarget = parse_register(ops[1])
        return (msb << 12) | (cond << 8) | (lsb << 4) | rtarget

    # SCOND cond, Rdest
    if mnemonic == "SCOND":
        expect(mnemonic, ops, 2)
        cond = parse_condition(ops[0])
        rdest = parse_register(ops[1])
        return (msb << 12) | (rdest << 8) | (lsb << 4) | cond

    # JAL Rlink, Rtarget
    if mnemonic == "JAL":
        expect(mnemonic, ops, 2)
        rlink = parse_register(ops[0])
        rtarget = parse_register(ops[1])
        return (msb << 12) | (rlink << 8) | (lsb << 4) | rtarget

    # EXCP vector (0 to 15)
    if mnemonic == "EXCP":
        expect(mnemonic, ops, 1)
        vector = parse_immediate(ops[0], 0, 15)
        return (msb << 12) | (lsb << 4) | vector

    raise ValueError(f"Instruction format for '{mnemonic}' needs a custom handler.")


def assemble_line(line_num, line_text):
    """
    Translates one line of assembly into a 16-bit binary string such as
    '0101_0011_0100_0001'. Returns None for blank/comment-only lines.
    """
    line = strip_comment(line_text)
    if not line:
        return None

    parts = line.replace(",", " ").split()
    mnemonic = parts[0].upper()
    mnemonic = ALIASES.get(mnemonic, mnemonic)

    if mnemonic not in OPCODESMSB:
        raise ValueError(f"Line {line_num}: Unknown mnemonic '{mnemonic}'")

    try:
        machine_code = encode_instruction(mnemonic, parts[1:])
    except ValueError as error:
        raise ValueError(f"Line {line_num}: {error}") from None

    bin_str = format(machine_code, "016b")
    return f"{bin_str[0:4]} {bin_str[4:8]} {bin_str[8:12]} {bin_str[12:16]}"


def assemble_program(program, output_filename, source_lines=None):
    """
    Assembles the fully expanded program (list of (line_num, instruction))
    into one binary word per line. $readmemb accepts the underscores.
    """
    count = 0

    with open(output_filename, "w") as f:
        for address, (line_num, instruction) in enumerate(program):
            word = assemble_line(line_num, instruction)
            if word is None:
                continue

            # Comment: address, expanded instruction, and the source line it came from.
            comment = f"{address:04d}: {instruction}"
            if source_lines is not None:
                comment += f"    <- line {line_num}: {source_lines[line_num - 1].strip()}"

            f.write(f"{word} // {comment}\n")
            count += 1

    print(f"Successfully assembled {count} words into {output_filename}.")


# ----------------------------------------------------------------------
# Compiler
# ----------------------------------------------------------------------

def compiler(input_filename, output_filename):
    """
    Compiler Pipeline.
    """

    # 1. Read and clean source.
    source = read_file(input_filename)
    source = clean_source(source)

    # 2. Identify functions.
    labels = identify_labels(source)

    # 3. Expand pseudo-instructions, prologues and function returns.
    labels = expand_labels(labels)

    # 4. Assign function addresses.
    labels = assign_addresses(labels)

    # 5. Resolve tagged addresses.
    labels = resolve_addresses(labels)

    # 6. Generate final program.
    program = generate_program(labels, output_filename)

    # 7. Print final program.
    print("\nFinal Program:")

    for address, (line_num, instruction) in enumerate(program):
        print(f"{address:04d}: {instruction}")

    return labels, program


def read_file(file):
    """
    Reads a file and parses it into a list.
    """
    with open(file, "r") as f:
        lines = f.readlines()

    return lines


def clean_source(lines):
    """
    Removes whitespace and comments.
    """
    cleaned_lines = []

    for line_num, line in enumerate(lines, 1):

        # Remove comments and leading/trailing whitespace.
        line = strip_comment(line)

        # Ignore empty lines.
        if not line:
            continue

        # Preserve source line numbers for error reporting.
        cleaned_lines.append((line_num, line))

    return cleaned_lines


def identify_labels(source):
    """
    Identifies all labels denoted by a colon.

    Example,
        Function_Add2Numbers [R1, R2, R4, R10]:

    The label would be "Function_Add2Numbers" and the preservation list
    would be R1, R2, R4, R10
    """

    labels = {}
    current_label = None

    for line_num, line in source:

        label = parse_label(line_num, line)

        if label is not None:
            label_name, registers = label

            if label_name in labels:
                raise ValueError(f"Duplicate label '{label_name}' on line {line_num}")

            labels[label_name] = {
                "line": line_num,
                "preserve": registers,
                "instructions": []
            }

            current_label = label_name

        elif current_label is not None:
            labels[current_label]["instructions"].append((line_num, line))

        else:
            raise ValueError(f"Line {line_num}: instruction outside of any label")

    return labels


def parse_label(line_num, line):
    """
    Parses a label's name and preservation list.
    Returns None if the line is not a label.
    """

    if not line.endswith(":"):
        return None

    # Remove the colon
    line = line[:-1].strip()

    # Check whether the label has a register preservation list
    if "[" in line and "]" in line:
        label_name, register_list = line.split("[", 1)

        label_name = label_name.strip()
        register_list = register_list.replace("]", "").strip()

        # Convert comma-separated registers into a list
        registers = [
            reg.strip().upper()
            for reg in register_list.split(",")
            if reg.strip()
        ]

        for reg in registers:
            if reg not in REGISTERS:
                raise ValueError(f"Line {line_num}: invalid register '{reg}' in preserve list")

    else:
        label_name = line.strip()
        registers = []

    if not re.fullmatch(r"\w+", label_name):
        raise ValueError(f"Line {line_num}: invalid label name '{label_name}'")

    return label_name, registers


def expand_labels(labels):
    """
    Loop through each label and expand its instructions.
    """

    expanded = {}

    for label_name, label_data in labels.items():
        expanded[label_name] = expand_label(label_name, label_data)

    return expanded


def load_constant(register, value):
    """
    Returns instructions that load a 16-bit constant into a register.
    MOVI/ORI are zero extended, so the low byte is safe to OR in.
    """
    value &= 0xFFFF

    if value <= 0xFF:
        return [f"MOVI {value}, {register}"]

    sequence = [f"MOVI {value >> 8}, {register}", f"LSHI 8, {register}"]

    if value & 0xFF:
        sequence.append(f"ORI {value & 0xFF}, {register}")

    return sequence


def build_return(label_name, line, preserve):
    """
    Returns the instructions for a function return.
    main halts; every other function restores its registers and jumps back.
    """

    if label_name == "main":
        return [(line, "WAIT")]

    sequence = []

    # Let any LOAD issued by the function body finish before we start popping.
    for _ in range(RET_PAD_BEFORE):
        sequence.append((line, "NOP"))

    # Restore preserved registers (reverse order of the pushes).
    for register in reversed(preserve):
        sequence.append((line, f"LOAD {register}, {SP}"))
        sequence.append((line, f"ADDI 1, {SP}"))

    # Restore return address and jump back to the caller.
    sequence.append((line, f"LOAD {LR}, {SP}"))
    sequence.append((line, f"ADDI 1, {SP}"))

    for _ in range(RET_PAD_AFTER):
        sequence.append((line, "NOP"))

    sequence.append((line, f"JCOND UC, {LR}"))

    return sequence


def is_return(instruction):
    return instruction.strip().upper() == "RET"


def expand_label(label_name, label):
    """
    Expands each pseudo-instruction in the function body.
    Adds the prologue (save return address + preserved registers)
    and expands every RET into the matching epilogue.
    """

    line = label["line"]
    preserve = label["preserve"]
    instructions = label["instructions"]

    expanded_instructions = []

    if label_name == "main":
        # main has no caller: set up the stack, nothing to save.
        if INIT_STACK:
            for instruction in load_constant(SP, STACK_TOP):
                expanded_instructions.append((line, instruction))
    else:
        # Save return address first so it is the last thing popped.
        expanded_instructions.append((line, f"SUBI 1, {SP}"))
        expanded_instructions.append((line, f"STOR {LR}, {SP}"))

        # Save preserved registers.
        for register in preserve:
            expanded_instructions.append((line, f"SUBI 1, {SP}"))
            expanded_instructions.append((line, f"STOR {register}, {SP}"))

    # Expand function instructions.
    ended_with_return = False

    for line_num, instruction in instructions:

        if is_return(instruction):
            expanded_instructions.extend(build_return(label_name, line_num, preserve))
            ended_with_return = True
            continue

        for expanded_instruction in expand_instruction(instruction):
            expanded_instructions.append((line_num, expanded_instruction))

        ended_with_return = False

    # A function that does not end with RET still gets a return/halt.
    if not ended_with_return:
        expanded_instructions.extend(build_return(label_name, line, preserve))

    return {
        "line": line,
        "preserve": preserve,
        "instructions": expanded_instructions
    }


def expand_instruction(instruction):
    """
    Expands pseudo-instructions into equivalent base instructions.

    MOVI constants outside [-128, 127] are expanded into a 16-bit
    constant load. Symbolic BCOND/JCOND targets are expanded into
    absolute conditional jumps through SCRATCH.
    """

    # Separate opcode and operands.
    parts = instruction.strip().split(maxsplit=1)

    pseudo = parts[0].upper()
    operands = parts[1] if len(parts) > 1 else ""

    # Parse operands.
    args = [arg.strip() for arg in operands.split(",") if arg.strip()]

    # Default: retain the original instruction.
    expanded = [instruction]

    # -----------------------------------
    # Pseudo-instruction replacements
    # -----------------------------------

    if pseudo == "MOVI":
        if len(args) != 2:
            raise ValueError(f"Invalid MOVI instruction: {instruction}")

        # Keep values that fit the signed 8-bit immediate. Larger 16-bit
        # constants are assembled from their upper and lower bytes.
        try:
            value = int(args[0], 0)
        except ValueError:
            # Tagged operands (for example label(HIGH)) are generated by
            # CALL/branch expansion and must not be expanded again.
            value = None

        if value is not None and not -128 <= value <= 127:
            if not -32768 <= value <= 65535:
                raise ValueError(
                    f"MOVI constant {value} is outside the 16-bit range "
                    "(-32768 to 65535)"
                )

            value &= 0xFFFF
            register = args[1]
            high = (value >> 8) & 0xFF
            low = value & 0xFF

            expanded = [
                f"MOVI {high}, {register}",
                f"LSHI 8, {register}",
            ]
            if low:
                expanded.append(f"ORI {low}, {register}")

    elif pseudo in {"BCOND", "JCOND"}:
        if len(args) != 2:
            raise ValueError(f"Invalid {pseudo} instruction: {instruction}")

        condition, target = args

        # A register target is already a real JCOND. A numeric BCOND
        # displacement is also a real instruction and stays unchanged.
        is_register = target.upper() in REGISTERS
        is_numeric = False
        try:
            int(target, 0)
            is_numeric = True
        except ValueError:
            pass

        if pseudo == "JCOND" and is_register:
            pass
        elif pseudo == "BCOND" and is_numeric:
            pass
        else:
            # Long conditional transfer: construct the absolute target in
            # R13, then use the processor's register-target conditional jump.
            # This avoids the signed 8-bit BCOND displacement limitation.
            expanded = [
                f"MOVI {target}(HIGH), {SCRATCH}",
                f"LSHI 8, {SCRATCH}",
                f"ORI {target}(LOW), {SCRATCH}",
                f"JCOND {condition}, {SCRATCH}",
            ]

    elif pseudo == "CALL":
        if len(args) != 1:
            raise ValueError(f"Invalid CALL instruction: {instruction}")

        target = args[0]

        # Build the absolute function address, then link and jump.
        expanded = [
            f"MOVI {target}(HIGH), {SCRATCH}",
            f"LSHI 8, {SCRATCH}",
            f"ORI {target}(LOW), {SCRATCH}",
            f"JAL {LR}, {SCRATCH}",  # JAL stores the next PC in LR (R14).
        ]

    # Add additional pseudo-instructions here, for example:
    #
    # elif pseudo == "EXAMPLE":
    #     operand1, operand2 = args
    #     expanded = [
    #         f"ADD {operand1}, {operand2}",
    #     ]

    return expanded


def assign_addresses(labels):
    """
    Assigns memory addresses to each function based on its
    expanded instruction count.

    The function labeled 'main' always begins at PC = 0.
    """

    if "main" not in labels:
        raise ValueError("Missing 'main' function.")

    address = 0

    # Ensure main is always first.
    ordered_labels = ["main"] + [
        name for name in labels if name != "main"
    ]

    for label_name in ordered_labels:

        label = labels[label_name]

        label["address"] = address

        function_size = len(label["instructions"])

        print(f"Function '{label_name}': "
              f"Address = {address}, Size = {function_size} words")

        address += function_size

    if address > (65536 - RESERVED_WORDS):
        raise ValueError("Program exceeds reserved address space.")

    return labels


TAG_PATTERN = re.compile(r"(\w+)\((HIGH|LOW)\)")


def resolve_addresses(labels):
    """
    Replaces tagged function addresses with their corresponding
    upper and lower 8-bit immediate values.
    """

    for label_name, label in labels.items():

        resolved = []

        for line_num, instruction in label["instructions"]:

            def substitute(match, line_num=line_num):
                target, part = match.groups()

                if target not in labels:
                    raise ValueError(
                        f"Line {line_num}: CALL to undefined function '{target}'"
                    )

                address = labels[target]["address"]

                if part == "HIGH":
                    return str((address >> 8) & 0xFF)
                return str(address & 0xFF)

            resolved.append((line_num, TAG_PATTERN.sub(substitute, instruction)))

        label["instructions"] = resolved

    return labels


def generate_program(labels, output_filename):
    """
    Combines all functions into one program and writes
    the resulting assembly to the output file.
    """

    program = []

    ordered_labels = ["main"] + [
        name for name in labels if name != "main"
    ]

    for label_name in ordered_labels:
        program.extend(labels[label_name]["instructions"])

    with open(output_filename, "w") as f:

        for line_num, instruction in program:
            f.write(instruction + "\n")

    print(f"Successfully generated {len(program)} instructions.")

    return program


if __name__ == "__main__":
    source_file = sys.argv[1] if len(sys.argv) > 1 else "program.asm"

    raw_lines = read_file(source_file)
    labels, program = compiler(source_file, "program_expanded.asm")
    assemble_program(program, "program.mem", raw_lines)