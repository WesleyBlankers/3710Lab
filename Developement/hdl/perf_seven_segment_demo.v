// Copy into top.v, select top in Quartus, and compile from the synthesis folder.
// Press the board reset button once after programming. rst is active-low.
// HEX0: up=4, down=3, left=2, right=1, button=0; blank if idle.
// Multiple presses use the above order as priority.
module perf_seven_segment_demo (
    input wire clk,
    input wire rst,
    input wire [35:0] GPIO_0,
    output wire [6:0] HEX0
);
    wire [15:0] sampled_r12;
    reg [3:0] digit;
    wire [6:0] segments;

    cpu #(.MEM_FILE("../CR16_Assembler/perf_demo.mem")) demo_cpu (
        .clk(clk), .reset(~rst), .GPIO_0(GPIO_0), .DebugR12(sampled_r12),
        .VGA_CLK(), .VGA_BLANK_N(), .VGA_VS(), .VGA_HS(),
        .VGA_R(), .VGA_G(), .VGA_B()
    );

    always @(*) begin
        if      (sampled_r12[4]) digit = 4'd4;
        else if (sampled_r12[3]) digit = 4'd3;
        else if (sampled_r12[2]) digit = 4'd2;
        else if (sampled_r12[1]) digit = 4'd1;
        else                     digit = 4'd0;
    end

    HexTo7Seg decoder (.hex_input(digit), .segment_display(segments));
    assign HEX0 = (|sampled_r12[4:0]) ? segments : 7'b1111111;
endmodule
