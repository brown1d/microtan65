`timescale 1ns/1ps
module tanbug_tb;
    reg clk = 0;
    always #18.519 clk = !clk;
    reg reset = 1;
    reg key_valid = 0;
    reg [6:0] key = 0;
    wire key_ready;

    microtan #(.ROM_FILE("build/tanbug/monitor.hex")) dut (
        .clk(clk), .reset(reset), .pixel_clk(clk), .cell_address(9'b0),
        .cell_data(), .cpu_cycle(), .key_ascii(key), .key_valid(key_valid), .key_ready(key_ready), .cassette_level(1'b1)
    );

    task type_key(input [6:0] ascii);
        begin
            @(negedge clk);
            wait (key_ready);
            key = ascii;
            key_valid = 1;
            @(negedge clk);
            key_valid = 0;
            wait (!dut.key_pending);
            // Give the monitor time to echo the key and scroll if needed.
            #15000000;
        end
    endtask

    task type_text(input [8*16-1:0] str);
        integer index;
        begin
            for (index = 15; index >= 0; index = index - 1)
                if (str[index * 8 +: 8] != 0)
                    type_key(str[index * 8 +: 7]);
        end
    endtask

    integer index;
    reg found;
    initial begin
        repeat (8) @(negedge clk);
        reset = 0;
        #40000000;
        found = 0;
        for (index = 0; index <= 506; index = index + 1)
            if ({dut.video_ram[index], dut.video_ram[index+1], dut.video_ram[index+2],
                 dut.video_ram[index+3], dut.video_ram[index+4], dut.video_ram[index+5]}
                 == "TANBUG")
                found = 1;
        if (!found)
            $fatal(1, "TANBUG banner was not drawn");

        // Enter LDA #$5A / STA $80 / JMP $0104 at $0100.
        type_text("M100");
        type_key(13);
        type_text("A9");
        type_key(10);
        type_text("5A");
        type_key(10);
        type_text("85");
        type_key(10);
        type_text("80");
        type_key(10);
        type_text("4C");
        type_key(10);
        type_text("04");
        type_key(10);
        type_text("01");
        type_key(13);
        if ({dut.ram[256], dut.ram[257], dut.ram[258], dut.ram[259],
             dut.ram[260], dut.ram[261], dut.ram[262]} !== 56'ha95a85804c0401)
            $fatal(1, "TANBUG did not write the requested program");

        type_text("S");
        type_key(13);
        type_text("G100");
        type_key(13);
        // The single-step report scrolls after printing the register state.
        #40000000;
        if (dut.ram['h15] !== 8'h02 || dut.ram['h16] !== 8'h01)
            $fatal(1, "Delayed NMI did not stop after the first instruction");
        type_text("P");
        type_key(13);
        #40000000;
        if (dut.ram['h80] !== 8'h5a)
            $fatal(1, "TANBUG single-step did not run the store");
        $display("PASS TANBUG: boot, ASCII keyboard IRQ and acknowledge, memory entry, run and step");
        $finish;
    end

    initial begin
        #900000000;
        $fatal(1, "TANBUG regression timed out");
    end
endmodule
