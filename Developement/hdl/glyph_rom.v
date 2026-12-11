module glyph_rom
#(
    parameter DATA_WIDTH = 16,
    parameter ADDR_WIDTH = 17,
    parameter DEPTH = 81920,
    parameter MEM_FILE = ""
)
(
    input wire clk,
    input wire [ADDR_WIDTH-1:0] address,
    output reg [DATA_WIDTH-1:0] glyph_data
);

    reg [DATA_WIDTH-1:0] rom [0:DEPTH-1];

    // Initialize ROM with glyph data
    initial begin
        if (MEM_FILE != "")
            $readmemb(MEM_FILE, rom);
    end

    // Read glyph data from ROM
    always @(posedge clk) begin
        glyph_data <= rom[address];
    end

endmodule