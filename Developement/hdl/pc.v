module pc(
input      		PCEnable,
input				PCImmediateMultiplexorControl,
input				PCTargetMultiplexorControl,
input	[15:0]   PCTarget,
input [7:0]		Immediate,
input 			clk,
input       	reset,
output reg [15:0]	PCOut,
output reg [15:0] InstructionCount
);

wire [15:0] PCDisplaced;
wire [15:0] PCUpdated;
wire signed [15:0] SignExtendedImmediate;

assign SignExtendedImmediate = {{8{Immediate[7]}}, Immediate};

// NOTE: ISA calls for displacement to be 2's Complement.
assign PCDisplaced = PCImmediateMultiplexorControl ? (PCOut + SignExtendedImmediate) : (PCOut + 16'd1);
assign PCUpdated = PCTargetMultiplexorControl ? PCTarget : PCDisplaced;

always @(posedge clk or posedge reset)
begin
    if (reset) begin
        PCOut <= 16'd0;
        InstructionCount <= 16'd0;
    end
    else if (PCEnable) begin
        PCOut <= PCUpdated;
        InstructionCount <= InstructionCount + 16'd1;
    end
end
		
endmodule
	
