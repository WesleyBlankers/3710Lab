module datapath(
    input  wire [3:0]  selectA,
    input  wire [3:0]  selectB,

    input  wire [15:0] RegisterEnables,
    input  wire        ImmediateMultiplexorControl,
	 input  wire		  FlagsRegisterEnable,
	 input  wire [1:0]  ALUMultiplexorControl,
	 input  wire [15:0] PCOut,
	 input  wire [15:0] BramReadValue,
    input  wire [15:0] AtariControllerState,

    input  wire [7:0] Immediate,
    input  wire [7:0]  Opcode,

	 output wire [4:0]  FlagsRegister,
	 output wire [15:0] Ra,
	 output wire [15:0] Rb,
    output wire [15:0] DebugR12,
	 	 
    input  wire        clk,
    input  wire        reset,
	 
	 input  wire [15:0] SignExtendControl
);

	`include "params.sv"
	
    // ============================================================
    // Register File Outputs
    // ============================================================

    wire [15:0] r0;
    wire [15:0] r1;
    wire [15:0] r2;
    wire [15:0] r3;
    wire [15:0] r4;
    wire [15:0] r5;
    wire [15:0] r6;
    wire [15:0] r7;
    wire [15:0] r8;
    wire [15:0] r9;
    wire [15:0] r10;
    wire [15:0] r11;
    wire [15:0] r12;
    wire [15:0] r13;
    wire [15:0] r14;
    wire [15:0] r15;

    // ============================================================
    // ALU Inputs
    // ============================================================

    wire [15:0] ALUA;
    wire [15:0] ALUB;
	 wire Cin;

    // ============================================================
    // ALU Outputs
    // ============================================================

    wire [15:0] ALUResult;
    wire [4:0]  ALUFlags;

    // ============================================================
    // Register File
    // ============================================================

	 wire [15:0] ALUBus; 
	 assign ALUBus = (ALUMultiplexorControl == 2'd0) ? ALUResult : (ALUMultiplexorControl == 2'd1) ? BramReadValue : (ALUMultiplexorControl == 2'd2) ? (PCOut + 16'd1) : AtariControllerState;
	

	
    regfile_2D_memory regfile (
        .ALUBus(ALUBus),

        .r0(r0),
        .r1(r1),
        .r2(r2),
        .r3(r3),
        .r4(r4),
        .r5(r5),
        .r6(r6),
        .r7(r7),
        .r8(r8),
        .r9(r9),
        .r10(r10),
        .r11(r11),
        .r12(r12),
        .r13(r13),
        .r14(r14),
        .r15(r15),

        .regEnable(RegisterEnables),
        .clk(clk),
        .reset(reset)
    );


		// ============================================================
		// ALU A Input MUX
		// ============================================================

		wire [15:0] selectedA;

		mux muxA (
			 .r0(r0),
			 .r1(r1),
			 .r2(r2),
			 .r3(r3),
			 .r4(r4),
			 .r5(r5),
			 .r6(r6),
			 .r7(r7),
			 .r8(r8),
			 .r9(r9),
			 .r10(r10),
			 .r11(r11),
			 .r12(r12),
			 .r13(r13),
			 .r14(r14),
			 .r15(r15),

			 .MUXcontrol(selectA),
			 .MUXoutput(selectedA)
		);


	 // ============================================================
	 // ALU B Input MUX
	 // ============================================================

	 wire [15:0] selectedB;

	 mux muxB (
			 .r0(r0),
			 .r1(r1),
			 .r2(r2),
			 .r3(r3),
			 .r4(r4),
			 .r5(r5),
			 .r6(r6),
			 .r7(r7),
			 .r8(r8),
			 .r9(r9),
			 .r10(r10),
			 .r11(r11),
			 .r12(r12),
			 .r13(r13),
			 .r14(r14),
			 .r15(r15),

			 .MUXcontrol(selectB),
			 .MUXoutput(selectedB)
		);
		
		assign Ra = selectedA;
		assign Rb = selectedB;

    // ============================================================
    // Immediate/Register Selection
    // ============================================================
	 
		reg [15:0] ExtendedImmediate;

		always @(*) begin
			 case (SignExtendControl)

				  // Zero extend 8-bit immediate
				  5'd16:
						ExtendedImmediate = {8'b0, Immediate};

				  // Sign extend 8-bit immediate
				  5'd8:
						ExtendedImmediate = {{8{Immediate[7]}}, Immediate};

				  // Sign extend 5-bit immediate
				  5'd5:
						ExtendedImmediate = {{11{Immediate[4]}}, Immediate[4:0]};

				  default:
						ExtendedImmediate = {8'b0, Immediate};
			 endcase
		end

		// Select immediate or register operand.
		assign ALUA = selectedA;
		assign ALUB = ImmediateMultiplexorControl ? ExtendedImmediate : selectedB;

		assign Cin = FlagsRegister[4];

    // ============================================================
    // ALU
    // ============================================================

    alu alu (
    .A(ALUA),
    .B(ALUB),
    .Cin(Cin),
    .Opcode(Opcode),
    .reset(reset),

    .C(ALUResult),
    .Flags(ALUFlags)
);

    // ============================================================
    // Flag Register
    // ============================================================

    flagReg flag_register (
        .ALUFlags(ALUFlags),
        .FlagsOut(FlagsRegister),
		  .FlagsRegisterEnable(FlagsRegisterEnable),
        .clk(clk),
        .reset(reset)
    );

endmodule
