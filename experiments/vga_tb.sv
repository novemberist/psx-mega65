`timescale 1ns/1ps
// Synthetic RGB ramp at five integer pixel enable ratios.
// A shortened 26-line raster warms up the mixer before the measured rows.
module vga_tb;
  reg clk=0, ce=0, hs=0, vs=0, hb=1, vb=1, doubled=1;
  reg [7:0] r=0, g=0, b=0;
  wire oe, de, ho, vo;
  wire [7:0] red, green, blue;
  tri [21:0] gamma;
  integer width, divider, line, pos, column, n, errors, bad, rows, first, last, repeats;
  video_mixer dut(.CLK_VIDEO(clk), .CE_PIXEL(oe), .ce_pix(ce), .scandoubler(doubled),
      .hq2x(1'b0), .gamma_bus(gamma), .R(r), .G(g), .B(b), .HSync(hs), .VSync(vs),
      .HBlank(hb), .VBlank(vb), .HDMI_FREEZE(1'b0), .freeze_sync(), .VGA_R(red),
      .VGA_G(green), .VGA_B(blue), .VGA_VS(vo), .VGA_HS(ho), .VGA_DE(de));
  always #5 clk=~clk;
  // CE_PIXEL qualifies the registered VGA outputs updated on this edge.
  always @(posedge clk) begin
    if (oe === 1'b1) begin
      #1;
      if (de === 1'b1) begin
        if (!n) first={green,red};
        if ({green,red} !== n[15:0] || blue !== 8'h55) begin
          errors=errors+1;
          if (line==38 && errors<4) $display("mismatch n %d rgb %x %x %x",n,green,red,blue);
        end
        if (n>0 && {green,red}===last[15:0]) repeats=repeats+1;
        last={green,red};
        n=n+1;
      end else if(n>0) begin
        if (line>=36 && line<=46) begin
          if (n!=width || errors) bad=bad+1;
          rows=rows+1;
          if(line<=38) $display("line %0d, n=%0d errors=%0d first=%0d last=%0d repeats=%0d",line,n,errors,first,last,repeats);
        end
        n=0;
        errors=0;
        repeats=0;
      end
    end
  end
  initial begin
    n=0;bad=0;errors=0;rows=0;repeats=0;
    if(!$value$plusargs("width=%d",width)) width=320;
    if(!$value$plusargs("divider=%d",divider)) divider=8;
    if($test$plusargs("raw")) doubled=0;
    for(line=0;line<52;line=line+1) begin
      for(pos=0;pos<3413;pos=pos+1) begin
        @(negedge clk);
        hs=pos>=32 && pos<284;
        vs=line%26>=1 && line%26<4;
        hb=pos<600 || pos>=600+width*divider;
        vb=line%26<6 || line%26>=23;
        ce=((pos-600)%divider)==0;
        if(!hb) begin
          column=(pos-600)/divider;
          r=column[7:0];g=column[15:8];b=8'h55;
        end else begin
          r=0;g=0;b=0;
        end
      end
    end
    $display("SUMMARY,%0d,%0d,%0d,%0d,%0d",width,divider,doubled,rows,bad);
    if (bad || rows != (doubled ? 22 : 11)) $fatal(1,"Unexpected pixel stream");
    $finish;
  end
endmodule
