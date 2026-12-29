// Two clients share a link, with ownership held through request and response.
module dock_media (
    input wire clk, reset, ready, miso,
    output wire cs_n, sck, mosi, uart_tx, tape_level,
    input wire disk_start, disk_write,
    input wire [11:0] disk_lba,
    output wire disk_available, disk_done, disk_success,
    output wire [15:0] disk_geometry, disk_geometry1,
    output wire [7:0] buffer_address, buffer_data,
    output wire buffer_write,
    input wire [7:0] buffer_read
);
    wire disk_request, tape_request, rpc_ready, reply_valid, reply_ok;
    wire [7:0] disk_command, disk_argument, tape_command, tape_argument;
    wire [15:0] reply;
    reg disk_owner, prefer_disk;
    wire grant_disk = disk_request && (!tape_request || prefer_disk);

    always @(posedge clk) begin
        if (reset) begin
            disk_owner <= 0;
            prefer_disk <= 1;
        end else if (rpc_ready && (disk_request || tape_request)) begin
            disk_owner <= grant_disk;
            prefer_disk <= !grant_disk;
        end
    end

    media_rpc rpc (
        .clk(clk), .reset(reset), .request(disk_request || tape_request),
        .request_ready(rpc_ready), .reply_valid(reply_valid), .reply_ok(reply_ok),
        .reply_data(reply), .command(grant_disk ? disk_command : tape_command),
        .argument(grant_disk ? disk_argument : tape_argument),
        .ready(ready), .miso(miso), .cs_n(cs_n), .sck(sck), .mosi(mosi)
    );
    cassette_player player (
        .clk(clk), .reset(reset), .request(tape_request),
        .request_ready(rpc_ready && !grant_disk), .reply_valid(reply_valid && !disk_owner),
        .reply_ok(reply_ok), .reply(reply), .command(tape_command), .argument(tape_argument),
        .uart_tx(uart_tx), .tape_level(tape_level)
    );
    sector_spi sectors (
        .clk(clk), .reset(reset), .start(disk_start), .write_sector(disk_write),
        .lba(disk_lba), .available(disk_available), .done(disk_done),
        .success(disk_success), .geometry(disk_geometry), .geometry1(disk_geometry1), .buffer_address(buffer_address),
        .buffer_data(buffer_data), .buffer_write(buffer_write), .buffer_read(buffer_read),
        .request(disk_request), .request_ready(rpc_ready && grant_disk),
        .reply_valid(reply_valid && disk_owner), .reply_ok(reply_ok),
        .command(disk_command), .argument(disk_argument), .reply(reply)
    );
endmodule
