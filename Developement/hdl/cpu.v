
module cpu #(
    parameter ADDR_WIDTH = 16,
    parameter DATA_WIDTH = 16,
    parameter MEM_FILE   = "../../TestPrograms/Test_Glyph_Controlled_cleaned.mem"
)(
	 // CPU Inputs
	 input wire CLOCK_50,
	 input wire [9:0]  SW,
	 input wire [3:0]  KEY,
	 input wire [35:0] GPIO_0,
	 input wire [35:0] GPIO_1,
	 
	 // Output Diagnostics (If used)
	 output wire [9:0] LEDR,
	 output wire [6:0] HEX0,
	 output wire [6:0] HEX1,
	 output wire [6:0] HEX2,
	 output wire [6:0] HEX3,
	 output wire [6:0] HEX4,
	 output wire [6:0] HEX5,
	 
	 // VGA Outputs
    output wire VGA_CLK,
    output wire VGA_BLANK_N,
    output wire VGA_VS,
    output wire VGA_HS,
	 output wire VGA_SYNC_N,
    
    output wire [7:0] VGA_R,
    output wire [7:0] VGA_G,
    output wire [7:0] VGA_B
);

	wire clk;
	assign clk = CLOCK_50;

	wire reset;
	assign reset = ~KEY[0];
	
    // ============================================================
    // Internal Wires: Instruction, Memory, and Datapath
    // ============================================================

    // Instruction and memory interface
	 wire [15:0] AtariControllerState;
    wire [15:0] Instruction;
    wire [15:0] BramReadValue;
    wire [15:0] BramAddress;

    // Program counter
    wire [15:0] PCOut;

    // Register file data outputs
    wire [15:0] Ra;
    wire [15:0] Rb;

    // Instruction fields
    wire [7:0] Opcode;
    wire [7:0] Immediate;
    wire [3:0] AMultiplexorControl;
    wire [3:0] BMultiplexorControl;

    // ALU status flags
    wire [4:0] FlagsRegister;
	 wire FlagsRegisterEnable;

    // ============================================================
    // CPU Control Signals: FSM Outputs
    // ============================================================

    wire [15:0] RegisterEnables;

    wire PCEnable;
    wire PCImmediateMultiplexorControl;
	 wire PCTargetMultiplexorControl;
    wire InstructionRegisterEnable;
	 wire InstructionRegisterMultiplexorControl;

    wire [1:0] ALUMultiplexorControl;
    wire ImmediateMutiplexorControl;
    wire LoadStoreMultiplexorControl;
    wire BramWriteEnable;
	 
	 
	 // ============================================================
	 // VGA and Graphics Signals
	 // ============================================================

	 wire vga_clk;

	 wire vga_hs;
	 wire vga_vs;
	 wire vga_blank_n;

	 wire [9:0] hcount;
	 wire [9:0] vcount;

	 wire [15:0] memory_data;
	 wire [15:0] memory_address;
	 
	 wire FramePulse;

	 wire [15:0] glyph_address;
	 wire [23:0] rgb;
	 
	 // ============================================================
	 // Atari Controller Module
	 // ============================================================
	 
	 atari_controller controller (
        .Up(GPIO_0[34]), 
		  .Down(GPIO_0[32]), 
		  .Left(GPIO_0[30]),
        .Right(GPIO_0[28]), 
		  .Button(GPIO_0[26]),
        .AtariControllerState(AtariControllerState)
    );

    // ============================================================
    // BRAM: Instruction and Data Memory
    // Port A is used for memory reads and writes.
    // Port B is left unconnected.
    // ============================================================

    bram #(
    .DATA_WIDTH(DATA_WIDTH),
    .ADDR_WIDTH(ADDR_WIDTH),
    .MEM_FILE(MEM_FILE)
) memory (
    // Port A: CPU instruction/data access
    .data_a(Ra),
    .addr_a(BramAddress[ADDR_WIDTH-1:0]),
    .we_a(BramWriteEnable),
    .q_a(BramReadValue),

    // Port B: Glyph renderer access
    .data_b({DATA_WIDTH{1'b0}}),
    .addr_b(memory_address[ADDR_WIDTH-1:0]),
    .we_b(1'b0),
    .q_b(memory_data),

    .clk(clk)
);

    // ============================================================
    // Datapath
    // Contains the register file, ALU, and associated logic.
    // ============================================================

    datapath datapath (
        .selectA(AMultiplexorControl),
        .selectB(BMultiplexorControl),
        .RegisterEnables(RegisterEnables),
        .ImmediateMutiplexorControl(ImmediateMutiplexorControl),
        .ALUMultiplexorControl(ALUMultiplexorControl),
		  .PCOut(PCOut),
        .BramReadValue(BramReadValue),
		  .AtariControllerState(AtariControllerState),
        .Immediate(Immediate),
        .Opcode(Opcode),
        .FlagsRegister(FlagsRegister),
		  .FlagsRegisterEnable(FlagsRegisterEnable),
        .Ra(Ra),
        .Rb(Rb),
        .clk(clk),
        .reset(reset)
    );

    // ============================================================
    // CPU Finite State Machine (FSM)
    // Decodes instructions and generates CPU control signals.
    // ============================================================

    cpu_fsm fsm (
			.clk(clk),
			.reset(reset),
			.FramePulse(FramePulse),

			.Instruction(Instruction),
			.FlagsRegister(FlagsRegister),
			.FlagsRegisterEnable(FlagsRegisterEnable),

			.PCEnable(PCEnable),
			.PCImmediateMultiplexorControl(PCImmediateMultiplexorControl),
			.PCTargetMultiplexorControl(PCTargetMultiplexorControl),
			.InstructionRegisterEnable(InstructionRegisterEnable),
			.InstructionRegisterMultiplexorControl(InstructionRegisterMultiplexorControl),
			.RegisterEnables(RegisterEnables),
			.ImmediateMutiplexorControl(ImmediateMutiplexorControl),
			.BramWriteEnable(BramWriteEnable),
			.ALUMultiplexorControl(ALUMultiplexorControl),
			.LoadStoreMultiplexorControl(LoadStoreMultiplexorControl),

			.AMultiplexorControl(AMultiplexorControl),
			.BMultiplexorControl(BMultiplexorControl),
			.Opcode(Opcode),
			.Immediate(Immediate)
 );

    // ============================================================
    // Program Counter (PC)
    // Updates the instruction address based on FSM control signals.
    // ============================================================

    pc pc (
        .PCEnable(PCEnable),
        .PCImmediateMultiplexorControl(PCImmediateMultiplexorControl),
		  .PCTargetMultiplexorControl(PCTargetMultiplexorControl),
		  .PCTarget(Rb),
        .Immediate(Immediate),
        .clk(clk),
        .reset(reset),
        .PCOut(PCOut)
    );
	 
	 
	// ---------------------------------------------------------
	// Clock Divider
	// Divides the input clock to generate the pixel clock
	// used by the VGA controller and graphics modules. 25MHz.
	// ---------------------------------------------------------
    clk_divider clk_div 
	 (
    .clk(clk),
    .reset(reset),
    .div_clk(vga_clk)
    );
	 
	 
	// ---------------------------------------------------------
	// VGA Controller
	// Generates horizontal and vertical synchronization
	// signals and maintains the current pixel coordinates
	// (hcount and vcount) for the VGA display.
	// ---------------------------------------------------------
	 vga_controller vga_ctrl 
	 (
    .vga_clk(vga_clk),
    .reset(reset),

    .vga_hs(vga_hs),
    .vga_vs(vga_vs),
    .vga_blank_n(vga_blank_n),

    .hcount(hcount),
    .vcount(vcount)
	 );

	 glyph_renderer 
	 #(
	 .BULLET_COUNT(0),
	 .ASTEROID_COUNT(0),
	 .OBJECT_BASE_ADDRESS(16'd200)
	 )
	 glypher 
	 (
    .clk(vga_clk),
    .reset(reset),
    .vga_blank_n(vga_blank_n),
    .hcount(hcount),
    .vcount(vcount),
	 .FramePulse(FramePulse),
    .memory_data(memory_data),
    .memory_address(memory_address),
    .glyph_address(glyph_address),
    .rgb(rgb)
);
		
	 // ============================================================
    // BRAM Address Multiplexer
    // Selects the address for instruction fetches or data access.
    // ============================================================

    assign BramAddress = LoadStoreMultiplexorControl ? Rb : PCOut;
	 
	 // ============================================================
    // Instruction Register
    // Stores the current instruction fetched from BRAM.
    // ============================================================

    reg [15:0] InstructionRegister;

    always @(posedge clk or posedge reset) begin
        if (reset)
            InstructionRegister <= 16'b0;
        else if (InstructionRegisterEnable)
            InstructionRegister <= BramReadValue;
    end
	 
	 // Select between the BRAM output and the stored instruction.
    assign Instruction = InstructionRegisterMultiplexorControl ? InstructionRegister : BramReadValue;
	 
		// ---------------------------------------------------------
		// VGA Output Assignments
		// Connects internal signals to the top-level VGA ports.
		// ---------------------------------------------------------

		assign VGA_CLK     = vga_clk;

		assign VGA_HS      = vga_hs;
		assign VGA_VS      = vga_vs;
		assign VGA_BLANK_N = vga_blank_n;
		assign VGA_SYNC_N  = 1'b0;

		assign VGA_R = rgb[23:16];
		assign VGA_G = rgb[15:8];
		assign VGA_B = rgb[7:0];
		
	assign LEDR[0] = AtariControllerState[0];
	assign LEDR[1] = AtariControllerState[1];
	assign LEDR[2] = AtariControllerState[2];
	assign LEDR[3] = AtariControllerState[3];
	assign LEDR[4] = AtariControllerState[4];

endmodule