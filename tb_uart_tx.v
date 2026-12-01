`timescale 1ns/1ps

module tb_uart_tx;
    localparam integer CLK_FREQ = 50_000_000;
    reg clk = 0;
    always #10 clk = ~clk; // 50 MHz
    reg reset = 1, send = 0;
    reg [7:0] data_in = 0;
    reg [1:0] baud_sel = 0, data_sel = 0;
    wire tx, busy, done;
    integer frames = 0;
    integer rate, mode, pattern, value, phase;
    reg [7:0] payload;
    reg [7:0] parity_data = 8'hFF;
    reg [1:0] parity_mode = 3;
    wire parity_result;

    uart_tx #(.CLK_FREQ(CLK_FREQ)) dut (
        .clk(clk), .reset(reset), .send(send), .data_in(data_in),
        .baud_sel(baud_sel), .data_sel(data_sel),
        .tx(tx), .busy(busy), .done(done)
    );
    parity_gen parity_check (
        .data_in(parity_data), .data_sel(parity_mode),
        .parity_out(parity_result)
    );

    function integer divisor_for;
        input [1:0] rate_sel;
        begin
            case (rate_sel)
                0: divisor_for = 5208;
                1: divisor_for = 2604;
                2: divisor_for = 1302;
                3: divisor_for = 868;
            endcase
        end
    endfunction

    task check_idle;
        begin
            if (tx !== 1'b1 || busy !== 1'b0 || done !== 1'b0)
                $fatal(1, "Expected idle at %0t: tx=%b busy=%b done=%b", $time, tx, busy, done);
        end
    endtask

    // Check every system-clock sample, including exact bit and frame lengths.
    task check_frame;
        input [7:0] byte_value;
        input [1:0] rate_sel;
        input [1:0] parity_sel;
        input hold_request;
        integer cycles_per_bit, frame_bits, cycle, bit_index;
        reg expected_tx, expected_parity, use_parity;
        begin
            cycles_per_bit = divisor_for(rate_sel);
            use_parity = (parity_sel == 1 || parity_sel == 2);
            expected_parity = ^byte_value;
            if (parity_sel == 2) expected_parity = ~expected_parity;
            frame_bits = use_parity ? 11 : 10;
            @(negedge clk);
            data_in = byte_value;
            baud_sel = rate_sel;
            data_sel = parity_sel;
            send = 1;
            @(posedge clk); #1;
            for (cycle = 0; cycle < frame_bits * cycles_per_bit; cycle = cycle + 1) begin
                bit_index = cycle / cycles_per_bit;
                if (bit_index == 0) expected_tx = 0;
                else if (bit_index <= 8) expected_tx = byte_value[bit_index - 1];
                else if (use_parity && bit_index == 9) expected_tx = expected_parity;
                else expected_tx = 1;
                if (tx !== expected_tx || busy !== 1'b1 || done !== 1'b0)
                    $fatal(1, "Frame %0d cycle %0d rate=%0d parity=%0d data=%h: tx=%b expected=%b busy=%b done=%b",
                           frames, cycle, rate_sel, parity_sel, byte_value, tx, expected_tx, busy, done);
                if (cycle == 1 && !hold_request) send = 0;
                // Changes during a frame must not affect latched data/settings.
                if (cycle == 2) begin
                    data_in = ~byte_value;
                    baud_sel = ~rate_sel;
                    data_sel = ~parity_sel;
                end
                // A request while busy is discarded, including one held past done.
                if (cycle == cycles_per_bit + 2) send = 1;
                @(posedge clk); #1;
            end
            if (tx !== 1'b1 || busy !== 1'b0 || done !== 1'b1)
                $fatal(1, "Frame completion or stop duration incorrect");
            repeat (3) begin
                @(posedge clk); #1;
                check_idle;
            end
            @(negedge clk); send = 0;
            @(posedge clk); #1;
            check_idle;
            frames = frames + 1;
        end
    endtask

    initial begin
        if ($test$plusargs("dump")) begin
            $dumpfile("uart_tx.vcd");
            $dumpvars(0, tb_uart_tx);
        end
        #1; // Ensure reset receives a rising edge in all simulators.
        reset = 0;
        #1; reset = 1;
        #1; check_idle;
        repeat (2) @(negedge clk);
        reset = 0;
        repeat (3) begin @(posedge clk); #1; check_idle; end

        // Exhaustively verify parity over all bytes and all selector values.
        for (mode = 0; mode < 4; mode = mode + 1) begin
            for (value = 0; value < 256; value = value + 1) begin
                parity_data = value;
                parity_mode = mode;
                #1;
                case (mode)
                    1: if (parity_result !== (^parity_data)) $fatal(1, "Even parity mismatch");
                    2: if (parity_result !== (~(^parity_data))) $fatal(1, "Odd parity mismatch");
                    default: if (parity_result !== 0) $fatal(1, "Disabled parity mismatch");
                endcase
            end
        end

        for (rate = 0; rate < 4; rate = rate + 1)
            for (mode = 0; mode < 4; mode = mode + 1)
                for (pattern = 0; pattern < 4; pattern = pattern + 1) begin
                    case (pattern)
                        0: payload = 8'h00;
                        1: payload = 8'hFF;
                        2: payload = 8'hA5;
                        3: payload = 8'h01;
                    endcase
                    check_frame(payload, rate, mode, pattern == 0);
                end

        // Abort in START, DATA, PARITY, and STOP using an asynchronous reset.
        for (phase = 0; phase < 4; phase = phase + 1) begin
            @(negedge clk);
            data_in = 8'hA5; baud_sel = 3; data_sel = 1; send = 1;
            @(posedge clk); #1;
            @(negedge clk); send = 0;
            case (phase)
                0: repeat (10) @(posedge clk);
                1: repeat (3 * 868) @(posedge clk);
                2: repeat (9 * 868) @(posedge clk);
                3: repeat (10 * 868) @(posedge clk);
            endcase
            #3; reset = 1;
            #1; check_idle;
            @(negedge clk); reset = 0;
            check_frame(8'h96, 3, 2, 0);
        end

        // Earliest next request: accept on the clock immediately after done.
        @(negedge clk);
        data_in = 8'h3C; baud_sel = 3; data_sel = 0; send = 1;
        @(posedge clk); #1;
        @(negedge clk); send = 0;
        wait (done === 1'b1);
        #1;
        check_frame(8'hC3, 3, 1, 0);
        $display("PASS: %0d checked frames, 1024 parity cases, all baud/parity modes, busy requests, held send, input latching, reset in every active state, and consecutive requests.", frames);
        $finish;
    end

    initial begin
        #100_000_000;
        $fatal(1, "Testbench timeout");
    end
endmodule
