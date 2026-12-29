// WD1793-style sector controller and TANDOS board registers. The media
// interface supplies a complete 256-byte sector before the first read DRQ.
module tandos_fdc #(
    parameter BYTE_CYCLES = 48,
    parameter LOST_CYCLES = 144,
    parameter INDEX_CYCLES = 150000
) (
    input wire clk, reset, cycle, select, write,
    input wire [2:0] rs,
    input wire [7:0] data_in,
    output reg [7:0] data_out,
    output wire irq, so,
    input wire [15:0] geometry, geometry1,
    input wire media_available, media_done, media_success,
    output wire media_start, media_write,
    output reg [11:0] media_lba,
    input wire [7:0] buffer_address, buffer_data,
    input wire buffer_write,
    output wire [7:0] buffer_read
);
    localparam IDLE=3'd0, SEEKING=3'd1, FETCH=3'd2, STREAM=3'd3,
               STORE=3'd4, FINISH=3'd5, WAIT_MEDIA=3'd6;
    reg [2:0] state;
    reg [7:0] control, track, head, sector, data;
    reg [7:0] position, last_byte, delay_count, drq_age;
    reg [17:0] index_count;
    reg intrq, drq, so_pending, type1, head_loaded, step_out;
    reg receiving, address_read, multiple;
    reg [7:0] errors;
    reg [2:0] force_mask;
    reg was_ready;
    // TANDOS numbers the two sides of the first physical drive as 0: and 1:.
    wire selected_drive = control[3:2] == 0;
    wire side = control[4];
    wire [15:0] selected_geometry = side ? geometry1 : geometry;
    wire [6:0] tracks = selected_geometry[14:8];
    wire [3:0] sectors = selected_geometry[3:0];
    wire mounted = selected_drive && tracks != 0;
    wire protected_disk = mounted && !selected_geometry[15];
    wire index = mounted && index_count < INDEX_CYCLES / 50;
    wire index_entry = mounted && index_count == INDEX_CYCLES - 1;
    wire [9:0] track_base = {2'b0, track} * sectors;
    wire [9:0] block_number = track_base + {2'b0, sector} - 10'd1;
    wire data_access = select && rs == 3 && write == receiving;
    wire transfer = state == STREAM && drq && data_access;
    wire restart = select && write && rs == 0;
    reg [7:0] sector_ram [0:255];
    reg [7:0] stream_data;
    assign buffer_read = stream_data;
    assign media_start = (state == FETCH || state == STORE) && media_available;
    assign media_write = state == STORE;
    assign irq = intrq && control[0];
    assign so = so_pending && control[7];

    // The CPU and media service use the buffer in different phases.
    always @(posedge clk) begin
        if (buffer_write)
            sector_ram[buffer_address] <= buffer_data;
        else if (cycle && transfer && receiving)
            sector_ram[position] <= data_in;
        stream_data <= sector_ram[state == STREAM ? position : buffer_address];
    end

    reg [15:0] address_crc;
    function [15:0] crc_byte(input [15:0] previous, input [7:0] value);
        integer bit_number;
        reg [15:0] shift;
        begin
            shift = previous ^ {value, 8'b0};
            for (bit_number = 0; bit_number < 8; bit_number = bit_number + 1)
                shift = (shift << 1) ^ (shift[15] ? 16'h1021 : 16'b0);
            crc_byte = shift;
        end
    endfunction

    always @* begin
        case (rs)
            0: data_out = errors |
                 {!mounted, (type1 && protected_disk), (type1 && head_loaded), 2'b0,
                  (type1 && head == 0), (type1 ? index : drq), (state != IDLE)};
            1: data_out = track;
            2: data_out = sector;
            3: begin
                data_out = data;
                if (state == STREAM && !receiving) begin
                    data_out = stream_data;
                    if (address_read) case (position[2:0])
                        0: data_out = head;
                        1: data_out = {7'b0, side};
                        2: data_out = 1;
                        3: data_out = 1;
                        4: data_out = address_crc[15:8];
                        5: data_out = address_crc[7:0];
                        default: data_out = 0;
                    endcase
                end
            end
            4: data_out = {drq, head_loaded, 1'b0, control[4:2], 1'b0, intrq};
            default: data_out = 8'hff;
        endcase
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            control <= 0;
            track <= 0;
            head <= 0;
            sector <= 1;
            data <= 0;
            position <= 0;
            last_byte <= 0;
            delay_count <= 0;
            drq_age <= 0;
            index_count <= 0;
            media_lba <= 0;
            intrq <= 0;
            drq <= 0;
            so_pending <= 0;
            type1 <= 1;
            head_loaded <= 0;
            step_out <= 0;
            receiving <= 0;
            address_read <= 0;
            multiple <= 0;
            errors <= 0;
            force_mask <= 0;
            was_ready <= 0;
            address_crc <= 0;
        end else begin
            if (media_start)
                state <= WAIT_MEDIA;
            if (state == WAIT_MEDIA && media_done) begin
                if (!media_success)
                    errors <= mounted ? 8'h10 : 8'h90;
                if (!media_success || receiving) begin
                    state <= FINISH;
                    delay_count <= BYTE_CYCLES;
                end else begin
                    state <= STREAM;
                    position <= 0;
                    delay_count <= BYTE_CYCLES;
                end
            end
            if (cycle) begin
                so_pending <= 0;
                was_ready <= mounted;
                index_count <= index_count == INDEX_CYCLES - 1 ? 0 : index_count + 1'b1;
                if (select && !write && rs == 0)
                    intrq <= 0;
                if ((force_mask[2] && index_entry) ||
                    (force_mask[1] && was_ready && !mounted) ||
                    (force_mask[0] && !was_ready && mounted))
                    intrq <= 1;
                if (delay_count != 0)
                    delay_count <= delay_count - 1'b1;
                if ((state == SEEKING || state == FINISH) && delay_count == 0) begin
                    state <= IDLE;
                    intrq <= 1;
                end
                // The board asserts HLT after the ROM's head-settle delay.
                if (state == STREAM && control[6] && !drq && delay_count == 0) begin
                    drq <= 1;
                    so_pending <= 1;
                    drq_age <= 0;
                end else if (state == STREAM && drq) begin
                    drq_age <= drq_age + 1'b1;
                    if (transfer) begin
                        drq <= 0;
                        delay_count <= BYTE_CYCLES;
                        position <= position + 1'b1;
                        if (position == last_byte) begin
                            if (receiving) begin
                                state <= STORE;
                            end else if (multiple && sector < {4'b0, sectors}) begin
                                sector <= sector + 1'b1;
                                media_lba <= media_lba + 1'b1;
                                state <= FETCH;
                            end else begin
                                state <= FINISH;
                                if (multiple)
                                    errors <= 8'h10;
                            end
                        end
                    end else if (drq_age == LOST_CYCLES - 1) begin
                        errors <= 8'h04;
                        drq <= 0;
                        state <= FINISH;
                        delay_count <= 0;
                    end
                end
                if (select && write) case (rs)
                    1: track <= data_in;
                    2: sector <= data_in;
                    3: data <= data_in;
                    4: control <= data_in;
                    default: begin end
                endcase
                if (restart && (state == IDLE || data_in[7:4] == 4'hd)) begin
                    intrq <= 0;
                    drq <= 0;
                    so_pending <= 0;
                    errors <= 0;
                    force_mask <= 0;
                    delay_count <= BYTE_CYCLES;
                    type1 <= !data_in[7];
                    if (data_in[7:4] == 4'hd) begin
                        type1 <= state == IDLE ? 1'b1 : type1;
                        state <= IDLE;
                        intrq <= data_in[3];
                        force_mask <= data_in[2:0];
                    end else if (!data_in[7]) begin
                        state <= SEEKING;
                        head_loaded <= data_in[3];
                        case (data_in[6:4])
                            0: begin
                                head <= 0;
                                track <= 0;
                                step_out <= 1;
                            end
                            1: begin
                                head <= data;
                                track <= data;
                                step_out <= data < head;
                                if (data_in[2] && (!mounted || data >= {1'b0, tracks}))
                                    errors <= 8'h10;
                            end
                            default: begin
                                if (data_in[6])
                                    step_out <= data_in[5];
                                if (data_in[6] ? data_in[5] : step_out) begin
                                    if (head != 0)
                                        head <= head - 1'b1;
                                    if (data_in[4] && track != 0)
                                        track <= track - 1'b1;
                                end else begin
                                    if (head != 8'hff)
                                        head <= head + 1'b1;
                                    if (data_in[4] && track != 8'hff)
                                        track <= track + 1'b1;
                                end
                            end
                        endcase
                    end else begin
                        head_loaded <= 1;
                        receiving <= data_in[7:5] == 3'b101;
                        address_read <= data_in[7:4] == 4'hc;
                        multiple <= data_in[7:5] == 3'b100 && data_in[4];
                        position <= 0;
                        last_byte <= 8'hff;
                        state <= FINISH;
                        if (!mounted)
                            errors <= 8'h90;
                        else if (data_in[7:5] == 3'b101 && protected_disk)
                            errors <= 8'h40;
                        else if (head >= {1'b0, tracks})
                            errors <= 8'h10;
                        else if (data_in[7:4] == 4'hc) begin
                            state <= STREAM;
                            sector <= head;
                            last_byte <= 5;
                            address_crc <= crc_byte(crc_byte(crc_byte(crc_byte(16'hef21, head), {7'b0, side}), 1), 1);
                        end else if (data_in[7:6] != 2'b10 ||
                                     track != head || sector == 0 || sector > {4'b0, sectors})
                            errors <= 8'h10;
                        else begin
                            media_lba <= {1'b0, side, block_number};
                            state <= data_in[5] ? STREAM : FETCH;
                        end
                    end
                end
            end
        end
    end
endmodule
