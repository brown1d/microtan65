module microtan #(
    parameter ROM_FILE = "build/monitor.hex"
) (
    input wire clk,
    input wire reset,
    input wire pixel_clk,
    input wire [8:0] cell_address,
    output reg [7:0] cell_data,
    output wire cpu_cycle
);
    reg [5:0] divider;
    assign cpu_cycle = divider == 6'd35;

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
    reg [1:0] read_source;
    localparam RAM = 2'd0, VIDEO = 2'd1, IO = 2'd2, ROM = 2'd3;
    wire [1:0] source = !address[15] ? (address[9] ? VIDEO : RAM) :
                        address[14] ? ROM : IO;
    wire [7:0] read_data = read_source == ROM ? rom_data :
                           read_source == VIDEO ? video_data :
                           read_source == RAM ? ram_data : io_data;

    cpu processor (
        .clk(clk), .reset(reset), .RDY(cpu_cycle), .AB(address),
        .DI(read_data), .DO(write_data), .WE(write_enable),
        .IRQ(1'b0), .NMI(1'b0)
    );

    reg [7:0] ram [0:511];
    reg [7:0] video_ram [0:511];
    reg [7:0] monitor [0:1023];
    integer index;
    initial begin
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
                if (write_enable && reset_vector_read)
                    ram[address[8:0]] <= write_data;
                ram_data <= ram[address[8:0]];
            end
            if (source == VIDEO) begin
                if (write_enable && reset_vector_read)
                    video_ram[address[8:0]] <= write_data;
                video_data <= video_ram[address[8:0]];
            end
            if (source == ROM)
                rom_data <= monitor[address[9:0]];
            if (source == IO)
                // An idle ASCII keyboard reports no pending strobe.
                io_data <= address[1:0] == 2'd3 ? 8'h00 : 8'hff;
        end
    end

    always @(posedge pixel_clk)
        cell_data <= video_ram[cell_address];
endmodule
