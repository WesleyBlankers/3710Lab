// Program.asm
// This program is a simple game where the player controls a ship that can move around the screen and shoot bullets at asteroids. 
// The game uses a simple memory layout to store the state of the ship, bullets, and asteroids.

// Glyph Object Memory Layout:
// Address 500: Glyph ID (2 bytes) {0 = empty, 1 = ship, 2 = bullet, 3 = asteroidComplete, 4 = asteroidExploding1, 5 = asteroidExploding2, 6 = EOF}
// Address 501: Xpos (2 bytes)
// Address 502: Ypos (2 bytes)
// Address 503: Glyph Address (2 bytes)

main:
	FRAME					// Hold execution until the next frame is being drawn.
	MOVI 0, R9
	MOVI 63,487, R8
    LOAD R9, R8

	CALL update_game_objects
							
	MOVI 0, R7 
	Jcond UC, R7			// Loop back to the beginning of the main function to continuously update the game state.
    RET
	WAIT

// ====================================================================
// Masks all the peripheral states into 5 registers.
//
// Parameters:
//		R12: Peripheral state (input from the user)
// Preservations:
//		-
// Returns:
//		R3, R4, R5, R6, R7
// ====================================================================
mask_peripheral:
	PERF					// Store the peripheral state in R12

								// Mask the peripheral state to get the button states
	MOV R12, R3					// Store the peripheral state in R3
	MOV R12, R4					// Store the peripheral state in R4
	MOV R12, R5					// Store the peripheral state in R5
	MOV R12, R6					// Store the peripheral state in R6
	MOV R12, R7					// Store the peripheral state in R7
	ANDI 1, R3					// Button
	ANDI 2, R4					// Right
	ANDI 4, R5					// Left
	ANDI 8, R6					// Down
	ANDI 16, R7					// Up
RET

// ====================================================================
// Calls the corresponding action based on the peripheral input.
//
// Parameters:
//		R3, R4, R5, R6, R7
// Preservations:
//		-
// Returns:
//		R0: Base Object Memory.
// ====================================================================
enact_peripheral:

    // Check whether the fire button was previously pressed.
    MOVI 63,487, R8
    LOAD R9, R8

    // Save the current button state for the next frame.
    STOR R3, R8

    // Only trigger when transitioning from released to pressed.
    CMPI 0, R9
    Bcond NE, button_done

    CMPI 1, R3
    Bcond NE, button_done

    CALL ButtonPressed

// ====================================================================
// Updates the ship's position and state based on the peripheral input.
//
// Parameters:
//   R12: Peripheral state (input from the user)
// Preservations:
//	 R12
// ====================================================================
button_done:

    // Directional controls remain level-triggered.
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

RET

// ====================================================================
// Updates the ship's position and state based on the peripheral input.
//
// Parameters:
//   R12: Peripheral state (input from the user)
// Preservations:
//	 R12
// ====================================================================
update_ship:
	MOVI 500, R0				    // Load the address of the ship state into R0
	CALL retrieve_object_position	// Load the ship's current state from memory, loading the Xpos into R1 and Ypos into R2.

	// Store the updated ship state back to memory
	CALL update_object_position
	RET

// ====================================================================
// Load the objects's state from memory into registers R1 (Xpos) and R2 (Ypos).
//
// Parameters:
//		R0: Pointer to the object.
// Returns:
//		R1: Xpos of the ship
//		R2: Ypos of the ship
// Preservations:
//	 -
// ====================================================================
retrieve_object_position:
	ADDI 1, R0				// Move to the Xpos memory location
	LOAD R1, R0				// Load the Xpos from memory into R1
	ADDI 1, R0				// Move to the next memory location
	LOAD R2, R0				// Load the Ypos from memory into R2
	SUBI 2, R0				// Point to the Glyph ID of the object
	RET

// ====================================================================
// Store the new Xpos and Ypos values in memory.
//
// This updates the object's position stored at R0.
//
// Parameters:
//		R0: Current Object Address
//		R1: Xpos
//		R2: Ypos
// Preservations:
//	 -
// ====================================================================
update_object_position:
	// Update the Xpos and Ypos
	ADDI 2, R0				// Point to Ypos of the object
	STOR R2, R0				// Store the updated Ypos back to memory
	SUBI 1, R0				// Move back to the Xpos memory location
	STOR R1, R0				// Store the updated Xpos back to memory
	SUBI 1, R0			// restore R0 to the object's base address
	RET


