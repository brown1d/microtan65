// Sequenced requests over two SPI frames with a READY handshake.
module media_rpc #(
    parameter TIMEOUT_CYCLES = 13_500_000,
    parameter HALF_SPI_CYCLES = 27
) (
    input wire clk, reset, request,
    output wire request_ready,
    input wire [7:0] command, argument,
    output reg reply_valid, reply_ok,
    output reg [15:0] reply_data,
    input wire ready, miso,
    output wire cs_n, sck, mosi
);
    localparam IDLE = 2'd0, SEND = 2'd1, WAIT_READY = 2'd2, RECEIVE = 2'd3;
    reg [1:0] state;
    reg [23:0] wait_ticks;
    (* async_reg = "true" *) reg [1:0] ready_sync;
    reg [7:0] request_id;
    reg start;
    reg [31:0] tx_word;
    wire [31:0] rx_word;
    wire done;
    assign request_ready = state == IDLE && !ready_sync[1];

    media_spi #(.HALF_CYCLES(HALF_SPI_CYCLES)) spi (
        .clk(clk), .reset(reset), .start(start), .tx_data(tx_word), .miso(miso),
        .cs_n(cs_n), .sck(sck), .mosi(mosi), .done(done), .rx_data(rx_word)
    );

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            wait_ticks <= 0;
            ready_sync <= 0;
            request_id <= 0;
            start <= 0;
            tx_word <= 0;
            reply_valid <= 0;
            reply_ok <= 0;
            reply_data <= 0;
        end else begin
            ready_sync <= {ready_sync[0], ready};
            start <= 0;
            reply_valid <= 0;
            case (state)
                IDLE: if (request && request_ready) begin
                    tx_word <= {8'ha5, command, request_id, argument};
                    start <= 1;
                    state <= SEND;
                end
                SEND: if (done) begin
                    wait_ticks <= 0;
                    state <= WAIT_READY;
                end
                WAIT_READY: if (ready_sync[1]) begin
                    tx_word <= 0;
                    start <= 1;
                    state <= RECEIVE;
                end else if (wait_ticks == TIMEOUT_CYCLES - 1) begin
                    reply_valid <= 1;
                    reply_ok <= 0;
                    reply_data <= 0;
                    request_id <= request_id + 1'b1;
                    state <= IDLE;
                end else begin
                    wait_ticks <= wait_ticks + 1'b1;
                end
                RECEIVE: if (done) begin
                    reply_valid <= 1;
                    reply_ok <= rx_word[31:16] == {8'h5a, request_id};
                    reply_data <= rx_word[15:0];
                    request_id <= request_id + 1'b1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
