// ======================================================================
// fib_test.asm - self-checking Fibonacci test for the EECS 427 CPU
//
// Build:  python compiler.py fib_test.asm
//
// WHEN THE PROGRAM HALTS (WAIT), LOOK AT THESE REGISTERS:
//   R3  = 0x600D  -> every check passed       (0x0BAD = something failed)
//   R7  = 0x0000  -> error accumulator, 0 means no mismatches
//   R12 = 0xB520  -> 46368 = F(24), the largest Fibonacci number that
//                    fits in 16 bits (found with the carry flag)
//   R2  = 0x0018  -> 24, the index of that number
//
// A CPU that never ran has R3 = 0, so it can't fake a pass.
//
// RESULT LOG (data memory, 0xFC00 ...): one word per test, so you can
// see exactly which test went wrong. Expected contents:
//   0xFC00 = 0x0000   F(0)
//   0xFC01 = 0x0001   F(1)
//   0xFC02 = 0x0001   F(2)
//   0xFC03 = 0x0037   F(10)  = 55
//   0xFC04 = 0x00E9   F(13)  = 233   (largest that fits in 8 bits)
//   0xFC05 = 0x0179   F(14)  = 377   (first one needing 9 bits)
//   0xFC06 = 0xB520   F(24)  = 46368 (largest that fits in 16 bits)
//   0xFC07 = 0x2511   F(25)  = 75025 wrapped to 16 bits = 9489
//   0xFC08 = 0x0059   F(10)+F(9) = 89 = F(11)  (nested calls)
//   0xFC09 = 0xB520   FibMax value
//   0xFC0A = 0x0018   FibMax index
//
// ASSUMPTION ABOUT BCOND: target = address of the BCOND + disp.
// If your hardware uses (address of BCOND + 1) + disp, subtract 1 from
// every BCOND displacement in this file (there are 5).
// Displacements are counted in EXPANDED instructions. Every loop below
// has no CALL or RET inside it, so source distance = real distance.
//
// Register use
//   R1        argument / result
//   R2,R3,R4  scratch inside the Fib functions (they preserve them)
//   R5        expected value for the current test
//   R6        result-log pointer
//   R7        error accumulator (OR of every difference)
//   R11       stack pointer at start (checked for balance at the end)
//   R13,R14,R15  CALL scratch, link register, stack pointer
// ======================================================================


// ----------------------------------------------------------------------
// Fib: R1 = Fib(R1), iterative.
//   a = F(0) = 0, b = F(1) = 1. Each pass: (a, b) = (b, a+b), n--.
//   After n passes a = F(n). Arithmetic wraps mod 2^16 above F(24).
// Edge cases: n = 0 skips the loop (returns 0), n = 1 runs once.
// Preserves R2, R3, R4 (the compiler pushes/pops them).
// ----------------------------------------------------------------------
Fib [R2, R3, R4]:
MOVI 0, R2              // a = 0
MOVI 1, R3              // b = 1
CMPI 0, R1              // loop top: n == 0 ?
BCOND EQ, 6             // yes -> jump to "MOV R2, R1" below (+6)
MOV R3, R4              // t = b
ADD R2, R3              // b = a + b
MOV R4, R2              // a = t
SUBI 1, R1              // n--
BCOND UC, -6            // back to the CMPI (-6)
MOV R2, R1              // result = a
RET


// ----------------------------------------------------------------------
// FibMax: finds the largest Fibonacci number that fits in 16 bits,
// using the CARRY flag from ADD.
//   Returns R1 = that number (expect 46368 = 0xB520), R2 = its index (24).
//   Invariant: R1 = b = F(R2), R3 = a = F(R2 - 1).
//   Each pass computes t = F(R2 + 1). If the ADD carries, t overflowed,
//   so b is the answer. The BCOND must directly follow the ADD because
//   the next flag-setting instruction would overwrite C.
// Preserves R3, R4.
// ----------------------------------------------------------------------
FibMax [R3, R4]:
MOVI 0, R3              // a = F(0) = 0
MOVI 1, R1              // b = F(1) = 1
MOVI 1, R2              // index of b
MOV R1, R4              // loop top: t = b
ADD R3, R4              // t = b + a, sets C on overflow
BCOND CS, 5             // carry -> done, jump to RET (+5)
MOV R1, R3              // a = b
MOV R4, R1              // b = t
ADDI 1, R2              // index++
BCOND UC, -6            // back to "MOV R1, R4" (-6)
RET


// ----------------------------------------------------------------------
// FibViaSum: R1 = Fib(R1) + Fib(R1 - 1) = Fib(R1 + 1), for R1 >= 1.
//   Exercises NESTED calls: FibViaSum's return address is on the stack
//   while Fib runs twice. It also relies on Fib preserving R2 and R3.
// Preserves R2, R3.
// ----------------------------------------------------------------------
FibViaSum [R2, R3]:
MOV R1, R2              // R2 = n (must survive the CALL)
CALL Fib                // R1 = F(n)
MOV R1, R3              // R3 = F(n) (must survive the next CALL)
MOV R2, R1
SUBI 1, R1              // R1 = n - 1
CALL Fib                // R1 = F(n-1)
ADD R3, R1              // R1 = F(n) + F(n-1)
RET


