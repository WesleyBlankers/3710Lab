// Program.asm
// Asteroid shooter. The player flies a ship, fires bullets at asteroids, and has 3 lives (hearts).
//
// ======================================================================
// MEMORY MAP (decimal word addresses)
// ======================================================================
//   0     - 2047   Program code (the assembler output must stay below 2048 words)
//   2048  - 2147   Glyph object table, 25 slots x 4 words (read by glyph_renderer.v)
//   2148           EOF marker (Glyph ID 6), terminates every loop over the table
//   2152  - 2251   Per-slot game state, 4 words per slot, at (object address + 104)
//   2304  - 2311   Global variables
//   2320  - 2332   Glyph address table (written by build_mem.py)
//   4096  - ...    Glyph pixel data (written by build_mem.py)
//   65535 - down   Stack
//
// Glyph Object Memory Layout (4 words per object, object n lives at 2048 + 4n):
//   +0  Glyph ID {0 = empty, 1 = ship, 2 = bullet, 3 = asteroidLarge, 4 = asteroidMedium,
//                 5 = asteroidSmall, 6 = EOF, 7 = heart, 8 = game over banner, 9 = explosion}
//   +1  Xpos (center of the glyph, signed)
//   +2  Ypos (center of the glyph, signed)
//   +3  Glyph address (width, height, then RGB565 pixels)
//
// Object slots:
//   slot 0        Ship                    (2048)
//   slots 1 - 3   Hearts (lives)          (2052, 2056, 2060)
//   slot 4        Game over banner        (2064)
//   slots 5 - 24  Dynamic pool            (2068 - 2144): bullets, asteroids, explosions
//   (lower slot number = drawn on top)
//
// Per-slot game state (object address + 104 ...):
//   +104 DX (pixels per frame)   +105 DY (pixels per frame)
//   +106 T  (explosion timer)    +107 A  (asteroid size class: 0 large, 1 medium, 2 small)
//
// Globals:
//   2304 DB_STATE  debounced fire button level
//   2305 DB_LOCK   frames left in which the fire button is ignored (debounce lockout)
//   2306 LIVES     remaining lives (3 .. 0)
//   2307 STATE     0 = playing, 1 = game over
//   2308 RNG       xorshift16 seed (must never be 0)
//   2309 SPAWN     frames until the next large asteroid appears
//   2310 INVULN    frames of invulnerability left after the ship was hit
//   2311 LOCK      frames before the fire button may restart after game over
//
// Glyph address table (2320 + index): 0 bullet, 1 asteroidL, 2 asteroidM, 3 asteroidS,
//   4/5 explosionL frame 1/2, 6/7 explosionM, 8/9 explosionS, 10 ship, 11 heart, 12 game over
//
// Register conventions:
//   R0 - R11  general purpose, R12 peripheral state (PERF), R13 CALL scratch,
//   R14 link register, R15 stack pointer.
//   No register-to-register SUB is used anywhere: its operand order is easy to get wrong
//   in hardware, so comparisons add a two's complement constant (ADD is order independent)
//   and test the sign bit with LSHI -15.
//   Every function restores all registers it modifies, EXCEPT the registers listed under
//   "Returns". Branch conditions are only ever EQ, NE and UC, and are always placed
//   directly after a CMP/CMPI.
// ======================================================================

// ====================================================================
// Program entry point. Sets up the game once, then runs one game_frame per video frame.
// ====================================================================
main:
	CALL reset_game			// Build the initial object table and globals.
.loop:
	FRAME					// Hold execution until the next frame is being drawn.
	CALL game_frame
	Bcond UC, .loop			// Loop back to FRAME to continuously update the game state.
	RET
	WAIT

// ====================================================================
// Runs one frame of game logic.
//
// While playing: ship input, move every object, resolve collisions, spawn asteroids.
// After the last life is lost: objects keep animating, and a new fire press restarts.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 - (top level, clobbers R0 - R12)
// ====================================================================
game_frame:
	MOVI 2307, R0			// R0 = &STATE
	LOAD R1, R0
	CMPI 0, R1
	Bcond NE, .over			// STATE != 0: the game is over.
	CALL update_ship		// Read the buttons, move the ship, fire bullets.
	CALL update_game_objects	// Move bullets, asteroids and explosions.
	CALL check_collisions	// Bullets vs asteroids, asteroids vs ship.
	CALL update_spawner		// Count down and spawn new large asteroids.
	Bcond UC, .done
.over:
	CALL update_game_objects	// Let explosions finish and objects drift away behind the banner.
	CALL game_over_frame		// Wait for a new fire press to restart.
.done:
	RET

