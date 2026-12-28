module text_video #(
    parameter FONT_FILE = "build/font.hex"
) (
    input wire clk,
    input wire reset,
    output wire [8:0] cell_address,
    input wire [7:0] cell_data,
    output reg active,
    output reg hsync,
    output reg vsync,
    output wire [23:0] rgb,
    input wire test_pattern
);
    reg [9:0] x, y;
    always @(posedge clk) begin
        if (reset) begin
            x <= 0;
            y <= 0;
        end else if (x == 799) begin
            x <= 0;
            y <= y == 524 ? 10'd0 : y + 1'b1;
        end else begin
            x <= x + 1'b1;
        end
    end

    // 32 x 16 cells of 8 x 8 pixels, doubled and centered in 640 x 480.
    wire [9:0] text_x = x - 10'd64;
    wire [9:0] text_y = y - 10'd112;
    assign cell_address = {text_y[7:4], text_x[8:4]};

    reg [7:0] font [0:1023];
    reg [7:0] glyph;
    initial $readmemh(FONT_FILE, font);

    reg [2:0] glyph_row, dot, dot_out;
    reg inside_text, inside_out;
    reg active_cell, hsync_cell, vsync_cell;
    reg [23:0] pattern_cell, pattern_out;
    always @(posedge clk) begin
        // Video RAM takes one clock. Carry coordinates and sync alongside it,
        // then delay once more for the synchronous font lookup.
        glyph_row <= text_y[3:1];
        dot <= text_x[3:1];
        inside_text <= x >= 64 && x < 576 && y >= 112 && y < 368;
        active_cell <= x < 640 && y < 480;
        hsync_cell <= !(x >= 656 && x < 752);
        vsync_cell <= !(y >= 490 && y < 492);
        pattern_cell <= {{8{x < 213}}, {8{x >= 213 && x < 426}}, {8{x >= 426}}};

        glyph <= font[{cell_data[6:0], glyph_row}];
        dot_out <= dot;
        inside_out <= !reset && inside_text;
        active <= !reset && active_cell;
        hsync <= reset || hsync_cell;
        vsync <= reset || vsync_cell;
        pattern_out <= pattern_cell;
    end

    assign rgb = !active ? 24'h000000 : test_pattern ? pattern_out :
                 inside_out && glyph[3'd7 - dot_out] ? 24'hffffff : 24'h000000;
endmodule
