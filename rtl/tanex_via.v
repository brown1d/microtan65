// TANEX 6522 register and interval-timer subset for the unconnected Phase 3 board.
module tanex_via (
    input wire clk, reset, cycle, select, write, cb2_in,
    input wire [3:0] rs,
    input wire [7:0] data_in,
    output reg [7:0] data_out,
    output wire irq
);
    reg [7:0] ora, orb, ddra, ddrb, acr, pcr, shift_register;
    reg [15:0] t1_latch, t1, t2;
    reg [7:0] t2_latch;
    reg t1_armed, t1_reload, t2_armed, pb7;
    reg [6:0] ifr, ier;
    reg cb2_last;
    wire [7:0] port_a = ora | ~ddra;
    wire [7:0] port_b_latch = {acr[7] ? pb7 : orb[7], orb[6:0]};
    wire [7:0] port_b = port_b_latch | ~ddrb;
    assign irq = |(ifr & ier);

    always @* begin
        case (rs)
            4'h0: data_out = port_b;
            4'h1, 4'hf: data_out = port_a;
            4'h2: data_out = ddrb;
            4'h3: data_out = ddra;
            4'h4: data_out = t1[7:0];
            4'h5: data_out = t1[15:8];
            4'h6: data_out = t1_latch[7:0];
            4'h7: data_out = t1_latch[15:8];
            4'h8: data_out = t2[7:0];
            4'h9: data_out = t2[15:8];
            4'ha: data_out = shift_register;
            4'hb: data_out = acr;
            4'hc: data_out = pcr;
            4'hd: data_out = {irq, ifr};
            4'he: data_out = {1'b1, ier};
            default: data_out = 8'hff;
        endcase
    end

    always @(posedge clk) begin
        if (reset) begin
            ora <= 0;
            orb <= 0;
            ddra <= 0;
            ddrb <= 0;
            acr <= 0;
            pcr <= 0;
            shift_register <= 0;
            t1_latch <= 0;
            t2_latch <= 0;
            t1 <= 16'hffff;
            t2 <= 16'hffff;
            t1_armed <= 0;
            t1_reload <= 0;
            t2_armed <= 0;
            pb7 <= 1;
            ifr <= 0;
            ier <= 0;
            cb2_last <= 1;
        end else if (cycle) begin
            cb2_last <= cb2_in;
            // PCR[7:5] selects CB2 input mode, polarity and independent IRQ.
            if (!pcr[7] && cb2_in != cb2_last && cb2_in == pcr[6])
                ifr[3] <= 1;
            if (t1_reload) begin
                t1 <= t1_latch;
                t1_reload <= 0;
            end else begin
                t1 <= t1 - 1'b1;
                if (t1 == 0 && t1_armed) begin
                    ifr[6] <= 1;
                    t1_armed <= acr[6];
                    t1_reload <= acr[6];
                    pb7 <= acr[6] ? !pb7 : 1'b1;
                end
            end
            // In pulse-count mode PB6 is idle until a peripheral is attached.
            if (!acr[5]) begin
                t2 <= t2 - 1'b1;
                if (t2 == 0 && t2_armed) begin
                    ifr[5] <= 1;
                    t2_armed <= 0;
                end
            end

            if (select && rs == 4'h0 && !pcr[7] && !pcr[5])
                ifr[3] <= 0;

            if (select && write) begin
                case (rs)
                    4'h0: orb <= data_in;
                    4'h1, 4'hf: ora <= data_in;
                    4'h2: ddrb <= data_in;
                    4'h3: ddra <= data_in;
                    4'h4, 4'h6: t1_latch[7:0] <= data_in;
                    4'h5: begin
                        t1_latch[15:8] <= data_in;
                        t1 <= {data_in, t1_latch[7:0]};
                        t1_armed <= 1;
                        t1_reload <= 0;
                        pb7 <= 0;
                        ifr[6] <= 0;
                    end
                    4'h7: begin
                        t1_latch[15:8] <= data_in;
                        ifr[6] <= 0;
                    end
                    4'h8: t2_latch <= data_in;
                    4'h9: begin
                        t2 <= {data_in, t2_latch};
                        t2_armed <= 1;
                        ifr[5] <= 0;
                    end
                    4'ha: shift_register <= data_in;
                    4'hb: acr <= data_in;
                    4'hc: pcr <= data_in;
                    4'hd: ifr <= ifr & ~data_in[6:0];
                    4'he: ier <= data_in[7] ? ier | data_in[6:0] : ier & ~data_in[6:0];
                    default: begin end
                endcase
            end else if (select) begin
                if (rs == 4'h4)
                    ifr[6] <= 0;
                if (rs == 4'h8)
                    ifr[5] <= 0;
            end
        end
    end
endmodule