// ====================================================================
// Masks all the peripheral states into 5 registers.
//
// Parameters:
//	 -
// Preservations:
//	 -
// Returns:
//	 R12: Raw peripheral state
//	 R3: Fire button (0 or 1)
//	 R4: Right (0 or 2)
//	 R5: Left (0 or 4)
//	 R6: Down (0 or 8)
//	 R7: Up (0 or 16)
// ====================================================================
mask_peripheral:
	PERF					// Store the peripheral state in R12

							// Mask the peripheral state to get the button states
	MOV R12, R3				// Store the peripheral state in R3
	MOV R12, R4				// Store the peripheral state in R4
	MOV R12, R5				// Store the peripheral state in R5
	MOV R12, R6				// Store the peripheral state in R6
	MOV R12, R7				// Store the peripheral state in R7
	ANDI 1, R3				// Button
	ANDI 2, R4				// Right
	ANDI 4, R5				// Left
	ANDI 8, R6				// Down
	ANDI 16, R7				// Up
	RET

// ====================================================================
// Debounces the fire button.
//
// A press is accepted on the released -> pressed transition only, and after any
// change of the button level the button is ignored for 3 frames (the lockout).
// Holding the button therefore produces ONE event, and contact bounce is ignored.
//
// Parameters:
//	 R3: Raw fire button level (0 or 1)
// Returns:
//	 R0: 1 for exactly one frame when a new press is registered, otherwise 0
// Preservations:
//	 R1, R2, R4
// ====================================================================
debounce_fire [R1, R2, R4]:
	MOVI 2305, R1			// R1 = &DB_LOCK
	LOAD R2, R1				// R2 = remaining lockout frames
	CMPI 0, R2
	Bcond EQ, .armed
	SUBI 1, R2				// Still locked out: count down and ignore the button.
	STOR R2, R1
	MOVI 0, R0
	Bcond UC, .done
.armed:
	SUBI 1, R1				// R1 = &DB_STATE
	LOAD R2, R1				// R2 = last accepted button level
	CMP R3, R2
	Bcond EQ, .steady		// Raw level equals the accepted level: nothing changed.
	STOR R3, R1				// Accept the new level.
	ADDI 1, R1				// R1 = &DB_LOCK
	MOVI 3, R4
	STOR R4, R1				// Start the 3 frame lockout.
	MOV R3, R0				// Event = 1 when the new level is "pressed", 0 on release.
	Bcond UC, .done
.steady:
	MOVI 0, R0
.done:
	RET

// ====================================================================
// Calls the corresponding action based on the peripheral input.
//
// Parameters:
//	 R0: Ship object address
//	 R1: Ship Xpos
//	 R2: Ship Ypos
//	 R3 - R7: Button masks from mask_peripheral
// Returns:
//	 R1: Updated Xpos
//	 R2: Updated Ypos
// Preservations:
//	 R0
// ====================================================================
enact_peripheral [R0]:
	CALL debounce_fire		// R0 = 1 on a new, debounced fire press
	CMPI 0, R0
	Bcond EQ, .no_fire
	CALL ButtonPressed
.no_fire:
	// Directional controls are level-triggered.
	CMPI 2, R4
	Bcond NE, .no_right
	CALL RightPressed
.no_right:
	CMPI 4, R5
	Bcond NE, .no_left
	CALL LeftPressed
.no_left:
	CMPI 8, R6
	Bcond NE, .no_down
	CALL DownPressed
.no_down:
	CMPI 16, R7
	Bcond NE, .no_up
	CALL UpPressed
.no_up:
	RET

// ====================================================================
// Updates the ship: reads the input, moves the ship, keeps it on the screen,
// stores the new position and blinks the ship while it is invulnerable.
//
// Parameters:
//	 -
// Returns:
//	 R12: Raw peripheral state
// Preservations:
//	 R0 - R7, R10
// ====================================================================
update_ship [R0, R1, R2, R3, R4, R5, R6, R7, R10]:
	MOVI 2048, R0				// Load the address of the ship state into R0
	CALL retrieve_object_position	// R1 = Xpos, R2 = Ypos
	CALL mask_peripheral		// Read the buttons
	CALL enact_peripheral		// Move / fire

	// Keep the ship inside the screen: X in [25, 614], Y in [25, 454]
	MOV R1, R3
	SUBI 25, R3					// R3 = X - 25
	LSHI -15, R3				// R3 = 1 when X < 25
	CMPI 1, R3
	Bcond NE, .x_low_ok
	MOVI 25, R1
.x_low_ok:
	MOVI 64921, R3				// R3 = 65536 - 615, i.e. -615 in two's complement
	ADD R1, R3					// R3 = X - 615
	LSHI -15, R3				// R3 = 1 when X <= 614, 0 when X > 614
	CMPI 1, R3
	Bcond EQ, .x_high_ok
	MOVI 614, R1
