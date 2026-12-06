module cpu_fsm (
    input  wire        clk,       // System clock
    input  wire        reset,     // Active-high asynchronous reset

    input  wire [15:0] Instruction,   // Instruction currently presented to the FSM
    input  wire [4:0]  FlagsRegister,  // ALU status flags: C, L, F, Z, N
	 input  wire		  FramePulse,

    // Program counter control
    output reg         PCEnable,                    		// Enables the PC to update
    output reg         PCImmediateMultiplexorControl,		// Selects PC branch displacement
    output reg         PCTargetMultiplexorControl,		   // Selects PC jump
	 
    // Instruction register control
    output reg         InstructionRegisterEnable,   		// Enables the instruction register to capture memory data
    output reg         InstructionRegisterMultiplexorControl, // Selects which instruction source is used

    // Register file and datapath control
    output reg  [15:0] RegisterEnables,              		// One-hot register write enables
    output reg         ImmediateMutiplexorControl,   		// Selects immediate or register operand
    output reg  [1:0]  ALUMultiplexorControl,        		// Selects the appropriate ALU result/data source
	 output reg			  FlagsRegisterEnable,					// Enables FlagRegister updates.

    // Memory control
    output reg         BramWriteEnable,              		// Enables a BRAM write
    output reg         LoadStoreMultiplexorControl,  		// Selects a data-memory address instead of the PC

    // Instruction fields passed to the datapath
	 output reg  [3:0]  AMultiplexorControl,    			   // Operand A Multiplexor Select
    output reg  [3:0]  BMultiplexorControl,    				// Operand B Multiplexor Select
    output wire [7:0]  Opcode,   								// Decoded operation code
    output wire [7:0]  Immediate 								// Immediate value or branch displacement
);

    // ------------------------------------------------------------
    // Instruction decoding
    // ------------------------------------------------------------

    // Signals indicating which instruction class the current
    // instruction belongs to.
    wire RegisterInstruction;
    wire ImmediateInstruction;
    wire StoreInstruction;
    wire LoadInstruction;
    wire BranchInstruction;
	 wire JumpInstruction;
	 wire JumpAndLinkInstruction;
	 wire CompareInstruction;
	 wire CompareImmediateInstruction;
	 wire FrameInstruction;
	 wire WaitInstruction;
    wire PeripheralInstruction;

	 // CurrentState stores the active state.
    // NextState is calculated by the combinational next-state logic.
    reg [3:0] CurrentState;
    reg [3:0] NextState;

    // Indicates whether the current conditional branch should be taken.
    reg ConditionMet;
	 
    // Extract the opcode from the instruction fields.
    // This concatenation must match the instruction encoding
    // defined by the ISA.
    assign Opcode = {Instruction[15:12], Instruction[7:4]};

    // Extract the low eight bits as the immediate/displacement.
    assign Immediate = Instruction[7:0];
	 
    // Determine the instruction class from the opcode.
    cpu_decoder decoder (
        .Opcode (Opcode),
        .Rtype  (RegisterInstruction),
        .Itype  (ImmediateInstruction),
        .Stype  (StoreInstruction),
        .Ltype  (LoadInstruction),
        .Btype  (BranchInstruction),
		  .Jtype	 (JumpInstruction),
		  .JALtype(JumpAndLinkInstruction),
		  .Ctype	 (CompareInstruction),
		  .CItype (CompareImmediateInstruction),
		  .Ftype (FrameInstruction),
		  .Wtype (WaitInstruction),
          .Ptype (PeripheralInstruction)
    );

    // ------------------------------------------------------------
    // FSM state encoding
    // ------------------------------------------------------------

    // Three bits are sufficient to represent the seven states.
    localparam FETCH   			= 4'd0;  // Fetch instruction from memory
    localparam DECODE  			= 4'd1;  // Determine instruction type
    localparam R_TYPE  			= 4'd2;  // Execute register operation
	 localparam I_TYPE  			= 4'd3;  // Execute immediate operation
	 localparam C_TYPE  			= 4'd4;  // Execute Compare Operation
	 localparam CI_TYPE 			= 4'd5;  // Execute Compare Immediate Operation
    localparam STORE   			= 4'd6;  // Write data to memory
    localparam LOAD_1  			= 4'd7;  // Initiate memory read for a load
    localparam LOAD_2  			= 4'd8;  // Write loaded data into a register
    localparam BRANCH  			= 4'd9;  // Evaluate and execute a branch
	 localparam JUMP	  			= 4'd10; // Execute Jump instruction
	 localparam JAL_1	  			= 4'd11; // Execute JAL_1 instruction
	 localparam JAL_2	  			= 4'd12; // Execute JAL_2 instruction
	 localparam HOLD	  	= 4'd13; // Hold Execution State
	 localparam ADVANCE	= 4'd14; // Continue Execution State
	 localparam PERF		= 4'd15; // Transfer controller value to register

    // ------------------------------------------------------------
    // Branch-condition evaluation
    // ------------------------------------------------------------

    // Flag bit assignments:
    // FlagsRegister[4] = C: Carry
    // FlagsRegister[3] = L: Unsigned less-than
    // FlagsRegister[2] = F: Overflow
    // FlagsRegister[1] = Z: Zero
    // FlagsRegister[0] = N: Negative / signed less-than
    //
    // Instruction[11:8] selects the branch condition.
    // Verify these condition definitions against the ISA specification.
	 task EvaluateCondition;
    input [3:0] Condition;
    input [4:0] FlagRegister;
    output reg  ConditionMet;

    begin
        case (Condition)
            4'h0: ConditionMet =  FlagsRegister[1];                 		// EQ: Equal, Z = 1
            4'h1: ConditionMet = ~FlagsRegister[1];                 		// NE: Not Equal, Z = 0
            4'h2: ConditionMet =  FlagsRegister[4];                 		// CS: Carry Set, C = 1 
            4'h3: ConditionMet = ~FlagsRegister[4];                 		// CC: Carry Clear, C = 0
            4'h4: ConditionMet =  FlagsRegister[3];                 		// HI: Higher than, L = 1
            4'h5: ConditionMet = ~FlagsRegister[3];                 		// LS: Lower than or Same as, L = 0
            4'h6: ConditionMet =  FlagsRegister[0];                 		// GT: Greater than, N = 1
            4'h7: ConditionMet = ~FlagsRegister[0];                 		// LE: Less than or Equal, N = 0
            4'h8: ConditionMet =  FlagsRegister[2];                 		// FS: Flag Set, F = 1
            4'h9: ConditionMet = ~FlagsRegister[2];                 		// FC: Flag Clear, F = 0
            4'hA: ConditionMet = ~FlagsRegister[3] & ~FlagsRegister[1]; // LO: Lower than, L = 0 and Z = 0
            4'hB: ConditionMet =  FlagsRegister[3] | FlagsRegister[1];  // HS: Higher than or Same as, L = 0 or Z = 1
            4'hC: ConditionMet = ~FlagsRegister[0] & ~FlagsRegister[1]; // LT: Less than, N = 0 and Z = 0
            4'hD: ConditionMet =  FlagsRegister[0] | FlagsRegister[1];  // GE: Greater than or Equal, N = 1 or Z = 1
            4'hE: ConditionMet = 1'b1;                                  // UC: Unconditional Jump
            default: ConditionMet = 1'b0;
        endcase
		end
	 endtask

    // ------------------------------------------------------------
    // State register
    // ------------------------------------------------------------

    // Advance to the calculated next state on each rising clock edge.
    // Reset immediately returns the FSM to FETCH.
    always @(posedge clk or posedge reset) begin
        if (reset)
            CurrentState <= FETCH;
        else
            CurrentState <= NextState;
    end

    // ------------------------------------------------------------
    // Next-state logic
    // ------------------------------------------------------------

    // Determine which state should follow the current state.
    // This block is combinational, so NextState must receive a
    // default assignment to avoid inferring a latch.
    always @(*) begin

        case (CurrentState)

            // Start the instruction-fetch sequence.
            FETCH: begin
                NextState = DECODE;
            end

            // Identify the instruction class and choose its execution path.
            DECODE: begin
				EvaluateCondition(Instruction[11:8], FlagsRegister, ConditionMet);
                if (RegisterInstruction)
                    NextState = R_TYPE;
					 else if (ImmediateInstruction)
						  NextState = I_TYPE;
				    else if (CompareInstruction)
						  NextState = C_TYPE;
				    else if (CompareImmediateInstruction)
						  NextState = CI_TYPE;
                else if (StoreInstruction)
                    NextState = STORE;
                else if (LoadInstruction)
                    NextState = LOAD_1;
                else if (BranchInstruction)
                    NextState = BRANCH;
				    else if (JumpInstruction)
						  NextState = JUMP;
				    else if (JumpAndLinkInstruction)
						  NextState = JAL_1;
					 else if (PeripheralInstruction)
                          NextState = PERF;
					 else if (FrameInstruction)
						  NextState = HOLD;
					 else if (WaitInstruction)
						  NextState = ADVANCE;
                else
                    NextState = FETCH;  // Unsupported instruction
            end

            // Register operation.
            R_TYPE: begin
                NextState = FETCH;
            end
				
				// Immediate operation.
            I_TYPE: begin
                NextState = FETCH;
            end

				// Compare operation.
            C_TYPE: begin
                NextState = FETCH;
            end
				
				// Compare Immediate operation.
            CI_TYPE: begin
                NextState = FETCH;
            end

            // Store completes after writing data to memory.
            STORE: begin
                NextState = FETCH;
            end

            // Load is split into a memory-read phase and a write-back phase.
            LOAD_1: begin
                NextState = LOAD_2;
            end

            // Finish the load by writing the data into its destination register.
            LOAD_2: begin
                NextState = FETCH;
            end

            // Branch execution completes and returns to instruction fetch.
            BRANCH: begin
                NextState = FETCH;
            end
				
				// Jump execution completes and returns to instruction fetch.
				JUMP: begin
					 NextState = FETCH;
				end
				
				// Jump and Link completes first stage and goes to second stage.
				JAL_1: begin
					 NextState = JAL_2;
				end
				
				// Jump and Link execution completes and returns to instruction fetch.
				JAL_2: begin
					 NextState = FETCH;
				end
				
				// Frame instruction waits for VGA to start a new frame.
				HOLD: begin
					 if (FramePulse) begin
						  NextState = ADVANCE;
					 end else
						  NextState = HOLD;
				end
				
			   // Frame instruction waits for VGA to start a new frame.
				PERF: begin
                    NextState = FETCH;
                end

			   // Frame instruction waits for VGA to start a new frame.
				ADVANCE: begin
					 NextState = FETCH;
				end

            // Recover from an invalid state.
            default: begin
                NextState = FETCH;
            end
        endcase
    end


    // ------------------------------------------------------------
    // Output/control logic
    // ------------------------------------------------------------

    // Default every output before decoding the current state.
    // This prevents unintended latches in combinational logic.
    always @(*) begin
        PCEnable                            		= 1'b0;
        PCImmediateMultiplexorControl           = 1'b0;
		  PCTargetMultiplexorControl					= 1'b0;
        InstructionRegisterEnable          	 	= 1'b0;
        InstructionRegisterMultiplexorControl 	= 1'b0;
        RegisterEnables                      	= 16'b0;
        ImmediateMutiplexorControl           	= 1'b0;
        BramWriteEnable                      	= 1'b0;
        ALUMultiplexorControl                	= 2'd0;
        LoadStoreMultiplexorControl          	= 1'b0;
		  FlagsRegisterEnable	= 1'b0;

        // These fields are irrelevant unless the active state uses them.
        BMultiplexorControl = 4'bxxxx;
        AMultiplexorControl  = 4'bxxxx;

        case (CurrentState)

            // ----------------------------------------------------
            // FETCH
            // ----------------------------------------------------
            FETCH: begin
                // Fetch-stage control signals go here.
                //
                // For synchronous BRAM, remember that the memory output
                // becomes valid after the clock edge that samples its
                // address. The FSM must account for that read latency.
            end

            // ----------------------------------------------------
            // DECODE
            // ----------------------------------------------------
            DECODE: begin
                // Decode-stage control signals go here.
                // The instruction fields must remain stable while decoded.
            end

            // ----------------------------------------------------
            // R_TYPE: register operation
            // ----------------------------------------------------
            R_TYPE: begin
                // Advance the PC after executing the instruction.
                PCEnable = 1'b1;

                // Enable writing to the destination register.
                // Shifting 1 by the destination index produces a one-hot mask.
                RegisterEnables = 16'b1 << Instruction[11:8];

                // Pass the register indices to the datapath.
					 AMultiplexorControl  = Instruction[3:0];
                BMultiplexorControl = Instruction[11:8];
					 
					 // Enable FlagRegister Updates
					 FlagsRegisterEnable = 1'b1;
            end
				
            // ----------------------------------------------------
            // I_TYPE: immediate operation
            // ----------------------------------------------------
            I_TYPE: begin
                // Advance the PC after executing the instruction.
                PCEnable = 1'b1;

                // Enable writing to the destination register.
                // Shifting 1 by the destination index produces a one-hot mask.
                RegisterEnables = 16'b1 << Instruction[11:8];

                // Select the immediate operand for immediate instructions.
                ImmediateMutiplexorControl = ImmediateInstruction;

                // Pass the register indices to the datapath.
					 AMultiplexorControl  = Instruction[11:8];
					 
					 // Enable FlagRegister Updates
					 FlagsRegisterEnable = 1'b1;
            end
				
            // ----------------------------------------------------
            // C_TYPE: Compare operation
            // ----------------------------------------------------
            C_TYPE: begin
                // Advance the PC after executing the instruction.
                PCEnable = 1'b1;

                // Pass the register indices to the datapath.
					 AMultiplexorControl  = Instruction[11:8];
                BMultiplexorControl = Instruction[3:0];
					 
					 // Enable FlagRegister Updates
					 FlagsRegisterEnable = 1'b1;
            end
				
				// ----------------------------------------------------
            // CI_TYPE: Compare immediate operation
            // ----------------------------------------------------
            CI_TYPE: begin
                // Advance the PC after executing the instruction.
                PCEnable = 1'b1;
					 
					 // Select the immediate operand for immediate instructions.
                ImmediateMutiplexorControl = ImmediateInstruction;

                // Pass the register indices to the datapath.
					 AMultiplexorControl  = Instruction[11:8];
					 
					 // Enable FlagRegister Updates
					 FlagsRegisterEnable = 1'b1;
            end

            // ----------------------------------------------------
            // STORE: write register data to memory
            // ----------------------------------------------------
            STORE: begin
                // Advance the PC after the store.
                PCEnable = 1'b1;

                // Enable writing to BRAM.
                BramWriteEnable = 1'b1;

                // Select the register containing the memory address.
                LoadStoreMultiplexorControl = 1'b1;

                // Select the registers needed by the store operation.
					 AMultiplexorControl  = Instruction[11:8];
                BMultiplexorControl = Instruction[3:0];
            end

            // ----------------------------------------------------
            // LOAD_1: initiate a memory read
            // ----------------------------------------------------
            LOAD_1: begin
                // Advance the PC according to the current CPU design.
                // Confirm that this timing matches the BRAM read latency.
                PCEnable = 1'b1;

                // Select the load address instead of the instruction PC.
                LoadStoreMultiplexorControl = 1'b1;

                // Control whether memory data or the saved instruction
                // is presented to the instruction-decoding logic.
                InstructionRegisterEnable = 1'b1;
					 InstructionRegisterMultiplexorControl = 1'b1;

                // Provide the registers involved in the load operation.
					 AMultiplexorControl  = Instruction[11:0];
                BMultiplexorControl = Instruction[3:0];
            end

            // ----------------------------------------------------
            // LOAD_2: write loaded data to the destination register
            // ----------------------------------------------------
            LOAD_2: begin
                // Select the memory-read data path for the load write-back.
                ALUMultiplexorControl = 2'd1;

                // Select the previously saved instruction rather than
                // interpreting the loaded data as an instruction.
                InstructionRegisterMultiplexorControl = 1'b1;

                // Enable the destination register.
                RegisterEnables = 16'b1 << Instruction[11:8];
            end

            // ----------------------------------------------------
            // BRANCH: conditionally update the PC
            // ----------------------------------------------------
            BRANCH: begin
                // Update the PC only if the decoded condition is satisfied.
                PCEnable = ConditionMet;

                // Select the branch-displacement path in the PC logic.
                PCImmediateMultiplexorControl = 1'b1;
            end
				
				// ----------------------------------------------------
            // JUMP: conditionally jump the PC.
            // ----------------------------------------------------
            JUMP: begin
                // Jump to the PC only if the decoded condition is satisfied.
                PCEnable = ConditionMet;
					 
                // Select the jump-displacement path in the PC logic.
                PCTargetMultiplexorControl = 1'b1;
					 BMultiplexorControl = Instruction[3:0];
					 
            end
				
				
				// ----------------------------------------------------
            // JAL_1: Copy PC value into destination register.
            // ----------------------------------------------------
            JAL_1: begin				
					 // Activate MUX which connects the PC + 1 to the ALUBus on the next clock.
					 ALUMultiplexorControl = 2'd2;
					 
					 // Enable the destination register.
                RegisterEnables = 16'b1 << Instruction[11:8];
					 
					 // Control whether memory data or the saved instruction
                // is presented to the instruction-decoding logic.
                InstructionRegisterEnable = 1'b1;
					 InstructionRegisterMultiplexorControl = 1'b1;
				end

				// ----------------------------------------------------
            // JAL_2: Jump the PC
            // ----------------------------------------------------
            JAL_2: begin
				    // Jump to the PCTarget in BMultiplexorControl
                PCEnable = 1'b1;
				
				    // Select the previously saved instruction rather than
                // interpreting the newly loaded data as an instruction.
                InstructionRegisterMultiplexorControl = 1'b1;
					 
					 // Select the jump-displacement path in the PC logic.
                PCTargetMultiplexorControl = 1'b1;
					 BMultiplexorControl = Instruction[3:0];
				end
				// ----------------------------------------------------
            // PERF: Advance PC when the VGA signals the beginning of a new frame.
            // ----------------------------------------------------
				PERF: begin
                    RegisterEnables = 16'h1000; // Write R12.
                    ALUMultiplexorControl = 2'd3; // Controller input.
                    PCEnable = 1'b1;
				end
				
				// ----------------------------------------------------
            // FRAME: Advance PC when the VGA signals the beginning of a new frame.
            // ----------------------------------------------------
				ADVANCE: begin
					 PCEnable = 1'b1;
				end
				
            // ----------------------------------------------------
            // Invalid state
            // ----------------------------------------------------
            default: begin
                // All outputs remain at their default values.
            end
        endcase
    end
endmodule
