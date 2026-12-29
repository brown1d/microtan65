// Translate whole-sector transactions into the Teensy media protocol.
// Each request owns the Teensy's staging buffer through completion.
module sector_spi #(parameter POLL_CYCLES = 2_700_000) (
    input wire clk, reset,
    input wire start, write_sector,
    input wire [11:0] lba,
    output wire available,
    output reg done, success,
    output reg [15:0] geometry, geometry1,
    output reg [7:0] buffer_address,
    output reg [7:0] buffer_data,
    output wire buffer_write,
    input wire [7:0] buffer_read,
    output wire request,
    input wire request_ready, reply_valid, reply_ok,
    output reg [7:0] command, argument,
    input wire [15:0] reply
);
    localparam IDLE = 3'd0, INFO = 3'd1, OPEN_READ = 3'd2, READ_WORD = 3'd3,
               STORE_WORD = 3'd4, OPEN_WRITE = 3'd5, WRITE_BYTE = 3'd6, COMMIT = 3'd7;
    reg [2:0] state;
    reg [11:0] block_number;
    reg [6:0] word_index;
    reg [15:0] word_data;
    reg waiting, store_low, buffer_settle, info_drive;
    reg [21:0] poll_timer;
    assign available = state == IDLE;
    assign request = !buffer_settle && !waiting && state != IDLE && state != STORE_WORD;
    assign buffer_write = state == STORE_WORD;

    always @* begin
        command = 0;
        argument = 0;
        buffer_data = store_low ? word_data[7:0] : word_data[15:8];
        case (state)
            INFO: command = info_drive ? 8'h39 : 8'h38;
            OPEN_READ: begin
                command = {4'h2, block_number[11:8]};
                argument = block_number[7:0];
            end
            READ_WORD: begin
                command = 8'h30;
                argument = {1'b0, word_index};
            end
            OPEN_WRITE: begin
                command = {4'h4, block_number[11:8]};
                argument = block_number[7:0];
            end
            WRITE_BYTE: begin
                command = 8'h35;
                argument = buffer_read;
            end
            COMMIT: command = 8'h36;
            default: begin end
        endcase
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            block_number <= 0;
            word_index <= 0;
            word_data <= 0;
            waiting <= 0;
            store_low <= 0;
            buffer_settle <= 0;
            poll_timer <= 0;
            geometry <= 0;
            geometry1 <= 0;
            info_drive <= 0;
            buffer_address <= 0;
            done <= 0;
            success <= 0;
        end else begin
            done <= 0;
            buffer_settle <= 0;
            if (state == IDLE) begin
                if (start) begin
                    block_number <= lba;
                    word_index <= 0;
                    buffer_address <= 0;
                    state <= write_sector ? OPEN_WRITE : OPEN_READ;
                end else if (poll_timer == 0) begin
                    state <= INFO;
                    poll_timer <= POLL_CYCLES;
                end else
                    poll_timer <= poll_timer - 1'b1;
            end
            if (request && request_ready)
                waiting <= 1;
            if (reply_valid && waiting) begin
                waiting <= 0;
                if (state == INFO) begin
                    if (info_drive) begin
                        geometry1 <= reply_ok ? reply : 16'b0;
                        state <= IDLE;
                    end else begin
                        geometry <= reply_ok ? reply : 16'b0;
                    end
                    info_drive <= !info_drive;
                end else if (!reply_ok) begin
                    done <= 1;
                    success <= 0;
                    state <= IDLE;
                end else case (state)
                    OPEN_READ: state <= READ_WORD;
                    READ_WORD: begin
                        word_data <= reply;
                        store_low <= 0;
                        state <= STORE_WORD;
                    end
                    OPEN_WRITE: state <= WRITE_BYTE;
                    WRITE_BYTE: begin
                        buffer_settle <= 1;
                        buffer_address <= buffer_address + 1'b1;
                        if (buffer_address == 8'hff)
                            state <= COMMIT;
                    end
                    COMMIT: begin
                        done <= 1;
                        success <= 1;
                        state <= IDLE;
                    end
                    default: state <= IDLE;
                endcase
            end
            if (state == STORE_WORD) begin
                buffer_address <= buffer_address + 1'b1;
                store_low <= 1;
                if (store_low) begin
                    if (word_index == 7'h7f) begin
                        done <= 1;
                        success <= 1;
                        state <= IDLE;
                    end else begin
                        word_index <= word_index + 1'b1;
                        state <= READ_WORD;
                    end
                end
            end
        end
    end
endmodule
