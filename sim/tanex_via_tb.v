`timescale 1ns/1ps
module tanex_via_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg reset = 1, cycle = 0, select = 0, write = 0, cb2 = 1;
    reg [3:0] rs = 0;
    reg [7:0] data_in = 0;
    wire [7:0] data_out;
    wire irq;
    tanex_via dut (clk, reset, cycle, select, write, cb2, rs, data_in, data_out, irq);

    task put(input [3:0] addr, input [7:0] value);
        @(negedge clk);
        cycle = 1;
        select = 1;
        write = 1;
        rs = addr;
        data_in = value;
        @(negedge clk);
        cycle = 0;
        select = 0;
        write = 0;
    endtask

    task read_is(input [3:0] addr, input [7:0] expected);
        @(negedge clk);
        rs = addr;
        #1;
        if (data_out !== expected)
            $fatal(1, "VIA register %h returned %h, expected %h", addr, data_out, expected);
        select = 1;
        cycle = 1;
        @(negedge clk);
        cycle = 0;
        select = 0;
    endtask

    task tick(input integer count);
        @(negedge clk);
        cycle = 1;
        repeat (count) @(negedge clk);
        cycle = 0;
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        put(3, 8'hf0);
        put(15, 8'h50);
        read_is(1, 8'h5f);
        put(2, 8'h0f);
        put(0, 8'h05);
        read_is(0, 8'hf5);

        put(14, 8'hc0);
        put(4, 2);
        put(5, 0);
        tick(2);
        if (irq) $fatal(1, "Timer 1 fired before underflow");
        tick(1);
        read_is(13, 8'hc0);
        read_is(4, 8'hfe);
        if (irq) $fatal(1, "Timer 1 IRQ survived its counter read");

        put(14, 8'ha0);
        put(8, 1);
        put(9, 0);
        tick(2);
        read_is(13, 8'ha0);
        put(13, 8'h20);
        if (irq) $fatal(1, "Timer 2 IRQ survived the IFR clear");

        put(11, 8'h40);
        put(4, 0);
        put(5, 0);
        tick(1);
        if (!irq) $fatal(1, "Free-running timer did not fire");
        put(13, 8'h40);
        if (irq) $fatal(1, "Free-running timer flag did not clear");
        tick(1);
        if (!irq) $fatal(1, "Free-running timer did not fire again");

        put(14, 8'h7f);
        put(14, 8'h88);
        put(12, 0);
        cb2 = 0;
        tick(1);
        read_is(13, 8'hc8); // The unmasked T1 flag remains set.
        put(0, 8'h00);
        if (irq) $fatal(1, "CB2 flag survived port B access");
        put(12, 8'h60); // Rising, independent.
        cb2 = 1;
        tick(1);
        read_is(0, 8'hf0);
        if (!irq) $fatal(1, "Independent CB2 flag was cleared by port B");
        put(13, 8'h08);
        if (irq) $fatal(1, "CB2 flag survived IFR clear");
        $display("PASS TANEX VIA: ports, timers, IRQ masks and acknowledge");
        $finish;
    end
endmodule
