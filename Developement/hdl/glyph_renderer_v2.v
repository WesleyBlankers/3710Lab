// Copy of glyph_renderer for the new four-word object format.
// Object table: GlyphID, XPos, YPos, GlyphAddress.
// Glyph data: WIDTH, HEIGHT, then row-major RGB565 pixels.
module glyph_renderer_v2
#(
    parameter BULLET_COUNT = 10,
    parameter ASTEROID_COUNT = 8,
    parameter OBJECT_BASE_ADDRESS = 16'd500,
    parameter OBJECT_COUNT = 1 + BULLET_COUNT + ASTEROID_COUNT
)(
    input wire clk,
    input wire reset,
    input wire vga_blank_n,
    input wire [9:0] hcount,
    input wire [9:0] vcount,
    output reg FramePulse,
    input wire [15:0] memory_data,
    output wire [15:0] memory_address,
    output wire [15:0] glyph_address,
    output reg [23:0] rgb
);

    localparam OBJECT_WORDS = 4;

    // Cached object state. A nonzero GlyphID enables an object.
    reg object_enable [0:OBJECT_COUNT-1];
    reg [15:0] object_x [0:OBJECT_COUNT-1];
    reg [15:0] object_y [0:OBJECT_COUNT-1];
    reg [15:0] object_mem_address [0:OBJECT_COUNT-1];
    reg [15:0] object_glyph_width [0:OBJECT_COUNT-1];
    reg [15:0] object_glyph_height [0:OBJECT_COUNT-1];

    // =====================================================
    // 1. READ OBJECT DATA FROM MEMORY
    // =====================================================

    // The entire vertical blank is available for object reads.
    // No visible pixels need memory during these 45 lines.
    wire object_read_period;
    assign object_read_period = (vcount >= 10'd515) || (vcount < 10'd35);

    localparam IDLE    = 2'd0;
    localparam REQUEST = 2'd1;
    localparam CAPTURE = 2'd2;
    localparam DONE    = 2'd3;

    reg [1:0] state;
    integer object_index;
    reg [2:0] field_index;
    reg objects_loaded;

    wire [15:0] object_base;
    wire [15:0] object_read_address;
    wire read_object_data;

    assign object_base = OBJECT_BASE_ADDRESS + object_index * OBJECT_WORDS;

    // Fields 0-3 are in the object table; fields 4-5 are in the glyph header.
    assign object_read_address =
        (field_index == 3'd4) ? object_mem_address[object_index] :
        (field_index == 3'd5) ? object_mem_address[object_index] + 16'd1 :
        object_base + field_index;

    assign read_object_data = object_read_period &&
                              ((state == REQUEST) || (state == CAPTURE));

    assign memory_address = read_object_data ? object_read_address : glyph_address;

    integer j;
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            object_index <= 0;
            field_index <= 3'd0;
            objects_loaded <= 1'b0;
            for (j = 0; j < OBJECT_COUNT; j = j + 1)
                object_enable[j] <= 1'b0;
        end
        else begin
            // Do not allow an unfinished object scan to steal visible pixel reads.
            if (!object_read_period) begin
                state <= IDLE;
            end
            else begin
                case (state)
                    IDLE: begin
                        object_index <= 0;
                        field_index <= 3'd0;
                        objects_loaded <= 1'b0;
                        state <= REQUEST;
                    end

                    // Hold the address for the synchronous BRAM read.
                    REQUEST: begin
                        state <= CAPTURE;
                    end

                    CAPTURE: begin
                        case (field_index)
                            3'd0: object_enable[object_index] <= (memory_data != 16'd0);
                            3'd1: object_x[object_index] <= memory_data;
                            3'd2: object_y[object_index] <= memory_data;
                            3'd3: object_mem_address[object_index] <= memory_data;
                            3'd4: object_glyph_width[object_index] <= memory_data;
                            3'd5: object_glyph_height[object_index] <= memory_data;
                            default: ;
                        endcase

                        // An unused object needs only its ID read.
                        // Otherwise, finish after reading the height header.
                        if ((field_index == 3'd0 && memory_data == 16'd0) ||
                            field_index == 3'd5) begin
                            field_index <= 3'd0;
                            if (object_index == OBJECT_COUNT - 1) begin
                                objects_loaded <= 1'b1;
                                state <= DONE;
                            end
                            else begin
                                object_index <= object_index + 1;
                                state <= REQUEST;
                            end
                        end
                        else begin
                            field_index <= field_index + 1'b1;
                            state <= REQUEST;
                        end
                    end

                    // Read each object only once per vertical blank.
                    DONE: begin
                        state <= DONE;
                    end

                    default: state <= IDLE;
                endcase
            end
        end
    end

    // =====================================================
    // 2. CHECK IF CURRENT PIXEL IS INSIDE A GLYPH
    // =====================================================

    wire [9:0] x_pos, y_pos;
    assign x_pos = hcount - 10'd144;
    assign y_pos = vcount - 10'd35;

    reg in_glyph;
    reg signed [17:0] center_x, center_y;
    reg signed [17:0] glyph_width, glyph_height;
    reg signed [17:0] left_x, top_y;
    wire signed [17:0] screen_x, screen_y;

    assign screen_x = $signed({8'b0, x_pos});
    assign screen_y = $signed({8'b0, y_pos});

    reg [15:0] selected_x, selected_y, selected_width;
    reg [15:0] selected_mem_address;
    integer i;

    always @(*) begin
        in_glyph = 1'b0;
        center_x = 18'sd0;
        center_y = 18'sd0;
        glyph_width = 18'sd0;
        glyph_height = 18'sd0;
        left_x = 18'sd0;
        top_y = 18'sd0;
        selected_x = 16'd0;
        selected_y = 16'd0;
        selected_width = 16'd0;
        selected_mem_address = 16'd0;

        // Preserve center-based positions and lowest-slot display priority.
        for (i = OBJECT_COUNT - 1; i >= 0; i = i - 1) begin
            if (objects_loaded && vga_blank_n && object_enable[i]) begin
                // Signed coordinates allow partially off-screen objects.
                center_x = $signed({{2{object_x[i][15]}}, object_x[i]});
                center_y = $signed({{2{object_y[i][15]}}, object_y[i]});
                glyph_width = $signed({2'b00, object_glyph_width[i]});
                glyph_height = $signed({2'b00, object_glyph_height[i]});

                left_x = center_x - (glyph_width / 2);
                top_y = center_y - (glyph_height / 2);

                if ((glyph_width > 0) && (glyph_height > 0) &&
                    (screen_x >= left_x) && (screen_x < left_x + glyph_width) &&
                    (screen_y >= top_y) && (screen_y < top_y + glyph_height)) begin
                    in_glyph = 1'b1;
                    selected_x = screen_x - left_x;
                    selected_y = screen_y - top_y;
                    selected_width = object_glyph_width[i];
                    selected_mem_address = object_mem_address[i];
                end
            end
        end
    end

    // =====================================================
    // 3. CALCULATE PIXEL MEMORY ADDRESS
    // =====================================================

    wire [31:0] calculated_address;
    wire pixel_request;

    // Skip the width and height headers. Width is the row stride.
    assign calculated_address = selected_mem_address + 32'd2
                              + (selected_y * selected_width) + selected_x;

    assign pixel_request = in_glyph && !read_object_data &&
                           (calculated_address <= 32'h0000FFFF);
    assign glyph_address = pixel_request ? calculated_address[15:0] : 16'd0;

    // =====================================================
    // 4. CONVERT RGB565 TO 24-BIT RGB
    // =====================================================

    // Preserve the registered pixel data and boundary gating used to
    // remove the vertical-line artifact in the original hardware test.
    reg pixel_valid;
    reg [15:0] pixel_data;

    always @(posedge clk) begin
        if (reset) begin
            pixel_valid <= 1'b0;
            pixel_data <= 16'd0;
        end
        else begin
            pixel_valid <= vga_blank_n && pixel_request;
            pixel_data <= memory_data;
        end
    end

    wire [7:0] red, green, blue;
    wire [23:0] pixel_rgb;
    assign red   = {pixel_data[15:11], pixel_data[15:13]};
    assign green = {pixel_data[10:5], pixel_data[10:9]};
    assign blue  = {pixel_data[4:0], pixel_data[4:2]};
    assign pixel_rgb = {red, green, blue};

	 
	 
always @(*) begin
    if (vga_blank_n && pixel_request && pixel_valid && pixel_data != 16'h0000)
        rgb = pixel_rgb;
    else
        rgb = 24'h000000;
end

    // Logic for the FRAME instruction.
    always @(posedge clk or posedge reset) begin
        if (reset)
            FramePulse <= 1'b0;
        else
            FramePulse <= (x_pos == 0 && y_pos == 0);
    end

endmodule
