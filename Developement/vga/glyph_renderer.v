module glyph_renderer
#( 	
		//Fixed amount of glyphs that can be on screen at once. We can change amounts as we test.
		parameter BULLET_COUNT = 10,
		parameter ASTEROID_COUNT = 8
)(

		input wire vga_blank_n,
		input wire [9:0] hcount,
		input wire [9:0] vcount,
		
		//Ship information
		input wire ship_enable,
		input wire [9:0] ship_glyph_size,
		input wire [9:0] ship_x,
		input wire [9:0] ship_y,
		input wire [15:0] ship_mem_address,
		
		//Bullet information
		input wire [BULLET_COUNT - 1:0] bullet_enable,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_glyph_size,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_x,
		input wire [BULLET_COUNT * 10 - 1:0] bullet_y,
		input wire [BULLET_COUNT * 16 - 1:0] bullet_mem_address,
		
		//Asteroid information
		input wire [ASTEROID_COUNT - 1:0] asteroid_enable,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_glyph_size,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_x,
		input wire [ASTEROID_COUNT * 10 - 1:0] asteroid_y,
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
		
		reg signed [11:0] center_x, center_y, glyph_size;
		reg signed [11:0] left_x, top_y;
		wire signed [11:0] screen_x, screen_y;
		assign screen_x = $signed({2'b00, x_pos});
		assign screen_y = $signed({2'b00, y_pos});
		
		reg [9:0] selected_x, selected_y, selected_width;
		reg [15:0] selected_mem_address;
		
		integer i;
		
		always @(*)begin
			in_glyph = 1'b0;
			glyph_size = 12'd0;
			center_x = 12'd0;
			center_y = 12'd0;
			top_y = 12'd0;
			selected_x = 10'd0;
			selected_y = 10'd0;
			selected_width = 10'd0;
			selected_mem_address = 16'd0;
		
		
		
		
		//Check all astroids
		for (i = 0; i < ASTEROID_COUNT; i = i + 1) begin
				glyph_size = $signed({2'b00, asteroid_glyph_size[i * 10 +: 10]});
				center_x = $signed({2'b00, asteroid_x[i * 10 +: 10]});
				center_y = $signed({2'b00, asteroid_y[i * 10 +: 10]});
				left_x = center_x - (glyph_size / 2);
				top_y = center_y - (glyph_size / 2);
				
		
				if (vga_blank_n && asteroid_enable[i] &&
					(glyph_size > 0) && (screen_x >= left_x) &&
					(screen_x < left_x + glyph_size) && (screen_y >= top_y) &&
					(screen_y < top_y + glyph_size)) begin
					
					in_glyph = 1'b1;
					
					selected_x = screen_x - left_x;
					selected_y = screen_y - top_y;
					selected_width = glyph_size;
					selected_mem_address = asteroid_mem_address[i * 16 +:16];
					
					end
				end
		
		
		//Check all bullets
		for (i = 0; i < BULLET_COUNT; i = i + 1) begin
				glyph_size = $signed({2'b00, bullet_glyph_size[i * 10 +: 10]});
				center_x = $signed({2'b00, bullet_x[i * 10 +: 10]});
				center_y = $signed({2'b00, bullet_y[i * 10 +: 10]});
				left_x = center_x - (glyph_size / 2);
				top_y = center_y - (glyph_size / 2);
				
				if (vga_blank_n && bullet_enable[i] && (glyph_size > 0) &&
					(screen_x >= left_x) && (screen_x < left_x + glyph_size) &&
					(screen_y >= top_y) && (screen_y < top_y + glyph_size)) begin
				
					in_glyph = 1'b1;
				
					selected_x = screen_x - left_x;
					selected_y = screen_y - top_y;
					selected_width = glyph_size;
					selected_mem_address = bullet_mem_address[i * 16 +:16];
				
					end
				end
		
		
		//check spaceship
		
		glyph_size = $signed({2'b00, ship_glyph_size});
		center_x = $signed({2'b00, ship_x});
		center_y = $signed({2'b00, ship_y});
		left_x = center_x - (glyph_size / 2);
		top_y = center_y - (glyph_size / 2);
		
		if (vga_blank_n && ship_enable && (glyph_size > 0) &&
		   (screen_x >= left_x) && (screen_x < left_x + glyph_size) &&
			(screen_y >= top_y) && (screen_y < top_y + glyph_size)) begin
			
			in_glyph = 1'b1;
			
			selected_x = screen_x - left_x;
			selected_y = screen_y - top_y;
			selected_width = glyph_size;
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