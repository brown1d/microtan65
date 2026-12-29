// Convert HID boot keyboard key-down events to the Microtan ASCII keyboard.
module hid_ascii #(parameter MENU_KEYS = 0) (
    input wire clk, reset,
    input wire connected, report,
    input wire [7:0] modifiers,
    input wire [47:0] usages,
    input wire ready,
    output wire valid,
    output wire [6:0] ascii
);
    reg [47:0] held, prior;
    reg [7:0] report_modifiers;
    reg [2:0] slot;
    wire [7:0] usage = held[8 * slot +: 8];
    wire rollover = usages[7:0] == 1 || usages[7:0] == 2 || usages[7:0] == 3;
    wire already_held = usage == prior[7:0] || usage == prior[15:8] ||
                        usage == prior[23:16] || usage == prior[31:24] ||
                        usage == prior[39:32] || usage == prior[47:40];
    wire shift = report_modifiers[1] || report_modifiers[5];
    wire control = report_modifiers[0] || report_modifiers[4];

    function [6:0] translate;
        input [7:0] code;
        input shifted, controlled;
        begin
            if (code >= 8'h04 && code <= 8'h1d)
                translate = code[6:0] - 7'h04 + (controlled ? 7'h01 : 7'h41);
            else case (code)
                8'h1e: translate = shifted ? "!" : "1";
                8'h1f: translate = shifted ? "@" : "2";
                8'h20: translate = shifted ? "#" : "3";
                8'h21: translate = shifted ? "$" : "4";
                8'h22: translate = shifted ? "%" : "5";
                8'h23: translate = shifted ? "^" : "6";
                8'h24: translate = shifted ? "&" : "7";
                8'h25: translate = shifted ? "*" : "8";
                8'h26: translate = shifted ? "(" : "9";
                8'h27: translate = shifted ? ")" : "0";
                8'h28: translate = 7'h0d; // Return
                8'h29: translate = 7'h1b; // Escape
                8'h2a: translate = 7'h08; // Backspace
                8'h2b: translate = 7'h09; // Tab
                8'h2c: translate = " ";
                8'h2d: translate = shifted ? "_" : "-";
                8'h2e: translate = shifted ? "+" : "=";
                8'h2f: translate = shifted ? 7'h7b : "[";
                8'h30: translate = shifted ? 7'h7d : "]";
                8'h31: translate = shifted ? "|" : 7'h5c;
                8'h33: translate = shifted ? ":" : ";";
                8'h34: translate = shifted ? 7'h22 : 7'h27;
                8'h35: translate = shifted ? "~" : 7'h60;
                8'h36: translate = shifted ? "<" : ",";
                8'h37: translate = shifted ? ">" : ".";
                8'h38: translate = shifted ? "?" : "/";
                8'h51: translate = MENU_KEYS ? 7'h0e : 7'h00; // Down
                8'h52: translate = MENU_KEYS ? 7'h10 : 7'h00; // Up
                8'h4c: translate = 7'h7f; // Delete
                8'h58: translate = 7'h0a; // Keypad Enter, Microtan linefeed
                default: translate = 0;
            endcase
        end
    endfunction

    assign ascii = translate(usage, shift, control);
    assign valid = slot < 6 && connected && !already_held && ascii != 0;

    always @(posedge clk) begin
        if (reset || !connected) begin
            held <= 0;
            prior <= 0;
            report_modifiers <= 0;
            slot <= 6;
        end else if (slot == 6) begin
            if (report && !rollover) begin
                prior <= held;
                held <= usages;
                report_modifiers <= modifiers;
                slot <= 0;
            end
        end else if (!valid || ready) begin
            slot <= slot + 1'b1;
        end
    end
endmodule