.x_high_ok:
	MOV R2, R3
	SUBI 25, R3					// R3 = Y - 25
	LSHI -15, R3
	CMPI 1, R3
	Bcond NE, .y_low_ok
	MOVI 25, R2
.y_low_ok:
	MOVI 65081, R3				// R3 = 65536 - 455, i.e. -455 in two's complement
	ADD R2, R3					// R3 = Y - 455
	LSHI -15, R3				// R3 = 1 when Y <= 454, 0 when Y > 454
	CMPI 1, R3
	Bcond EQ, .y_high_ok
	MOVI 454, R2
.y_high_ok:
	// Store the updated ship state back to memory
	CALL update_object_position

	// Blink while invulnerable (hidden for 4 frames out of every 8).
	MOVI 2310, R3				// R3 = &INVULN
	LOAD R4, R3
	MOVI 1, R10					// Default: ship visible (ID 1)
	CMPI 0, R4
	Bcond EQ, .show
	SUBI 1, R4
	STOR R4, R3					// INVULN = INVULN - 1
	ANDI 4, R4
	CMPI 0, R4
	Bcond EQ, .show
	MOVI 0, R10					// Hidden phase of the blink (ID 0)
.show:
	CALL set_glyph_id
	RET

// ====================================================================
// Load the objects's state from memory into registers R1 (Xpos) and R2 (Ypos).
//
// Parameters:
//		R0: Pointer to the object.
// Returns:
//		R1: Xpos of the object
//		R2: Ypos of the object
// Preservations:
//	 R0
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
//	 R0
// ====================================================================
update_object_position:
	// Update the Xpos and Ypos
	ADDI 2, R0				// Point to Ypos of the object
	STOR R2, R0				// Store the updated Ypos back to memory
	SUBI 1, R0				// Move back to the Xpos memory location
	STOR R1, R0				// Store the updated Xpos back to memory
	SUBI 1, R0				// restore R0 to the object's base address
	RET

// ====================================================================
// Loads the object's velocity from its game state.
//
// Parameters:
//		R0: Pointer to the object.
// Returns:
//		R3: DX (pixels per frame)
//		R4: DY (pixels per frame)
// Preservations:
//	 R0
// ====================================================================
retrieve_object_velocity:
	ADDI 104, R0			// Point to DX in the game state
	LOAD R3, R0
	ADDI 1, R0				// Point to DY
	LOAD R4, R0
	SUBI 105, R0			// Back to the object address
	RET

// ====================================================================
// Writes the object's game state: velocity, timer and size class.
//
// Parameters:
//		R0: Pointer to the object.
//		R1: DX
//		R2: DY
//		R3: T (explosion timer)
//		R4: A (asteroid size class)
// Preservations:
//	 R0
// ====================================================================
set_object_motion:
	ADDI 104, R0
	STOR R1, R0				// DX
	ADDI 1, R0
	STOR R2, R0				// DY
	ADDI 1, R0
	STOR R3, R0				// T
	ADDI 1, R0
	STOR R4, R0				// A
	SUBI 107, R0			// Back to the object address
	RET

// ====================================================================
// Fire button action: shoots a bullet from the ship.
//
// Parameters:
//	 R1: Ship Xpos
//	 R2: Ship Ypos
// Preservations:
//	 -
// ====================================================================
ButtonPressed:
	CALL spawn_bullet
	RET

// Update X, Y coordinates of the ship.
RightPressed:
	ADDI 1, R1				// Increment Xpos by 1
	RET

LeftPressed:
	SUBI 1, R1				// Decrement Xpos by 1
	RET

DownPressed:
	ADDI 1, R2				// Increment Ypos by 1
	RET

UpPressed:
	SUBI 1, R2				// Decrement Ypos by 1
	RET

// ====================================================================
// Spawns a new bullet object 36 pixels above the ships current coordinates.
//
// This function finds a free glyph slot, and occupies it with a new bullet that
// travels upward 4 pixels per frame. Does nothing when no slot is free.
//
// Parameters:
//	 R1: Ship Xpos
//	 R2: Ship Ypos
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R3, R4
// ====================================================================
spawn_bullet [R0, R1, R2, R3, R4]:
	CALL find_free_glyph_slot	// Find a free slot to store the bullet.
	CMPI 0, R0
	Bcond EQ, .none				// Pool is full: no bullet.
	SUBI 36, R2					// Bullet Ypos is 36 pixels above the ship
	MOVI 2, R3					// Object type: bullet (2)
	MOVI 0, R4					// Glyph table index 0 = bullet glyph
	CALL setup_object
	MOVI 0, R1					// DX = 0
	MOVI 0, R2
	SUBI 4, R2					// DY = -4 (up)
	MOVI 0, R3
	MOVI 0, R4
	CALL set_object_motion
.none:
	RET

