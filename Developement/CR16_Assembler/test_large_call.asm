//
//
// This test is intended to test the functionality of instruction expansion via function labels,
// and tests preservation of registers using a fibonnaci recursive implementation.
//
//

main:
	// Let R0 be the SUM
	// Let R1 = N = 100

	MOVI 0, R0 
    MOVI 25, R1 

	CALL Fib_Loop
RET

Fib_Loop [R0, R1, R2, R3]:

	ADDI 2, R0

	SUBI 1, R1		// N - 1
	CMPI 0, R1		
	Bcond NE, 16	// Jump eight spots foward.
	CALL Sum_Copy
	RET
	ADDI 2, R0
	CALL Fib_Loop
RET

// Copies the result R0 into all 12 Registers.
Sum_Copy:
	MOV R0, R0
	MOV R0, R1
	MOV R0, R2
	MOV R0, R3
	MOV R0, R4
	MOV R0, R5
	MOV R0, R6
	MOV R0, R7
	MOV R0, R8
	MOV R0, R9
	MOV R0, R10
	MOV R0, R11
	MOV R0, R12

RET