module usb_keyboard #(parameter MENU_KEYS = 0) (
    input wire clk, reset,
    input wire phy_clk, phy_dir, phy_nxt,
    output wire phy_reset_n, phy_stp,
    inout wire [7:0] phy_data,
    output wire connected,
    output wire key_valid,
    output wire [6:0] key_ascii,
    input wire key_ready
);
    wire ready, rx_dp, rx_dm;
    wire [1:0] tx_dp, tx_dm, tx_oe;
    usb3317 phy (
        .sys_clk(clk), .reset(reset), .phy_clk(phy_clk), .phy_dir(phy_dir), .phy_nxt(phy_nxt),
        .phy_reset_n(phy_reset_n), .phy_stp(phy_stp), .phy_data(phy_data),
        .tx_enable(tx_oe[0]), .tx_dp(tx_dp[0]), .tx_dm(tx_dm[0]),
        .rx_dp(rx_dp), .rx_dm(rx_dm), .ready(ready)
    );
    wire [1:0] ports_connected, typ;
    wire report, report_port;
    wire [7:0] modifiers;
    wire [47:0] usages;
    usb_hid_host #(
        .MOUSE_SUPPORT(0), .GAME_SUPPORT(0),
        .MEMORY_FILE("rtl/third_party/usb_hid_host/usb_hid_host_rom.mem")
    ) host (
        .clk(phy_clk), .reset(!ready),
        .usb_dp_i({1'b0, rx_dp}), .usb_dm_i({1'b0, rx_dm}),
        .usb_dp_o(tx_dp), .usb_dm_o(tx_dm), .usb_oe(tx_oe),
        .port_connected(ports_connected), .typ(typ), .full_report(report), .report_port(report_port),
        .key_modifiers(modifiers),
        .key_0(usages[7:0]), .key_1(usages[15:8]), .key_2(usages[23:16]),
        .key_3(usages[31:24]), .key_4(usages[39:32]), .key_5(usages[47:40]),
        .rom_b_addr(11'd0), .rom_b_din(8'd0), .rom_b_en(1'b0),
        .rom_b_we(1'b0), .rom_b_clk(1'b0)
    );

    // A one-byte toggle mailbox. The source holds the payload stable until
    // the destination accepts it. Both ends clear before the PHY starts.
    reg [6:0] payload;
    reg request_toggle, acknowledge_toggle;
    (* async_reg = "true" *) reg [1:0] acknowledge_sync, request_sync, connection_sync;
    wire host_valid;
    wire [6:0] host_ascii;
    wire mailbox_empty = request_toggle == acknowledge_sync[1];
    hid_ascii #(.MENU_KEYS(MENU_KEYS)) decoder (
        .clk(phy_clk), .reset(!ready), .connected(ports_connected[0]),
        .report(report && !report_port && typ == 2'd1), .modifiers(modifiers), .usages(usages),
        .ready(mailbox_empty), .valid(host_valid), .ascii(host_ascii)
    );
    always @(posedge phy_clk or negedge phy_reset_n) begin
        if (!phy_reset_n) begin
            acknowledge_sync <= 0;
            request_toggle <= 0;
            payload <= 0;
        end else begin
            acknowledge_sync <= {acknowledge_sync[0], acknowledge_toggle};
            if (host_valid && mailbox_empty) begin
                payload <= host_ascii;
                request_toggle <= !request_toggle;
            end
        end
    end

    always @(posedge clk) begin
        if (reset) begin
            request_sync <= 0;
            connection_sync <= 0;
            acknowledge_toggle <= 0;
        end else begin
            request_sync <= {request_sync[0], request_toggle};
            connection_sync <= {connection_sync[0], ready && ports_connected[0]};
            if (key_valid && key_ready)
                acknowledge_toggle <= request_sync[1];
        end
    end
    assign connected = connection_sync[1];
    assign key_valid = request_sync[1] != acknowledge_toggle;
    assign key_ascii = payload;
endmodule
