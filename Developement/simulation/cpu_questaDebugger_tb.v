`timescale 1ns/1ps

module cpu_questaDebugger_tb;
    reg clk;
    reg reset;
    integer cycle;

    // ============================================================
    // CPU Under Test
    // ============================================================
    cpu #(
        .ADDR_WIDTH(16),
        .DATA_WIDTH(16),
        .MEM_FILE("../../../TestPrograms/Test_Glyph_Renderer.mem")
    ) uut (
        .clk(clk),
        .reset(reset)
        // Connect VGA signals here if exposed on top-level cpu module:
        // .hsync(hsync),
        // .vsync(vsync),
        // .rgb(rgb)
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
        // Run for 20 ms (20,000,000 ns) to capture a full frame + vertical blanking
        #20_000_000;
        $display("Simulation finished after %0d cycles (20 ms).", cycle);
        $stop;
    end
endmodule
