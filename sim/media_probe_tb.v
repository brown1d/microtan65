`timescale 1ns/1ps
module media_probe_tb;
    localparam UART_DIV = 8;
    reg clk = 0, reset = 1;
    always #5 clk = !clk;
    reg ready = 0, miso = 0;
    wire cs_n, sck, mosi, uart_tx;
    media_probe #(.POLL_CYCLES(12), .TIMEOUT_CYCLES(120), .HALF_SPI_CYCLES(3), .UART_CYCLES(UART_DIV))
        dut (clk, reset, ready, miso, cs_n, sck, mosi, uart_tx);

    reg [31:0] request_word;
    reg [31:0] response_shift;
    integer bits, transfers = 0;
    always @(negedge cs_n) begin
        if (sck !== 0) $fatal(1, "SPI Mode 0 must begin with SCK low");
        request_word = 0;
        bits = 0;
        response_shift = transfers == 1 ? 32'h5a000107 : 0;
        miso = response_shift[31];
    end
    always @(posedge sck)
        if (!cs_n) begin
            bits = bits + 1;
            request_word = {request_word[30:0], mosi};
        end
    always @(negedge sck)
        if (!cs_n) begin
            response_shift = {response_shift[30:0], 1'b0};
            miso = response_shift[31];
        end
    always @(posedge cs_n)
        if (!reset) begin
            if (sck !== 0 || bits != 32) $fatal(1, "Wrong SPI frame length or idle level");
            case (transfers)
                0: begin
                    if (request_word !== 32'ha5010000) $fatal(1, "Wrong status request");
                    ready <= #120 1;
                end
                1: begin
                    if (request_word !== 0) $fatal(1, "Wrong response clocking word");
                    ready <= 0;
                end
                2: if (request_word !== 32'ha5010100) $fatal(1, "Wrong next request ID");
                default: begin end
            endcase
            transfers = transfers + 1;
        end

    task expect_line(input [103:0] expected);
        reg [7:0] received;
        integer letter, bit_number;
        begin
            for (letter = 12; letter >= 0; letter = letter - 1) begin
                @(negedge uart_tx);
                repeat (UART_DIV + UART_DIV/2) @(posedge clk);
                for (bit_number = 0; bit_number < 8; bit_number = bit_number + 1) begin
                    received[bit_number] = uart_tx;
                    repeat (UART_DIV) @(posedge clk);
                end
                if (!uart_tx || received !== expected[8 * letter +: 8])
                    $fatal(1, "UART byte %h expected %h", received, expected[8 * letter +: 8]);
            end
        end
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        expect_line({"SD 5A000107", 8'h0d, 8'h0a});
        expect_line({"ER 00000000", 8'h0d, 8'h0a});
        $display("PASS media probe: SPI request and READY response, UART decode and timeout");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "Media probe timed out");
    end
endmodule
