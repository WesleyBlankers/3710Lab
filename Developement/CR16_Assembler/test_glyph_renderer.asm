main:
	







alter_glyph_state:
	MOVI 200, R0 // Load the address of the glyph state into R0
	LOAD R1, R0  // Load the Xpos from memory into R1
	ADDI 1, R0   // Move to the next memory location
	LOAD R2, R0  // Load the Ypos from memory into R2

	// Update the Xpos and Ypos
	ADDI 1, R1   // Increment Xpos by 1
	ADDI 1, R2   // Increment Ypos by 1
	STORE R2, R0 // Store the updated Ypos back to memory
	SUBI 1, R0   // Move back to the Xpos memory location
	STORE R1, R0 // Store the updated Xpos back to memory

	RET

counter:
	









@C8 // Address 200
// Declare an object state in memory at address _____
0000_0000_1000_0000 // XPos = 128
0000_0000_1000_0000 // YPos = 128
0000_0000_0000_0000 // Rotation = 0
0000_0000_0000_0000 // GlyphAddress = 0
0000_0000_0000_0001 // Enable = 1
0000_0000_0000_0001 // Dx = 1
0000_0000_0000_0001 // Dy = 1


// The glyph will go here.