// ====================================================================
// Fills in a glyph object: ID, position and glyph address.
//
// Parameters:
//	 R0: Object address
//	 R1: Xpos
//	 R2: Ypos
//	 R3: Glyph ID
//	 R4: Glyph address table index
// Returns:
//	 -
// Preservations:
//	 R0, R10
// ====================================================================
setup_object [R10]:
	MOV R3, R10
	CALL set_glyph_id
	CALL update_object_position
	MOV R4, R10
	CALL lookup_glyph			// R10 = glyph address
	CALL set_glyph_address
	RET

// ====================================================================
// Looks up a glyph address in the glyph address table.
//
// Parameters:
//	 R10: Table index
// Returns:
//	 R10: Glyph address
// Preservations:
//	 R9
// ====================================================================
lookup_glyph [R9]:
	MOVI 2320, R9			// Base of the glyph address table
	ADD R9, R10
	LOAD R10, R10
	RET

// ====================================================================
// Finds a free glyph slot.
//
// Searches the dynamic pool (slots 5 - 24) for a glyph ID = 0, which indicates an
// empty glyph. The search stops at the EOF marker (ID 6).
//
// Parameters:
//	 -
// Returns:
//	 R0: Base address of the empty glyph, or 0 when the pool is full
// Preservations:
//	 R5
// ====================================================================
find_free_glyph_slot [R5]:
	MOVI 2068, R0			// Point to the first slot of the dynamic pool
.search:
	LOAD R5, R0				// Load the current Glyph ID
	CMPI 6, R5
	Bcond EQ, .full			// Reached EOF: no free slot.
	CMPI 0, R5				// If Glyph ID == 0, we found an available slot.
	Bcond EQ, .found
	ADDI 4, R0				// Otherwise, advance to the next object.
	Bcond UC, .search		// Repeat the search
.full:
	MOVI 0, R0
.found:
	RET

// ====================================================================
// Sets a glyphs ID
//
// Parameters:
//	 	R0: Base address of the glyph object.
//		R10: Value to set the glyph ID to.
// Preservations:
//	 R0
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
// Preservations:
//	 R0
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
//	 R0
// ====================================================================
get_glyph_id:
	LOAD R9, R0
	RET

// ====================================================================
// Frees a glyph slot by setting its glyph ID to 0 (empty).
//
// Parameters:
//	 	R0: Base address of the glyph object.
// Preservations:
//	 R0, R1
// ====================================================================
free_object [R1]:
	MOVI 0, R1
	STOR R1, R0
	RET

// ====================================================================
// Updates all objects in the dynamic pool.
//
// Walks slots 5 - 24 until the EOF marker and runs the update for every bullet,
// asteroid and explosion.
//
// Parameters:
//	 	-
// Returns:
//		-
// Preservations:
//	 R0, R9
// ====================================================================
update_game_objects [R0, R9]:
	MOVI 2068, R0			// First slot of the dynamic pool
.loop:
	CALL get_glyph_id		// R9 = Glyph ID
	CMPI 6, R9
	Bcond EQ, .done			// If at the end of the glyph memory layout, terminate updates.
	CMPI 2, R9
	Bcond NE, .not_bullet
	CALL update_bullets		// If the current object is a bullet, update the bullet.
	Bcond UC, .next
.not_bullet:
	CMPI 9, R9
	Bcond NE, .not_explosion
	CALL update_explosion	// If the current object is an explosion, advance its animation.
	Bcond UC, .next
.not_explosion:
	CMPI 3, R9
	Bcond EQ, .asteroid
	CMPI 4, R9
	Bcond EQ, .asteroid
	CMPI 5, R9
	Bcond NE, .next
.asteroid:
	CALL update_asteroids	// If the current object is a asteroid, update the asteroid.
.next:
	ADDI 4, R0				// Increment the pointer to the next object.
	Bcond UC, .loop
.done:
	RET

// ====================================================================
// Updates the bullets.
//
// Moves the bullet by its velocity and frees its slot once it has completely left
// the top of the display.
//
// Parameters:
//	 	R0: Base address of the bullet to update.
// Returns:
//		-
// Preservations:
//	 R0, R1, R2, R3, R4
// ====================================================================
update_bullets [R1, R2, R3, R4]:
	CALL retrieve_object_position
	CALL retrieve_object_velocity
	ADD R3, R1
	ADD R4, R2
	CALL update_object_position
	MOV R2, R3
	ADDI 5, R3				// R3 = Ypos + 5 (the bullet's bottom edge)
	LSHI -15, R3			// 1 when the bottom edge is above the screen
	CMPI 1, R3
	Bcond NE, .done
	CALL free_object		// Bullet reached the top of the display: free the slot.
.done:
	RET

