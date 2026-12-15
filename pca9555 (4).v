`timescale 1ns/1ps
// pca9555_simple.v - 16-bit I2C I/O expander (TI PCA9555), simple names.
// Top module: pca9555.  Same logic as pca9555_compact.v, only names changed.
//
// How data flows:
//   SCL/SDA -> start_stop_detect -> rx_shift -> address_decoder -> control_fsm
//   control_fsm -> pointer_reg (which register?) -> write_read_ctrl
//   write_read_ctrl -> register_bank (output/polarity/config/input registers)
//   register_bank -> gpio_ctrl -> P0/P1 pins
//   P0/P1 pins -> int_logic -> INT   (and back into register_bank = input)
//   Read data goes out through tx_serializer, ACK through ack_driver.
// Registers: 0 Input0, 1 Input1, 2 Output0, 3 Output1, 4 Polarity0,
//            5 Polarity1, 6 Config0, 7 Config1 (Config 1 = input pin).
// RESET is active low (extra pin; the real chip only has power-on reset).


//   simulation-only clock + power-on reset 

module clock_and_por #(parameter HALF_PERIOD_NS = 5, parameter POR_NS = 200)(
        output reg clk,
        output reg por
);
    initial begin
        clk = 1'b0;
        por = 1'b1;
        #(POR_NS) por = 1'b0;
    end
    always #(HALF_PERIOD_NS) clk = ~clk;
endmodule

//  START/STOP detect + synchronisers 
module start_stop_detect(
        input wire clk,
        input wire reset,
        input wire scl,
        input wire sda,
        output reg start_detect,
        output reg stop_detect,
        output wire scl_clean,
        output wire sda_clean,
        output wire scl_rise,
        output wire scl_fall
);
    reg scl_ff1, scl_ff2, scl_prev;
    reg sda_ff1, sda_ff2, sda_prev;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            scl_ff1 <= 1'b1;
            scl_ff2 <= 1'b1;
            scl_prev <= 1'b1;
            sda_ff1 <= 1'b1;
            sda_ff2 <= 1'b1;
        end else begin
            scl_ff1 <= scl;
            scl_ff2 <= scl_ff1;
            scl_prev <= scl_ff2;
            sda_ff1 <= sda;
            sda_ff2 <= sda_ff1;
        end
    end
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            sda_prev <= 1'b1;
            start_detect <= 1'b0;
            stop_detect <= 1'b0;
        end else begin
            start_detect <= 1'b0;
            stop_detect <= 1'b0;
            if (scl_ff2 && sda_prev && !sda_ff2) start_detect <= 1'b1;
            else if (scl_ff2 && !sda_prev && sda_ff2) stop_detect <= 1'b1;
            sda_prev <= sda_ff2;
        end
    end
    assign scl_clean = scl_ff2;
    assign sda_clean = sda_ff2;
    assign scl_rise = scl_ff2 & ~scl_prev;
    assign scl_fall = ~scl_ff2 & scl_prev;
endmodule

//  serial-in shift register: MSB first, sampled on SCL rise 
module rx_shift(
        input wire clk,
        input wire reset,
        input wire clear,
        input wire enable,
        input wire scl_rise,
        input wire sda_in,
        output reg [7:0] rx_byte,
        output reg rx_done
);
    reg [7:0] shift_reg;
    reg [2:0] bit_count;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            shift_reg <= 8'h00;
            bit_count <= 3'd0;
            rx_byte <= 8'h00;
            rx_done <= 1'b0;
        end else begin
            rx_done <= 1'b0;
            if (clear) begin
                bit_count <= 3'd0;
            end else if (enable && scl_rise) begin
                shift_reg <= {shift_reg[6:0], sda_in};
                if (bit_count == 3'd7) begin
                    rx_byte <= {shift_reg[6:0], sda_in};
                    rx_done <= 1'b1;
                    bit_count <= 3'd0;
                end else begin
                    bit_count <= bit_count + 3'd1;
                end
            end
        end
    end
endmodule

//  address decoder: 0100 A2 A1 A0, bit0 = R/W 
module address_decoder(
        input wire clk,
        input wire reset,
        input wire [7:0] in_byte,
        input wire addr_check_en,
        input wire a0,
        input wire a1,
        input wire a2,
        output reg addr_match,
        output reg rw,
        output reg addr_checked
);
    wire [6:0] my_address;
    assign my_address = {4'b0100, a2, a1, a0};
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            addr_match <= 1'b0;
            rw <= 1'b0;
            addr_checked <= 1'b0;
        end else begin
            addr_checked <= 1'b0;
            if (addr_check_en) begin
                addr_match <= (in_byte[7:1] == my_address);
                rw <= in_byte[0];
                addr_checked <= 1'b1;
            end
        end
    end
endmodule

//  command/pointer register; B0 toggles = register pair 
module pointer_reg(
        input wire clk,
        input wire reset,
        input wire [7:0] cmd_byte,
        input wire cmd_load,
        input wire flip,
        output reg [2:0] reg_sel
);
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            reg_sel <= 3'b000;
        end else begin
            if (cmd_load) begin
                reg_sel <= cmd_byte[2:0];
            end else if (flip) begin
                reg_sel[0] <= ~reg_sel[0];
            end
        end
    end
endmodule

//  slave ACK generator: SDA low during 9th clock  
module ack_driver(
        input wire clk,
        input wire reset,
        input wire scl,
        input wire ack_start,
        input wire ack_on,
        input wire abort,
        output wire pull_sda_low,
        output reg ack_done
);
    localparam IDLE = 2'b00;
    localparam WAIT_LOW = 2'b01;
    localparam ACK_SETUP = 2'b10;
    localparam ACK_HOLD = 2'b11;
    reg [1:0] state;
    reg ack_on_reg;
    assign pull_sda_low = ((state == ACK_SETUP) || (state == ACK_HOLD)) && ack_on_reg;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state <= IDLE;
            ack_on_reg <= 1'b0;
            ack_done <= 1'b0;
        end else if (abort) begin
            state <= IDLE;
            ack_on_reg <= 1'b0;
            ack_done <= 1'b0;
        end else begin
            ack_done <= 1'b0;
            case (state)
                IDLE: if (ack_start) begin
                    ack_on_reg <= ack_on;
                    state <= WAIT_LOW;
                end
                WAIT_LOW: if (scl == 1'b0) state <= ACK_SETUP;
                ACK_SETUP: if (scl == 1'b1) state <= ACK_HOLD;
                ACK_HOLD: if (scl == 1'b0) begin
                    state <= IDLE;
                    ack_done <= 1'b1;
                end
                default: begin
                    state <= IDLE;
                    ack_on_reg <= 1'b0;
                end
            endcase
        end
    end
endmodule

//  read-data serialiser: SDA changes on SCL fall 
module tx_serializer(
        input wire clk,
        input wire reset,
        input wire [7:0] tx_data,
        input wire tx_load,
        input wire tx_enable,
        input wire scl_fall,
        output wire tx_sda_low,
        output reg tx_done
);
    reg [7:0] tx_shift;
    reg [3:0] fall_count;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            tx_shift <= 8'hFF;
            fall_count <= 4'd0;
            tx_done <= 1'b0;
        end else begin
            tx_done <= 1'b0;
            if (tx_load) tx_shift <= tx_data;
            if (!tx_enable) begin
                fall_count <= 4'd0;
            end else if (scl_fall) begin
                if (fall_count == 4'd7) begin
                    tx_done <= 1'b1;
                    fall_count <= 4'd0;
                end else begin
                    tx_shift <= {tx_shift[6:0], 1'b1};
                    fall_count <= fall_count + 4'd1;
                end
            end
        end
    end
    assign tx_sda_low = tx_enable & ~tx_shift[7];
endmodule

//  I2C bus control FSM (8.5.1, 8.5.2.4); START honoured in every state 
// Strobes are 1-clk pulses on the 9th-clock rising edge 
module control_fsm(
        input wire clk,
        input wire reset,
        input wire start_detect,
        input wire stop_detect,
        input wire addr_checked,
        input wire addr_match,
        input wire rw,
        input wire rx_done,
        input wire tx_done,
        input wire master_ack,
        input wire ack_done,
        input wire scl_rise,
        input wire scl_fall,
        output reg rx_enable,
        output reg tx_enable,
        output reg write_pulse,
        output reg cmd_pulse,
        output reg ptr_toggle,
        output reg read_pulse,
        output reg read_req,
        output reg ack_start,
        output reg [3:0] state
);
    localparam IDLE = 4'd0;
    localparam ADDRESS = 4'd1;
    localparam ACK_ADDRESS = 4'd2;
    localparam NACK_ADDRESS = 4'd3;
    localparam WRITE_DATA = 4'd4;
    localparam ACK_DATA = 4'd5;
    localparam READ_DATA = 4'd6;
    localparam MASTER_ACK = 4'd7;
    reg first_byte;  // next received byte is the command byte
    reg pulse_done;  // 9th-clock action already done in this ACK phase
    reg mack_seen;  // 9th rising edge seen in MASTER_ACK
    reg mack_val;  // master ACK value at that edge
    reg read_later;  // delayed read pulse (after pointer flip)
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state <= IDLE;
            first_byte <= 1'b0;
            pulse_done <= 1'b0;
            mack_seen <= 1'b0;
            mack_val <= 1'b0;
            read_later <= 1'b0;
            write_pulse <= 1'b0;
            cmd_pulse <= 1'b0;
            ptr_toggle <= 1'b0;
            read_pulse <= 1'b0;
            read_req <= 1'b0;
            ack_start <= 1'b0;
        end else begin
            write_pulse <= 1'b0;
            cmd_pulse <= 1'b0;
            ptr_toggle <= 1'b0;
            read_pulse <= 1'b0;
            read_req <= read_pulse;
            ack_start <= 1'b0;
            if (read_later) begin
                read_pulse <= 1'b1;
                read_later <= 1'b0;
            end
            if (start_detect) begin
                state <= ADDRESS;
                first_byte <= 1'b0;
                pulse_done <= 1'b0;
                mack_seen <= 1'b0;
                read_later <= 1'b0;
            end else if (stop_detect) begin
                state <= IDLE;
                mack_seen <= 1'b0;
                read_later <= 1'b0;
            end else begin
                case (state)
                    IDLE: ;
                    ADDRESS: if (addr_checked) begin
                        if (addr_match) begin
                            state <= ACK_ADDRESS;
                            ack_start <= 1'b1;
                            pulse_done <= 1'b0;
                            first_byte <= ~rw;
                        end else begin
                            state <= NACK_ADDRESS;
                        end
                    end
                    ACK_ADDRESS: begin
                        if (scl_rise && !pulse_done) begin
                            pulse_done <= 1'b1;
                            if (rw) read_pulse <= 1'b1;
                        end
                        if (ack_done) state <= rw ? READ_DATA : WRITE_DATA;
                    end
                    NACK_ADDRESS: ;
                    WRITE_DATA: if (rx_done) begin
                        state <= ACK_DATA;
                        pulse_done <= 1'b0;
                        ack_start <= 1'b1;
                    end
                    ACK_DATA: begin
                        if (scl_rise && !pulse_done) begin
                            pulse_done <= 1'b1;
                            if (first_byte) cmd_pulse <= 1'b1;
                            else begin
                                write_pulse <= 1'b1;
                                ptr_toggle <= 1'b1;
                            end
                        end
                        if (ack_done) begin
                            state <= WRITE_DATA;
                            first_byte <= 1'b0;
                        end
                    end
                    READ_DATA: if (tx_done) begin
                        state <= MASTER_ACK;
                        mack_seen <= 1'b0;
                    end
                    MASTER_ACK: begin
                        if (scl_rise && !mack_seen) begin
                            mack_seen <= 1'b1;
                            mack_val <= master_ack;
                            if (master_ack) begin
                                ptr_toggle <= 1'b1;
                                read_later <= 1'b1;
                            end
                        end else if (scl_fall && mack_seen) begin
                            mack_seen <= 1'b0;
                            state <= mack_val ? READ_DATA : IDLE;  // NACK ends the read
                        end
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end
    always @(*) begin
        rx_enable = 1'b0;
        tx_enable = 1'b0;
        case (state)
            ADDRESS, WRITE_DATA: rx_enable = 1'b1;
            READ_DATA: tx_enable = 1'b1;
            default: ;
        endcase
    end
endmodule

//  read/write gate: Input Port registers are read-only 
module write_read_ctrl (
        input wire clk,
        input wire reset,
        input wire [2:0] reg_sel,
        input wire rw,
        input wire [7:0] in_data,
        input wire in_valid,
        input wire read_req,
        input wire [7:0] reg_read_data,
        output reg write_en,
        output reg [2:0] write_addr,
        output reg [7:0] write_data,
        output reg [7:0] tx_data,
        output reg tx_load
);
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            write_en <= 1'b0;
            write_addr <= 3'b000;
            write_data <= 8'h00;
            tx_data <= 8'h00;
            tx_load <= 1'b0;
        end else begin
            write_en <= 1'b0;
            tx_load <= 1'b0;
            if (in_valid && (rw == 1'b0)) begin
                if (reg_sel >= 3'd2) begin
                    write_en <= 1'b1;
                    write_addr <= reg_sel;
                    write_data <= in_data;
                end
            end
            if (read_req && (rw == 1'b1)) begin
                tx_data <= reg_read_data;
                tx_load <= 1'b1;
            end
        end
    end
endmodule

//  register bank 
// Defaults: Output FF, Polarity 00, Config FF. Input Port flop is clocked by the
// read pulse; polarity XOR is applied after it.
module register_bank(
        input wire clk,
        input wire reset,
        input wire wr_en,
        input wire [2:0] reg_sel,
        input wire [7:0] wr_data,
        input wire rd_pulse,
        input wire [15:0] pin_in,
        output reg [7:0] read_data,
        output wire [15:0] input_reg,
        output wire [15:0] output_reg,
        output wire [15:0] config_reg,
        output wire [15:0] polarity_reg
);
    reg [7:0] input0_reg, input1_reg;
    reg [7:0] output0_reg, output1_reg;
    reg [7:0] polarity0_reg, polarity1_reg;
    reg [7:0] config0_reg, config1_reg;
    assign input_reg = {input1_reg, input0_reg};
    assign output_reg = {output1_reg, output0_reg};
    assign config_reg = {config1_reg, config0_reg};
    assign polarity_reg = {polarity1_reg, polarity0_reg};
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            output0_reg <= 8'hFF;
            output1_reg <= 8'hFF;
            polarity0_reg <= 8'h00;
            polarity1_reg <= 8'h00;
            config0_reg <= 8'hFF;
            config1_reg <= 8'hFF;
        end else if (wr_en) begin
            case (reg_sel)
                3'b010: output0_reg <= wr_data;
                3'b011: output1_reg <= wr_data;
                3'b100: polarity0_reg <= wr_data;
                3'b101: polarity1_reg <= wr_data;
                3'b110: config0_reg <= wr_data;
                3'b111: config1_reg <= wr_data;
                default: ;
            endcase
        end
    end
    always @(posedge clk) begin
        if (reset) begin
            input0_reg <= pin_in[7:0];
            input1_reg <= pin_in[15:8];
        end else if (rd_pulse) begin
            if (reg_sel == 3'b000) input0_reg <= pin_in[7:0];
            else if (reg_sel == 3'b001) input1_reg <= pin_in[15:8];
        end
    end
    always @(*) begin
        case (reg_sel)
            3'b000: read_data = input0_reg ^ polarity0_reg;
            3'b001: read_data = input1_reg ^ polarity1_reg;
            3'b010: read_data = output0_reg;
            3'b011: read_data = output1_reg;
            3'b100: read_data = polarity0_reg;
            3'b101: read_data = polarity1_reg;
            3'b110: read_data = config0_reg;
            3'b111: read_data = config1_reg;
            default: read_data = 8'h00;
        endcase
    end
endmodule

//  I/O direction: Config 1 = input (Hi-Z), 0 = output 
module gpio_ctrl (
        input wire [7:0] config0,
        config1,
        input wire [7:0] output0,
        output1,
        output wire [15:0] pin_out,
        output wire [15:0] pin_oe
);
    wire [15:0] config_reg = {config1, config0};
    wire [15:0] output_reg = {output1, output0};
    assign pin_out = output_reg;
    assign pin_oe = ~config_reg;
endmodule

// pin synchroniser + interrupt logic 
// INT = an INPUT pin differs from its Input Port latch; outputs are masked.
module int_logic(
        input wire clk,
        input wire [15:0] pins,
        input wire [15:0] input_reg,
        input wire [15:0] config_reg,
        output wire [15:0] pins_synced,
        output wire int_on
);
    reg [15:0] pin_ff1, pin_ff2;
    always @(posedge clk) begin
        pin_ff1 <= pins;
        pin_ff2 <= pin_ff1;
    end
    assign pins_synced = pin_ff2;
    assign int_on = |((pin_ff2 ^ input_reg) & config_reg);
endmodule

//  TOP LEVEL 
module pca9555(
        input wire SCL,
        inout wire SDA,
        input wire A0,
        input wire A1,
        input wire A2,
        input wire RESET,  // active low (assumption)
        output wire INT,
        inout wire [7:0] P0,
        inout wire [7:0] P1
);
    // clock / reset (async assert, sync release)
    wire clk, por;
    clock_and_por u_clk_por(
        .clk(clk),
        .por(por)
    );
    wire async_reset = por | ~RESET;
    reg [1:0] reset_ff;
    always @(posedge clk or posedge async_reset)
        if (async_reset) reset_ff <= 2'b11;
    else reset_ff <= {reset_ff[0], 1'b0};
    wire reset = reset_ff[1];

    // I2C front end
    wire start_detect, stop_detect, scl_clean, sda_clean, scl_rise, scl_fall;
    start_stop_detect u_ss(
        .clk(clk),
        .reset(reset),
        .scl(SCL),
        .sda(SDA),
        .start_detect(start_detect),
        .stop_detect(stop_detect),
        .scl_clean(scl_clean),
        .sda_clean(sda_clean),
        .scl_rise(scl_rise),
        .scl_fall(scl_fall)
    );
    wire [3:0] state_now;
    wire rx_enable, tx_enable;
    wire write_pulse, cmd_pulse, ptr_toggle, read_pulse, read_req, ack_start;
    wire ack_done, tx_done;
    wire [7:0] rx_byte;
    wire rx_done;
    rx_shift u_rx(
        .clk(clk),
        .reset(reset),
        .clear(start_detect),
        .enable(rx_enable),
        .scl_rise(scl_rise),
        .sda_in(sda_clean),
        .rx_byte(rx_byte),
        .rx_done(rx_done)
    );
    wire addr_match, rw, addr_checked;
    address_decoder u_addr(
        .clk(clk),
        .reset(reset),
        .in_byte(rx_byte),
        .addr_check_en(rx_done & (state_now == 4'd1)),
        .a0(A0),
        .a1(A1),
        .a2(A2),
        .addr_match(addr_match),
        .rw(rw),
        .addr_checked(addr_checked)
    );
    control_fsm u_fsm(
        .clk(clk),
        .reset(reset),
        .start_detect(start_detect),
        .stop_detect(stop_detect),
        .addr_checked(addr_checked),
        .addr_match(addr_match),
        .rw(rw),
        .rx_done(rx_done),
        .tx_done(tx_done),
        .master_ack(~sda_clean),
        .ack_done(ack_done),
        .scl_rise(scl_rise),
        .scl_fall(scl_fall),
        .rx_enable(rx_enable),
        .tx_enable(tx_enable),
        .write_pulse(write_pulse),
        .cmd_pulse(cmd_pulse),
        .ptr_toggle(ptr_toggle),
        .read_pulse(read_pulse),
        .read_req(read_req),
        .ack_start(ack_start),
        .state(state_now)
    );
    wire [2:0] cur_reg;
    pointer_reg u_ptr(
        .clk(clk),
        .reset(reset),
        .cmd_byte(rx_byte),
        .cmd_load(cmd_pulse),
        .flip(ptr_toggle),
        .reg_sel(cur_reg)
    );
    wire ack_low;
    ack_driver u_ack(
        .clk(clk),
        .reset(reset),
        .scl(scl_clean),
        .ack_start(ack_start),
        .ack_on(1'b1),
        .abort(start_detect | stop_detect),
        .pull_sda_low(ack_low),
        .ack_done(ack_done)
    );

    // registers
    wire write_en, tx_load;
    wire [2:0] write_addr;
    wire [7:0] write_data, tx_data, read_data;
    wire [15:0] input_reg, output_reg, config_reg, polarity_reg, pins_synced;
    write_read_ctrl u_rw(
        .clk(clk),
        .reset(reset),
        .reg_sel(cur_reg),
        .rw(rw),
        .in_data(rx_byte),
        .in_valid(write_pulse),
        .read_req(read_req),
        .reg_read_data(read_data),
        .write_en(write_en),
        .write_addr(write_addr),
        .write_data(write_data),
        .tx_data(tx_data),
        .tx_load(tx_load)
    );
    register_bank u_regs(
        .clk(clk),
        .reset(reset),
        .wr_en(write_en),
        .reg_sel(write_en ? write_addr : cur_reg),  // write addr / read pointer
        .wr_data(write_data),
        .rd_pulse(read_pulse),
        .pin_in(pins_synced),
        .read_data(read_data),
        .input_reg(input_reg),
        .output_reg(output_reg),
        .config_reg(config_reg),
        .polarity_reg(polarity_reg)
    );

    // I2C read data + open-drain SDA
    wire tx_sda_low;
    tx_serializer u_tx(
        .clk(clk),
        .reset(reset),
        .tx_data(tx_data),
        .tx_load(tx_load),
        .tx_enable(tx_enable),
        .scl_fall(scl_fall),
        .tx_sda_low(tx_sda_low),
        .tx_done(tx_done)
    );
    assign SDA = (ack_low | tx_sda_low) ? 1'b0 : 1'bz;

    // I/O port: tri-state drivers + 100k pull-up 
    wire [15:0] pin_out, pin_oe;
    gpio_ctrl u_gpio(
        .config0(config_reg[7:0]),
        .config1(config_reg[15:8]),
        .output0(output_reg[7:0]),
        .output1(output_reg[15:8]),
        .pin_out(pin_out),
        .pin_oe(pin_oe)
    );
    genvar i;
    generate
        for (i = 0; i < 8; i = i + 1) begin : pad
            assign P0[i] = pin_oe[i] ? pin_out[i] : 1'bz;
            assign P1[i] = pin_oe[i+8] ? pin_out[i+8] : 1'bz;
        end
    endgenerate
    assign (pull1, highz0) P0 = 8'hFF;
    assign (pull1, highz0) P1 = 8'hFF;

    // interrupt (open drain, active low)
    wire int_on;
    int_logic u_int(
        .clk(clk),
        .pins({P1, P0}),
        .input_reg(input_reg),
        .config_reg(config_reg),
        .pins_synced(pins_synced),
        .int_on(int_on)
    );
    assign INT = (int_on & ~reset) ? 1'b0 : 1'bz;
endmodule
