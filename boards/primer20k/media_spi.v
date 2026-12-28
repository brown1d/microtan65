// One chip-select-delimited 32-bit Mode 0 transaction, MSB first.
module media_spi #(
    parameter HALF_CYCLES = 27
) (
    input wire clk, reset, start,
    input wire [31:0] tx_data,
    input wire miso,
    output reg cs_n, sck, mosi, done,
    output reg [31:0] rx_data
);
    reg [$clog2(HALF_CYCLES + 1)-1:0] divider;
    reg [4:0] bit_index;
    reg [31:0] tx_shift;
    reg finish_cycle;

    always @(posedge clk) begin
        if (reset) begin
            cs_n <= 1;
            sck <= 0;
            mosi <= 0;
            done <= 0;
            rx_data <= 0;
            divider <= 0;
            bit_index <= 0;
            tx_shift <= 0;
            finish_cycle <= 0;
        end else begin
            done <= 0;
            if (cs_n) begin
                if (start) begin
                    cs_n <= 0;
                    divider <= HALF_CYCLES - 1;
                    bit_index <= 0;
                    finish_cycle <= 0;
                    mosi <= tx_data[31];
                    tx_shift <= {tx_data[30:0], 1'b0};
                end
            end else if (divider != 0) begin
                divider <= divider - 1'b1;
            end else begin
                divider <= HALF_CYCLES - 1;
                if (finish_cycle) begin
                    cs_n <= 1;
                    done <= 1;
                end else if (!sck) begin
                    sck <= 1;
                    rx_data <= {rx_data[30:0], miso};
                end else begin
                    sck <= 0;
                    if (bit_index == 31) begin
                        finish_cycle <= 1;
                    end else begin
                        bit_index <= bit_index + 1'b1;
                        mosi <= tx_shift[31];
                        tx_shift <= {tx_shift[30:0], 1'b0};
                    end
                end
            end
        end
    end
endmodule
