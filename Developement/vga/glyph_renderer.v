module glyph_renderer
#( 	
		//Fixed amount of glyphs that can be on screen at once. We can change amounts as we test.
		parameter BULLET_COUNT = 10,
		parameter ASTEROID_COUNT = 16
)(

		input wire vga_blank_n,
		input wire [9:0] hcount,
		input wire [9:0] vcount,
		
		//Ship information
		input wire ship_enable,
		input wire [9:0] ship_right_x,
		input wire [9:0] ship_left_x,
		input wire [9:0] ship_top_y,
		input wire [9:0] ship_bottom_y,
		input wire [15:0] ship_mem_address,
		
		//Bullet information
		input wire [BULLET_COUNT - 1:0] bullet_enable,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_left_x,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_right_x,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_top_y,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_bottom_y,
		input wire [BULLET_COUNT * 16 - 1:0] bullet_mem_address,
		
		//Asteroid information
		input wire [ASTEROID_COUNT - 1:0] asteroid_enable,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_left_x,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_right_x,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_top_y,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_bottom_y,
		input wire [ASTEROID_COUNT * 16 - 1:0] asteroid_mem_address,
		
		
		input wire [15:0] pixel_color,
		output reg [23:0] rgb,
		output wire [15:0] glyph_address
);
		
		wire [9:0] x_pos, y_pos;
		
		//Convert vga counters to screen coordinates
		assign x_pos = hcount - 10'd144; //hsync (96) + back porch (48) = 144
		assign y_pos = vcount - 10'd35; //vsynch (2) + back porch (33) = 35
		
		reg in_glyph;
		reg [9:0] left_x, right_x, top_y, bottom_y;
		reg [9:0] selected_x, selected_y, selected_width;
		reg [15:0] selected_mem_address;
		
		integer i;
		
		always @(*)begin
		in_glyph = 1'b0;
		left_x = 10'd0;
		right_x = 10'd0;
		top_y = 10'd0;
		bottom_y = 10'd0;
		selected_x = 10'd0;
		selected_y = 10'd0;
		selected_width = 10'd0;
		selected_mem_address = 16'd0;
		
		//Check all astroids
		for (i = 0; i < ASTEROID_COUNT; i = i + 1) begin
				left_x = asteroid_left_x[i * 10 +: 10];
				right_x = asteroid_right_x[i * 10 +: 10];
				top_y = asteroid_top_y[i * 10 +: 10];
				bottom_y = asteroid_bottom_y[i * 10 +: 10];
		
				if (vga_blank_n && asteroid_enable[i] &&
					(right_x > left_x) && (bottom_y > top_y) &&
					(x_pos >= left_x) && (x_pos < right_x) &&
					(y_pos >= top_y) && (y_pos < bottom_y)) begin
					
					in_glyph = 1'b1;
					
					selected_x = x_pos - left_x;
					selected_y = y_pos - top_y;
					selected_width = right_x - left_x;
					selected_mem_address = asteroid_mem_address[i * 16 +:16];
					
					end
				end
		
		
		//Check all bullets
		for (i = 0; i < BULLET_COUNT; i = i + 1) begin
				left_x = bullet_left_x[i * 10 +: 10];
				right_x = bullet_right_x[i * 10 +: 10];
				top_y = bullet_top_y[i * 10 +: 10];
				bottom_y = bullet_bottom_y[i * 10 +: 10];
				
				if (vga_blank_n && bullet_enable[i] && 
					(right_x > left_x) && (bottom_y > top_y) && 
					(x_pos >= left_x)  && (x_pos < right_x) &&
					(y_pos >= top_y) && (y_pos < bottom_y)) begin
				
					in_glyph = 1'b1;
				
					selected_x = x_pos - left_x;
					selected_y = y_pos - top_y;
					selected_width = right_x - left_x;
					selected_mem_address = bullet_mem_address[i * 16 +: 16];
				
					end
				end
		
		
		//check spaceship
		if (vga_blank_n && ship_enable && (ship_right_x > ship_left_x) &&
			(ship_bottom_y > ship_top_y) && (x_pos >= ship_left_x) &&
			(x_pos < ship_right_x) && (y_pos >= ship_top_y) &&
			(y_pos < ship_bottom_y)) begin
			
			in_glyph = 1'b1;
			
			selected_x = x_pos - ship_left_x;
			selected_y = y_pos - ship_top_y;
			selected_width = ship_right_x - ship_left_x;
			selected_mem_address = ship_mem_address;
			end
		end
		
		
		//calculate pixel memory address for selected glyph (accounting for header offset)
		wire [31:0] calculated_address;
		assign calculated_address = selected_mem_address + 16'd2 + (selected_y * selected_width) + selected_x;
		assign glyph_address = in_glyph ? calculated_address[15:0] : 16'd0;
	
		//Converts RGB565 to 24-bit RGB 
		//RGB565 16-bit pixel: Blue: bits 0-4, Green: bits 5-10, Red: bits 11-15 
		wire [7:0] red;
		wire [7:0] green;
		wire [7:0] blue;
		wire [23:0] pixel_rgb;
		
		//adding extra zeros to extend to 8 bits 
		//Maybe change due to max color range being only 248 and 252 instead of 255
		assign red = {pixel_color[15:11], 3'b000};	
		assign green = {pixel_color[10:5], 2'b00};
		assign blue = {pixel_color[4:0], 3'b000};
		assign pixel_rgb = {red, green, blue};
	
		
		//Outputs RGB color when display is active, otherwise output is a solid color (We can update this later)
		always @(*) begin
			if (vga_blank_n && in_glyph && pixel_color != 16'h0000) begin
				rgb = pixel_rgb;
			end
			else begin
				rgb = 24'h000000;    
			end
		end 
endmodule