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
// Display priority: game over (4), hearts (1-3), score (5-7),
// asteroids (IDs 3-5), ship (0), then bullets and explosions.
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

    //Object table layout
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
    reg        object_is_asteroid [0:OBJECT_COUNT-1];
    reg signed [11:0] object_x    [0:OBJECT_COUNT-1];   // center X (signed)
    reg signed [11:0] object_y    [0:OBJECT_COUNT-1];   // center Y (signed)
    reg [15:0] object_mem_address [0:OBJECT_COUNT-1];

    // Glyph sizes retrieved from glyph headers
    reg [9:0]  object_glyph_width  [0:OBJECT_COUNT-1];
    reg [9:0]  object_glyph_height [0:OBJECT_COUNT-1];

    // =====================================================
    // Read Object Data From Memory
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

    // =====================================================
    // Make Opacity Masks From Glyph Memory at Reset
    // =====================================================
    // game.mem contains 23 consecutive glyphs beginning at address 4096.
    // Each has a width, height, then width*height RGB565 pixels.
    // Store one bit per pixel, packed into one word per glyph row.
    localparam GLYPH_DATA_BASE = 16'd4096;
    localparam GLYPH_COUNT = 23;
    localparam OPACITY_WIDTH = 81;
    localparam OPACITY_ROWS = 1024;
    localparam OPACITY_ADDR_BITS = 10;

    reg [OPACITY_WIDTH-1:0] opacity_ram [0:OPACITY_ROWS-1];
    reg [15:0] mask_glyph_address [0:GLYPH_COUNT-1];
    reg [OPACITY_ADDR_BITS-1:0] mask_first_row [0:GLYPH_COUNT-1];

    localparam SCAN_WIDTH  = 2'd0;
    localparam SCAN_HEIGHT = 2'd1;
    localparam SCAN_PIXELS = 2'd2;
    localparam SCAN_DONE   = 2'd3;

    reg [1:0] scan_state;
    reg scan_capture;
    reg [15:0] scan_address;
    reg [4:0] loaded_glyphs;
    reg [6:0] scan_width, scan_height, scan_x, scan_y;
    reg [OPACITY_ADDR_BITS:0] scan_row;
    reg [OPACITY_WIDTH-1:0] scan_mask;
    reg [OPACITY_WIDTH-1:0] scan_mask_next;

    wire opacity_ready = (scan_state == SCAN_DONE);

    // Include the current pixel in the row that is about to be saved.
    always @(*) begin
        scan_mask_next = scan_mask;
        scan_mask_next[scan_x] = (memory_data != 16'h0000);
    end

    // Record the location of each glyph mask.
    always @(posedge clk) begin
        if (!reset && scan_state == SCAN_WIDTH && scan_capture &&
            memory_data != 0 && memory_data <= OPACITY_WIDTH) begin
            mask_glyph_address[loaded_glyphs] <= scan_address;
            mask_first_row[loaded_glyphs] <= scan_row[OPACITY_ADDR_BITS-1:0];
        end
    end

    // The VGA clock is stopped during board reset, so reset asynchronously.
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            scan_state <= SCAN_WIDTH;
            scan_capture <= 1'b0;
            scan_address <= GLYPH_DATA_BASE;
            loaded_glyphs <= 0;
            scan_width <= 0;
            scan_height <= 0;
            scan_x <= 0;
            scan_y <= 0;
            scan_row <= 1; // Row 0 is reserved for missing/empty rows.
            scan_mask <= 0;
        end
        else if (!opacity_ready) begin
            // Allow a full clock cycle for every BRAM read before capture.
            scan_capture <= !scan_capture;
            if (scan_capture) begin
                scan_address <= scan_address + 1'b1;
                case (scan_state)
                    SCAN_WIDTH: begin
                        if (memory_data == 0 || memory_data > OPACITY_WIDTH)
                            scan_state <= SCAN_DONE;
                        else begin
                            scan_width <= memory_data[6:0];
                            scan_state <= SCAN_HEIGHT;
                        end
                    end
                    SCAN_HEIGHT: begin
                        // Reject unsupported dimensions or exhausted mask RAM.
                        if (memory_data == 0 || memory_data > OPACITY_WIDTH ||
                            (scan_row + memory_data > OPACITY_ROWS))
                            scan_state <= SCAN_DONE;
                        else begin
                            scan_height <= memory_data[6:0];
                            scan_x <= 0;
                            scan_y <= 0;
                            scan_mask <= 0;
                            scan_state <= SCAN_PIXELS;
                        end
                    end
                    SCAN_PIXELS: begin
                        if (scan_x == scan_width - 1'b1) begin
                            // The RAM write above saves this completed row.
                            scan_row <= scan_row + 1'b1;
                            scan_x <= 0;
                            scan_mask <= 0;
                            if (scan_y == scan_height - 1'b1) begin
                                loaded_glyphs <= loaded_glyphs + 1'b1;
                                scan_state <= (loaded_glyphs == GLYPH_COUNT - 1)
                                              ? SCAN_DONE : SCAN_WIDTH;
                            end
                            else
                                scan_y <= scan_y + 1'b1;
                        end
                        else begin
                            scan_x <= scan_x + 1'b1;
                            scan_mask <= scan_mask_next;
                        end
                    end
                    default: scan_state <= SCAN_DONE;
                endcase
            end
        end
    end

    // Startup scan takes priority over object data and pixel data.
    assign memory_address = !opacity_ready ? scan_address :
                            read_object_data ? object_read_address :
                            glyph_address;


    always @(posedge clk or posedge reset) begin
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
                    if (opacity_ready && vertical_read_period) begin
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

                            object_is_asteroid[object_index]
                                <= (memory_data == 16'd3) ||
                                   (memory_data == 16'd4) ||
                                   (memory_data == 16'd5);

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
    // Check if Current Pixel is Inside a Glyph
    // =====================================================

    wire [9:0] x_pos, y_pos;

    // Convert VGA counters to screen coordinates
    assign x_pos = hcount - 10'd144;
    assign y_pos = vcount - 10'd35;

    wire signed [12:0] screen_x, screen_y;

    assign screen_x = $signed({3'b000, x_pos});
    assign screen_y = $signed({3'b000, y_pos});

    reg [OPACITY_WIDTH-1:0] object_opacity_row [0:OBJECT_COUNT-1];
    reg object_opacity_known [0:OBJECT_COUNT-1];
    reg [OPACITY_WIDTH-1:0] opacity_read_data;
    reg [OPACITY_ADDR_BITS-1:0] opacity_read_address;
    reg opacity_known_now, opacity_known_delayed;
    reg opacity_request_delayed;
    reg opacity_empty_delayed;
    reg [9:0] opacity_slot_delayed;
    reg signed [12:0] opacity_local_y;
    reg [OPACITY_ADDR_BITS-1:0] opacity_start;
    integer mask_index;

    wire [9:0] opacity_slot = hcount - 10'd1;
    wire opacity_request = opacity_ready && objects_loaded && !reset &&
                           (hcount >= 10'd1) &&
                           (hcount <= OBJECT_COUNT) &&
                           (vcount >= 10'd35) && (vcount < 10'd515);

    always @(*) begin
        opacity_read_address = 0;
        opacity_known_now = 1'b1;
        opacity_local_y = 0;
        opacity_start = 0;
        mask_index = 0;

        if (opacity_request && object_enable[opacity_slot]) begin
            for (mask_index = 0; mask_index < GLYPH_COUNT; mask_index = mask_index + 1) begin
                if (mask_index < loaded_glyphs &&
                    mask_glyph_address[mask_index] == object_mem_address[opacity_slot])
                    opacity_start = mask_first_row[mask_index];
            end
            // Zero is reserved for missing glyphs and empty rows.
            opacity_known_now = (opacity_start != 0);
            opacity_local_y = $signed({3'b000, vcount}) - 13'sd35
                            - ($signed(object_y[opacity_slot])
                               - ($signed({3'b000, object_glyph_height[opacity_slot]}) >>> 1));
            if (opacity_known_now && opacity_local_y >= 0 &&
                opacity_local_y < $signed({3'b000, object_glyph_height[opacity_slot]}))
                opacity_read_address = opacity_start + opacity_local_y;
        end
    end

    always @(posedge clk) begin
        if (!reset && scan_state == SCAN_PIXELS && scan_capture &&
            scan_x == scan_width - 1'b1)
            opacity_ram[scan_row[OPACITY_ADDR_BITS-1:0]] <= scan_mask_next;
        opacity_read_data <= opacity_ram[opacity_read_address];
    end

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            opacity_request_delayed <= 1'b0;
            opacity_empty_delayed <= 1'b1;
            opacity_slot_delayed <= 0;
            opacity_known_delayed <= 1'b0;
        end
        else begin
            opacity_request_delayed <= opacity_request;
            if (opacity_request) begin
                opacity_slot_delayed <= opacity_slot;
                opacity_known_delayed <= opacity_known_now;
                opacity_empty_delayed <= (opacity_read_address == 0);
            end
        end
    end

    always @(posedge clk) begin
        if (!reset && opacity_request_delayed) begin
            // Apply the empty-row mux AFTER the synchronous RAM output.
            object_opacity_row[opacity_slot_delayed] <=
                opacity_empty_delayed ? {OPACITY_WIDTH{1'b0}} : opacity_read_data;
            object_opacity_known[opacity_slot_delayed] <= opacity_known_delayed;
        end
    end

    reg in_glyph;

    reg signed [12:0] glyph_w, glyph_h;
    reg signed [12:0] left_x, top_y;
    reg [9:0] glyph_local_x;

    reg [9:0]  selected_x, selected_y;
    reg [9:0]  selected_width;
    reg [15:0] selected_mem_address;

    reg [2:0] selected_priority, glyph_priority;
    integer i;

    always @(*) begin

        in_glyph = 1'b0;

        glyph_w = 13'sd0;
        glyph_h = 13'sd0;
        left_x = 13'sd0;
        top_y = 13'sd0;
        glyph_local_x = 10'd0;

        selected_x = 10'd0;
        selected_y = 10'd0;
        selected_width = 10'd0;
        selected_mem_address = 16'd0;

        selected_priority = 3'd0;
        glyph_priority = 3'd0;

		  //Hierarchy for how glyphs overlap	
        for (i = OBJECT_COUNT - 1; i >= 0; i = i - 1) begin

            if (OBJECT_COUNT < 8)
                glyph_priority = 3'd0; // Preserve original small-table behavior
            else if (i == 4)
                glyph_priority = 3'd5; // Game over
            else if (i >= 1 && i <= 3)
                glyph_priority = 3'd4; // Hearts
            else if (i >= 5 && i <= 7)
                glyph_priority = 3'd3; // Score
            else if (i >= 8 && object_is_asteroid[i])
                glyph_priority = 3'd2; // Asteroids
            else if (i == 0)
                glyph_priority = 3'd1; // Ship
            else
                glyph_priority = 3'd0; // Bullets and explosions

            glyph_w = $signed({3'b000, object_glyph_width[i]});
            glyph_h = $signed({3'b000, object_glyph_height[i]});

            // Object X/Y is the center of the glyph
            left_x = object_x[i] - (glyph_w >>> 1);
            top_y  = object_y[i] - (glyph_h >>> 1);
            glyph_local_x = screen_x - left_x;

            if (opacity_ready && objects_loaded &&
                (glyph_priority >= selected_priority) &&
                vga_blank_n &&
                object_enable[i] &&
                (glyph_w > 0) &&
                (glyph_h > 0) &&
                (screen_x >= left_x) &&
                (screen_x <  left_x + glyph_w) &&
                (screen_y >= top_y) &&
                (screen_y <  top_y + glyph_h) &&
                // Only opaque pixels participate in priority selection.
                // Unknown glyphs retain the original bounding-box behavior.
                (!object_opacity_known[i] ||
                 ((glyph_local_x < OPACITY_WIDTH) &&
                  object_opacity_row[i][glyph_local_x]))) begin

                in_glyph = 1'b1;
                selected_priority = glyph_priority;

                selected_x = screen_x - left_x;
                selected_y = screen_y - top_y;
                selected_width = object_glyph_width[i];
                selected_mem_address = object_mem_address[i];

            end
        end
    end


    // =====================================================
    // Calculate Pixel Memory Address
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
    // Convert RGB565 to 24-bit RGB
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
    // Frame Pulse (for the FRAME instruction)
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
