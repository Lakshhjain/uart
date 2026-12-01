`timescale 1ns/1ps

// One clock-enable pulse per bit interval; all logic uses the system clock.
module baudgen #(
    parameter integer CLK_FREQ = 50_000_000
) (
    input wire clk,
    input wire reset,
    input wire restart,
    input wire [1:0] baud_sel,
    output wire baud_out
);
    reg [31:0] counter;
    reg [31:0] divisor;

    always @(*) begin
        case (baud_sel)
            2'b00: divisor = CLK_FREQ / 9600;
            2'b01: divisor = CLK_FREQ / 19200;
            2'b10: divisor = CLK_FREQ / 38400;
            2'b11: divisor = CLK_FREQ / 57600;
        endcase
        // Protect the counter at unusually low simulation clock frequencies.
        if (divisor < 2) divisor = 2;
    end

    assign baud_out = !reset && !restart && (counter == divisor - 1);

    always @(posedge clk or posedge reset) begin
        if (reset) counter <= 0;
        else if (restart || baud_out) counter <= 0;
        else counter <= counter + 1'b1;
    end
endmodule

module parity_gen (
    input wire [7:0] data_in,
    input wire [1:0] data_sel,
    output reg parity_out
);
    always @(*) begin
        case (data_sel)
            2'b01: parity_out = ^data_in;
            2'b10: parity_out = ~(^data_in);
            default: parity_out = 1'b0;
        endcase
    end
endmodule

// Data-only serializer. The top-level FSM supplies framing and parity.
module piso (
    input wire clk,
    input wire reset,
    input wire load,
    input wire shift_en,
    input wire [7:0] data_in,
    output wire serial_out
);
    reg [7:0] shift_reg;
    assign serial_out = shift_reg[0];

    always @(posedge clk or posedge reset) begin
        if (reset) shift_reg <= 8'b0;
        else if (load) shift_reg <= data_in;
        else if (shift_en) shift_reg <= {1'b0, shift_reg[7:1]};
    end
endmodule

module uart_tx #(
    parameter integer CLK_FREQ = 50_000_000
) (
    input wire clk,
    input wire reset,
    input wire send,
    input wire [7:0] data_in,
    input wire [1:0] baud_sel,
    input wire [1:0] data_sel,
    output reg tx,
    output wire busy,
    output reg done
);
    localparam [2:0] IDLE = 3'd0, START = 3'd1, DATA = 3'd2,
                     PARITY = 3'd3, STOP = 3'd4;
    reg [2:0] state;
    reg [2:0] bit_count;
    reg send_d;
    reg [1:0] baud_latched;
    reg parity_enabled;
    reg parity_latched;
    wire parity_value, serial_out, baud_tick;
    wire accept = (state == IDLE) && send && !send_d && !reset;
    wire shift_en = (state == DATA) && baud_tick;

    assign busy = (state != IDLE);

    baudgen #(.CLK_FREQ(CLK_FREQ)) baud_generator (
        .clk(clk), .reset(reset), .restart(accept),
        .baud_sel(baud_latched), .baud_out(baud_tick)
    );
    parity_gen parity_generator (
        .data_in(data_in), .data_sel(data_sel), .parity_out(parity_value)
    );
    piso serializer (
        .clk(clk), .reset(reset), .load(accept), .shift_en(shift_en),
        .data_in(data_in), .serial_out(serial_out)
    );

    always @(*) begin
        case (state)
            START: tx = 1'b0;
            DATA: tx = serial_out;
            PARITY: tx = parity_latched;
            default: tx = 1'b1;
        endcase
    end

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state <= IDLE;
            bit_count <= 0;
            send_d <= 0;
            baud_latched <= 0;
            parity_enabled <= 0;
            parity_latched <= 0;
            done <= 0;
        end else begin
            send_d <= send;
            done <= 0;
            case (state)
                IDLE: begin
                    if (accept) begin
                        baud_latched <= baud_sel;
                        parity_enabled <= (data_sel == 2'b01 || data_sel == 2'b10);
                        parity_latched <= parity_value;
                        bit_count <= 0;
                        state <= START;
                    end
                end
                START: if (baud_tick) state <= DATA;
                DATA: if (baud_tick) begin
                    if (bit_count == 7)
                        state <= parity_enabled ? PARITY : STOP;
                    else bit_count <= bit_count + 1'b1;
                end
                PARITY: if (baud_tick) state <= STOP;
                STOP: if (baud_tick) begin
                    state <= IDLE;
                    done <= 1'b1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
