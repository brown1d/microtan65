`timescale 1ns/1ps
module hid_ascii_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg reset = 1, connected = 0, report = 0, ready = 0;
    reg [7:0] modifiers = 0;
    reg [47:0] usages = 0;
    wire valid;
    wire [6:0] ascii;
    integer count = 0;

    hid_ascii dut (clk, reset, connected, report, modifiers, usages, ready, valid, ascii);
    always @(posedge clk)
        if (valid && ready)
            count <= count + 1;

    task send_report(input [47:0] keys, input [7:0] mods);
        begin
            @(negedge clk);
            usages = keys;
            modifiers = mods;
            report = 1;
            @(negedge clk);
            report = 0;
        end
    endtask

    task accept(input [6:0] expected);
        begin
            wait (valid);
            @(negedge clk);
            if (ascii !== expected)
                $fatal(1, "Expected ASCII %h, got %h", expected, ascii);
            ready = 1;
            @(negedge clk);
            ready = 0;
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        connected = 1;
        send_report(48'h000000001e04, 8'h02);
        repeat (3) @(negedge clk);
        if (!valid || ascii != "A")
            $fatal(1, "First key did not survive backpressure");
        accept("A");
        accept("!");
        repeat (8) @(negedge clk);

        // Reordered slots and rollover reports must leave the held state intact.
        send_report(48'h00000000041e, 8'h02);
        repeat (8) @(negedge clk);
        send_report(48'h010101010101, 8'h00);
        repeat (8) @(negedge clk);
        if (valid || count != 2)
            $fatal(1, "Held keys repeated");
        send_report(48'h00000000000d, 8'h01);
        accept(7'h0a);
        repeat (8) @(negedge clk);

        connected = 0;
        repeat (3) @(negedge clk);
        connected = 1;
        send_report(48'h00000000000d, 8'h01);
        accept(7'h0a);
        $display("PASS HID: chords, backpressure, held keys, Ctrl+J and reconnect");
        $finish;
    end

    initial begin
        #2000;
        $fatal(1, "HID regression timed out");
    end
endmodule