// ====================================================================
// Updates the asteroids.
//
// Moves the asteroid by its velocity. Frees its slot once it has completely left
// the bottom or either side of the display.
//
// Parameters:
//	 	R0: Base address of the asteroid.
// Returns:
//		-
// Preservations:
//	 R0, R1, R2, R3, R4, R5
// ====================================================================
update_asteroids [R1, R2, R3, R4, R5]:
	CALL retrieve_object_position
	CALL retrieve_object_velocity
	ADD R3, R1
	ADD R4, R2
	CALL update_object_position
	MOVI 64995, R5			// R5 = -541 in two's complement
	ADD R2, R5				// R5 = Y - 541
	LSHI -15, R5			// 0 when Y > 540
	CMPI 0, R5
	Bcond EQ, .free			// Below the bottom of the screen
	MOV R1, R5
	ADDI 100, R5			// R5 = X + 100
	LSHI -15, R5
	CMPI 1, R5
	Bcond EQ, .free			// Left of the screen
	MOVI 64795, R5			// R5 = -741 in two's complement
	ADD R1, R5				// R5 = X - 741
	LSHI -15, R5			// 0 when X > 740
	CMPI 0, R5
	Bcond EQ, .free			// Right of the screen
	Bcond UC, .done
.free:
	CALL free_object
.done:
	RET

// ====================================================================
// Advances an explosion animation.
//
// The explosion shows frame 1 for the first half of its timer and frame 2 for the
// second half. The slot is freed when the timer reaches 0.
//
// Parameters:
//	 	R0: Base address of the explosion.
// Returns:
//		-
// Preservations:
//	 R0, R1, R2, R9, R10
// ====================================================================
update_explosion [R1, R2, R9, R10]:
	ADDI 106, R0			// Point to T
	LOAD R1, R0
	SUBI 1, R1
	STOR R1, R0				// T = T - 1
	SUBI 106, R0
	CMPI 0, R1
	Bcond NE, .running
	CALL free_object		// Animation finished: free the slot.
	Bcond UC, .done
.running:
	CMPI 12, R1
	Bcond NE, .done			// Only switch frames when T == 12
	ADDI 107, R0			// Point to A (size class)
	LOAD R2, R0
	SUBI 107, R0
	MOV R2, R10
	LSHI 1, R10
	ADDI 5, R10				// Glyph table index = 5 + 2 * class (frame 2)
	CALL lookup_glyph
	CALL set_glyph_address
.done:
	RET

// ====================================================================
// Spawns an asteroid in a free pool slot.
//
// Parameters:
//	 R1: Xpos
//	 R2: Ypos
//	 R3: Size class (0 large, 1 medium, 2 small)
//	 R4: DX
//	 R5: DY
// Returns:
//	 R0: Address of the new asteroid, or 0 when the pool is full
// Preservations:
//	 R1, R2, R3, R4, R6, R7
// ====================================================================
spawn_asteroid [R1, R2, R3, R4, R6, R7]:
	CALL find_free_glyph_slot
	CMPI 0, R0
	Bcond EQ, .done
	MOV R3, R7				// R7 = size class
	MOV R4, R6				// R6 = DX
	ADDI 3, R3				// Glyph ID = 3 + class
	MOV R7, R4
	ADDI 1, R4				// Glyph table index = 1 + class
	CALL setup_object
	MOV R6, R1				// DX
	MOV R5, R2				// DY (R5)
	MOVI 0, R3				// T = 0
	MOV R7, R4				// A = class
	CALL set_object_motion
.done:
	RET

// ====================================================================
// Checks every bullet in the pool against every asteroid.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R9
// ====================================================================
check_collisions [R0, R9]:
	MOVI 2068, R0			// First slot of the dynamic pool
.loop:
	CALL get_glyph_id
	CMPI 6, R9
	Bcond EQ, .done
	CMPI 2, R9
	Bcond NE, .next			// Only bullets are tested
	CALL bullet_vs_asteroids
.next:
	ADDI 4, R0
	Bcond UC, .loop
.done:
	CALL ship_vs_asteroids	// Then the ship against every asteroid
	RET

// ====================================================================
// Tests one bullet against all asteroids. On the first hit the asteroid breaks
// apart and the bullet's slot is freed.
//
// Parameters:
//	 R0: Base address of the bullet
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R9
// ====================================================================
bullet_vs_asteroids [R1, R2, R9]:
	MOVI 2068, R1			// R1 walks the pool looking for asteroids
.loop:
	LOAD R9, R1
	CMPI 6, R9
	Bcond EQ, .done
	CMPI 3, R9
	Bcond EQ, .test
	CMPI 4, R9
	Bcond EQ, .test
	CMPI 5, R9
	Bcond NE, .next
