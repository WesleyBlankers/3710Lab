module glyph_renderer
    #(
    parameter OBJECT_COUNT = 25,
    parameter OBJECT_BASE_ADDRESS = 16'd2048,
    parameter MEM_LATENCY = 0,
    parameter GLYPH_ROM_FILE = "../../Assembler/glyphs.mem",
    parameter [15:0] IDLE_ADDRESS = OBJECT_BASE_ADDRESS + 4 * OBJECT_COUNT + 1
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

    // Object table and glyph headers
    localparam OBJECT_WORDS = 4;
    localparam [15:0] GLYPH_ID_EMPTY = 16'd0;
    localparam [15:0] GLYPH_ID_EOF   = 16'd6;
    localparam [2:0] FIELD_ID         = 3'd0;
    localparam [2:0] FIELD_X          = 3'd1;
    localparam [2:0] FIELD_Y          = 3'd2;
    localparam [2:0] FIELD_GLYPH_ADDR = 3'd3;
    localparam [2:0] FIELD_WIDTH      = 3'd4;
    localparam [2:0] FIELD_HEIGHT     = 3'd5;
    localparam [2:0] FIELD_LAST       = FIELD_HEIGHT;
    localparam [15:0] GLYPH_HEADER_WIDTH_OFFSET  = 16'd0;
    localparam [15:0] GLYPH_HEADER_HEIGHT_OFFSET = 16'd1;
    localparam [15:0] GLYPH_HEADER_WORDS         = 16'd2;
    localparam SLOT_BITS = (OBJECT_COUNT > 1) ? $clog2(OBJECT_COUNT) : 1;
    reg object_enable [0:OBJECT_COUNT-1];
    reg [15:0] object_mem_address [0:OBJECT_COUNT-1];
    reg [9:0] object_glyph_width [0:OBJECT_COUNT-1];
    reg signed [12:0] object_left [0:OBJECT_COUNT-1];
    reg signed [12:0] object_right [0:OBJECT_COUNT-1];
    reg signed [12:0] object_top [0:OBJECT_COUNT-1];
    reg signed [12:0] object_bottom [0:OBJECT_COUNT-1];
    reg [2:0] object_priority [0:OBJECT_COUNT-1]; // original priority + 1; zero is no pixel_in_object
    reg object_in_rom [0:OBJECT_COUNT-1];
    reg object_is_boss [0:OBJECT_COUNT-1];
    reg [16:0] object_pixel_address [0:OBJECT_COUNT-1];
    // Position and type of the object currently being read.
    reg signed [12:0] current_x, current_y;
    reg current_is_asteroid;
    wire signed [12:0] glyph_size = $signed({3'b000, memory_data[9:0]});
    wire signed [12:0] half_size = glyph_size >>> 1;
    wire signed [12:0] upper_half_size = half_size + $signed({12'b0, memory_data[0]});

    // VGA blanking and object fetch FSM
    wire horizontal_read_period;
    wire vertical_read_period;
    wire object_read_period;
    assign horizontal_read_period =
    (hcount >= 10'd784) || (hcount < 10'd144);
    assign vertical_read_period =
    (vcount >= 10'd515) || (vcount < 10'd35);
    assign object_read_period =
    horizontal_read_period && vertical_read_period;
    localparam IDLE    = 2'd0;
    localparam REQUEST = 2'd1;
    localparam CAPTURE = 2'd2;
    localparam DONE    = 2'd3;
    reg [1:0] state;
    reg [SLOT_BITS-1:0] object_index;
    reg [2:0] field_index;
    reg objects_loaded;
    reg eof_seen;
    wire [15:0] object_read_address;
    wire read_object_data;
    assign object_read_address =
    (field_index == FIELD_WIDTH) ?
    object_mem_address[object_index] + GLYPH_HEADER_WIDTH_OFFSET :
    (field_index == FIELD_HEIGHT) ?
    object_mem_address[object_index] + GLYPH_HEADER_HEIGHT_OFFSET :
    OBJECT_BASE_ADDRESS
    + (object_index * OBJECT_WORDS)
    + field_index;
    assign read_object_data = (state == REQUEST) || (state == CAPTURE);

    // Startup opacity scan (including appended boss glyphs)
    localparam GLYPH_DATA_BASE = 16'd4096;
    localparam GLYPH_COUNT = 34;
    localparam OPACITY_WIDTH = 143;
    localparam SMALL_OPACITY_WIDTH = 81;
    localparam OPACITY_ROWS = 1408;
    localparam OPACITY_ADDR_BITS = 11;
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
    reg [5:0] loaded_glyphs;
    reg [7:0] scan_width, scan_height, scan_x, scan_y;
    reg [16:0] scan_rom_address;
    reg [OPACITY_ADDR_BITS:0] scan_row;
    reg [OPACITY_WIDTH-1:0] scan_mask;
    reg [OPACITY_WIDTH-1:0] scan_mask_next;
    wire opacity_ready = (scan_state == SCAN_DONE);
    wire [15:0] scan_data;
    // CPU-visible pointers still identify the two-word headers in game.mem.
    localparam [15:0] ALIEN_BASE = 16'd57097;
    localparam [15:0] ALIEN_HURT = 16'd60294;
    localparam [15:0] ALIEN_SHOT = 16'd63491;
    localparam [15:0] HIGH_SCORE_LABEL = 16'd57099;
    // Get the glyph address. Bit 17 tells us if the glyph is in ROM.
    function [17:0] get_glyph_address;
        input [15:0] glyph_ptr;
        begin
            case (glyph_ptr)
                ALIEN_BASE:       get_glyph_address = {1'b1, 17'd0};
                ALIEN_HURT:       get_glyph_address = {1'b1, 17'd12872};
                ALIEN_SHOT:       get_glyph_address = {1'b1, 17'd25744};
                HIGH_SCORE_LABEL: get_glyph_address = {1'b1, 17'd25956};
                16'd60296:        get_glyph_address = {1'b1, 17'd26920};
                16'd60298:        get_glyph_address = {1'b1, 17'd28147};
                16'd60300:        get_glyph_address = {1'b1, 17'd31748};
                16'd60302:        get_glyph_address = {1'b1, 17'd33175};
                16'd60304:        get_glyph_address = {1'b1, 17'd34138};
                16'd60306:        get_glyph_address = {1'b1, 17'd37861};
                16'd60308:        get_glyph_address = {1'b1, 17'd38592};
                default:          get_glyph_address = {2'b00, glyph_ptr};
            endcase
        end
    endfunction
    wire [17:0] current_glyph_location = get_glyph_address(memory_data);
    wire current_is_boss = (memory_data == ALIEN_BASE) || (memory_data == ALIEN_HURT);
    function [2:0] get_priority;
        input [SLOT_BITS-1:0] slot;
        input [15:0] glyph_ptr;
        input asteroid;
        begin
            if (OBJECT_COUNT < 8) get_priority = 3'd1;
            else if (slot == 0 && glyph_ptr == 16'd37652) get_priority = 3'd6;
            else if (slot == 4)
                get_priority = (glyph_ptr == ALIEN_BASE || glyph_ptr == ALIEN_HURT) ? 3'd3 : 3'd6;
            else if (slot >= 1 && slot <= 3) get_priority = 3'd5;
            else if (slot >= 5 && slot <= 7) get_priority = 3'd4;
            else if (slot >= 8 && asteroid) get_priority = 3'd3;
            else if (slot == 0) get_priority = 3'd2;
            else get_priority = 3'd1;
        end
    endfunction
    wire scan_from_rom = !opacity_ready && (loaded_glyphs >= 6'd23);
    always @(*) begin
        scan_mask_next = scan_mask;
        scan_mask_next[scan_x] = (scan_data != 16'h0000);
    end
    always @(posedge clk) begin
        if (!reset && scan_state == SCAN_WIDTH && scan_capture &&
        scan_data != 0 && scan_data <= OPACITY_WIDTH) begin
            mask_glyph_address[loaded_glyphs] <= (loaded_glyphs == 23) ? ALIEN_BASE :
                (loaded_glyphs == 24) ? ALIEN_HURT :
                (loaded_glyphs == 25) ? ALIEN_SHOT :
                (loaded_glyphs == 26) ? HIGH_SCORE_LABEL :
                (loaded_glyphs == 27) ? 16'd60296 :
                (loaded_glyphs == 28) ? 16'd60298 :
                (loaded_glyphs == 29) ? 16'd60300 :
                (loaded_glyphs == 30) ? 16'd60302 :
                (loaded_glyphs == 31) ? 16'd60304 :
                (loaded_glyphs == 32) ? 16'd60306 :
                (loaded_glyphs == 33) ? 16'd60308 : scan_address;
            mask_first_row[loaded_glyphs] <= scan_row[OPACITY_ADDR_BITS-1:0];
        end
    end
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            scan_state <= SCAN_WIDTH;
            scan_capture <= 1'b0;
            scan_address <= GLYPH_DATA_BASE;
            scan_rom_address <= 17'd0;
            loaded_glyphs <= 0;
            scan_width <= 0;
            scan_height <= 0;
            scan_x <= 0;
            scan_y <= 0;
            scan_row <= 1;
            scan_mask <= 0;
        end
        else if (!opacity_ready) begin
            scan_capture <= !scan_capture;
            if (scan_capture) begin
                if (scan_from_rom)
                    scan_rom_address <= scan_rom_address + 1'b1;
                else
                    scan_address <= scan_address + 1'b1;
                case (scan_state)
                    SCAN_WIDTH: begin
                        if (scan_data == 0 || scan_data > OPACITY_WIDTH)
                        scan_state <= SCAN_DONE;
                        else begin
                            scan_width <= scan_data[7:0];
                            scan_state <= SCAN_HEIGHT;
                        end
                    end
                    SCAN_HEIGHT: begin
                        if (scan_data == 0 || scan_data > OPACITY_WIDTH ||
                        (scan_row + scan_data > OPACITY_ROWS))
                        scan_state <= SCAN_DONE;
                        else begin
                            scan_height <= scan_data[7:0];
                            scan_x <= 0;
                            scan_y <= 0;
                            scan_mask <= 0;
                            scan_state <= SCAN_PIXELS;
                        end
                    end
                    SCAN_PIXELS: begin
                        if (scan_x == scan_width - 1'b1) begin
                            scan_row <= scan_row + 1'b1;
                            scan_x <= 0;
                            scan_mask <= 0;
                            if (scan_y == scan_height - 1'b1) begin
                                loaded_glyphs <= loaded_glyphs + 1'b1;
                                // After the original 23 glyphs, scan the ROM from offset zero.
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

    // Shared memory address mux
    assign memory_address = !opacity_ready ? (scan_from_rom ? IDLE_ADDRESS : scan_address) :
    read_object_data ? object_read_address :
    glyph_address;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state <= IDLE;
            object_index <= 0;
            field_index <= FIELD_ID;
            objects_loaded <= 1'b0;
            eof_seen <= 1'b0;
            current_x <= 0;
            current_y <= 0;
            current_is_asteroid <= 0;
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
                REQUEST: begin
                    if (object_read_period) begin
                        state <= CAPTURE;
                    end
                end
                CAPTURE: begin
                    case (field_index)
                        FIELD_ID: begin
                            object_enable[object_index]
                            <= (memory_data != GLYPH_ID_EMPTY) &&
                            (memory_data != GLYPH_ID_EOF)   &&
                            (memory_data != 16'd17) &&
                            !eof_seen;
                            current_is_asteroid <= (memory_data == 16'd3) ||
                            (memory_data == 16'd4) ||
                            (memory_data == 16'd5);
                            if (memory_data == GLYPH_ID_EOF)
                            eof_seen <= 1'b1;
                        end
                        FIELD_X: current_x <= $signed({memory_data[11], memory_data[11:0]});
                        FIELD_Y: current_y <= $signed({memory_data[11], memory_data[11:0]});
                        FIELD_GLYPH_ADDR: begin
                            object_mem_address[object_index] <= memory_data;
                            object_in_rom[object_index] <= current_glyph_location[17];
                            object_pixel_address[object_index] <= current_glyph_location[16:0] + 17'd2;
                            object_is_boss[object_index] <= current_is_boss;
                            object_priority[object_index] <= get_priority(object_index, memory_data, current_is_asteroid);
                        end
                        FIELD_WIDTH: begin
                            object_glyph_width[object_index] <= memory_data[9:0];
                            object_left[object_index] <= current_x - half_size;
                            object_right[object_index] <= current_x + upper_half_size;
                        end
                        FIELD_HEIGHT: begin
                            object_top[object_index] <= current_y - half_size;
                            object_bottom[object_index] <= current_y + upper_half_size;
                        end
                        default: ;
                    endcase
                    if (field_index == FIELD_LAST) begin
                        field_index <= FIELD_ID;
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

    // Convert VGA timing counters to screen coordinates
    wire [9:0] x_pos, y_pos;
    assign x_pos = hcount - 10'd144;
    assign y_pos = vcount - 10'd35;
    wire signed [12:0] screen_x, screen_y;
    assign screen_x = $signed({3'b000, x_pos});
    assign screen_y = $signed({3'b000, y_pos});

    // Read one object per clock during horizontal blanking.
    // Find its opacity mask and calculate the address of the current row
    // before the visible part of the line starts at hcount 144.
    reg [SMALL_OPACITY_WIDTH-1:0] object_opacity_row [0:OBJECT_COUNT-1];
    reg [OPACITY_WIDTH-1:0] boss_opacity_row;
    reg object_opacity_known [0:OBJECT_COUNT-1];
    reg object_on_line [0:OBJECT_COUNT-1];
    reg [16:0] object_row_address [0:OBJECT_COUNT-1];
    wire [SLOT_BITS-1:0] opacity_slot = hcount - 10'd1;
    wire opacity_request = opacity_ready && objects_loaded && !reset &&
                           (hcount >= 10'd1) && (hcount <= OBJECT_COUNT) &&
                           (vcount >= 10'd35) && (vcount < 10'd515);

    reg read_valid, row_valid, calc_valid;
    reg [SLOT_BITS-1:0] read_slot, row_slot, calc_slot;
    reg read_enable;
    reg [15:0] read_glyph_address;
    reg [9:0] read_width;
    reg signed [12:0] read_left, read_top, read_bottom;
    reg [16:0] read_base;
    reg row_inside, row_known, row_empty;
    reg [9:0] row_y, row_width;
    reg signed [12:0] row_left;
    reg [16:0] row_base;
    reg [OPACITY_ADDR_BITS-1:0] row_mask_address;
    reg calc_inside, calc_known, calc_empty;
    reg [19:0] calc_row_offset;
    reg [16:0] calc_base_address;
    reg [OPACITY_WIDTH-1:0] opacity_read_data;

    // Find the matching glyph mask. Only one address should match.
    wire [GLYPH_COUNT-1:0] matching_masks;
    wire [OPACITY_ADDR_BITS-1:0] mask_start_row;
    genvar g, b, m;
    generate
        for (g = 0; g < GLYPH_COUNT; g = g + 1) begin : MASK_MATCH
            assign matching_masks[g] = (g < loaded_glyphs) && (mask_glyph_address[g] == read_glyph_address);
        end
        for (b = 0; b < OPACITY_ADDR_BITS; b = b + 1) begin : MASK_BITS
            wire [GLYPH_COUNT-1:0] row_bits;
            for (m = 0; m < GLYPH_COUNT; m = m + 1) begin : MASK_ROWS
                assign row_bits[m] = matching_masks[m] && mask_first_row[m][b];
            end
            assign mask_start_row[b] = |row_bits;
        end
    endgenerate
    wire signed [12:0] read_local_y = screen_y - read_top;
    wire read_inside = read_enable && (read_width != 0) &&
                       (screen_y >= read_top) && (screen_y < read_bottom);
    wire read_known = (mask_start_row != 0);
    wire [OPACITY_ADDR_BITS-1:0] read_mask_address = mask_start_row + read_local_y[OPACITY_ADDR_BITS-1:0];

    // Write the masks at startup and read one mask row at a time.
    always @(posedge clk) begin
        if (!reset && scan_state == SCAN_PIXELS && scan_capture &&
            scan_x == scan_width - 1'b1)
            opacity_ram[scan_row[OPACITY_ADDR_BITS-1:0]] <= scan_mask_next;
        opacity_read_data <= opacity_ram[row_mask_address];
    end
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            read_valid <= 1'b0;
            row_valid <= 1'b0;
            calc_valid <= 1'b0;
            row_mask_address <= 0;
        end else begin
            read_valid <= opacity_request;
            row_valid <= read_valid;
            calc_valid <= row_valid;
            if (opacity_request) begin
                read_slot <= opacity_slot;
                read_enable <= object_enable[opacity_slot];
                read_glyph_address <= object_mem_address[opacity_slot];
                read_width <= object_glyph_width[opacity_slot];
                read_left <= object_left[opacity_slot];
                read_top <= object_top[opacity_slot];
                read_bottom <= object_bottom[opacity_slot];
                read_base <= object_pixel_address[opacity_slot];
            end
            if (read_valid) begin
                row_slot <= read_slot;
                row_inside <= read_inside;
                row_known <= read_known || !read_enable;
                row_empty <= !(read_inside && read_known);
                row_mask_address <= (read_inside && read_known) ? read_mask_address : 0;
                row_y <= read_local_y[9:0];
                row_width <= read_width;
                row_left <= read_left;
                row_base <= read_base;
            end
            if (row_valid) begin
                calc_slot <= row_slot;
                calc_inside <= row_inside;
                calc_known <= row_known;
                calc_empty <= row_empty;
                calc_row_offset <= row_y * row_width;
                // Subtract the left edge here so we only need to add screen x later.
                calc_base_address <= row_base - {{4{row_left[12]}}, row_left};
            end
        end
    end
    always @(posedge clk) begin
        if (!reset && calc_valid) begin
            object_row_address[calc_slot] <= calc_base_address + calc_row_offset[16:0];
            object_on_line[calc_slot] <= calc_inside;
            object_opacity_known[calc_slot] <= calc_known;
            object_opacity_row[calc_slot] <= calc_empty ? {SMALL_OPACITY_WIDTH{1'b0}} :
                                              opacity_read_data[SMALL_OPACITY_WIDTH-1:0];
            if (calc_slot == 4)
                boss_opacity_row <= calc_empty ? {OPACITY_WIDTH{1'b0}} : opacity_read_data;
        end
    end

    // Select each pixel two clocks before it is displayed.
    // First check which objects contain the pixel and pick the best of each group.
    // Then choose the highest priority object and calculate its pixel address.
    // The address for screen x=0 is ready at hcount 144.
    localparam PADDED_OBJECT_COUNT = (OBJECT_COUNT <= 4) ? 4 : (1 << $clog2(OBJECT_COUNT));
    localparam GROUP_COUNT = PADDED_OBJECT_COUNT / 4;
    localparam SELECT_WIDTH = 21; // rank[20:18], ROM flag[17], row bias[16:0]
    wire [9:0] next_x = hcount - 10'd142;
    wire signed [12:0] next_screen_x = $signed({3'b000, next_x});
    wire next_pixel_valid = !reset && opacity_ready && objects_loaded &&
                      (hcount >= 10'd142) && (hcount < 10'd782) &&
                      (vcount >= 10'd35) && (vcount < 10'd515);
    wire [SELECT_WIDTH-1:0] group_select [GROUP_COUNT:2*PADDED_OBJECT_COUNT-1];
    wire [SELECT_WIDTH-1:0] final_select [1:2*GROUP_COUNT-1];
    reg [SELECT_WIDTH-1:0] group_selected [0:GROUP_COUNT-1];
    reg [9:0] saved_x;
    reg in_glyph;
    reg selected_rom;
    reg [16:0] pixel_address;
    genvar i, j, k, n;
    generate
        for (i = 0; i < PADDED_OBJECT_COUNT; i = i + 1) begin : CHECK_OBJECTS
            if (i < OBJECT_COUNT) begin : ACTIVE_OBJECT
                wire [9:0] local_x = next_screen_x - object_left[i];
                wire opaque_pixel;
                if (i == 4) begin : BOSS_MASK
                    assign opaque_pixel = !object_opacity_known[i] ||
                        (object_is_boss[i] ? ((local_x < OPACITY_WIDTH) && boss_opacity_row[local_x]) :
                         ((local_x < SMALL_OPACITY_WIDTH) && object_opacity_row[i][local_x]));
                end else begin : NORMAL_MASK
                    assign opaque_pixel = !object_opacity_known[i] ||
                        ((local_x < SMALL_OPACITY_WIDTH) && object_opacity_row[i][local_x]);
                end
                wire pixel_in_object = next_pixel_valid && object_enable[i] && object_on_line[i] &&
                           (next_screen_x >= object_left[i]) &&
                           (next_screen_x < object_right[i]) && opaque_pixel;
                assign group_select[PADDED_OBJECT_COUNT+i] = pixel_in_object ?
                    {object_priority[i], object_in_rom[i], object_row_address[i]} : 21'd0;
            end else begin : UNUSED_OBJECT
                assign group_select[PADDED_OBJECT_COUNT+i] = 21'd0;
            end
        end
        // If two objects have the same priority, use the lower object index.
        for (j = GROUP_COUNT; j < PADDED_OBJECT_COUNT; j = j + 1) begin : SELECT_GROUPS
            assign group_select[j] =
                (group_select[2*j][20:18] >= group_select[2*j+1][20:18]) ?
                group_select[2*j] : group_select[2*j+1];
        end
        for (k = 0; k < GROUP_COUNT; k = k + 1) begin : SAVE_GROUPS
            always @(posedge clk or posedge reset) begin
                if (reset) group_selected[k] <= 0;
                else group_selected[k] <= group_select[GROUP_COUNT+k];
            end
            assign final_select[GROUP_COUNT+k] = group_selected[k];
        end
        for (n = 1; n < GROUP_COUNT; n = n + 1) begin : SELECT_FINAL
            assign final_select[n] =
                (final_select[2*n][20:18] >= final_select[2*n+1][20:18]) ?
                final_select[2*n] : final_select[2*n+1];
        end
    endgenerate
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            saved_x <= 0;
            in_glyph <= 1'b0;
            selected_rom <= 1'b0;
            pixel_address <= 0;
        end else begin
            saved_x <= next_x;
            in_glyph <= (final_select[1][20:18] != 0);
            selected_rom <= final_select[1][17];
            pixel_address <= final_select[1][16:0] + {7'b0, saved_x};
        end
    end
    assign glyph_address = in_glyph && vga_blank_n && !selected_rom ?
                           pixel_address[15:0] : IDLE_ADDRESS;
    wire pixel_from_rom = opacity_ready && !read_object_data && vga_blank_n && in_glyph && selected_rom;
    wire [16:0] rom_address = scan_from_rom ? scan_rom_address :
                             pixel_from_rom ? pixel_address : 17'd0;
    wire [15:0] rom_data;
    // Read ROM on the falling edge so the pixel is ready before the next rising edge.
    // BRAM runs on the faster CPU clock.
    glyph_rom #(
        .DATA_WIDTH(16), .ADDR_WIDTH(17), .DEPTH(81920),
        .MEM_FILE(GLYPH_ROM_FILE)
    ) alien_rom (
        .clk(~clk), .address(rom_address), .glyph_data(rom_data)
    );
    assign scan_data = scan_from_rom ? rom_data : memory_data;
    wire [15:0] display_data = pixel_from_rom ? rom_data : memory_data;

    // RGB565 conversion and BRAM latency alignment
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
    assign red   = {display_data[15:11], display_data[15:13]};
    assign green = {display_data[10:5],  display_data[10:9]};
    assign blue  = {display_data[4:0],   display_data[4:2]};
    assign pixel_rgb = {red, green, blue};
    always @(*) begin
        if (pixel_valid && display_data != 16'h0000)
        rgb = pixel_rgb;
        else
        rgb = 24'h000000;
    end
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            FramePulse <= 1'b0;
        end
        else begin
            FramePulse <= (x_pos == 0 && y_pos == 0);
        end
    end
endmodule
