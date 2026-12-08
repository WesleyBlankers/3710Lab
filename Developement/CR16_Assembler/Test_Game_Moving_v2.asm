// Asteroids V2: moving asteroids, independent explosions and automatic respawn.
// R3/R15 = live asteroid Y; R9/R10 = explosion countdown; R11 = bullet X.
// R0/R6/R7/R8 = ship X / bullet ID / bullet X / bullet Y addresses.
// R13/R14 scratch. R12 controller. No stack or subroutine calls.
// Branches relative to their own PC; HI/LS use this CPU's actual unsigned flag logic.
main:
    MOVI 1, R0          
    LSHI 8, R0          
    ORI 245, R0         
    MOVI 1, R1          
    LSHI 8, R1          
    ORI 64, R1          
    STOR R1, R0          // Restore ship X on reset
    MOVI 1, R6          
    LSHI 8, R6          
    ORI 248, R6         
    MOVI 1, R7          
    LSHI 8, R7          
    ORI 249, R7         
    MOVI 1, R8          
    LSHI 8, R8          
    ORI 250, R8         
    MOVI 0, R4          
    STOR R4, R6         
    MOVI 0, R5          
    MOVI 125, R3         // Asteroid 1 initial Y
    MOVI 0, R9          
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 34, R13         
    STOR R3, R13        
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 35, R13         
    MOVI 15, R14        
    LSHI 8, R14         
    ORI 160, R14        
    STOR R14, R13       
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 32, R13         
    MOVI 3, R14         
    STOR R14, R13       
    MOVI 160, R15        // Asteroid 2 initial Y
    MOVI 0, R10         
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 38, R13         
    STOR R15, R13       
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 39, R13         
    MOVI 15, R14        
    LSHI 8, R14         
    ORI 160, R14        
    STOR R14, R13       
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 36, R13         
    MOVI 3, R14         
    STOR R14, R13       
    // frame_loop:
    FRAME               
    PERF                
    MOV R12, R2         
    ANDI 6, R2          
    CMPI 2, R2          
    BCOND NE, 8          // target: check_left
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 100, R13        
    CMP R13, R1         
    BCOND EQ, 8          // target: publish_ship
    ADDI 4, R1          
    BCOND UC, 6          // target: publish_ship
    // check_left:
    CMPI 4, R2          
    BCOND NE, 4          // target: publish_ship
    CMPI 28, R1         
    BCOND EQ, 2          // target: publish_ship
    SUBI 4, R1          
    // publish_ship:
    STOR R1, R0         
// Asteroid 1: move 1 pixel(s) per frame, or advance its explosion.
    CMPI 0, R9          
    BCOND EQ, 15         // target: a1_move
    SUBI 1, R9          
    CMPI 12, R9         
    BCOND EQ, 4          // target: a1_switch
    CMPI 0, R9          
    BCOND EQ, 21         // target: a1_respawn
    BCOND UC, 33         // target: a1_end
    // a1_switch:
    MOVI 2, R13          // Second explosion image
    LSHI 8, R13         
    ORI 35, R13         
    MOVI 70, R14        
    LSHI 8, R14         
    ORI 80, R14         
    STOR R14, R13       
    BCOND UC, 25         // target: a1_end
    // a1_move:
    ADDI 1, R3          
    MOVI 2, R14         
    LSHI 8, R14         
    ORI 8, R14          
    CMP R14, R3         
    BCOND EQ, 6          // target: a1_respawn
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 34, R13         
    STOR R3, R13        
    BCOND UC, 14         // target: a1_end
    // a1_respawn:
    MOVI 0, R3           // Return to top of screen
    MOVI 0, R9          
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 34, R13         
    STOR R3, R13        
    MOVI 2, R13          // Restore normal asteroid image
    LSHI 8, R13         
    ORI 35, R13         
    MOVI 15, R14        
    LSHI 8, R14         
    ORI 160, R14        
    STOR R14, R13       
    // a1_end:
