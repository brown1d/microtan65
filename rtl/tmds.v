// DVI/HDMI video-period encoding. Symbols are transmitted least-significant bit first.
module tmds (
    input wire clk,
    input wire reset,
    input wire active,
    input wire [1:0] control,
    input wire [7:0] data,
    output reg [9:0] symbol
);
    reg [8:0] transitions;
    reg [3:0] ones_data, ones_encoded;
    reg signed [4:0] balance;
    reg signed [4:0] disparity;
    integer bit_index;

    always @* begin
        ones_data = 0;
        for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
            ones_data = ones_data + {3'b000, data[bit_index]};

        transitions[8] = !(ones_data > 4 || (ones_data == 4 && !data[0]));
        transitions[0] = data[0];
        for (bit_index = 1; bit_index < 8; bit_index = bit_index + 1)
            transitions[bit_index] = transitions[bit_index - 1] ^ data[bit_index] ^ !transitions[8];

        ones_encoded = 0;
        for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
            ones_encoded = ones_encoded + {3'b000, transitions[bit_index]};
        balance = $signed({ones_encoded, 1'b0}) - 5'sd8;
    end

    always @(posedge clk) begin
        if (reset || !active) begin
            disparity <= 0;
            case (control)
                2'b00: symbol <= 10'b1101010100;
                2'b01: symbol <= 10'b0010101011;
                2'b10: symbol <= 10'b0101010100;
                2'b11: symbol <= 10'b1010101011;
            endcase
        end else if (disparity == 0 || balance == 0) begin
            symbol <= {!transitions[8], transitions[8],
                       transitions[8] ? transitions[7:0] : ~transitions[7:0]};
            disparity <= transitions[8] ? disparity + balance : disparity - balance;
        end else if (disparity[4] == balance[4]) begin
            symbol <= {1'b1, transitions[8], ~transitions[7:0]};
            disparity <= disparity - balance + (transitions[8] ? 5'sd2 : 5'sd0);
        end else begin
            symbol <= {1'b0, transitions[8], transitions[7:0]};
            disparity <= disparity + balance - (transitions[8] ? 5'sd0 : 5'sd2);
        end
    end
endmodule
