module clk_divider
(
	input wire clk, 
	input wire reset,
	output reg div_clk
);

always @(posedge clk, posedge reset) begin
		if (reset) begin
			div_clk <= 1'b0; 
		end
		else begin
			div_clk <= ~div_clk;
		end
	end

endmodule