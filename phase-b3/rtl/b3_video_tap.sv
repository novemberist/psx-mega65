// Synthesizable pre-scaler RGB frame/field tap in the clkvid domain.
// Measures active pixel CRC-32, active pixels/lines, min/max line width,
// interlace field parity, VSync period, and HSync-to-VSync half-line offset.
module b3_video_tap (
    input  wire        clkvid,
    input  wire        rst_vid,
    input  wire        video_ce,
    input  wire        video_hsync,
    input  wire        video_vsync,
    input  wire        video_hblank,
    input  wire        video_vblank,
    input  wire        video_interlace,
    input  wire        video_pal,
    input  wire [7:0]  video_r,
    input  wire [7:0]  video_g,
    input  wire [7:0]  video_b,

    output reg         frame_valid,
    output reg  [15:0] frame_count,
    output reg  [31:0] frame_crc32,
    output reg  [31:0] frame_pixels,
    output reg  [11:0] frame_lines,
    output reg  [11:0] frame_line_min_px,
    output reg  [11:0] frame_line_max_px,
    output reg         frame_field,
    output reg         frame_pal,
    output reg  [31:0] frame_vsync_clks,
    output reg  [15:0] frame_h_offset
);
    function automatic [31:0] crc32_step(input [31:0] crc, input [31:0] data);
        integer b;
        reg [31:0] c;
        begin
            c = crc;
            for (b = 0; b < 32; b = b + 1) begin
                if ((c[0] ^ data[b]) == 1'b1)
                    c = (c >> 1) ^ 32'hEDB88320;
                else
                    c = (c >> 1);
            end
            crc32_step = c;
        end
    endfunction

    reg        prev_vsync, prev_hsync, prev_hblank;
    reg [31:0] cur_crc, cur_pixels, vsync_age;
    reg [11:0] cur_lines, cur_min_px, cur_max_px, line_px;
    reg [15:0] hsync_age;
    reg        have_line, cur_field, cur_pal;

    wire active     = video_ce && !video_hblank && !video_vblank;
    wire vsync_rise = video_vsync && !prev_vsync;
    wire hsync_rise = video_hsync && !prev_hsync;
    wire line_end   = (video_hblank && !prev_hblank) && (line_px != 12'd0);

    always @(posedge clkvid) begin
        if (rst_vid) begin
            prev_vsync        <= 1'b0;
            prev_hsync        <= 1'b0;
            prev_hblank       <= 1'b0;
            cur_crc           <= 32'hFFFFFFFF;
            cur_pixels        <= 32'd0;
            vsync_age         <= 32'd0;
            cur_lines         <= 12'd0;
            cur_min_px        <= 12'hFFF;
            cur_max_px        <= 12'd0;
            line_px           <= 12'd0;
            hsync_age         <= 16'd0;
            have_line         <= 1'b0;
            cur_field         <= 1'b0;
            cur_pal           <= 1'b0;
            frame_valid       <= 1'b0;
            frame_count       <= 16'd0;
            frame_crc32       <= 32'd0;
            frame_pixels      <= 32'd0;
            frame_lines       <= 12'd0;
            frame_line_min_px <= 12'd0;
            frame_line_max_px <= 12'd0;
            frame_field       <= 1'b0;
            frame_pal         <= 1'b0;
            frame_vsync_clks  <= 32'd0;
            frame_h_offset    <= 16'd0;
        end else begin
            prev_vsync  <= video_vsync;
            prev_hsync  <= video_hsync;
            prev_hblank <= video_hblank;
            frame_valid <= 1'b0;

            if (hsync_rise) begin
                hsync_age <= 16'd1;
            end else if (hsync_age != 16'hFFFF) begin
                hsync_age <= hsync_age + 16'd1;
            end

            if (active) begin
                cur_crc    <= crc32_step(cur_crc, {8'h00, video_r, video_g, video_b});
                cur_pixels <= cur_pixels + 32'd1;
                line_px    <= line_px + 12'd1;
                cur_field  <= video_interlace;
                cur_pal    <= video_pal;
            end

            if (line_end) begin
                cur_lines <= cur_lines + 12'd1;
                if (!have_line || (line_px < cur_min_px)) cur_min_px <= line_px;
                if (!have_line || (line_px > cur_max_px)) cur_max_px <= line_px;
                have_line <= 1'b1;
                line_px   <= 12'd0;
            end

            if (vsync_rise) begin
                frame_valid       <= 1'b1;
                frame_count       <= frame_count + 16'd1;
                frame_crc32       <= ~cur_crc;
                frame_pixels      <= cur_pixels;
                frame_lines       <= cur_lines + ((line_px != 12'd0) ? 12'd1 : 12'd0);
                if (!have_line && (line_px == 12'd0)) begin
                    frame_line_min_px <= 12'd0;
                    frame_line_max_px <= 12'd0;
                end else if (line_px != 12'd0) begin
                    frame_line_min_px <= (!have_line || (line_px < cur_min_px)) ? line_px : cur_min_px;
                    frame_line_max_px <= (!have_line || (line_px > cur_max_px)) ? line_px : cur_max_px;
                end else begin
                    frame_line_min_px <= cur_min_px;
                    frame_line_max_px <= cur_max_px;
                end
                frame_field      <= cur_field;
                frame_pal        <= cur_pal;
                frame_vsync_clks <= vsync_age;
                frame_h_offset   <= hsync_rise ? 16'd0 : hsync_age;

                cur_crc    <= 32'hFFFFFFFF;
                cur_pixels <= 32'd0;
                cur_lines  <= 12'd0;
                cur_min_px <= 12'hFFF;
                cur_max_px <= 12'd0;
                line_px    <= 12'd0;
                have_line  <= 1'b0;
                vsync_age  <= 32'd1;
            end else begin
                vsync_age <= vsync_age + 32'd1;
            end
        end
    end
endmodule