// Asteroid 2: move 2 pixel(s) per frame, or advance its explosion.
    CMPI 0, R10         
    BCOND EQ, 15         // target: a2_move
    SUBI 1, R10         
    CMPI 12, R10        
    BCOND EQ, 4          // target: a2_switch
    CMPI 0, R10         
    BCOND EQ, 21         // target: a2_respawn
    BCOND UC, 33         // target: a2_end
    // a2_switch:
    MOVI 2, R13          // Second explosion image
    LSHI 8, R13         
    ORI 39, R13         
    MOVI 70, R14        
    LSHI 8, R14         
    ORI 80, R14         
    STOR R14, R13       
    BCOND UC, 25         // target: a2_end
    // a2_move:
    ADDI 2, R15         
    MOVI 2, R14         
    LSHI 8, R14         
    ORI 8, R14          
    CMP R14, R15        
    BCOND EQ, 6          // target: a2_respawn
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 38, R13         
    STOR R15, R13       
    BCOND UC, 14         // target: a2_end
    // a2_respawn:
    MOVI 0, R15          // Return to top of screen
    MOVI 0, R10         
    MOVI 2, R13         
    LSHI 8, R13         
    ORI 38, R13         
    STOR R15, R13       
    MOVI 2, R13          // Restore normal asteroid image
    LSHI 8, R13         
    ORI 39, R13         
    MOVI 15, R14        
    LSHI 8, R14         
    ORI 160, R14        
    STOR R14, R13       
    // a2_end:
    BCOND UC, 2          // target: bullet_update
    // loop_trampoline:
    BCOND UC, -100       // target: frame_loop
    // bullet_update:
// Bullet moves upward, then checks both live asteroid rectangles.
    CMPI 0, R4          
    BCOND EQ, 56         // target: check_fire
    CMPI 8, R5          
    BCOND EQ, 51         // target: disable_bullet
    SUBI 8, R5          
    STOR R5, R8         
    CMPI 0, R9          
    BCOND NE, 22         // target: hit1_end
    MOV R11, R2         
    SUBI 135, R2        
    CMPI 91, R2         
    BCOND LS, 18         // target: hit1_end
    MOV R3, R2          
    ADDI 46, R2         
    CMP R2, R5           // Bullet Y >= asteroid Y + 46 means no overlap
    BCOND LS, 14         // target: hit1_end
    MOV R5, R2          
    ADDI 45, R2         
    CMP R3, R2           // Bullet Y + 45 < asteroid Y means no overlap
    BCOND HI, 10         // target: hit1_end
    MOVI 2, R13          // First explosion image
    LSHI 8, R13         
    ORI 35, R13         
    MOVI 42, R14        
    LSHI 8, R14         
    ORI 248, R14        
    STOR R14, R13       
    MOVI 24, R9         
    BCOND UC, 26         // target: disable_bullet
    // hit1_end:
    CMPI 0, R10         
    BCOND NE, 23         // target: hit2_end
    MOV R11, R2         
    SUBI 200, R2        
    SUBI 215, R2        
    CMPI 91, R2         
    BCOND LS, 18         // target: hit2_end
    MOV R15, R2         
    ADDI 46, R2         
    CMP R2, R5           // Bullet Y >= asteroid Y + 46 means no overlap
    BCOND LS, 14         // target: hit2_end
    MOV R5, R2          
    ADDI 45, R2         
    CMP R15, R2          // Bullet Y + 45 < asteroid Y means no overlap
    BCOND HI, 10         // target: hit2_end
    MOVI 2, R13          // First explosion image
    LSHI 8, R13         
    ORI 39, R13         
    MOVI 42, R14        
    LSHI 8, R14         
    ORI 248, R14        
    STOR R14, R13       
    MOVI 24, R10        
    BCOND UC, 2          // target: disable_bullet
    // hit2_end:
    BCOND UC, 16         // target: frame_end
    // disable_bullet:
    MOVI 0, R4          
    STOR R4, R6         
    BCOND UC, 13         // target: frame_end
    // check_fire:
    MOV R12, R2         
    ANDI 1, R2          
    CMPI 0, R2          
    BCOND EQ, 9          // target: frame_end
    MOV R1, R11         
    STOR R11, R7        
    MOVI 1, R5          
    LSHI 8, R5          
    ORI 104, R5         
    STOR R5, R8         
    MOVI 2, R4          
    STOR R4, R6         
    // frame_end:
    BCOND UC, -70        // target: loop_trampoline
