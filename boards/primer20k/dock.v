module dock #(
    parameter TEST_PATTERN = 0,
    parameter USB_KEYBOARD = 0,
    parameter ROM_FILE = "build/monitor.hex",
    parameter [15:0] RAM_LIMIT = 16'h0000,
    parameter MEDIA_PROBE = 0,
    parameter CASSETTE = 0,
    parameter TANDOS = 0,
    parameter BOOT_MENU = 0,
    parameter TANDOS_ROM_FILE = "build/phase5/tandos.hex"
) (
    input wire clk_27mhz,
    input wire reset_n,
    output wire heartbeat_n,
    output wire cpu_probe,
    output wire tmds_clk_p,
    output wire tmds_clk_n,
    output wire [2:0] tmds_p,
    output wire [2:0] tmds_n,
    input wire usb_clk, usb_dir, usb_nxt,
    output wire usb_reset_n, usb_stp, usb_connected_n,
    inout wire [7:0] usb_data,
    input wire media_ready, media_miso,
    output wire media_cs_n, media_sck, media_mosi, media_uart_tx
);
    reg [3:0] reset_pipe = 0;
    always @(posedge clk_27mhz or negedge reset_n) begin
        if (!reset_n)
            reset_pipe <= 0;
        else
            reset_pipe <= {reset_pipe[2:0], 1'b1};
    end
    wire reset = !reset_pipe[3];
    reg [23:0] heartbeat;
    always @(posedge clk_27mhz) begin
        if (reset)
            heartbeat <= 0;
        else
            heartbeat <= heartbeat + 1'b1;
    end
    assign heartbeat_n = !heartbeat[23];

    wire serial_clk, pixel_clk, locked;
    // 27 MHz / 3 * 14 = 126 MHz. VCO = 126 MHz * 4.
    rPLL #(
        .FCLKIN("27"), .IDIV_SEL(2), .FBDIV_SEL(13), .ODIV_SEL(4),
        .DEVICE("GW2A-18")
    ) pixel_pll (
        .CLKIN(clk_27mhz), .CLKOUT(serial_clk), .LOCK(locked),
        .RESET(reset), .RESET_P(1'b0), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) pixel_divider (
        .HCLKIN(serial_clk), .RESETN(locked), .CALIB(1'b0), .CLKOUT(pixel_clk)
    );
    reg [3:0] pixel_reset_pipe = 0;
    always @(posedge pixel_clk or negedge locked) begin
        if (!locked)
            pixel_reset_pipe <= 0;
        else
            pixel_reset_pipe <= {pixel_reset_pipe[2:0], 1'b1};
    end
    wire pixel_reset = !pixel_reset_pipe[3];

    wire [8:0] cell_address;
    wire [7:0] cell_data;
    wire key_valid, key_ready, keyboard_connected;
    wire cassette_level;
    wire [6:0] key_ascii;
    wire disk_start, disk_write, disk_available, disk_done, disk_success, disk_buffer_write;
    wire [11:0] disk_lba;
    wire [15:0] disk_geometry, disk_geometry1;
    wire [7:0] disk_buffer_address, disk_buffer_data, disk_buffer_read;
    assign usb_connected_n = !keyboard_connected;
    generate
        if (TANDOS) begin : disk
            dock_media storage (
                .clk(clk_27mhz), .reset(reset), .ready(media_ready), .miso(media_miso),
                .cs_n(media_cs_n), .sck(media_sck), .mosi(media_mosi), .uart_tx(media_uart_tx),
                .tape_level(cassette_level), .disk_start(disk_start), .disk_write(disk_write),
                .disk_lba(disk_lba), .disk_available(disk_available), .disk_done(disk_done),
                .disk_success(disk_success), .disk_geometry(disk_geometry), .disk_geometry1(disk_geometry1),
                .buffer_address(disk_buffer_address), .buffer_data(disk_buffer_data),
                .buffer_write(disk_buffer_write), .buffer_read(disk_buffer_read)
            );
        end else begin : no_disk
            assign {disk_available, disk_done, disk_success, disk_buffer_write} = 4'b0;
            assign {disk_geometry1, disk_geometry} = 32'b0;
            assign {disk_buffer_address, disk_buffer_data} = 16'b0;
        end
        if (!BOOT_MENU && !TANDOS && CASSETTE) begin : cassette
            cassette_deck storage (
                .clk(clk_27mhz), .reset(reset), .ready(media_ready), .miso(media_miso),
                .cs_n(media_cs_n), .sck(media_sck), .mosi(media_mosi), .uart_tx(media_uart_tx),
                .tape_level(cassette_level)
            );
        end else if (!BOOT_MENU && !TANDOS && MEDIA_PROBE) begin : media
            assign cassette_level = 1'b1;
            media_probe storage (
                .clk(clk_27mhz), .reset(reset), .ready(media_ready), .miso(media_miso),
                .cs_n(media_cs_n), .sck(media_sck), .mosi(media_mosi), .uart_tx(media_uart_tx)
            );
        end else if (!BOOT_MENU && !TANDOS) begin : no_media
            assign cassette_level = 1'b1;
            assign media_cs_n = 1'b1;
            assign media_sck = 1'b0;
            assign media_mosi = 1'b0;
            assign media_uart_tx = 1'b1;
        end

        if (USB_KEYBOARD) begin : usb
            usb_keyboard #(.MENU_KEYS(BOOT_MENU)) keyboard (
                .clk(clk_27mhz), .reset(reset),
                .phy_clk(usb_clk), .phy_dir(usb_dir), .phy_nxt(usb_nxt),
                .phy_reset_n(usb_reset_n), .phy_stp(usb_stp), .phy_data(usb_data),
                .connected(keyboard_connected),
                .key_valid(key_valid), .key_ascii(key_ascii), .key_ready(key_ready)
            );
        end else begin : no_usb
            assign usb_reset_n = 1'b1;
            assign usb_stp = 1'b0;
            assign usb_data = 8'bz;
            assign keyboard_connected = 1'b0;
            assign key_valid = 1'b0;
            assign key_ascii = 7'd0;
        end

        if (BOOT_MENU) begin : menu
            assign cassette_level = 1'b1;
            assign cpu_probe = 1'b0;
            assign media_uart_tx = 1'b1;
            boot_menu controller (
                .clk(clk_27mhz), .reset(reset), .pixel_clk(pixel_clk),
                .cell_address(cell_address), .cell_data(cell_data),
                .key_valid(key_valid), .key_ascii(key_ascii), .key_ready(key_ready),
                .ready(media_ready), .miso(media_miso),
                .cs_n(media_cs_n), .sck(media_sck), .mosi(media_mosi)
            );
        end else if (TEST_PATTERN) begin : pattern_only
            assign cell_data = 8'h20;
            assign cpu_probe = 1'b0;
            assign key_ready = 1'b0;
        end else begin : machine
            microtan #(
                .ROM_FILE(ROM_FILE), .RAM_LIMIT(RAM_LIMIT),
                .TANDOS(TANDOS), .TANDOS_ROM_FILE(TANDOS_ROM_FILE)
            ) system (
                .clk(clk_27mhz), .reset(reset), .pixel_clk(pixel_clk),
                .cell_address(cell_address), .cell_data(cell_data), .cpu_cycle(cpu_probe),
                .key_valid(key_valid), .key_ascii(key_ascii), .key_ready(key_ready),
                .cassette_level(cassette_level), .disk_start(disk_start), .disk_write(disk_write),
                .disk_lba(disk_lba), .disk_available(disk_available), .disk_done(disk_done),
                .disk_success(disk_success), .disk_geometry(disk_geometry), .disk_geometry1(disk_geometry1),
                .disk_buffer_address(disk_buffer_address), .disk_buffer_data(disk_buffer_data),
                .disk_buffer_write(disk_buffer_write), .disk_buffer_read(disk_buffer_read)
            );
        end
    endgenerate

    wire [23:0] rgb;
    wire active, hsync, vsync;
    text_video #(.BOOT_MENU(BOOT_MENU)) video (
        .clk(pixel_clk), .reset(pixel_reset), .cell_address(cell_address),
        .cell_data(cell_data), .active(active), .hsync(hsync), .vsync(vsync),
        .rgb(rgb), .test_pattern(TEST_PATTERN != 0)
    );
    genvar lane;
    generate
        for (lane = 0; lane < 3; lane = lane + 1) begin : data_lane
            wire [9:0] symbol;
            tmds encoder (
                .clk(pixel_clk), .reset(pixel_reset), .active(active),
                .control(lane == 0 ? {vsync, hsync} : 2'b00),
                .data(rgb[lane * 8 +: 8]), .symbol(symbol)
            );
            dock_tmds_pair pair (
                .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(pixel_reset),
                .symbol(symbol), .p(tmds_p[lane]), .n(tmds_n[lane])
            );
        end
    endgenerate

    dock_tmds_pair clock_lane (
        .pixel_clk(pixel_clk), .serial_clk(serial_clk), .reset(pixel_reset),
        .symbol(10'b1111100000), .p(tmds_clk_p), .n(tmds_clk_n)
    );
endmodule

module dock_tmds_pair (
    input wire pixel_clk, serial_clk, reset,
    input wire [9:0] symbol,
    output wire p, n
);
    wire serial;
    OSER10 serializer (
        .PCLK(pixel_clk), .FCLK(serial_clk), .RESET(reset), .Q(serial),
        .D0(symbol[0]), .D1(symbol[1]), .D2(symbol[2]), .D3(symbol[3]),
        .D4(symbol[4]), .D5(symbol[5]), .D6(symbol[6]), .D7(symbol[7]),
        .D8(symbol[8]), .D9(symbol[9])
    );
    TLVDS_OBUF output_pair (.I(serial), .O(p), .OB(n));
endmodule
