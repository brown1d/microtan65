// The Teensy sends packed comparator levels. The FPGA supplies the sample
// clock and buffers samples so SPI scheduling cannot modulate the tape.
module cassette_deck #(
    parameter POLL_CYCLES = 1_350_000,
    parameter PREFILL_WORDS = 512
) (
    input wire clk, reset, ready, miso,
    output wire cs_n, sck, mosi, uart_tx,
    output reg tape_level
);
    wire request, request_ready, reply_valid, reply_ok;
    wire [7:0] command, argument;
    wire [15:0] reply;
    media_rpc rpc (
        .clk(clk), .reset(reset), .request(request), .request_ready(request_ready),
        .command(command), .argument(argument), .reply_valid(reply_valid),
        .reply_ok(reply_ok), .reply_data(reply),
        .ready(ready), .miso(miso), .cs_n(cs_n), .sck(sck), .mosi(mosi)
    );
    cassette_player #(.POLL_CYCLES(POLL_CYCLES), .PREFILL_WORDS(PREFILL_WORDS)) player (
        .clk(clk), .reset(reset), .request(request), .request_ready(request_ready),
        .command(command), .argument(argument), .reply_valid(reply_valid), .reply_ok(reply_ok),
        .reply(reply), .uart_tx(uart_tx), .tape_level(tape_level)
    );
endmodule

module cassette_player #(
    parameter POLL_CYCLES = 1_350_000,
    parameter PREFILL_WORDS = 512
) (
    input wire clk, reset,
    output wire request,
    input wire request_ready, reply_valid, reply_ok,
    output wire [7:0] command, argument,
    input wire [15:0] reply,
    output wire uart_tx,
    output reg tape_level
);
    localparam POLL = 3'd0, OPEN = 3'd1, LOAD = 3'd2,
               RELEASE = 3'd3, DRAIN = 3'd4, ABORT = 3'd5;
    reg [2:0] state;
    reg [23:0] idle_ticks;
    reg outstanding;
    reg [15:0] length, fetched;
    reg [10:0] read_pointer, write_pointer;
    wire [10:0] used_words = write_pointer - read_pointer;
    reg [15:0] samples [0:1023];
    reg [15:0] next_word;
    reg started, playing, finished;
    reg [15:0] phase;
    reg [15:0] shift;
    reg [3:0] bits_left;
    reg [7:0] notification;
    reg notify;
    wire uart_idle;

    assign request = !outstanding &&
                   ((state == POLL && idle_ticks == POLL_CYCLES - 1) ||
                    state == OPEN || state == RELEASE || state == ABORT ||
                    (state == LOAD && used_words < 1024));
    assign command = state == POLL ? 8'h10 : state == OPEN ? 8'h11 :
                         state == LOAD ? {1'b1, fetched[14:8]} : 8'h12;
    assign argument = fetched[7:0];
    media_uart uart (
        .clk(clk), .reset(reset), .start(notify), .data(notification),
        .idle(uart_idle), .tx(uart_tx)
    );

    always @(posedge clk) begin
        next_word <= samples[read_pointer[9:0]];
        if (!reset && state == LOAD && reply_valid && reply_ok)
            samples[write_pointer[9:0]] <= reply;
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= POLL;
            idle_ticks <= 0;
            outstanding <= 0;
            length <= 0;
            fetched <= 0;
            read_pointer <= 0;
            write_pointer <= 0;
            started <= 0;
            playing <= 0;
            finished <= 0;
            tape_level <= 1;
            phase <= 0;
            shift <= 0;
            bits_left <= 0;
            notification <= 0;
            notify <= 0;
        end else begin
            notify <= 0;
            if (state == POLL && idle_ticks < POLL_CYCLES - 1)
                idle_ticks <= idle_ticks + 1'b1;
            if (request && request_ready)
                outstanding <= 1;

            if ((state == LOAD || state == RELEASE || state == DRAIN) &&
                !started && (used_words >= PREFILL_WORDS || (length != 0 && fetched == length))) begin
                started <= 1;
                playing <= 1;
                phase <= 0;
                bits_left <= 0;
                notification <= "P";
                notify <= uart_idle;
            end

            if (playing) begin
                // 27 MHz / 22,050 Hz = 60,000 / 49.
                if (phase < 59951) begin
                    phase <= phase + 16'd49;
                end else begin
                    phase <= phase - 16'd59951;
                    if (bits_left != 0) begin
                        tape_level <= shift[15];
                        shift <= {shift[14:0], 1'b0};
                        bits_left <= bits_left - 1'b1;
                    end else if (used_words != 0) begin
                        tape_level <= next_word[15];
                        shift <= {next_word[14:0], 1'b0};
                        bits_left <= 15;
                        read_pointer <= read_pointer + 1'b1;
                    end else begin
                        tape_level <= 1;
                        playing <= 0;
                        if (fetched == length)
                            finished <= 1;
                        else begin
                            state <= ABORT;
                            notification <= "E";
                            notify <= uart_idle;
                        end
                    end
                end
            end

            if (reply_valid) begin
                outstanding <= 0;
                case (state)
                    POLL: begin
                        idle_ticks <= 0;
                        if (reply_ok && reply == 1)
                            state <= OPEN;
                    end
                    OPEN: begin
                        if (reply_ok && reply != 0 && reply <= 32768) begin
                            length <= reply;
                            fetched <= 0;
                            read_pointer <= 0;
                            write_pointer <= 0;
                            playing <= 0;
                            started <= 0;
                            finished <= 0;
                            state <= LOAD;
                        end else begin
                            state <= ABORT;
                            notification <= "E";
                            notify <= uart_idle;
                        end
                    end
                    LOAD: begin
                        if (reply_ok) begin
                            write_pointer <= write_pointer + 1'b1;
                            fetched <= fetched + 1'b1;
                            if (fetched + 1'b1 == length)
                                state <= RELEASE;
                        end else begin
                            tape_level <= 1;
                            playing <= 0;
                            state <= ABORT;
                            notification <= "E";
                            notify <= uart_idle;
                        end
                    end
                    RELEASE: state <= DRAIN;
                    ABORT: begin
                        state <= POLL;
                        idle_ticks <= 0;
                    end
                    default: begin end
                endcase
            end

            if (state == DRAIN && finished) begin
                state <= POLL;
                idle_ticks <= 0;
                notification <= "D";
                notify <= uart_idle;
            end
        end
    end
endmodule
