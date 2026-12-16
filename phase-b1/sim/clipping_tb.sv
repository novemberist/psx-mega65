// Check every source-coordinate and clip-boundary bit pattern in the
// synthesized logic. Signed integer x_coord is the independent oracle.
`timescale 1ps/1ps
module clipping_tb;
    reg signed [11:0] x;
    reg [9:0] right_edge;
    wire original, revised;
    b1_clip dut (.*);
    integer x_coord, boundary;
    integer negative=0, nonnegative=0, corrected=0, count=0;
    reg expected;
    initial begin
        #200000;
        for (x_coord=-2048; x_coord<2048; x_coord=x_coord+1) begin
            for (boundary=0; boundary<1024; boundary=boundary+1) begin
                x=x_coord; right_edge=boundary;
                expected=(x_coord>boundary);
                #1;
                if (original!==0 && original!==1) $fatal(1,"Undefined original result");
                if (original!==expected) begin
                    if (x_coord<0) negative=negative+1;
                    else nonnegative=nonnegative+1;
                end
                if (revised!==expected) corrected=corrected+1;
                count=count+1;
            end
        end
        $display("COMPARE,%0d,%0d,%0d,%0d",count,negative,nonnegative,corrected);
        if (count!=4194304 || corrected!=0) $fatal(1,"Incorrect signed comparison");
        $display("PASS,clipping");
        $finish;
    end
endmodule
