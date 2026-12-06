main:
	FRAME
	FRAME
	FRAME 
	CALL update_glyph_state
	MOVI 0, R7
	Jcond UC, R7
    RET

update_glyph_state:
	Call load_glyph_state

	PERF // Get the current peripheral state
	MOV R12, R3 // Store the peripheral state in R3
	MOV R12, R4 // Store the peripheral state in R4
	MOV R12, R5 // Store the peripheral state in R4
	MOV R12, R6 // Store the peripheral state in R4
	MOV R12, R7 // Store the peripheral state in R4

	// Mask the peripheral state to get the button states
	ANDI 1, R3  // Button
	ANDI 2, R4  // Right
	ANDI 4, R5  // Left
	ANDI 8, R6  // Down
	ANDI 16, R7 // Up

	// Check if the buttons are pressed and update the glyph state accordingly.
	CMPI 1, R3 
	Bcond NE, 5
	CALL ButtonPressed
	CMPI 2, R4
	Bcond NE, 5
	CALL RightPressed
	CMPI 4, R5
	Bcond NE, 5
	CALL LeftPressed
	CMPI 8, R6
	Bcond NE, 5
	CALL DownPressed
	CMPI 16, R7
	Bcond NE, 5
	CALL UpPressed

	CALL update_xy_positions
	RET

load_glyph_state:
	MOVI 200, R0 // Load the address of the glyph state into R0
	LOAD R1, R0  // Load the Xpos from memory into R1
	ADDI 1, R0   // Move to the next memory location
	LOAD R2, R0  // Load the Ypos from memory into R2
	RET

update_xy_positions:
	// Update the Xpos and Ypos
	STOR R2, R0 // Store the updated Ypos back to memory
	SUBI 1, R0   // Move back to the Xpos memory location
	STOR R1, R0 // Store the updated Xpos back to memory
	RET

ButtonPressed:
	RET // Nothing to do yet

RightPressed:
	ADDI 1, R1   // Increment Xpos by 1
	RET

LeftPressed:
	SUBI 1, R1   // Decrement Xpos by 1
	RET

DownPressed:
	ADDI 1, R2   // Increment Ypos by 1
	RET

UpPressed:
	SUBI 1, R2   // Decrement Ypos by 1
	RET