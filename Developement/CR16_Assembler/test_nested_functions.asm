main:
	MOVI 1, R1
	MOVI 2, R2
	CALL function1
	MOVI 8, R8
	MOVI 9, R9
	MOVI 10, R10
	MOVI 11, R11
	MOVI 12, R12
    RET

function1:
    MOVI 3, R3
	MOVI 4, R4
	CALL function2
	RET

function2:
	MOVI 5, R5
	CALL function3
	RET

function3:
	CALL function4
	RET

function4:
	MOVI 6, R6
	MOVI 7, R7
	RET