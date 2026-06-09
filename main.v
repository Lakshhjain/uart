module baudgen (clk, reset, baud_sel, baud_out);
    input clk, reset;
    input [1:0] baud_sel;
    output reg baud_out;
    reg [31:0] baud_val;
    reg [31:0] counter;
    always @(posedge clk or posedge reset)
    begin
    if (reset)
        begin
            baud_out <= 0;
            counter <= 0;
            baud_val <= 0;
        end
    else 
        begin
            case (baud_sel)
                2'b00: baud_val <= (50*10**6)/9600;
                2'b01: baud_val <= (50*10**6)/19200;
                2'b10: baud_val <= (50*10**6)/38400;
                2'b11: baud_val <= (50*10**6)/57600;
            endcase
            baud_out <= 1'b0;
        if  (counter == baud_val-1)
                begin
                    baud_out <= 1'b1;
                    counter <= 1'b0;    
                end
        else 
            begin
            counter <= counter + 1'b1;        
            end
        end    
    end
endmodule   


module parity_gen(data_in,data_sel,parity_out);
    input [7:0] data_in;
    input [1:0] data_sel;
    output reg parity_out;
    reg parity_bit;
    always@(*)
    begin
            parity_bit=data_in[0]^data_in[1]^data_in[2]^data_in[3]^data_in[4]^data_in[5]^data_in[6]^data_in[7];
        case(data_sel)
            2'b00: parity_out = 0;  //noparity
            2'b01: parity_out = parity_bit;  //even parity
            2'b10: parity_out = ~parity_bit;  //odd parity
            2'b11: parity_out =0; //reserved parity
        endcase
    end
endmodule
