module text_video #(
    parameter FONT_FILE = "build/font.hex",
    parameter BOOT_MENU = 0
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
    localparam [9:0] TEXT_TOP = BOOT_MENU ? 10'd96 : 10'd112;
    wire [9:0] text_y = y - TEXT_TOP;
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
        inside_text <= x >= 64 && x < 576 && y >= TEXT_TOP && y < TEXT_TOP + 10'd256;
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

    wire [23:0] screen_color;
    generate
        if (BOOT_MENU) begin : menu
            // The corner image is independent of the text grid and palette.
            reg [1:0] flag [0:1151];
            reg [1:0] flag_pixel, flag_out;
            reg [2:0] box [0:1407];
            reg [2:0] box_pixel, box_out;
            reg box_visible, box_visible_out;
            reg [23:0] box_color;
            reg flag_visible, flag_visible_out;
            reg selected, panel, panel_out, rule, rule_out, flag_border, border_out;
            reg title_row, title_out;
            wire [5:0] flag_x = (x - 10'd508) >> 1;
            wire [4:0] flag_y = (y - 10'd40) >> 1;
            wire [10:0] flag_index = ({{6{1'b0}}, flag_y} << 5) +
                                     ({{6{1'b0}}, flag_y} << 4) + {5'b0, flag_x};
            wire [4:0] box_x = (x - 10'd542) >> 1;
            wire [5:0] box_y = (y - 10'd364) >> 1;
            initial $readmemh("build/union_flag.hex", flag);
            initial $readmemh("build/police_box.hex", box);
            always @* case (box_out)
                1: box_color = 24'h101a2a;
                2: box_color = 24'h173255;
                3: box_color = 24'h234e83;
                4: box_color = 24'h426e9e;
                5: box_color = 24'h88a6bc;
                6: box_color = 24'hb9d0d9;
                default: box_color = 24'hf3f0dc;
            endcase
            always @(posedge clk) begin
                box_pixel <= box[{box_y, box_x}];
                box_out <= box_pixel;
                box_visible <= x >= 542 && x < 606 && y >= 364 && y < 452;
                box_visible_out <= box_visible;
                flag_pixel <= flag[flag_index];
                flag_out <= flag_pixel;
                flag_visible <= x >= 508 && x < 604 && y >= 40 && y < 88;
                flag_visible_out <= flag_visible;
                flag_border <= x >= 506 && x < 606 && y >= 38 && y < 90;
                border_out <= flag_border;
                panel <= x >= 56 && x < 584 && y >= 151 && y < 294;
                panel_out <= panel;
                rule <= x >= 56 && x < 584 && (y == 150 || y == 294);
                rule_out <= rule;
                title_row <= y < TEXT_TOP + 10'd16;
                title_out <= title_row;
                selected <= cell_data[7];
            end
            assign screen_color = flag_visible_out ?
                                  (flag_out == 2 ? 24'hc8102e : flag_out == 1 ? 24'hffffff : 24'h012169) :
                                  box_visible_out && box_out != 0 ? box_color :
                                  border_out ? 24'h627c9d :
                                  rule_out ? 24'h41577a :
                                  inside_out && glyph[3'd7 - dot_out] ?
                                    (title_out || selected ? 24'hffffff : 24'hd4dfef) :
                                  inside_out && selected ? 24'h254c79 :
                                  panel_out ? 24'h142740 : 24'h0b1729;
        end else begin : classic
            assign screen_color = inside_out && glyph[3'd7 - dot_out] ? 24'hffffff : 24'h000000;
        end
    endgenerate
    assign rgb = !active ? 24'h000000 : test_pattern ? pattern_out : screen_color;
endmodule
