module media_probe #(
    parameter POLL_CYCLES = 27_000_000,
    parameter TIMEOUT_CYCLES = 13_500_000,
    parameter HALF_SPI_CYCLES = 27,
    parameter UART_CYCLES = 234
) (
    input wire clk, reset,
    input wire ready, miso,
    output wire cs_n, sck, mosi, uart_tx
);
    localparam IDLE = 3'd0, SEND = 3'd1, WAIT_READY = 3'd2,
               READ = 3'd3, REPORT = 3'd4;
    reg [2:0] state;
    reg [24:0] elapsed;
    reg [7:0] request_id;
    (* async_reg = "true" *) reg [1:0] ready_sync;
    reg start;
    reg [31:0] tx_word, report_word;
    wire [31:0] read_word;
    wire done;
    reg report_ok;
    reg [3:0] char_index;

    media_spi #(.HALF_CYCLES(HALF_SPI_CYCLES)) link (
        .clk(clk), .reset(reset), .start(start), .tx_data(tx_word),
        .miso(miso), .cs_n(cs_n), .sck(sck), .mosi(mosi), .done(done), .rx_data(read_word)
    );

    wire uart_idle;
    reg uart_start;
    reg [7:0] uart_byte;
    media_uart #(.BIT_CYCLES(UART_CYCLES)) console (
        .clk(clk), .reset(reset), .start(uart_start), .data(uart_byte),
        .idle(uart_idle), .tx(uart_tx)
    );

    function [7:0] hex_digit;
        input [3:0] digit;
        begin
            hex_digit = digit < 10 ? 8'h30 + {4'b0, digit} : 8'h41 + {4'b0, digit} - 8'd10;
        end
    endfunction

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            elapsed <= 0;
            request_id <= 0;
            ready_sync <= 0;
            start <= 0;
            tx_word <= 0;
            report_word <= 0;
            report_ok <= 0;
            char_index <= 0;
            uart_start <= 0;
            uart_byte <= 0;
        end else begin
            ready_sync <= {ready_sync[0], ready};
            start <= 0;
            uart_start <= 0;
            case (state)
                IDLE: begin
                    if (elapsed < POLL_CYCLES - 1)
                        elapsed <= elapsed + 1'b1;
                    else if (!ready_sync[1]) begin
                        tx_word <= {16'ha501, request_id, 8'd0};
                        start <= 1;
                        state <= SEND;
                    end
                end
                SEND: if (done) begin
                    elapsed <= 0;
                    state <= WAIT_READY;
                end
                WAIT_READY: begin
                    if (ready_sync[1]) begin
                        tx_word <= 0;
                        start <= 1;
                        state <= READ;
                    end else if (elapsed == TIMEOUT_CYCLES - 1) begin
                        report_word <= 0;
                        report_ok <= 0;
                        char_index <= 0;
                        state <= REPORT;
                    end else begin
                        elapsed <= elapsed + 1'b1;
                    end
                end
                READ: if (done) begin
                    report_word <= read_word;
                    report_ok <= read_word[31:16] == {8'h5a, request_id};
                    char_index <= 0;
                    state <= REPORT;
                end
                REPORT: if (uart_idle && !uart_start) begin
                    if (char_index == 13) begin
                        request_id <= request_id + 1'b1;
                        elapsed <= 0;
                        state <= IDLE;
                    end else begin
                        case (char_index)
                            0: uart_byte <= report_ok ? "S" : "E";
                            1: uart_byte <= report_ok ? "D" : "R";
                            2: uart_byte <= " ";
                            11: uart_byte <= 8'h0d;
                            12: uart_byte <= 8'h0a;
                            default: uart_byte <= hex_digit(report_word[31:28]);
                        endcase
                        if (char_index >= 3 && char_index <= 10)
                            report_word <= {report_word[27:0], 4'd0};
                        char_index <= char_index + 1'b1;
                        uart_start <= 1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

module media_uart #(
    parameter BIT_CYCLES = 234
) (
    input wire clk, reset, start,
    input wire [7:0] data,
    output wire idle, tx
);
    reg [$clog2(BIT_CYCLES + 1)-1:0] divider;
    reg [3:0] remaining;
    reg [9:0] shift;

    assign idle = remaining == 0;
    assign tx = idle || shift[0];

    always @(posedge clk) begin
        if (reset) begin
            divider <= 0;
            remaining <= 0;
            shift <= 10'h3ff;
        end else if (idle) begin
            if (start) begin
                shift <= {1'b1, data, 1'b0};
                remaining <= 10;
                divider <= BIT_CYCLES - 1;
            end
        end else if (divider == 0) begin
            shift <= {1'b1, shift[9:1]};
            remaining <= remaining - 1'b1;
            divider <= BIT_CYCLES - 1;
        end else begin
            divider <= divider - 1'b1;
        end
    end
endmodule
