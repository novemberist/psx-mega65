// Address-dependent pseudorandom words, independent of request ordering.
// xorshift32 is invertible, so no two word addresses alias in the low half.
function automatic [63:0] pattern(input [22:0] word_index);
    reg [31:0] x;
    reg [31:0] y;
    begin
        x = {9'b0, word_index} ^ 32'h65a1_5eed;
        x = x ^ (x << 13);
        x = x ^ (x >> 17);
        x = x ^ (x << 5);
        y = x ^ 32'hb4d2_37c1;
        y = y ^ (y << 13);
        y = y ^ (y >> 17);
        y = y ^ (y << 5);
        pattern = {y, x};
    end
endfunction

function automatic [63:0] lane_bits(input [7:0] mask);
    integer i;
    begin
        for (i = 0; i < 8; i = i + 1)
            lane_bits[i*8 +: 8] = {8{mask[i]}};
    end
endfunction
