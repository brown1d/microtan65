module microtan #(
    parameter ROM_FILE = "build/monitor.hex",
    // Zero selects the original standalone links. Expanded memory ends at
    // $1FFF (TANEX) or $BBFF (TANEX plus TANRAM).
    parameter [15:0] RAM_LIMIT = 16'h0000,
    parameter integer CLOCKS_PER_CPU_CYCLE = 36,
    parameter TANDOS = 0,
    parameter TANDOS_ROM_FILE = "build/phase5/tandos.hex"
) (
    input wire clk,
    input wire reset,
    input wire pixel_clk,
    input wire [8:0] cell_address,
    output reg [7:0] cell_data,
    output wire cpu_cycle,
    input wire key_valid,
    input wire [6:0] key_ascii,
    output wire key_ready,
    input wire cassette_level,
    input wire [15:0] disk_geometry, disk_geometry1,
    input wire disk_available, disk_done, disk_success,
    output wire disk_start, disk_write,
    output wire [11:0] disk_lba,
    input wire [7:0] disk_buffer_address, disk_buffer_data,
    input wire disk_buffer_write,
    output wire [7:0] disk_buffer_read
);
    localparam DIVIDER_BITS = CLOCKS_PER_CPU_CYCLE > 1 ? $clog2(CLOCKS_PER_CPU_CYCLE) : 1;
    reg [DIVIDER_BITS-1:0] divider;
    assign cpu_cycle = divider == CLOCKS_PER_CPU_CYCLE - 1;

    always @(posedge clk) begin
        if (reset || cpu_cycle)
            divider <= 0;
        else
            divider <= divider + 1'b1;
    end

    wire [15:0] address;
    wire [7:0] write_data;
    wire write_enable;
    reg reset_vector_read;
    reg [7:0] ram_data, video_data, rom_data, io_data;
    reg [2:0] read_source;
    localparam EXPANDED = RAM_LIMIT != 0;
    localparam RAM_SIZE = EXPANDED ? RAM_LIMIT : 512;
    localparam ROM_SIZE = EXPANDED ? 16384 : 1024;
    localparam RAM = 3'd0, VIDEO = 3'd1, IO = 3'd2, ROM = 3'd3, UNMAPPED = 3'd4, DISK_ROM = 3'd5;
    wire ram_selected = EXPANDED ? address < RAM_LIMIT : !address[15];
    wire video_selected = address[9] && (!EXPANDED || address < 16'h0400);
    wire rom_selected = address[15:14] == 2'b11;
    wire io_selected = EXPANDED ? address[15:10] == 6'h2f : address[15:14] == 2'b10;
    wire dos_rom_selected = TANDOS && address >= 16'ha800 && address < 16'hb800;
    wire dos_selected = TANDOS && address >= 16'hbf90 && address <= 16'hbf94;
    wire [7:0] dos_io_data, dos_rom_data;
    wire dos_irq, dos_so;
    wire [2:0] source = rom_selected ? ROM : dos_rom_selected ? DISK_ROM : io_selected ? IO :
                        ram_selected ? (video_selected ? VIDEO : RAM) : UNMAPPED;
    wire bus_write = write_enable && reset_vector_read;
    wire keyboard_selected = source == IO && (!EXPANDED || address[9:4] == 6'h3f);
    wire io_write = cpu_cycle && !reset && bus_write && keyboard_selected;
    wire via1_selected = EXPANDED && address[15:4] == 12'hbfc;
    wire via2_selected = EXPANDED && address[15:4] == 12'hbfe;
    wire [7:0] via1_data, via2_data;
    wire via1_irq, via2_irq;
    reg [6:0] key_latch;
    reg key_pending;
    wire key_ack = io_write && address[1:0] == 2'd0;
    assign key_ready = !key_pending || key_ack;
    reg [3:0] nmi_delay;
    // The expiry edge is sampled with the eighth enabled CPU cycle. The
    // processor then sees the pending NMI at its following instruction boundary.
    wire nmi = cpu_cycle && nmi_delay == 1;

    always @(posedge clk) begin
        if (reset) begin
            key_pending <= 0;
            key_latch <= 0;
            nmi_delay <= 0;
        end else begin
            if (key_valid && key_ready) begin
                key_latch <= key_ascii;
                key_pending <= 1;
            end else if (key_ack) begin
                key_pending <= 0;
            end

            if (io_write && address[1:0] == 2'd1)
                nmi_delay <= 8;
            else if (cpu_cycle && nmi_delay != 0)
                nmi_delay <= nmi_delay - 1'b1;
        end
    end
    wire [7:0] read_data = read_source == DISK_ROM ? dos_rom_data :
                           read_source == ROM ? rom_data :
                           read_source == VIDEO ? video_data :
                           read_source == RAM ? ram_data :
                           read_source == IO ? io_data : 8'hff;

    cpu processor (
        .clk(clk), .reset(reset), .RDY(cpu_cycle), .AB(address),
        .DI(read_data), .DO(write_data), .WE(write_enable),
        .IRQ(key_pending || via1_irq || via2_irq || dos_irq), .NMI(nmi), .SO(dos_so)
    );

    generate
        if (EXPANDED) begin : tanex
            tanex_via via1 (
                .clk(clk), .reset(reset), .cycle(cpu_cycle), .select(via1_selected),
                .cb2_in(cassette_level),
                .write(bus_write), .rs(address[3:0]), .data_in(write_data),
                .data_out(via1_data), .irq(via1_irq)
            );
            tanex_via via2 (
                .clk(clk), .reset(reset), .cycle(cpu_cycle), .select(via2_selected),
                .cb2_in(1'b1),
                .write(bus_write), .rs(address[3:0]), .data_in(write_data),
                .data_out(via2_data), .irq(via2_irq)
            );
        end else begin : no_tanex
            assign via1_data = 8'hff;
            assign via2_data = 8'hff;
            assign via1_irq = 1'b0;
            assign via2_irq = 1'b0;
        end
    endgenerate

    generate
        if (TANDOS) begin : disk
            reg [7:0] firmware [0:4095];
            reg [7:0] rom_reply;
            // Physical 2732 order: the CPU's A11 selects the low ROM half at $B000.
            initial $readmemh(TANDOS_ROM_FILE, firmware);
            always @(posedge clk)
                if (cpu_cycle && dos_rom_selected)
                    rom_reply <= firmware[address[11:0]];
            assign dos_rom_data = rom_reply;
            tandos_fdc controller (
                .clk(clk), .reset(reset), .cycle(cpu_cycle), .select(dos_selected),
                .write(bus_write), .rs(address[2:0]), .data_in(write_data),
                .data_out(dos_io_data), .irq(dos_irq), .so(dos_so),
                .geometry(disk_geometry), .geometry1(disk_geometry1), .media_available(disk_available),
                .media_done(disk_done), .media_success(disk_success),
                .media_start(disk_start), .media_write(disk_write), .media_lba(disk_lba),
                .buffer_address(disk_buffer_address), .buffer_data(disk_buffer_data),
                .buffer_write(disk_buffer_write), .buffer_read(disk_buffer_read)
            );
        end else begin : no_disk
            assign dos_rom_data = 8'hff;
            assign dos_io_data = 8'hff;
            assign dos_irq = 1'b0;
            assign dos_so = 1'b0;
            assign disk_start = 1'b0;
            assign disk_write = 1'b0;
            assign disk_lba = 12'b0;
            assign disk_buffer_read = 8'b0;
        end
    endgenerate

    reg [7:0] ram [0:RAM_SIZE-1];
    reg [7:0] video_ram [0:511];
    reg [7:0] monitor [0:ROM_SIZE-1];
    wire [$clog2(RAM_SIZE)-1:0] ram_address = address[$clog2(RAM_SIZE)-1:0];
    wire [$clog2(ROM_SIZE)-1:0] rom_address = address[$clog2(ROM_SIZE)-1:0];
    integer index;
    initial begin
        for (index = 0; index < 512; index = index + 1)
            ram[index] = 0;
        for (index = 0; index < 512; index = index + 1)
            video_ram[index] = 8'h20;
        $readmemh(ROM_FILE, monitor);
    end

    // Arlet samples a synchronous memory reply on the following CPU cycle.
    // Keep the memory outputs stable throughout the RDY pause.
    always @(posedge clk) begin
        if (reset)
            reset_vector_read <= 0;
        else if (cpu_cycle && !write_enable && address == 16'hfffd)
            reset_vector_read <= 1;

        if (cpu_cycle && !reset) begin
            read_source <= source;
            if (source == RAM) begin
                // The core reaches the reset vector through its BRK sequence.
                // Suppress those stack writes to match NMOS reset bus behavior.
                if (bus_write)
                    ram[ram_address] <= write_data;
                ram_data <= ram[ram_address];
            end
            if (source == VIDEO) begin
                if (bus_write)
                    video_ram[address[8:0]] <= write_data;
                video_data <= video_ram[address[8:0]];
            end
            if (source == ROM)
                rom_data <= monitor[rom_address];
            if (source == IO)
                io_data <= dos_selected ? dos_io_data : via1_selected ? via1_data : via2_selected ? via2_data :
                           keyboard_selected && address[1:0] == 2'd3 ?
                           {key_pending, key_latch} : 8'hff;
        end
    end

    always @(posedge pixel_clk)
        cell_data <= video_ram[cell_address];
endmodule
