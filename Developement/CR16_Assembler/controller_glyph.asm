// Controller-controlled glyph demo.
// Requires a glyph record at RAM word 0x0100, with a two-word header
// followed by RGB565 pixels. See TestPrograms/Test_Glyph_Static.mem.
// The renderer in cpu.v reads the object record at RAM word 200.
// Keep code, object data, and glyph data in non-overlapping memory.
// The assembler inserts stack initialization before these instructions.

main:
    MOVI 200, R0          // R0 = object record address
    MOVI 128, R1          // R1 = initial X center, kept between frames
    STOR R1, R0           // object X = 128
    ADDI 1, R0
    MOVI 128, R2
    STOR R2, R0           // object Y = 128
    ADDI 1, R0
    MOVI 0, R2
    STOR R2, R0           // rotation = 0
    ADDI 1, R0
    MOVI 1, R2
    LSHI 8, R2            // R2 = 0x0100, address of glyph header
    STOR R2, R0
    ADDI 1, R0
    MOVI 1, R2
    STOR R2, R0           // enable object
    ADDI 1, R0
    MOVI 0, R2
    STOR R2, R0           // dx = 0 (renderer does not apply velocity)
    ADDI 1, R0
    STOR R2, R0           // dy = 0
    MOVI 200, R0          // restore address of X

    // Loop starts at FRAME. The branch below is relative to its own PC.
    FRAME                 // wait for the start of a VGA frame
    PERF                  // sample controller into R12
    MOV R12, R2
    ANDI 2, R2            // isolate right (bit 1)
    LSHI -1, R2           // R2 = 0 or 1
    MOV R12, R3
    ANDI 4, R3            // isolate left (bit 2)
    LSHI -2, R3           // R3 = 0 or 1
    ADD R2, R1            // move right one pixel if held
    SUB R3, R1            // move left one pixel if held; both cancel
    STOR R1, R0           // publish new X for the renderer
    BCOND UC, -11         // return to FRAME
