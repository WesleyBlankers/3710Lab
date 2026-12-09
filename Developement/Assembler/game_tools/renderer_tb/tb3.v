`timescale 1ns/1ps
module tb;
  parameter MEMFILE = "scene1.txt";
  parameter LAT = 1;        // memory read latency in clocks: 0 = combinational, 1 = registered, 2 = two stages
  parameter COMP = 1;       // clocks the display stage delays hcount to line up with rgb
  parameter OUTFILE = "frame.hex";
  reg clk = 0, reset = 1;
  reg [9:0] hcount = 0, vcount = 0;
  wire vga_blank_n = (hcount >= 144 && hcount < 784 && vcount >= 35 && vcount < 515);
  wire FramePulse;
  wire [15:0] memory_address, glyph_address;
  wire [23:0] rgb;
  reg [15:0] mem [0:65535];
  reg [15:0] d1, d2;
  wire [15:0] memory_data = (LAT == 0) ? mem[memory_address] : (LAT == 1) ? d1 : d2;
  always @(posedge clk) begin d1 <= mem[memory_address]; d2 <= d1; end

`ifdef NEWDUT
  glyph_renderer #(.OBJECT_COUNT(25), .OBJECT_BASE_ADDRESS(16'd2048), .MEM_LATENCY(LAT)) dut
`else
  glyph_renderer #(.OBJECT_COUNT(25), .OBJECT_BASE_ADDRESS(16'd2048)) dut
`endif
    (.clk(clk), .reset(reset), .vga_blank_n(vga_blank_n), .hcount(hcount), .vcount(vcount),
     .FramePulse(FramePulse), .memory_data(memory_data), .memory_address(memory_address),
     .glyph_address(glyph_address), .rgb(rgb));

  always #5 clk = ~clk;
  always @(posedge clk) if (!reset) begin
    if (hcount == 799) begin hcount <= 0; vcount <= (vcount == 524) ? 0 : vcount + 1; end
    else hcount <= hcount + 1;
  end

  reg [23:0] frame [0:640*480-1];
  integer k, x, y, fr, ph, pv;
  always @(negedge clk) if (!reset && fr == 2) begin
    ph = hcount - COMP; pv = vcount;
    if (ph >= 144 && ph < 784 && pv >= 35 && pv < 515)
      frame[(pv-35)*640 + (ph-144)] = rgb;
  end
  always @(posedge FramePulse) fr = fr + 1;

  function [23:0] conv(input [15:0] d);
    conv = {d[15:11], d[15:13], d[10:5], d[10:9], d[4:0], d[4:2]};
  endfunction

  function [23:0] golden(input integer px, input integer py);
    integer n, id, cx, cy, w, h, lx, ty, eof, covered;
    reg [15:0] ga; reg [15:0] d;
    begin
      golden = 0; eof = 0; covered = 0;
      for (n = 0; n < 25; n = n + 1) begin
        id = mem[2048+4*n];
        if (id == 6) eof = 1;
        if (!eof && id != 0 && !covered) begin
          cx = $signed(mem[2049+4*n][11:0]); cy = $signed(mem[2050+4*n][11:0]);
          ga = mem[2051+4*n]; w = mem[ga]; h = mem[ga+1];
          lx = cx - w/2; ty = cy - h/2;
          if (px >= lx && px < lx+w && py >= ty && py < ty+h) begin
            d = mem[ga + 2 + (py-ty)*w + (px-lx)];
            covered = 1;
            golden = (d != 0) ? conv(d) : 24'h000000;
          end
        end
      end
    end
  endfunction

  integer bad, lit, badright, badleft;
  initial begin
    for (k = 0; k < 65536; k = k + 1) mem[k] = 0;
    $readmemb(MEMFILE, mem);
    fr = 0;
    #100 reset = 0;
    wait (fr == 3);
    bad = 0; lit = 0;
    for (y = 0; y < 480; y = y + 1)
      for (x = 0; x < 640; x = x + 1) begin
        if (frame[y*640+x] != 0) lit = lit + 1;
        if (frame[y*640+x] !== golden(x,y)) begin
          if (bad < 3) $display("   mismatch (%0d,%0d): got %h expected %h", x, y, frame[y*640+x], golden(x,y));
          bad = bad + 1;
        end
      end
    $display("RESULT LAT=%0d COMP=%0d: lit=%0d mismatching pixels=%0d", LAT, COMP, lit, bad);
    k = $fopen(OUTFILE, "w");
    for (y = 0; y < 480*640; y = y + 1) $fwrite(k, "%06x\n", frame[y]);
    $fclose(k);
    $finish;
  end
  initial begin #300000000; $display("TIMEOUT"); $finish; end
endmodule
