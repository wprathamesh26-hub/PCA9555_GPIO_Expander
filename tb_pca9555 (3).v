`timescale 1ns/1ps

// Testbench for pca9555 - NO test cases, NO pass/fail checks.
// It only drives the chip like an I2C master would and prints what happens.
// The last line printed is:  simulation runs successfully.
//
// Note: pca9555 has no clk pin (its clock is generated inside the design).
//       RESET is active low.

module tb_pca9555;

    //  I2C timing in ns (400 kHz fast mode)
    localparam T_LOW  = 1500;   // SCL low time
    localparam T_HIGH = 1000;   // SCL high time
    localparam T_HOLD = 300;    // SDA change after SCL falls
    localparam T_STA  = 700;    // START setup / hold
    localparam T_STO  = 700;    // STOP setup
    localparam T_FREE = 1400;   // bus free after STOP

    //  signals
    reg        scl;             // I2C clock (master)
    reg        sda_master;      // 1 = release SDA, 0 = pull SDA low
    reg        reset_n;         // RESET pin, active low
    reg  [2:0] addr_pins;       // A2 A1 A0
    tri1       sda_w;           // SDA line (pull-up)
    tri1       int_w;           // INT line (pull-up)

    // outside world connected to the pins: *_en = 1 means outside drives the pin
    reg  [7:0] ext0, ext1, ext0_en, ext1_en;
    tri  [7:0] p0, p1;

    assign sda_w = sda_master ? 1'bz : 1'b0;   // open-drain master

    genvar g;
    generate
        for (g = 0; g < 8; g = g + 1) begin : outside
            assign p0[g] = ext0_en[g] ? ext0[g] : 1'bz;
            assign p1[g] = ext1_en[g] ? ext1[g] : 1'bz;
        end
    endgenerate

    //  device under test
    pca9555 dut (
        .SCL (scl),
        .SDA (sda_w),
        .A0  (addr_pins[0]),
        .A1  (addr_pins[1]),
        .A2  (addr_pins[2]),
        .RESET(reset_n),
        .INT (int_w),
        .P0  (p0),
        .P1  (p1));

    reg [7:0] data;             // result of a read

    //  I2C MASTER BUILDING BLOCKS 
    task i2c_start;                              // also used as repeated START
        begin
            sda_master = 1'b1;  #T_HOLD;
            scl        = 1'b1;  #T_STA;
            sda_master = 1'b0;  #T_STA;          // SDA falls while SCL high
            scl        = 1'b0;
        end
    endtask

    task i2c_stop;                               // call with SCL low
        begin
            sda_master = 1'b0;  #T_HOLD;
            scl        = 1'b1;  #T_STO;
            sda_master = 1'b1;  #T_FREE;         // SDA rises while SCL high
        end
    endtask

    task send_byte(input [7:0] value);           // 8 bits + ACK clock
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                #T_HOLD;           sda_master = value[i];
                #(T_LOW - T_HOLD); scl = 1'b1;
                #T_HIGH;           scl = 1'b0;
            end
            #T_HOLD;               sda_master = 1'b1;   // release SDA for ACK
            #(T_LOW - T_HOLD);     scl = 1'b1;          // 9th clock
            #T_HIGH;               scl = 1'b0;
        end
    endtask

    task get_byte(input master_acks, output [7:0] value);   // 1 = ACK, 0 = NACK
        integer i;
        reg [7:0] temp;
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                #T_HOLD;           sda_master = 1'b1;       // slave drives SDA
                #(T_LOW - T_HOLD); scl = 1'b1;
                #(T_HIGH/2);       temp[i] = sda_w;
                #(T_HIGH/2);       scl = 1'b0;
            end
            #T_HOLD;               sda_master = ~master_acks;
            #(T_LOW - T_HOLD);     scl = 1'b1;
            #T_HIGH;               scl = 1'b0;
            value = temp;
        end
    endtask

    // SIMPLE TRANSACTIONS 
    // write one byte to register "reg_no"
    task write_reg(input [7:0] reg_no, input [7:0] value);
        begin
            i2c_start;
            send_byte({4'b0100, addr_pins, 1'b0});   // device address + write
            send_byte(reg_no);                       // command byte
            send_byte(value);                        // data byte
            i2c_stop;
        end
    endtask

    // read one byte from register "reg_no" and print it
    task read_reg(input [7:0] reg_no);
        begin
            i2c_start;
            send_byte({4'b0100, addr_pins, 1'b0});   // device address + write
            send_byte(reg_no);                       // command byte
            i2c_start;                               // repeated START
            send_byte({4'b0100, addr_pins, 1'b1});   // device address + read
            get_byte(1'b0, data);                    // read one byte, NACK
            i2c_stop;
            $display("[%0t ns] read register %0d = 0x%02h", $time, reg_no, data);
        end
    endtask

    task show_pins(input [8*20-1:0] text);
        begin
            #300;
            $display("[%0t ns] %0s : P0 = 0x%02h  P1 = 0x%02h  INT = %b",
                     $time, text, p0, p1, int_w);
        end
    endtask

    task pulse_reset;
        begin
            ext0_en = 8'h00;  ext1_en = 8'h00;
            reset_n = 1'b0;   #600;
            reset_n = 1'b1;   #600;
        end
    endtask

    //  MAIN STIMULUS 
    initial begin
        scl = 1'b1;  sda_master = 1'b1;  reset_n = 1'b0;
        addr_pins = 3'b000;                           // device address 0x20
        ext0 = 8'h00;  ext1 = 8'h00;  ext0_en = 8'h00;  ext1_en = 8'h00;

        #1000;  reset_n = 1'b1;  #1000;               // release reset

        //  1. default values after reset
        $display("--- registers after reset");
        read_reg(8'h02);                              // Output Port 0
        read_reg(8'h04);                              // Polarity Port 0
        read_reg(8'h06);                              // Configuration Port 0
        show_pins("pins after reset");

        // 2. write registers and read them back
        $display("--- write and read back");
        write_reg(8'h02, 8'h55);                      // Output Port 0   = 55
        write_reg(8'h03, 8'hC3);                      // Output Port 1   = C3
        read_reg(8'h02);
        read_reg(8'h03);

        //  3. make pins outputs
        $display("--- pins as outputs");
        write_reg(8'h06, 8'h00);                      // Config Port 0   = all outputs
        write_reg(8'h07, 8'h00);                      // Config Port 1   = all outputs
        show_pins("outputs driven");

        // 4. make pins inputs and drive them from outside
        $display("--- pins as inputs");
        write_reg(8'h06, 8'hFF);                      // all inputs again
        ext0_en = 8'hFF;  ext0 = 8'h3C;               // outside drives P0
        #300;
        read_reg(8'h00);                              // Input Port 0

        // 5. polarity inversion
        $display("--- polarity inversion");
        write_reg(8'h04, 8'h0F);                      // invert low nibble
        read_reg(8'h00);

        // 6. interrupt
        $display("--- interrupt");
        pulse_reset;
        show_pins("INT idle");
        ext0_en = 8'h08;  ext0 = 8'h00;               // P0.3 changes to 0
        show_pins("after input change");
        #700;
        read_reg(8'h00);                              // reading clears INT
        show_pins("after reading port");

        // 7. reset
        $display("--- reset");
        write_reg(8'h02, 8'h12);
        pulse_reset;
        read_reg(8'h02);                              // back to default FF

        #2000;
        $display("simulation runs successfully.");
        $finish;
    end

    // safety stop so the simulation can never hang
    initial begin
        #50_000_000;
        $display("simulation stopped by timeout.");
        $finish;
    end

endmodule