.test:
	MOVI 4, R2				// Hit box shrink in pixels
	CALL objects_overlap	// R2 = 1 when the bullet touches the asteroid
	CMPI 1, R2
	Bcond NE, .next
	MOVI 1, R2				// split = 1: asteroid breaks into smaller ones
	CALL break_asteroid
	CALL free_object		// The bullet is used up: free its slot.
	Bcond UC, .done
.next:
	ADDI 4, R1
	Bcond UC, .loop
.done:
	RET

// ====================================================================
// Tests the ship against all asteroids. A hit destroys the asteroid and costs a life.
// Nothing happens while the ship is invulnerable.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R9
// ====================================================================
ship_vs_asteroids [R0, R1, R2, R9]:
	MOVI 2310, R1
	LOAD R2, R1
	CMPI 0, R2
	Bcond NE, .done			// INVULN != 0: ignore collisions
	MOVI 2048, R0			// R0 = ship
	MOVI 2068, R1			// R1 walks the pool looking for asteroids
.loop:
	LOAD R9, R1
	CMPI 6, R9
	Bcond EQ, .done
	CMPI 3, R9
	Bcond EQ, .test
	CMPI 4, R9
	Bcond EQ, .test
	CMPI 5, R9
	Bcond NE, .next
.test:
	MOVI 20, R2				// Hit box shrink in pixels (forgiving)
	CALL objects_overlap
	CMPI 1, R2
	Bcond NE, .next
	MOVI 0, R2				// split = 0: the asteroid is destroyed outright
	CALL break_asteroid
	CALL lose_life
	Bcond UC, .done
.next:
	ADDI 4, R1
	Bcond UC, .loop
.done:
	RET

// ====================================================================
// Tests whether the rectangles of two objects overlap.
//
// Each rectangle is the object's glyph (width x height) centred on its position.
// The overlap threshold on each axis is (widthA + widthB) / 2 - shrink - 1, so a
// larger shrink makes the hit box more forgiving. Only sign bits are tested.
// Overlap on an axis means |d| <= threshold, tested as the sign bit of (|d| + ~threshold),
// because ~t = -t - 1. Only ADD / XOR / AND are used, never a register SUB.
//
// Parameters:
//	 R0: Object A
//	 R1: Object B
//	 R2: Hit box shrink in pixels
// Returns:
//	 R2: 1 when overlapping, otherwise 0
// Preservations:
//	 R0, R1, R3, R4, R5, R6, R7, R8, R9
// ====================================================================
objects_overlap [R3, R4, R5, R6, R7, R8, R9]:
	MOVI 65535, R9			// R9 = 0xFFFF (bitwise NOT mask)
	MOV R2, R8				// R8 = shrink
	ADDI 1, R0
	LOAD R3, R0				// R3 = xA
	ADDI 1, R0
	LOAD R4, R0				// R4 = yA
	ADDI 1, R0
	LOAD R5, R0				// R5 = glyph A
	SUBI 3, R0
	ADDI 1, R1
	LOAD R6, R1				// R6 = xB
	ADDI 1, R1
	LOAD R7, R1				// R7 = yB
	ADDI 1, R1
	LOAD R2, R1				// R2 = glyph B
	SUBI 3, R1
	SUB R6, R3				// R3 = +/- dx (the sign does not matter, it is removed below)
	SUB R7, R4				// R4 = +/- dy
	// |dx|: negate (NOT + 1) when the sign bit is set
	MOV R3, R6
	LSHI -15, R6
	CMPI 0, R6
	Bcond EQ, .dx_done
	XOR R9, R3
	ADDI 1, R3
.dx_done:
	// |dy|
	MOV R4, R6
	LSHI -15, R6
	CMPI 0, R6
	Bcond EQ, .dy_done
	XOR R9, R4
	ADDI 1, R4
.dy_done:
	// Glyph sizes from the glyph headers
	LOAD R6, R5				// R6 = widthA
	ADDI 1, R5
	LOAD R7, R5				// R7 = heightA
	LOAD R5, R2				// R5 = widthB
	ADDI 1, R2
	LOAD R2, R2				// R2 = heightB
	ADD R5, R6
	LSHI -1, R6				// R6 = (widthA + widthB) / 2
	ADD R2, R7
	LSHI -1, R7				// R7 = (heightA + heightB) / 2
	XOR R9, R8				// R8 = ~shrink = -shrink - 1
	ADD R8, R6				// R6 = half - shrink - 1 = X threshold
	ADD R8, R7				// R7 = Y threshold
	XOR R9, R6				// R6 = ~threshold = -threshold - 1
	XOR R9, R7
	ADD R3, R6				// R6 = |dx| - threshold - 1 (negative when |dx| <= threshold)
	ADD R4, R7				// R7 = |dy| - threshold - 1
	AND R7, R6				// Sign bit stays set only when both axes overlap
	LSHI -15, R6
	MOV R6, R2				// R2 = 1 when overlapping, otherwise 0
	RET

