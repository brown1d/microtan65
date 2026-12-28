// ULPI register init and FS/LS serial pin assignments follow Microchip DS00002366
// and the on-Dock sequence verified by github.com/kami4ka/tang_computer.
module usb3317 (
    input wire sys_clk, reset,
    input wire phy_clk, phy_dir, phy_nxt,
    output wire phy_reset_n, phy_stp,
    inout wire [7:0] phy_data,
    input wire tx_enable, tx_dp, tx_dm,
    output wire rx_dp, rx_dm, ready
);
    reg [15:0] reset_delay;
    always @(posedge sys_clk)
        if (reset)
            reset_delay <= 0;
        else if (!(&reset_delay))
            reset_delay <= reset_delay + 1'b1;
    assign phy_reset_n = &reset_delay;

    (* async_reg = "true" *) reg [1:0] release_pipe;
    always @(posedge phy_clk or negedge phy_reset_n)
        if (!phy_reset_n)
            release_pipe <= 0;
        else
            release_pipe <= {release_pipe[0], 1'b1};

    localparam SETTLE = 3'd0, COMMAND = 3'd1, DATA = 3'd2,
               STOP = 3'd3, ENTER = 3'd4, SERIAL = 3'd5, IDLE = 3'd6;
    reg [2:0] state;
    reg [1:0] register_index;
    reg [15:0] delay_count;
    reg [5:0] reg_address;
    reg [7:0] reg_value;
    reg [7:0] output_data;

    always @* begin
        case (register_index)
            0: begin reg_address = 6'h04; reg_value = 8'h45; end // FS transceiver, active
            1: begin reg_address = 6'h0a; reg_value = 8'h26; end // VBUS and pulldowns
            default: begin reg_address = 6'h07; reg_value = 8'h09; end // serial, CLKOUT on
        endcase
        case (state)
            COMMAND: output_data = {2'b10, reg_address};
            DATA: output_data = reg_value;
            default: output_data = 0;
        endcase
    end

    always @(posedge phy_clk) begin
        if (!release_pipe[1]) begin
            state <= SETTLE;
            register_index <= 0;
            delay_count <= 0;
        end else begin
            case (state)
                SETTLE: begin
                    delay_count <= delay_count + 1'b1;
                    if (&delay_count)
                        state <= COMMAND;
                end
                COMMAND: if (!phy_dir && phy_nxt) state <= DATA;
                DATA: begin
                    if (phy_dir)
                        state <= COMMAND; // Retry if the PHY took the bus for RXCMD.
                    else if (phy_nxt)
                        state <= STOP;
                end
                STOP: begin
                    if (register_index == 2)
                        state <= ENTER;
                    else begin
                        register_index <= register_index + 1'b1;
                        state <= IDLE;
                    end
                end
                IDLE: state <= COMMAND;
                ENTER: begin
                    delay_count <= delay_count + 1'b1;
                    if (delay_count == 16'd1023)
                        state <= SERIAL;
                end
                default: state <= SERIAL;
            endcase
        end
    end

    assign ready = release_pipe[1] && state == SERIAL;
    assign phy_stp = release_pipe[1] && state == STOP;
    wire init_drive = release_pipe[1] && state != ENTER && !phy_dir;
    wire [2:0] serial_data = {!(tx_dp || tx_dm), tx_dp, tx_enable};
    assign rx_dp = ready && phy_data[4];
    assign rx_dm = ready && phy_data[5];

    genvar i;
    generate
        for (i = 0; i < 8; i = i + 1) begin : io_pin
            if (i < 3)
                assign phy_data[i] = ready ? serial_data[i] :
                                     init_drive ? output_data[i] : 1'bz;
            else
                assign phy_data[i] = !ready && init_drive ? output_data[i] : 1'bz;
        end
    endgenerate
endmodule
