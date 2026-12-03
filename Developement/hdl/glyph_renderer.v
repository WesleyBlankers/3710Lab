module glyph_renderer
#(
    parameter BULLET_COUNT = 10,
    parameter ASTEROID_COUNT = 8,
    parameter OBJECT_BASE_ADDRESS = 16'h0000
)(
    input wire clk,
    input wire reset,

    input wire vga_blank_n,
    input wire [9:0] hcount,
    input wire [9:0] vcount,
	 
	 output reg FramePulse,

    // Data received from BRAM
    input wire [15:0] memory_data,

    // Address sent to BRAM
    output wire [15:0] memory_address,

    // Address of selected glyph pixel
    output wire [15:0] glyph_address,

    output reg [23:0] rgb
);

    localparam OBJECT_COUNT = 1 + BULLET_COUNT + ASTEROID_COUNT;
    localparam OBJECT_WORDS = 7;

    // Object information stored in registers
    reg [9:0] object_x [0:OBJECT_COUNT-1];
    reg [9:0] object_y [0:OBJECT_COUNT-1];
    reg [15:0] object_rotation [0:OBJECT_COUNT-1];
    reg [15:0] object_mem_address [0:OBJECT_COUNT-1];
    reg object_enable [0:OBJECT_COUNT-1];
    reg [15:0] object_dx [0:OBJECT_COUNT-1];
    reg [15:0] object_dy [0:OBJECT_COUNT-1];

    // Glyph sizes retrieved from glyph headers
    reg [9:0] object_glyph_size [0:OBJECT_COUNT-1];

    // =====================================================
    // 1. READ OBJECT DATA FROM MEMORY
    // =====================================================

    wire horizontal_read_period;
    wire vertical_read_period;
    wire object_read_period;

    // Horizontal front porch and sync
    assign horizontal_read_period =
		  (hcount >= 10'd784) || (hcount < 10'd144);

    // Vertical front porch and sync
    assign vertical_read_period =
		  (vcount >= 10'd515) || (vcount < 10'd35);

    assign object_read_period =
        horizontal_read_period && vertical_read_period;


    // Memory-reading FSM states
    localparam IDLE    = 2'd0;
    localparam REQUEST = 2'd1;
    localparam CAPTURE = 2'd2;
    localparam DONE    = 2'd3;

    reg [1:0] state;

    integer object_index;
    reg [2:0] field_index;

    reg objects_loaded;

    wire [15:0] object_read_address;
    wire read_object_data;

    // Fields 0-6 contain object information.
    // Field 7 retrieves the size from the glyph header.
    assign object_read_address =
        (field_index == 3'd7) ?
        object_mem_address[object_index] + 16'd1 :
        OBJECT_BASE_ADDRESS
        + (object_index * OBJECT_WORDS)
        + field_index;

    assign read_object_data = (state == REQUEST) || (state == CAPTURE);

    // Select between reading object data and pixel data
    assign memory_address = read_object_data ?
                            object_read_address :
                            glyph_address;


    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            object_index <= 0;
            field_index <= 3'd0;
            objects_loaded <= 1'b0;
        end
        else begin
            case (state)

                IDLE: begin
                    if (vertical_read_period) begin
                        object_index <= 0;
                        field_index <= 3'd0;
                        state <= REQUEST;
                    end
                end

                // Send the address to BRAM
                REQUEST: begin
                    if (object_read_period) begin
                        state <= CAPTURE;
                    end
                end

                // Store the data returned from BRAM
                CAPTURE: begin

                    case (field_index)

                        3'd0:
                            object_x[object_index]
                                <= memory_data[9:0];

                        3'd1:
                            object_y[object_index]
                                <= memory_data[9:0];

                        3'd2:
                            object_rotation[object_index]
                                <= memory_data;

                        3'd3:
                            object_mem_address[object_index]
                                <= memory_data;

                        3'd4:
                            object_enable[object_index]
                                <= (memory_data != 16'd0);

                        3'd5:
                            object_dx[object_index]
                                <= memory_data;

                        3'd6:
                            object_dy[object_index]
                                <= memory_data;

                        3'd7:
                            object_glyph_size[object_index]
                                <= memory_data[9:0];

                    endcase

                    // Finished reading the current object
                    if (field_index == 3'd7) begin
                        field_index <= 3'd0;

                        // Finished reading all objects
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

                // Wait until the vertical read period ends
                DONE: begin
                    if (!vertical_read_period) begin
                        state <= IDLE;
                    end
                end

                default: begin
                    state <= IDLE;
                end

            endcase
        end
    end


    // =====================================================
    // 2. CHECK IF CURRENT PIXEL IS INSIDE A GLYPH
    // =====================================================

    wire [9:0] x_pos, y_pos;

    // Convert VGA counters to screen coordinates
    assign x_pos = hcount - 10'd144;
    assign y_pos = vcount - 10'd35;

    reg in_glyph;

    reg signed [11:0] center_x, center_y, glyph_size;
    reg signed [11:0] left_x, top_y;

    wire signed [11:0] screen_x, screen_y;

    assign screen_x = $signed({2'b00, x_pos});
    assign screen_y = $signed({2'b00, y_pos});

    reg [9:0] selected_x, selected_y, selected_width;
    reg [15:0] selected_mem_address;

    integer i;

    always @(*) begin

        in_glyph = 1'b0;

        glyph_size = 12'd0;
        center_x = 12'd0;
        center_y = 12'd0;
        left_x = 12'd0;
        top_y = 12'd0;

        selected_x = 10'd0;
        selected_y = 10'd0;
        selected_width = 10'd0;
        selected_mem_address = 16'd0;

        // Check asteroids first, then bullets, then ship.
        // The ship has the highest display priority.
        for (i = OBJECT_COUNT - 1; i >= 0; i = i - 1) begin

            glyph_size =
                $signed({2'b00, object_glyph_size[i]});

            center_x =
                $signed({2'b00, object_x[i]});

            center_y =
                $signed({2'b00, object_y[i]});

            left_x = center_x - (glyph_size / 2);
            top_y = center_y - (glyph_size / 2);

            if (objects_loaded &&
                vga_blank_n &&
                object_enable[i] &&
                (glyph_size > 0) &&
                (screen_x >= left_x) &&
                (screen_x < left_x + glyph_size) &&
                (screen_y >= top_y) &&
                (screen_y < top_y + glyph_size)) begin

                in_glyph = 1'b1;

                selected_x = screen_x - left_x;
                selected_y = screen_y - top_y;
                selected_width = glyph_size;
                selected_mem_address = object_mem_address[i];

            end
        end
    end


    // =====================================================
    // 3. CALCULATE PIXEL MEMORY ADDRESS
    // =====================================================

    wire [31:0] calculated_address;

    // Add 2 to account for the glyph header
    assign calculated_address =
        selected_mem_address + 16'd2
        + (selected_y * selected_width)
        + selected_x;

    assign glyph_address = in_glyph ?
                           calculated_address[15:0] :
                           16'd0;


    // =====================================================
    // 4. CONVERT RGB565 TO 24-BIT RGB
    // =====================================================

    // Delay the pixel validity signal to account for
    // the synchronous BRAM read.
    reg pixel_valid;

    always @(posedge clk) begin
        if (reset)
            pixel_valid <= 1'b0;
        else
            pixel_valid <= vga_blank_n && in_glyph;
    end

    wire [7:0] red;
    wire [7:0] green;
    wire [7:0] blue;

    wire [23:0] pixel_rgb;

    assign red   = {memory_data[15:11], memory_data[15:13]};
	 assign green = {memory_data[10:5],  memory_data[10:9]};
	 assign blue  = {memory_data[4:0],   memory_data[4:2]};

    assign pixel_rgb = {red, green, blue};

    always @(*) begin
        if (pixel_valid && memory_data != 16'h0000)
            rgb = pixel_rgb;
        else
            rgb = 24'h000000;
    end
	 
	 // Logic for FRAME instruction.
		always @(posedge clk or posedge reset) begin
			 if (reset) begin
				  FramePulse <= 1'b0;
			 end
			 else begin
				  FramePulse <= (x_pos == 0 && y_pos == 0);
			 end
		end
	 

endmodule