// ====================================================================
// Breaks an asteroid apart.
//
// The asteroid turns into an explosion (frame 1, then frame 2, then it is freed).
// When split = 1 and the asteroid is large or medium, two asteroids of the next
// smaller size fly away from the impact point in opposite directions.
//
// Parameters:
//	 R1: Base address of the asteroid
//	 R2: split (1 = break into two smaller asteroids, 0 = just destroy)
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R3, R4, R5, R6, R7, R8, R9, R10
// ====================================================================
break_asteroid [R0, R1, R2, R3, R4, R5, R6, R7, R8, R9, R10]:
	MOV R1, R8				// R8 = asteroid address
	MOV R2, R6				// R6 = split flag
	MOV R8, R0
	CALL get_glyph_id		// R9 = glyph ID (3, 4 or 5)
	MOV R9, R7
	SUBI 3, R7				// R7 = size class
	CALL retrieve_object_position	// R1 = X, R2 = Y
	CALL retrieve_object_velocity	// R4 = DY
	MOV R4, R5				// R5 = DY (inherited by the pieces)
	CMPI 0, R6
	Bcond EQ, .explode		// No split requested
	CMPI 2, R7
	Bcond EQ, .explode		// Small asteroids do not split
	MOVI 28, R6				// Piece offset: 28 px for large asteroids
	CMPI 0, R7
	Bcond EQ, .spawn
	LSHI -1, R6				// 14 px for medium asteroids
.spawn:
	MOV R7, R3
	ADDI 1, R3				// R3 = class of the pieces
	MOVI 65535, R10
	XOR R6, R10
	ADDI 1, R10				// R10 = -offset
	ADD R10, R1				// Left piece at X - offset
	MOVI 0, R4
	SUBI 1, R4				// DX = -1 (drifting left)
	CALL spawn_asteroid
	ADD R6, R1
	ADD R6, R1				// Right piece at X + offset
	MOVI 1, R4				// drifting right
	CALL spawn_asteroid
.explode:
	MOV R8, R0
	MOVI 9, R10
	CALL set_glyph_id		// Glyph ID 9 = explosion (no longer collides)
	MOV R7, R10
	LSHI 1, R10
	ADDI 4, R10				// Glyph table index = 4 + 2 * class (frame 1)
	CALL lookup_glyph
	CALL set_glyph_address
	MOVI 0, R1				// DX = 0
	MOVI 0, R2				// DY = 0
	MOVI 24, R3				// T = 24 frames of animation
	MOV R7, R4				// A = class
	CALL set_object_motion
	RET

// ====================================================================
// Removes one life: hides a heart, starts the invulnerability period and
// ends the game when no lives are left.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R10
// ====================================================================
lose_life [R0, R1, R2, R10]:
	MOVI 2306, R1			// R1 = &LIVES
	LOAD R2, R1
	SUBI 1, R2
	STOR R2, R1				// LIVES = LIVES - 1
	MOV R2, R0
	LSHI 2, R0
	MOVI 2052, R10
	ADD R10, R0				// R0 = heart object 2052 + 4 * LIVES (the highest remaining heart)
	MOVI 0, R10
	CALL set_glyph_id		// Hide that heart
	MOVI 2310, R1
	MOVI 90, R10
	STOR R10, R1			// INVULN = 90 frames
	CMPI 0, R2
	Bcond NE, .done
	CALL start_game_over	// That was the last life
.done:
	RET

// ====================================================================
// Switches to the game over state: hides the ship, shows the banner.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R1, R10
// ====================================================================
start_game_over [R0, R1, R10]:
	MOVI 2307, R0
	MOVI 1, R1
	STOR R1, R0				// STATE = 1
	ADDI 4, R0				// R0 = &LOCK
	MOVI 90, R1
	STOR R1, R0				// Restart is possible after 90 frames
	MOVI 2048, R0
	MOVI 0, R10
	CALL set_glyph_id		// Hide the ship
	MOVI 2064, R0
	MOVI 8, R10
	CALL set_glyph_id		// Show the GAME OVER banner
	RET

// ====================================================================
// One frame of the game over state. A debounced fire press restarts the game once
// the restart lockout has run out.
//
// Parameters:
//	 -
// Returns:
//	 R12: Raw peripheral state
// Preservations:
//	 R0, R1, R2, R3, R4, R5, R6, R7
// ====================================================================
game_over_frame [R0, R1, R2, R3, R4, R5, R6, R7]:
	CALL mask_peripheral	// Keeps the debouncer tracking the button
	CALL debounce_fire		// R0 = 1 on a new press
	MOVI 2311, R1			// R1 = &LOCK
	LOAD R2, R1
	CMPI 0, R2
	Bcond EQ, .unlocked
	SUBI 1, R2
	STOR R2, R1				// Count the restart lockout down, ignore the press
	Bcond UC, .done
