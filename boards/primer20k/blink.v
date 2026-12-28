module blink (
    input wire clk_27mhz,
    output wire heartbeat_n
);
    reg [23:0] counter = 0;
    always @(posedge clk_27mhz)
        counter <= counter + 1'b1;
    assign heartbeat_n = !counter[23];
endmodule