ButtonPressed [R1, R2, R3, R4, R5, R6, R7]:
	CALL spawn_bullet
	RET

// Update X, Y coordinates of the ship.
RightPressed [R3, R4, R5, R6, R7]:
	ADDI 1, R1				// Increment Xpos by 1
	RET

LeftPressed [R3, R4, R5, R6, R7]:
	SUBI 1, R1				// Decrement Xpos by 1
	RET

DownPressed [R3, R4, R5, R6, R7]:
	ADDI 1, R2				// Increment Ypos by 1
	RET

UpPressed [R3, R4, R5, R6, R7]:
	SUBI 1, R2				// Decrement Ypos by 1
	RET

// ====================================================================
// Spawns a new bullet object 36 pixels above the ships current coordinates.
//
// This function finds a free glyph slot, and occupies it with a new bullet.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2
// ====================================================================
spawn_bullet [R0, R1, R2]:
	CALL find_free_glyph_slot // Find a free slot to store the bullet.
	MOVI 2, R10				  // Set the object type to bullet (2)
	CALL set_glyph_id

	SUBI 36, R2				  // Update the bullet Ypos to be above the ship's Ypos by 36 pixels
	CALL update_object_position

	MOVI 3500, R10			  // Store the bullet glyph into the object state
	CALL set_glyph_address
	RET

// ====================================================================
// Finds a free glyph slot.
//
// Searches the object memory layout for a glyph ID = 0, which indicates an empty glyph.
//
// Parameters:
//	 -
// Returns:
//		R0: Base address of the empty glyph
// Preservations:
//	 -
// ====================================================================
find_free_glyph_slot:
    MOVI 500, R0			 // Point to the base of the object memory layout
	LOAD R5, R0				 // Load the current Glyph ID

    CMPI 0, R5				 // If Glyph ID == 0, we found an available slot.
    Bcond EQ, 3
    ADDI 4, R0				 // Otherwise, advance to the next object.
    Bcond UC, -4			 // Repeat the search
	RET

// ====================================================================
// Sets a glyphs ID
//
// Parameters:
//	 	R0: Base address of the glyph object.
//		R10: Value to set the glyph ID to.
// Returns:
//		-
// Preservations:
//		-
// ====================================================================
set_glyph_id:
	STOR R10, R0
	RET

// ====================================================================
// Sets a glyphs address
//
// Parameters:
//	 	R0: Base address of the glyph object.
//		R10: Glyph address
// Returns:
//		-
// Preservations:
//		-
// ====================================================================
set_glyph_address:
	ADDI 3, R0
	STOR R10, R0
	SUBI 3, R0
	RET

// ====================================================================
// Gets a glyphs ID
//
// Parameters:
//	 	R0: Base address of the glyph object.
// Returns:
//		R9: The glyph ID
// Preservations:
//		-
// ====================================================================
get_glyph_id:
	LOAD R9, R0
	RET

// ====================================================================
// Updates all objects in the game.
//
// Parameters:
//	 	-
// Returns:
//		-
// Preservations:
//		-
// ====================================================================
update_game_objects [R0]:
	CALL mask_peripheral
	CALL enact_peripheral
	CALL update_ship		// Updates the game objects.

	NOP

	ADDI 4, R0				// Increment the pointer to the next object.
	CALL get_glyph_id

	CMPI 0, R9
	Bcond EQ, 14			// If at the end of the glyph memory layout, terminate updates.

	CMPI 2, R9
	Bcond NE, 5				
	CALL update_bullets		// If the current object is a bullet, update the bullet.

	CMPI 3, R9
	Bcond NE, 5
	CALL update_asteroids	// If the current object is a asteroid, update the asteroid.

	Bcond UC, -20

	NOP

	RET

// ====================================================================
// Updates the bullets.
//
// Parameters:
//	 	R0: Base address of the bullet to update.
// Returns:
//		-
// Preservations:
//		-
// ====================================================================
update_bullets:
	CALL retrieve_object_position
	SUBI 4, R2
	CALL update_object_position
	RET
	
// ====================================================================
// Updates the asteroids.
//
// This function currently doesn't do anything.
//
// Parameters:
//	 	-
// Returns:
//		-
// Preservations:
//		-
// ====================================================================
update_asteroids:
	NOP
	RET