.unlocked:
	CMPI 1, R0
	Bcond NE, .done
	CALL reset_game
.done:
	RET

// ====================================================================
// Spawns a large asteroid at a random position above the screen at a random
// interval (120 - 183 frames).
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R3, R4, R5, R6
// ====================================================================
update_spawner [R0, R1, R2, R3, R4, R5, R6]:
	MOVI 2309, R0			// R0 = &SPAWN
	LOAD R1, R0
	SUBI 1, R1
	STOR R1, R0				// SPAWN = SPAWN - 1
	CMPI 0, R1
	Bcond NE, .done
	CALL random_next		// R0 = random 16 bit number
	MOV R0, R6				// R6 = random number
	MOV R6, R1
	ANDI 63, R1
	ADDI 120, R1			// Next spawn in 120 + (r & 63) frames
	MOVI 2309, R0
	STOR R1, R0
	MOV R6, R1
	ANDI 127, R1
	LSHI 2, R1
	ADDI 60, R1				// X = 60 + 4 * (r & 127), i.e. 60 .. 568
	MOVI 0, R2
	SUBI 40, R2				// Y = -40: just above the visible area
	MOVI 0, R3				// Size class 0: large
	MOV R6, R4
	LSHI -8, R4
	ANDI 3, R4
	SUBI 1, R4				// DX in {-1, 0, 1, 2}
	CMPI 2, R4
	Bcond NE, .dx_ok
	MOVI 0, R4				// 2 becomes 0, giving {-1, 0, 1, 0}
.dx_ok:
	MOV R6, R5
	LSHI -11, R5
	ANDI 1, R5
	ADDI 1, R5				// DY = 1 or 2
	CALL spawn_asteroid
.done:
	RET

// ====================================================================
// Pseudo random number generator (xorshift16, period 65535).
//
// Parameters:
//	 -
// Returns:
//	 R0: Random 16 bit number
// Preservations:
//	 R1, R2
// ====================================================================
random_next [R1, R2]:
	MOVI 2308, R1			// R1 = &RNG
	LOAD R0, R1
	MOV R0, R2
	LSHI 7, R2
	XOR R2, R0				// x = x xor (x << 7)
	MOV R0, R2
	LSHI -9, R2
	XOR R2, R0				// x = x xor (x >> 9)
	MOV R0, R2
	LSHI 8, R2
	XOR R2, R0				// x = x xor (x << 8)
	STOR R0, R1
	RET

// ====================================================================
// Resets the game: empties the dynamic pool, places the ship, the 3 hearts and the
// hidden game over banner, and restores lives, state and timers.
// The button debouncer and the random seed are deliberately left alone.
//
// Parameters:
//	 -
// Returns:
//	 -
// Preservations:
//	 R0, R1, R2, R3, R4, R10
// ====================================================================
reset_game [R0, R1, R2, R3, R4, R10]:
	MOVI 2148, R0
	MOVI 6, R10
	CALL set_glyph_id		// EOF marker after slot 24
	MOVI 2068, R0			// First slot of the dynamic pool
.clear:
	LOAD R1, R0
	CMPI 6, R1
	Bcond EQ, .cleared
	CALL free_object		// Empty the slot
	ADDI 4, R0
	Bcond UC, .clear
.cleared:
	MOVI 2048, R0			// Ship at the bottom center
	MOVI 320, R1
	MOVI 420, R2
	MOVI 1, R3
	MOVI 10, R4
	CALL setup_object
	MOVI 2052, R0			// Heart 1
	MOVI 20, R1
	MOVI 20, R2
	MOVI 7, R3
	MOVI 11, R4
	CALL setup_object
	MOVI 2056, R0			// Heart 2
	MOVI 46, R1
	CALL setup_object
	MOVI 2060, R0			// Heart 3
	MOVI 72, R1
	CALL setup_object
	MOVI 2064, R0			// Game over banner, hidden (ID 0) until the game ends
	MOVI 320, R1
	MOVI 240, R2
	MOVI 0, R3
	MOVI 12, R4
	CALL setup_object
	MOVI 2306, R0			// LIVES = 3
	MOVI 3, R1
	STOR R1, R0
	ADDI 1, R0				// STATE = 0 (playing)
	MOVI 0, R1
	STOR R1, R0
	ADDI 2, R0				// SPAWN = 60 frames
	MOVI 60, R1
	STOR R1, R0
	ADDI 1, R0				// INVULN = 0
	MOVI 0, R1
	STOR R1, R0
	ADDI 1, R0				// LOCK = 0
	STOR R1, R0
	RET
