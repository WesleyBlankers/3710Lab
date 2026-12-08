main:
	FRAME
	PERF // Get the current peripheral state
	CALL update_ship
	CALL update_bullets
	CALL update_asteroids
	MOVI 0, R7
	Jcond UC, R7
    RET
	WAIT

update_ship [R12]:
	Call load_ship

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

	CALL update_object
	RET

load_ship:
	MOVI 500, R0 // Load the address of the ship state into R0
	LOAD R1, R0  // Load the Xpos from memory into R1
	ADDI 1, R0   // Move to the next memory location
	LOAD R2, R0  // Load the Ypos from memory into R2
	RET

update_object:
	// Update the Xpos and Ypos
	STOR R2, R0 // Store the updated Ypos back to memory
	SUBI 1, R0   // Move back to the Xpos memory location
	STOR R1, R0 // Store the updated Xpos back to memory
	RET

ButtonPressed [R3, R4, R5, R6, R7]:
	CALL spawn_bullet
	RET // Nothing to do yet

RightPressed [R3, R4, R5, R6, R7]:
	ADDI 1, R1   // Increment Xpos by 1
	RET

LeftPressed [R3, R4, R5, R6, R7]:
	SUBI 1, R1   // Decrement Xpos by 1
	RET

DownPressed [R3, R4, R5, R6, R7]:
	ADDI 1, R2   // Increment Ypos by 1
	RET

UpPressed [R3, R4, R5, R6, R7]:
	SUBI 1, R2   // Decrement Ypos by 1
	RET

update_bullets:
	MOVI 500, R0 // Load the address of the object states
	CALL update_bullet_loop
	RET

update_bullet_loop:
	LOAD R5, R0 // Load the object type from memory into R5
	CMPI 2, R5	// Check if the object type is a bullet (2)
	Bcond NE, 10 // If not a bullet, skip to the next object.
	ADDI 2, R0  // Move to the Ypos memory location
	LOAD R2, R0 // Load the bullet's Ypos from memory into R2
	ADDI -3, R2 // Decrement Ypos by 3
	STOR R2, R0 // Store the updated Ypos back to memory
	CMPI 0, R2  // Check if the bullet has moved off the top of the screen (Ypos < 0)
	Bcond GE, 4 // If the bullet is still on screen, skip to the next object.
	SUBI 2, R0  // Move back to the object type memory location
	MOVI 0, R5  // Set the object type to 0 (empty) to mark it as free
	STOR R5, R0 // Store the updated object type back to memory
	ADDI 4, R0	// Move to the next object in memory.
	Bcond UC, -13 // Repeat the loop for the next object.
	NOP
	RET

spawn_bullet [R0, R1, R2]:
	CALL find_free_glyph_slot
	MOVI 2, R10  // Set the object type to bullet (2)
	STOR R10, R0 // Store the object type in memory
	ADDI 2, R0   // Move to the next memory location
	ADDI 36, R2  // Update the bullet Ypos to be above the ship's Ypos by 36 pixels
	STOR R2, R0   // Store the updated bullet Ypos in memory
	CALL update_object
	ADDI 2, R0   // Move to the next memory location

	MOVI 39, R10  // Set the upper bits of the glyph address to 10,000
	LSHI 8, R10   // Shift left by 8 bits.
	ORI 16, R10   // Set the lower bits of the glyph address
	STOR R10, R0   // Store the glyph address in memory
	RET

find_free_glyph_slot [R0, R5]:
    // R0 = Object address
    // R5 = Temporary glyph ID
    // Return value: R0 = Address of free glyph slot
    MOVI 500, R0
	CALL find_free_glyph_slot_loop
	RET

find_free_glyph_slot_loop:
    LOAD R5, R0
    CMPI 0, R5

    // If Glyph ID == 0, we found an available slot.
    Bcond EQ, 3

    // Otherwise, advance to the next object.
    ADDI 4, R0

    // Repeat the search.
    Bcond UC, -4

	NOP
	RET

update_asteroids:
	NOP
	RET

// Glyph Object Memory Layout:
// Address 500: Glyph ID (2 bytes) {0 = empty, 1 = ship, 2 = bullet, 3 = asteroidLarge, 4 = asteroidMedium, 5 = asteroidSmall, 6 = EOF}
// Address 501: Xpos (2 bytes)
// Address 502: Ypos (2 bytes)
// Address 503: Glyph Address (2 bytes)