// Pull the Teensy's menu screen over the media link. Publish each completed
// screen through a double buffer so the video never reads the write page.
module boot_menu #(
    parameter POLL_CYCLES = 1_350_000
) (
    input wire clk, reset, pixel_clk,
    input wire [8:0] cell_address,
    output wire [7:0] cell_data,
    input wire key_valid,
    input wire [6:0] key_ascii,
    output wire key_ready,
    input wire ready, miso,
    output wire cs_n, sck, mosi
);
    localparam HELLO = 2'd0, POLL = 2'd1, FETCH = 2'd2, KEY = 2'd3;
    reg [1:0] state;
    reg [20:0] ticks;
    reg in_flight, page, valid_page;
    reg [7:0] word_index;
    reg [15:0] revision;
    reg [6:0] key;
    wire can_send = ticks == POLL_CYCLES - 1;
    assign key_ready = state == POLL && !in_flight;
    wire request_ready, reply_valid, reply_ok;
    wire [15:0] reply;
    wire request = !in_flight &&
                   (state == FETCH || state == KEY || (can_send && (state == HELLO || !key_valid)));
    wire [7:0] command = 8'h50 + {6'b0, state};
    wire [7:0] argument = state == FETCH ? word_index :
                          state == KEY ? {1'b0, key} : 8'd0;
    media_rpc rpc (
        .clk(clk), .reset(reset), .request(request), .request_ready(request_ready),
        .command(command), .argument(argument), .reply_valid(reply_valid),
        .reply_ok(reply_ok), .reply_data(reply), .ready(ready), .miso(miso),
        .cs_n(cs_n), .sck(sck), .mosi(mosi)
    );

    reg [15:0] screen [0:511];
    always @(posedge clk)
        if (!reset && state == FETCH && reply_valid && reply_ok)
            screen[{!page, word_index}] <= reply;

    always @(posedge clk) begin
        if (reset) begin
            state <= HELLO;
            ticks <= 0;
            in_flight <= 0;
            page <= 0;
            valid_page <= 0;
            word_index <= 0;
            revision <= 0;
            key <= 0;
        end else begin
            if (!can_send)
                ticks <= ticks + 1'b1;
            if (request && request_ready) begin
                ticks <= 0;
                in_flight <= 1;
            end
            if (key_ready && key_valid) begin
                key <= key_ascii;
                state <= KEY;
            end
            if (reply_valid) begin
                in_flight <= 0;
                if (!reply_ok) begin
                    valid_page <= 0;
                    state <= HELLO;
                end else if (state == FETCH) begin
                    word_index <= word_index + 1'b1;
                    if (word_index == 8'hff) begin
                        page <= !page;
                        valid_page <= 1;
                        state <= POLL;
                    end
                end else if (state == HELLO || revision != reply) begin
                    revision <= reply;
                    word_index <= 0;
                    state <= FETCH;
                end else
                    state <= POLL;
            end
        end
    end

    (* async_reg = "true" *) reg [1:0] pixel_page = 0, pixel_valid = 0;
    reg [15:0] cell_pair;
    reg choose_low;
    reg [7:0] fallback;
    localparam [8*32-1:0] TITLE = "SELECT A CORE                   ";
    localparam [8*32-1:0] WAITING = "WAITING FOR TEENSY              ";
    always @(posedge pixel_clk) begin
        pixel_page <= {pixel_page[0], page};
        pixel_valid <= {pixel_valid[0], valid_page};
        cell_pair <= screen[{pixel_page[1], cell_address[8:1]}];
        choose_low <= cell_address[0];
        case (cell_address[8:5])
            0: fallback <= TITLE[8 * (5'd31 - cell_address[4:0]) +: 8];
            5: fallback <= WAITING[8 * (5'd31 - cell_address[4:0]) +: 8];
            default: fallback <= 8'h20;
        endcase
    end
    assign cell_data = pixel_valid[1] ? (choose_low ? cell_pair[7:0] : cell_pair[15:8]) :
                       fallback;
endmodule
