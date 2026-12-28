`timescale 1ns/1ps
module basic_tb #(
    parameter PROFILE = "tanex",
    parameter [15:0] RAM_LIMIT = 16'h2000
);
    reg clk = 0;
    always #18.519 clk = !clk;
    reg reset = 1;
    reg key_valid = 0;
    reg [6:0] key = 0;
    wire key_ready;
    microtan #(
        .ROM_FILE({"build/", PROFILE, "/monitor.hex"}), .RAM_LIMIT(RAM_LIMIT),
        .CLOCKS_PER_CPU_CYCLE(1)
    ) dut (
        .clk(clk), .reset(reset), .pixel_clk(clk), .cell_address(9'd0), .cell_data(),
        .cpu_cycle(), .key_ascii(key), .key_valid(key_valid), .key_ready(key_ready), .cassette_level(1'b1)
    );

    task type_key(input [6:0] ascii);
        @(negedge clk);
        wait (key_ready);
        key = ascii;
        key_valid = 1;
        @(negedge clk);
        key_valid = 0;
        wait (!dut.key_pending);
        #900000;
    endtask

    task type_line(input string line);
        for (integer i = 0; i < line.len(); i = i + 1)
            type_key(line[i]);
        type_key(13);
        // Leave time for ROM command dispatch, output and display scrolls.
        #1500000;
    endtask

    function automatic integer count_text(input string phrase, input reg at_line_start);
        integer first, offset;
        reg found;
        count_text = 0;
        for (first = 0; first + phrase.len() <= 512; first = first + 1) begin
            if (!at_line_start || first % 32 == 0) begin
                found = 1;
                for (offset = 0; offset < phrase.len(); offset = offset + 1)
                    if ((dut.video_ram[first + offset] & 8'h7f) !== phrase[offset])
                        found = 0;
                if (found)
                    count_text = count_text + 1;
            end
        end
    endfunction

    task show_screen;
        for (integer cell_index = 0; cell_index < 512; cell_index = cell_index + 1) begin
            $write("%c", dut.video_ram[cell_index] == 8'h7f ? 8'h20 :
                         dut.video_ram[cell_index] & 8'h7f);
            if (cell_index % 32 == 31)
                $write("\n");
        end
    endtask

    task wait_for_text(input string phrase, input integer count, input reg at_line_start);
        integer elapsed;
        elapsed = 0;
        while (count_text(phrase, at_line_start) < count && elapsed < 120) begin
            #1000000;
            elapsed = elapsed + 1;
        end
        if (count_text(phrase, at_line_start) < count) begin
            show_screen;
            $fatal(1, "Missing %s in profile %s", phrase, PROFILE);
        end
    endtask

    reg [15:0] probe_address;
    reg probe_write;
    reg [7:0] probe_data;
    task put(input [15:0] address, input [7:0] value);
        @(negedge clk);
        probe_address = address;
        probe_data = value;
        probe_write = 1;
        @(negedge clk);
        probe_write = 0;
    endtask
    task read_is(input [15:0] address, input [7:0] expected);
        @(negedge clk);
        probe_address = address;
        @(posedge clk);
        #1;
        if (dut.read_data !== expected)
            $fatal(1, "%s bus read at %h returned %h, expected %h",
                   PROFILE, address, dut.read_data, expected);
    endtask

    initial begin
        repeat (8) @(negedge clk);
        reset = 0;
        wait_for_text("TANBUG", 1, 0);
        #1500000;
        type_line("GE2ED");
        wait_for_text("MEMORY SIZE?", 1, 0);
        type_line("");
        wait_for_text("TERMINAL WIDTH?", 1, 0);
        type_line("");
        wait_for_text($sformatf("%0d BYTES FREE", int'(RAM_LIMIT) - 1025), 1, 0);
        wait_for_text("OK", 1, 1);
        show_screen;
        type_line("10 PRINT \"PHASE THREE\"");
        type_line("LIST");
        wait_for_text("PRINT \"PHASE THREE\"", 2, 0);
        type_line("RUN");
        wait_for_text("PHASE THREE", 1, 1);
        type_line("RUN");
        wait_for_text("PHASE THREE", 2, 1);

        // Use the same registered bus used by the CPU for explicit boundary checks.
        @(negedge clk);
        probe_address = 0;
        probe_write = 0;
        probe_data = 0;
        force dut.address = probe_address;
        force dut.write_enable = probe_write;
        force dut.write_data = probe_data;
        put(16'h0001, 8'h19);
        put(16'h0201, 8'h21);
        put(16'h0401, 8'h41);
        put(RAM_LIMIT - 1'b1, 8'h59);
        put(RAM_LIMIT, 8'h33);
        read_is(16'h0001, 8'h19);
        read_is(16'h0201, 8'h21);
        read_is(16'h0401, 8'h41);
        read_is(RAM_LIMIT - 1'b1, 8'h59);
        read_is(RAM_LIMIT, 8'hff);
        put(16'hbfc2, 8'h96);
        put(16'hbfe2, 8'h69);
        read_is(16'hbfc2, 8'h96);
        read_is(16'hbfe2, 8'h69);
        read_is(16'hc000, dut.monitor[0]);
        read_is(16'he800, 8'hff);
        read_is(16'hf000, dut.monitor[16'h3000]);
        read_is(16'hfffd, dut.monitor[16'h3ffd]);
        $display("PASS %s: BASIC capacity, LIST, repeated RUN and RAM/ROM/VIA boundaries", PROFILE);
        $finish;
    end

    initial begin
        #350000000;
        $fatal(1, "BASIC test timed out");
    end
endmodule
