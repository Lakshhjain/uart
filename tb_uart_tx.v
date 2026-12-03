`timescale 1ns/1ps

module tb_uart_tx;

    reg clk;
    reg reset;
    reg send;
    reg [7:0] data_in;
    reg [1:0] baud_sel;
    reg [1:0] data_sel;
    wire tx;
    wire busy;
    wire done;

    uart_tx uut (
        .clk(clk),
        .reset(reset),
        .send(send),
        .data_in(data_in),
        .baud_sel(baud_sel),
        .data_sel(data_sel),
        .tx(tx),
        .busy(busy),
        .done(done)
    );

    // 50 MHz clock (20 ns period)
    always #10 clk = ~clk;

    initial begin
        $dumpfile("uart_tx.vcd");
        $dumpvars(0, tb_uart_tx);

        clk = 0;
        reset = 1;
        send = 0;
        data_in = 8'h96;
        baud_sel = 2'b11;  // 57,600 baud
        data_sel = 2'b00;  // No parity

        #40;
        reset = 0;

        // Send the same byte three times to compare parity modes.
        // Drive send between rising edges and allow 200 us per frame.
        @(negedge clk);
        send = 1;
        #20 send = 0;
        #200_000;

        data_sel = 2'b01;  // Even parity
        send = 1;
        #20 send = 0;
        #200_000;

        data_sel = 2'b10;  // Odd parity
        send = 1;
        #20 send = 0;
        #200_000;

        $finish;
    end

endmodule
