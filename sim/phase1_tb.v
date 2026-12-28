`timescale 1ps/1ps
module phase1_tb;
    reg clk = 0, pixel_clk = 0;
    reg reset = 1, pixel_reset = 1;
    always #18519 clk = !clk;
    always #19841 pixel_clk = !pixel_clk;
    wire [8:0] cell_address;
    wire [7:0] cell_data;
    wire cpu_cycle, active, hsync, vsync;
    wire [23:0] rgb;
    microtan dut (
        .clk(clk), .reset(reset), .pixel_clk(pixel_clk), .cell_address(cell_address),
        .cell_data(cell_data), .cpu_cycle(cpu_cycle),
        .key_valid(1'b0), .key_ascii(7'd0), .key_ready(), .cassette_level(1'b1)
    );
    text_video video (pixel_clk, pixel_reset, cell_address, cell_data,
                      active, hsync, vsync, rgb, 1'b0);

    localparam [143:0] BANNER = "MICROTAN 65 RAM OK";
    integer ticks = 0, prior_tick = 0;
    reg vector_low = 0, vector_high = 0;
    always @(posedge clk) begin
        if (reset) begin
            ticks = 0;
            prior_tick = 0;
            vector_low = 0;
            vector_high = 0;
        end else begin
            ticks = ticks + 1;
            if (cpu_cycle) begin
                if (ticks - prior_tick != 36)
                    $fatal(1, "CPU enable isn't one pulse per 36 clocks");
                prior_tick = ticks;
                if (!dut.write_enable && dut.address === 16'hfffc)
                    vector_low = 1;
                if (!dut.write_enable && dut.address === 16'hfffd)
                    vector_high = 1;
            end
        end
    end

    task pixel_at;
        input [9:0] x, y;
        input [23:0] expected;
        begin
            wait (video.x == x && video.y == y);
            repeat (2) @(posedge pixel_clk);
            #1;
            if (rgb !== expected || active !== 1'b1)
                $fatal(1, "Pixel at %d,%d got %h expected %h", x, y, rgb, expected);
        end
    endtask

    integer index;
    task check_boot;
        begin
            wait (dut.video_ram[9'h0d0] === "0");
            if (!(vector_low && vector_high))
                $fatal(1, "CPU did not fetch both reset vector bytes");
            for (index = 0; index < 18; index = index + 1)
                if (dut.video_ram[9'h0a4 + index] !== BANNER[8 * (17 - index) +: 8])
                    $fatal(1, "Diagnostic banner mismatch at %d", index);
        end
    endtask

    initial begin
        repeat (8) @(negedge clk);
        reset = 0;
        @(negedge pixel_clk);
        pixel_reset = 0;
        check_boot;

        // The CPU has drawn the tall letter M in cell (4,5).
        pixel_at(128, 192, 24'h000000);
        pixel_at(131, 192, 24'hffffff);
        wait (video.x == 656 && video.y == 192);
        repeat (2) @(posedge pixel_clk);
        #1;
        if (hsync !== 1'b0 || active !== 1'b0)
            $fatal(1, "Horizontal blanking or sync is misaligned");
        wait (video.x == 0 && video.y == 490);
        repeat (2) @(posedge pixel_clk);
        #1;
        if (vsync !== 1'b0 || active !== 1'b0)
            $fatal(1, "Vertical blanking or sync is misaligned");

        wait (dut.video_ram[9'h0d0] === "1");
        @(negedge clk);
        reset = 1;
        repeat (8) @(negedge clk);
        reset = 0;
        check_boot;
        $display("PASS phase1: reset vectors, CPU cadence, mirrored RAM/ROM, stack, live raster and reset");
        $finish;
    end

    initial begin
        #550_000_000_000;
        $fatal(1, "Phase 1 diagnostic did not complete");
    end
endmodule
