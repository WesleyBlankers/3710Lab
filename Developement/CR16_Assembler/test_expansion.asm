//
//
// This test is intended to test the functionality of instruction expansion via function labels,
// and tests preservation of registers.
//
//

main:
	MOVI 1, R1
	MOVI 1, R2
	MOVI 1, R3
	MOVI 1, R4
	MOVI 1, R5
	MOVI 1, R6
	MOVI 1, R7
	MOVI 1, R8
	MOVI 1, R9
	MOVI 1, R10
	MOVI 1, R11
	MOVI 1, R12

	CALL Preserve

Preserve [R1, R2, R11, R12]:
	ADDI 1, R1
	ADDI 1, R2
	ADDI 1, R3
	ADDI 1, R4
	ADDI 1, R5
	ADDI 1, R6
	ADDI 1, R7
	ADDI 1, R8
	ADDI 1, R9
	ADDI 1, R10
	ADDI 1, R11
	ADDI 1, R12

	RET

