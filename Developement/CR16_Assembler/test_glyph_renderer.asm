main:
	FRAME 
	FRAME 
	FRAME 
	FRAME 
	FRAME 
	FRAME
	FRAME  	
	FRAME 
	FRAME 
	FRAME
	CALL alter_glyph_state
	Jcond UC, R7
    RET

alter_glyph_state:
	MOVI 200, R0 // Load the address of the glyph state into R0
	LOAD R1, R0  // Load the Xpos from memory into R1
	ADDI 1, R0   // Move to the next memory location
	LOAD R2, R0  // Load the Ypos from memory into R2

	// Update the Xpos and Ypos
	ADDI 1, R1   // Increment Xpos by 1
	ADDI 1, R2   // Increment Ypos by 1
	STOR R2, R0 // Store the updated Ypos back to memory
	SUBI 1, R0   // Move back to the Xpos memory location
	STOR R1, R0 // Store the updated Xpos back to memory

	RET	