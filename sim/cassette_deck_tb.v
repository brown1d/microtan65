`timescale 1ns/1ps
module cassette_deck_tb;
    localparam [31:0] WAVE = 32'h8001a55a;
    reg clk = 0, reset = 1, ready = 0, miso = 0;
    always #5 clk = !clk;
    wire cs_n, sck, mosi, uart_tx, tape_level;
    cassette_deck #(.POLL_CYCLES(12)) dut (
        .clk(clk), .reset(reset), .ready(ready), .miso(miso), .cs_n(cs_n),
        .sck(sck), .mosi(mosi), .uart_tx(uart_tx), .tape_level(tape_level)
    );

    reg [31:0] received, response, shifted;
    integer bits, requests = 0;
    always @(negedge cs_n) begin
        received = 0;
        bits = 0;
        shifted = ready ? response : 0;
        miso = shifted[31];
    end
    always @(posedge sck)
        if (!cs_n) begin
            received = {received[30:0], mosi};
            bits = bits + 1;
        end
    always @(negedge sck)
        if (!cs_n) begin
            shifted = {shifted[30:0], 1'b0};
            miso = shifted[31];
        end
    always @(posedge cs_n)
        if (!reset) begin
            if (bits != 32 || sck !== 0) $fatal(1, "Invalid SPI frame");
            if (ready) begin
                if (received !== 0) $fatal(1, "Expected response clocking word");
                ready <= 0;
            end else begin
                case (requests)
                    0: if (received === 32'ha5100000) response = 32'h5a000001;
                    1: if (received === 32'ha5110100) response = 32'h5a010002;
                    2: if (received === 32'ha5800200) response = {16'h5a02, WAVE[31:16]};
                    3: if (received === 32'ha5800301) response = {16'h5a03, WAVE[15:0]};
                    4: if (received === 32'ha5120402) response = 32'h5a040000;
                    default: response = 0;
                endcase
                if (response[31:24] !== 8'h5a || response[23:16] !== received[15:8])
                    $fatal(1, "Unexpected SPI request %h", received);
                requests = requests + 1;
                ready <= #120 1;
            end
        end

    integer clocks = 0, sample = 0, started_at;
    always @(posedge clk) begin
        clocks = clocks + 1;
        if (dut.player.playing && !sample && dut.player.phase == 0)
            started_at = clocks - 1;
        if (dut.player.playing && dut.player.phase >= 59951 && sample < 32) begin
            if (clocks - started_at != ((sample + 1) * 60000 + 48) / 49)
                $fatal(1, "Incorrect timing at sample %0d", sample);
            #1;
            if (tape_level !== WAVE[31-sample])
                $fatal(1, "Incorrect cassette level at sample %0d", sample);
            sample = sample + 1;
        end
    end

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        wait (dut.player.notify && dut.player.notification == "D");
        if (sample != 32 || requests != 5 || tape_level !== 1)
            $fatal(1, "Incomplete cassette playback");
        $display("PASS cassette deck: SPI prefill and release, timed MSB-first playback, idle high");
        $finish;
    end
    initial begin
        #1000000;
        $fatal(1, "Cassette playback timed out");
    end
endmodule
