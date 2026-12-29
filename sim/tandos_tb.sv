`timescale 1ns/1ps
module tandos_tb;
    reg clk = 0, reset = 1, key_valid = 0;
    reg [6:0] key = 0;
    always #5 clk = !clk;
    wire key_ready, disk_start, disk_write, disk_available, disk_done, disk_success, buffer_write;
    wire [11:0] lba;
    wire [15:0] geometry, geometry1;
    wire [7:0] buffer_address, buffer_data, buffer_read;
    microtan #(.ROM_FILE("build/phase5/monitor.hex"), .RAM_LIMIT(16'hbc00),
               .CLOCKS_PER_CPU_CYCLE(1), .TANDOS(1)) dut (
        .clk(clk), .reset(reset), .pixel_clk(1'b0), .cell_address(9'b0), .cell_data(),
        .cpu_cycle(), .key_valid(key_valid), .key_ascii(key), .key_ready(key_ready),
        .cassette_level(1'b1), .disk_geometry(geometry), .disk_geometry1(geometry1), .disk_start(disk_start),
        .disk_write(disk_write), .disk_lba(lba), .disk_available(disk_available),
        .disk_done(disk_done), .disk_success(disk_success),
        .disk_buffer_address(buffer_address), .disk_buffer_data(buffer_data),
        .disk_buffer_write(buffer_write), .disk_buffer_read(buffer_read)
    );

    wire request;
    reg reply_valid = 0, reply_ok = 0;
    wire [7:0] command, argument;
    reg [15:0] reply;
    sector_spi #(.POLL_CYCLES(300)) transport (
        .clk(clk), .reset(reset), .start(disk_start), .write_sector(disk_write), .lba(lba),
        .available(disk_available), .done(disk_done), .success(disk_success),
        .geometry(geometry), .geometry1(geometry1), .buffer_address(buffer_address), .buffer_data(buffer_data),
        .buffer_write(buffer_write), .buffer_read(buffer_read), .request(request),
        .request_ready(!reply_valid), .reply_valid(reply_valid), .reply_ok(reply_ok),
        .command(command), .argument(argument), .reply(reply)
    );
    localparam IMAGE_BYTES = 204800;
    reg [7:0] image [0:IMAGE_BYTES-1];
    reg [7:0] scratch [0:IMAGE_BYTES-1];
    reg [7:0] pending [0:255];
    integer offset = 0, writes = 0, received = 0, reads = 0;
    reg mounted = 0, scratch_mounted = 0, writable = 0, scratch_selected = 0;
    wire [9:0] sector_number = {command[1:0], argument};
    always @(posedge clk) begin
        reply_valid <= request && !reply_valid;
        if (request && !reply_valid) begin
            reply_ok <= 1;
            reply <= 0;
            case (command)
                8'h38: reply <= mounted ? {1'b0, 7'd80, 8'd10} : 16'b0;
                8'h39: reply <= scratch_mounted ? {writable, 7'd80, 8'd10} : 16'b0;
                8'h30: reply <= scratch_selected ?
                    {scratch[offset + 2*argument], scratch[offset + 2*argument + 1]} :
                    {image[offset + 2*argument], image[offset + 2*argument + 1]};
                8'h35: begin
                    pending[received] <= argument;
                    received <= received + 1;
                end
                8'h36: begin
                    if (!scratch_selected || received != 256)
                        $fatal(1, "Commit must target a complete scratch sector");
                    for (integer i = 0; i < 256; i++)
                        scratch[offset + i] <= pending[i];
                    writes <= writes + 1;
                end
                default: begin
                    if ((command[7:4] == 2 || command[7:4] == 4) &&
                        sector_number < 800 && (command[2] ? scratch_mounted : mounted)) begin
                        if (command[7:4] == 4 && !(command[2] && writable))
                            $fatal(1, "Write attempted on read-only image");
                        scratch_selected <= command[2];
                        offset <= {sector_number, 8'b0};
                        reads <= reads + (command[7:4] == 2);
                        received <= 0;
                    end else begin
                        reply_ok <= 0;
                    end
                end
            endcase
        end
    end

    task say(input string line);
        for (integer i = 0; i <= line.len(); i++) begin
            @(negedge clk);
            wait (key_ready);
            key = i == line.len() ? 13 : line[i];
            key_valid = 1;
            @(negedge clk);
            key_valid = 0;
            wait (!dut.key_pending);
            #30000;
        end
    endtask

    function automatic bit screen_has(input string phrase);
        reg matched;
        for (integer i = 0; i <= 512 - phrase.len(); i++) begin
            matched = 1;
            for (integer j = 0; j < phrase.len(); j++)
                if ((dut.video_ram[i+j] & 8'h7f) !== phrase[j])
                    matched = 0;
            if (matched)
                return 1;
        end
        return 0;
    endfunction

    task screen;
        for (integer i = 0; i < 512; i++) begin
            $write("%c", dut.video_ram[i] == 8'h7f ? 8'h20 : dut.video_ram[i] & 8'h7f);
            if (i % 32 == 31) $write("\n");
        end
        $display("PC=%h, reads=%0d, writes=%0d", dut.processor.PC, reads, writes);
    endtask

    task expect_text(input string phrase);
        for (integer i = 0; i < 600 && !screen_has(phrase); i++)
            #50000;
        if (!screen_has(phrase)) begin
            screen;
            $fatal(1, "Expected %s", phrase);
        end
    endtask

    initial begin
        string image_path;
        integer fd, count;
        if (!$value$plusargs("IMAGE=%s", image_path))
            $fatal(1, "Supply +IMAGE=path to the 80-track/10-sector TANDOS master");
        fd = $fopen(image_path, "rb");
        if (!fd) $fatal(1, "Cannot open disk image");
        count = $fread(image, fd);
        $fclose(fd);
        if (count != IMAGE_BYTES) $fatal(1, "Unexpected disk image size");
        for (integer i = 0; i < IMAGE_BYTES; i++)
            scratch[i] = image[i];
        repeat (4) @(negedge clk);
        reset = 0;
        expect_text("0>");
        say("DIR");
        wait (dut.address == 16'hbf90 && !dut.bus_write && dut.dos_io_data[7]);
        @(negedge clk);
        mounted = 1;
        wait (geometry[14:8] != 0);
        expect_text("V1DRV0");
        expect_text("746 free");
        expect_text("0>");
        if (writes != 0 || reads < 4)
            $fatal(1, "Unexpected activity during read-only directory");
        $display("PASS missing-media status and master directory after insert");

        say("DLOAD DZAP");
        expect_text("0123456789ABCDEF");
        if (dut.ram[16'hb960] !== 8'h20 || dut.ram[16'hb961] !== 8'h2b)
            $fatal(1, "DZAP payload missing at its load address");
        $display("PASS DLOAD DZAP loads and starts the sector editor");

        @(negedge clk);
        mounted = 0;
        reset = 1;
        repeat (4) @(negedge clk);
        reset = 0;
        expect_text("0>");
        @(negedge clk);
        mounted = 1;
        scratch_mounted = 1;
        writable = 1;
        wait (geometry1[15]);
        say("DRV1");
        expect_text("1>");
        @(negedge clk);
        for (integer i = 0; i < 8; i++)
            dut.ram[16'h800 + i] = 8'h91 + i;
        say("DSAVE P5TEST.BIN");
        expect_text("START:");
        say("0800");
        expect_text("END:");
        say("0807");
        for (integer i = 0; i < 600 && writes < 3; i++)
            #50000;
        if (writes != 3)
            $fatal(1, "DSAVE did not commit the file, directory, and allocation metadata");
        #200000;
        expect_text("1>");
        @(negedge clk);
        scratch_mounted = 0;
        wait (geometry1 == 0);
        if (geometry[14:8] == 0)
            $fatal(1, "Ejecting scratch affected drive 0");
        @(negedge clk);
        for (integer i = 0; i < 8; i++)
            dut.ram[16'h800 + i] = 0;
        scratch_mounted = 1;
        writable = 0;
        wait (geometry1[14:8] != 0);
        say("DLOAD P5TEST.BIN");
        for (integer i = 0; i < 600 && dut.ram[16'h807] !== 8'h98; i++)
            #50000;
        for (integer i = 0; i < 8; i++)
            if (dut.ram[16'h800 + i] !== 8'h91 + i)
                $fatal(1, "Saved byte %0d did not survive a remount", i);
        // Let DLOAD finish its disk work and return to TANBUG's keyboard wait.
        wait (dut.processor.PC == 16'hfe05);
        $display("PASS TANDOS drive 1 save, eject and reload with drive 0 mounted read-only");

        $finish;
    end

    initial begin
        #120000000;
        screen;
        $fatal(1, "TANDOS test timed out");
    end
endmodule