// ----------------------------------------------------------------------
// main: runs the tests, then halts.
// Each test: load n, call, log result, compare with expected.
//   SUB R5, R1 leaves R1 = result - expected (0 if correct), and
//   OR R1, R7 accumulates it, so R7 stays 0 only if every test matched.
// The compiler's main prologue already set R15 = STACK_TOP.
// ----------------------------------------------------------------------
main:
MOV R15, R11            // remember starting stack pointer
MOVI 0, R7              // error accumulator = 0
MOVI 0xFC, R6
LSHI 8, R6              // R6 = 0xFC00 (log pointer; 0xFC also tests zero-extended MOVI)

// Sentinels: Fib/FibMax/FibViaSum must preserve R3 and R4.
MOVI 0x5A, R3
LSHI 8, R3
ORI 0xA5, R3            // R3 = 0x5AA5
MOVI 0xA5, R4
LSHI 8, R4
ORI 0x5A, R4            // R4 = 0xA55A


// ---- Test 1: F(0) = 0 (zero iterations) ----
MOVI 0, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 0, R5
SUB R5, R1
OR R1, R7

// ---- Test 2: F(1) = 1 (one iteration) ----
MOVI 1, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 1, R5
SUB R5, R1
OR R1, R7

// ---- Test 3: F(2) = 1 (value doesn't grow yet) ----
MOVI 2, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 1, R5
SUB R5, R1
OR R1, R7

// ---- Test 4: F(10) = 55 ----
MOVI 10, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 55, R5
SUB R5, R1
OR R1, R7

// ---- Test 5: F(13) = 233 = 0xE9 (needs MOVI to zero-extend) ----
MOVI 13, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 0xE9, R5
SUB R5, R1
OR R1, R7

// ---- Test 6: F(14) = 377 = 0x0179 (first value above 8 bits) ----
MOVI 14, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 0x01, R5
LSHI 8, R5
ORI 0x79, R5            // R5 = 0x0179
SUB R5, R1
OR R1, R7

// ---- Test 7: F(24) = 46368 = 0xB520 (top bit set, still no carry) ----
MOVI 24, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 0xB5, R5
LSHI 8, R5
ORI 0x20, R5            // R5 = 0xB520
SUB R5, R1
OR R1, R7

// ---- Test 8: F(25) wraps: 75025 mod 65536 = 9489 = 0x2511 ----
MOVI 25, R1
CALL Fib
STOR R1, R6
ADDI 1, R6
MOVI 0x25, R5
LSHI 8, R5
ORI 0x11, R5            // R5 = 0x2511
SUB R5, R1
OR R1, R7

// ---- Test 9: nested calls, F(10) + F(9) = 55 + 34 = 89 = F(11) ----
MOVI 10, R1
CALL FibViaSum
STOR R1, R6
ADDI 1, R6
MOVI 89, R5
SUB R5, R1
OR R1, R7

// ---- Test 10: carry-flag search, expect 46368 and index 24 ----
CALL FibMax
MOV R1, R12             // headline result stays in R12
STOR R1, R6
ADDI 1, R6
STOR R2, R6
ADDI 1, R6
MOVI 0xB5, R5
LSHI 8, R5
ORI 0x20, R5            // R5 = 0xB520
SUB R5, R1
OR R1, R7               // value check
MOV R2, R1              // copy so R2 (the index) is kept
MOVI 24, R5
SUB R5, R1
OR R1, R7               // index check


// ---- Final checks ----
// R3 and R4 must still hold the sentinels (FibMax, FibViaSum, Fib preserved them)
MOVI 0x5A, R5
LSHI 8, R5
ORI 0xA5, R5            // R5 = 0x5AA5
XOR R5, R3              // R3 = 0 if intact
OR R3, R7
MOVI 0xA5, R5
LSHI 8, R5
ORI 0x5A, R5            // R5 = 0xA55A
XOR R5, R4              // R4 = 0 if intact
OR R4, R7

// Stack pointer must be back where it started (pushes == pops)
SUB R15, R11            // R11 = start SP - current SP, 0 if balanced
OR R11, R7

// Exactly 11 results must have been logged (0xFC00 + 11 = 0xFC0B)
MOVI 0xFC, R5
LSHI 8, R5
ORI 11, R5
SUB R5, R6              // R6 = 0 if all 11 tests ran
OR R6, R7

// Verdict: R3 = 0x0BAD, overwritten with 0x600D only if R7 == 0
MOVI 0x0B, R3
LSHI 8, R3
ORI 0xAD, R3            // R3 = 0x0BAD
CMPI 0, R7
BCOND NE, 4             // errors -> skip the 3 loads below, land on RET (+4)
MOVI 0x60, R3
LSHI 8, R3
ORI 0x0D, R3            // R3 = 0x600D
RET                     // in main this becomes WAIT (halt)