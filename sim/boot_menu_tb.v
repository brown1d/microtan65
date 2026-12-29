`timescale 1ns/1ps
module boot_menu_tb;
    reg clk = 0, reset = 1;
    reg ready = 0, miso = 0, key_valid = 0;
    reg [6:0] key_ascii = 7'h0d;
    wire cs_n, sck, mosi, key_ready;
    reg [8:0] cell_address = 0;
    wire [7:0] cell_data;
    always #5 clk = !clk;
    boot_menu #(.POLL_CYCLES(64)) menu (
        .clk(clk), .reset(reset), .pixel_clk(clk), .cell_address(cell_address),
        .cell_data(cell_data), .key_valid(key_valid), .key_ascii(key_ascii),
        .key_ready(key_ready), .ready(ready), .miso(miso),
        .cs_n(cs_n), .sck(sck), .mosi(mosi)
    );

    reg [31:0] command_frame, response_frame, shift;
    integer bits = 0;
    reg [15:0] revision = 1;
    reg accepted = 0;
    always @(negedge cs_n) begin
        command_frame = 0;
        bits = 0;
        shift = ready ? response_frame : 0;
        miso = shift[31];
    end
    always @(posedge sck)
        if (!cs_n) begin
            command_frame = {command_frame[30:0], mosi};
            bits = bits + 1;
        end
    always @(negedge sck)
        if (!cs_n) begin
            shift = {shift[30:0], 1'b0};
            miso = shift[31];
        end
    always @(posedge cs_n)
        if (!reset) begin
            if (bits != 32) $fatal(1, "Wrong SPI transfer length");
            if (ready)
                ready <= 0;
            else begin
                if (command_frame[31:24] != 8'ha5)
                    $fatal(1, "Wrong request framing");
                response_frame[31:16] = {8'h5a, command_frame[15:8]};
                case (command_frame[23:16])
                    8'h50, 8'h51: response_frame[15:0] = revision;
                    8'h52: begin
                        if (command_frame[7:0] == 0)
                            response_frame[15:0] = accepted ? "OK" : "FS";
                        else
                            response_frame[15:0] = "  ";
                    end
                    8'h53: begin
                        if (command_frame[7:0] != 13)
                            $fatal(1, "Incorrect keyboard command");
                        accepted = 1;
                        revision = revision + 1'b1;
                        response_frame[15:0] = revision;
                    end
                    default: $fatal(1, "Unknown command");
                endcase
                ready <= #120 1;
            end
        end

    wire active, hsync, vsync;
    wire [23:0] rgb;
    text_video #(.BOOT_MENU(1)) video (
        .clk(clk), .reset(reset), .cell_address(), .cell_data(8'h20),
        .active(active), .hsync(hsync), .vsync(vsync), .rgb(rgb), .test_pattern(1'b0)
    );

    task pixel(input [9:0] x, input [9:0] y, input [23:0] expected);
        begin
            wait (video.x == x && video.y == y);
            repeat (2) @(posedge clk);
            #1;
            if (rgb !== expected)
                $fatal(1, "Pixel %0d,%0d is %h, expected %h", x, y, rgb, expected);
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        // A key arriving at boot must not prevent initial discovery.
        key_valid = 1;
        wait (key_ready);
        @(posedge clk);
        @(negedge clk);
        key_valid = 0;
        wait (accepted);
        wait (cell_data == "O");
        @(negedge clk);
        cell_address = 1;
        repeat (4) @(negedge clk);
        if (cell_data !== "K")
            $fatal(1, "Wrong screen byte order");
        $display("PASS boot menu: SPI discovery, keyboard command, and screen replacement");
        $finish;
    end

    initial begin
        pixel(538, 48, 24'h012169);  // blue field
        pixel(533, 51, 24'hffffff);  // the upper white diagonal
        pixel(556, 64, 24'hc8102e);  // St George's cross
        pixel(573, 371, 24'hf3f0dc); // lamp
        pixel(553, 381, 24'h0b1729); // transparent sprite corner
        pixel(557, 424, 24'h234e83); // blue door frame
        $display("PASS boot menu: Union Flag and police box pixels over HDMI raster");
    end

    initial begin
        #30000000;
        $fatal(1, "Boot menu timed out");
    end
endmodule
