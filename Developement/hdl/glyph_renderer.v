// =========================================================================
// glyph_renderer
//
// Object table layout in BRAM (4 words per object, see program.asm):
//
//   OBJECT_BASE_ADDRESS + 4*n + 0 : Glyph ID  (0 = empty, 1..5 = visible, 6 = EOF)
//   OBJECT_BASE_ADDRESS + 4*n + 1 : Xpos      (CENTER of the glyph, signed)
//   OBJECT_BASE_ADDRESS + 4*n + 2 : Ypos      (CENTER of the glyph, signed)
//   OBJECT_BASE_ADDRESS + 4*n + 3 : Glyph address (start of the glyph in BRAM)
//
// Glyph layout in BRAM:
//
//   glyph address + 0 : width  (pixels)
//   glyph address + 1 : height (pixels)
//   glyph address + 2 : first RGB565 pixel, row-major, width*height words
//
// Pixel value 16'h0000 is treated as transparent.
// Lower object numbers have higher display priority (object 0 is on top).
//
// Memory timing
//   MEM_LATENCY is the number of clock cycles between presenting memory_address
//   and memory_data being valid for it:
//     0 = memory data follows the address in the same cycle (asynchronous read,
//         or a RAM clocked on the opposite clock edge)
//     1 = ordinary synchronous RAM read (registered address OR registered output)
//   (2 or more is not supported: the object-table reader captures data one clock
//    after requesting it.)
//   The output rgb is delayed by MEM_LATENCY cycles relative to hcount/vcount.
//   Symptom of a wrong value: a 1 pixel wide bar on one side of every glyph.
//
//   IDLE_ADDRESS is read whenever no glyph covers the current pixel. It MUST hold
//   the value 0 so that any timing mismatch shows black instead of garbage. By
//   default it is the word right after the EOF marker that follows the object table.
// =========================================================================
module glyph_renderer
#(
    parameter OBJECT_COUNT = 25,
    parameter OBJECT_BASE_ADDRESS = 16'd2048,
    parameter MEM_LATENCY = 0,
    parameter [15:0] IDLE_ADDRESS = OBJECT_BASE_ADDRESS + 4 * OBJECT_COUNT + 1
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

    // ---- Object table layout ----
    localparam OBJECT_WORDS = 4;

    // Glyph IDs
    localparam [15:0] GLYPH_ID_EMPTY = 16'd0;
    localparam [15:0] GLYPH_ID_EOF   = 16'd6;

    // Fields read for each object, in order. Fields 0-3 come from the
    // object table, fields 4-5 come from the glyph's header.
    localparam [2:0] FIELD_ID         = 3'd0;
    localparam [2:0] FIELD_X          = 3'd1;
    localparam [2:0] FIELD_Y          = 3'd2;
    localparam [2:0] FIELD_GLYPH_ADDR = 3'd3;
    localparam [2:0] FIELD_WIDTH      = 3'd4;
    localparam [2:0] FIELD_HEIGHT     = 3'd5;
    localparam [2:0] FIELD_LAST       = FIELD_HEIGHT;

    // ---- Glyph header layout ----
    // If your glyph headers are stored as {height, width}, swap these two.
    localparam [15:0] GLYPH_HEADER_WIDTH_OFFSET  = 16'd0;
    localparam [15:0] GLYPH_HEADER_HEIGHT_OFFSET = 16'd1;
    localparam [15:0] GLYPH_HEADER_WORDS         = 16'd2;

    // Object information stored in registers
    reg        object_enable      [0:OBJECT_COUNT-1];
    reg signed [11:0] object_x    [0:OBJECT_COUNT-1];   // center X (signed)
    reg signed [11:0] object_y    [0:OBJECT_COUNT-1];   // center Y (signed)
    reg [15:0] object_mem_address [0:OBJECT_COUNT-1];

    // Glyph sizes retrieved from glyph headers
    reg [9:0]  object_glyph_width  [0:OBJECT_COUNT-1];
    reg [9:0]  object_glyph_height [0:OBJECT_COUNT-1];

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

    // Set when a glyph ID of EOF has been read this frame. Every object
    // after it is disabled.
    reg eof_seen;

    wire [15:0] object_read_address;
    wire read_object_data;

    // Fields 0-3 are read from the object table.
    // Fields 4-5 are read from the glyph header the object points at.
    assign object_read_address =
        (field_index == FIELD_WIDTH) ?
            object_mem_address[object_index] + GLYPH_HEADER_WIDTH_OFFSET :
        (field_index == FIELD_HEIGHT) ?
            object_mem_address[object_index] + GLYPH_HEADER_HEIGHT_OFFSET :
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
            field_index <= FIELD_ID;
            objects_loaded <= 1'b0;
            eof_seen <= 1'b0;
        end
        else begin
            case (state)

                IDLE: begin
                    if (vertical_read_period) begin
                        object_index <= 0;
                        field_index <= FIELD_ID;
                        eof_seen <= 1'b0;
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

                        FIELD_ID: begin
                            object_enable[object_index]
                                <= (memory_data != GLYPH_ID_EMPTY) &&
                                   (memory_data != GLYPH_ID_EOF)   &&
                                   !eof_seen;

                            if (memory_data == GLYPH_ID_EOF)
                                eof_seen <= 1'b1;
                        end

                        FIELD_X:
                            object_x[object_index]
                                <= memory_data[11:0];

                        FIELD_Y:
                            object_y[object_index]
                                <= memory_data[11:0];

                        FIELD_GLYPH_ADDR:
                            object_mem_address[object_index]
                                <= memory_data;

                        FIELD_WIDTH:
                            object_glyph_width[object_index]
                                <= memory_data[9:0];

                        FIELD_HEIGHT:
                            object_glyph_height[object_index]
                                <= memory_data[9:0];

                        default: ;

                    endcase

                    // Finished reading the current object
                    if (field_index == FIELD_LAST) begin
                        field_index <= FIELD_ID;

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

    wire signed [12:0] screen_x, screen_y;

    assign screen_x = $signed({3'b000, x_pos});
    assign screen_y = $signed({3'b000, y_pos});

    reg in_glyph;

    reg signed [12:0] glyph_w, glyph_h;
    reg signed [12:0] left_x, top_y;

    reg [9:0]  selected_x, selected_y;
    reg [9:0]  selected_width;
    reg [15:0] selected_mem_address;

    integer i;

    always @(*) begin

        in_glyph = 1'b0;

        glyph_w = 13'sd0;
        glyph_h = 13'sd0;
        left_x = 13'sd0;
        top_y = 13'sd0;

        selected_x = 10'd0;
        selected_y = 10'd0;
        selected_width = 10'd0;
        selected_mem_address = 16'd0;

        // Lowest object index is checked last, so it has the highest
        // display priority (the ship is object 0).
        for (i = OBJECT_COUNT - 1; i >= 0; i = i - 1) begin

            glyph_w = $signed({3'b000, object_glyph_width[i]});
            glyph_h = $signed({3'b000, object_glyph_height[i]});

            // Object X/Y is the center of the glyph
            left_x = object_x[i] - (glyph_w >>> 1);
            top_y  = object_y[i] - (glyph_h >>> 1);

            if (objects_loaded &&
                vga_blank_n &&
                object_enable[i] &&
                (glyph_w > 0) &&
                (glyph_h > 0) &&
                (screen_x >= left_x) &&
                (screen_x <  left_x + glyph_w) &&
                (screen_y >= top_y) &&
                (screen_y <  top_y + glyph_h)) begin

                in_glyph = 1'b1;

                selected_x = screen_x - left_x;
                selected_y = screen_y - top_y;
                selected_width = object_glyph_width[i];
                selected_mem_address = object_mem_address[i];

            end
        end
    end


    // =====================================================
    // 3. CALCULATE PIXEL MEMORY ADDRESS
    // =====================================================

    wire [19:0] row_offset;
    wire [15:0] calculated_address;

    // Pixels are stored row-major, so the row offset uses the glyph WIDTH.
    assign row_offset = selected_y * selected_width;

    // Skip the glyph header (width, height) to reach the first pixel
    assign calculated_address =
        selected_mem_address
        + GLYPH_HEADER_WORDS
        + row_offset[15:0]
        + selected_x;

    // Outside every glyph, read a word that always holds 0 (see IDLE_ADDRESS).
    assign glyph_address = in_glyph ?
                           calculated_address :
                           IDLE_ADDRESS;


    // =====================================================
    // 4. CONVERT RGB565 TO 24-BIT RGB
    // =====================================================

    // Delay the pixel validity signal by the memory read latency so that it
    // lines up with the data that comes back for that pixel's address.
    wire pixel_valid_now = vga_blank_n && in_glyph;

    reg valid_delayed;

    always @(posedge clk) begin
        if (reset)
            valid_delayed <= 1'b0;
        else
            valid_delayed <= pixel_valid_now;
    end

    wire pixel_valid = (MEM_LATENCY == 0) ? pixel_valid_now : valid_delayed;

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


    // =====================================================
    // 5. FRAME PULSE (for the FRAME instruction)
    // =====================================================

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            FramePulse <= 1'b0;
        end
        else begin
            FramePulse <= (x_pos == 0 && y_pos == 0);
        end
    end

endmodule
