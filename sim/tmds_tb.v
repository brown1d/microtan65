`timescale 1ns/1ps
module tmds_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg active = 0;
    reg [1:0] control = 0;
    reg [7:0] data = 8'ha5;
    wire [9:0] symbol;
    tmds dut (clk, 1'b0, active, control, data, symbol);

    integer value, pass, bit_index, disparity, ones;
    reg [7:0] decoded, uninverted;
    reg [9:0] control_symbols [0:3];
    initial begin
        control_symbols[0] = 10'b1101010100;
        control_symbols[1] = 10'b0010101011;
        control_symbols[2] = 10'b0101010100;
        control_symbols[3] = 10'b1010101011;
        for (value = 0; value < 4; value = value + 1) begin
            @(negedge clk);
            control = value;
            @(posedge clk);
            #1;
            if (symbol !== control_symbols[value])
                $fatal(1, "Bad TMDS control symbol %d", value);
        end
        disparity = 0;
        for (pass = 0; pass < 3; pass = pass + 1)
            for (value = 0; value < 256; value = value + 1) begin
                @(negedge clk);
                active = 1;
                data = value ^ (pass * 8'h53);
                @(posedge clk);
                #1;
                uninverted = symbol[7:0] ^ {8{symbol[9]}};
                decoded[0] = uninverted[0];
                ones = 0;
                for (bit_index = 1; bit_index < 8; bit_index = bit_index + 1)
                    decoded[bit_index] = uninverted[bit_index] ^ uninverted[bit_index - 1] ^ !symbol[8];
                for (bit_index = 0; bit_index < 10; bit_index = bit_index + 1)
                    ones = ones + symbol[bit_index];
                disparity = disparity + (2 * ones - 10);
                if (decoded !== data || disparity < -8 || disparity > 8 ||
                    $signed(dut.disparity) !== disparity)
                    $fatal(1, "Bad TMDS data encoding for %h: symbol %b decoded %h disparity %d expected %d", data, symbol, decoded, $signed(dut.disparity), disparity);
            end
        $display("PASS TMDS: four control symbols and 768 data symbols");
        $finish;
    end
endmodule
