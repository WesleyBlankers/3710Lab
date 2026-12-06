`timescale 1ns/1ps

module cpu_questaDebugger_tb;
    
	 reg clk;
	 reg reset;
	 
    wire VGA_CLK;
    wire VGA_BLANK_N;
    wire VGA_VS;
    wire VGA_HS;

    wire [7:0] VGA_R;
    wire [7:0] VGA_G;
    wire [7:0] VGA_B;
	 
    integer cycle;

    // ============================================================
    // CPU Under Test
    // ============================================================
    cpu #(
        .ADDR_WIDTH(16),
        .DATA_WIDTH(16),
        .MEM_FILE("../../../TestPrograms/Test_Glyph_Controlled_cleaned.mem")
    ) uut (
        .CLOCK_50(clk),
        .SW(10'b0),                 // Tie unused switches low
        .KEY({3'b111, ~reset}),     // Invert active-high reset for KEY[0]; keep KEY[3:1] unpressed (1)
        .GPIO_0(36'b0),             // Tie unused GPIO low
        .GPIO_1(36'b0),             // Tie unused GPIO low
        
        // Leave unused diagnostic outputs unconnected
        .LEDR(),
        .HEX0(), .HEX1(), .HEX2(), .HEX3(), .HEX4(), .HEX5(),
        
        // VGA Outputs
        .VGA_CLK(VGA_CLK),
        .VGA_BLANK_N(VGA_BLANK_N),
        .VGA_VS(VGA_VS),
        .VGA_HS(VGA_HS),
        .VGA_SYNC_N(),              // Optional: wire this up if needed
        .VGA_R(VGA_R),
        .VGA_G(VGA_G),
        .VGA_B(VGA_B)
    );

    // ============================================================
    // Clock: 10 ns period (100 MHz)
    // ============================================================
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // ============================================================
    // Reset and Simulation Control
    // ============================================================
    initial begin
        reset = 1'b1;
        cycle = 0;

        // Hold reset for two clock edges
        repeat (2) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;
    end

    // ============================================================
    // Cycle Counter
    // ============================================================
    always @(posedge clk) begin
        if (reset)
            cycle <= 0;
        else
            cycle <= cycle + 1;
    end

    // ============================================================
    // Simulation Runtime (~1.2 frames at 60 Hz)
    // ============================================================
    initial begin
        // 1 frame at 60 Hz = 16,666,667 ns (16.67 ms)
        // Run for 500 ms (5,000,000,000 ns) to capture a full frame + vertical blanking
        #1_000_000_000;
        $display("Simulation finished after %0d cycles (50 ms).", cycle);
        $stop;
    end
endmodule
