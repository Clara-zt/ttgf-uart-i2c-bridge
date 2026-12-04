`timescale 1ns/1ps
`default_nettype none

module tb_bridge;
    localparam integer UART_BIT = 8700;
    localparam [7:0] CMD_START = 8'h53;
    localparam [7:0] CMD_STOP = 8'h50;
    localparam [7:0] CMD_WRITE = 8'h57;
    localparam [7:0] CMD_READ_ACK = 8'h52;
    localparam [7:0] CMD_READ_NACK = 8'h4e;
    localparam [7:0] STATUS_OK = 8'h00;
    localparam [7:0] STATUS_NACK = 8'h01;
    localparam [7:0] STATUS_BUS = 8'h02;
    localparam [7:0] STATUS_INVALID = 8'h03;
    localparam [7:0] STATUS_FRAME = 8'h04;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg ena = 1'b1;
    reg uart_rx = 1'b1;
    reg target_scl_low = 1'b0;
    reg target_sda_low = 1'b0;
    wire [7:0] uo_out;
    wire [7:0] uio_out;
    wire [7:0] uio_oe;
    tri1 scl;
    tri1 sda;

    always #50 clk = !clk;

    assign scl = uio_oe[0] ? uio_out[0] : 1'bz;
    assign sda = uio_oe[1] ? uio_out[1] : 1'bz;
    assign scl = target_scl_low ? 1'b0 : 1'bz;
    assign sda = target_sda_low ? 1'b0 : 1'bz;

    tt_um_uart_i2c_bridge dut (
        .ui_in({7'b0, uart_rx}), .uo_out(uo_out),
        .uio_in({6'b0, sda, scl}), .uio_out(uio_out), .uio_oe(uio_oe),
        .clk(clk), .rst_n(rst_n), .ena(ena)
    );

    always @(negedge clk) begin
        if (rst_n) begin
            if ((uio_out & uio_oe) !== 8'b0)
                $fatal(1, "Unexpected actively driven high or unknown I2C output");
            if (uio_oe[7:2] !== 6'b0 || uo_out[7:1] !== 7'b0)
                $fatal(1, "Unused pins changed");
        end
    end

    task automatic uart_send(input [7:0] data, input good_stop);
        integer bit_index;
        begin
            @(negedge clk);
            uart_rx = 1'b0;
            #UART_BIT;
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                uart_rx = data[bit_index];
                #UART_BIT;
            end
            uart_rx = good_stop;
            #UART_BIT;
            uart_rx = 1'b1;
        end
    endtask

    task automatic uart_expect(input [7:0] expected);
        reg [7:0] actual;
        integer bit_index;
        begin
            @(negedge uo_out[0]);
            #(UART_BIT / 2);
            if (uo_out[0] !== 1'b0)
                $fatal(1, "UART TX start bit not low");
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                #UART_BIT;
                actual[bit_index] = uo_out[0];
            end
            #UART_BIT;
            if (uo_out[0] !== 1'b1 || actual !== expected)
                $fatal(1, "UART received 0x%02h, expected 0x%02h; stop=%b", actual, expected, uo_out[0]);
        end
    endtask

    task automatic command(input [7:0] op, data, expected_status, expected_data);
        begin
            fork
                begin
                    uart_send(op, 1'b1);
                    if (op == CMD_WRITE)
                        uart_send(data, 1'b1);
                end
                begin
                    uart_expect(expected_status);
                    if ((op == CMD_READ_ACK || op == CMD_READ_NACK) && expected_status == STATUS_OK)
                        uart_expect(expected_data);
                end
            join
        end
    endtask

    task automatic expect_start;
        begin
            @(negedge sda);
            while (scl !== 1'b1)
                @(negedge sda);
        end
    endtask

    task automatic expect_stop;
        begin
            @(posedge sda);
            while (scl !== 1'b1)
                @(posedge sda);
        end
    endtask

    task automatic target_receive(input [7:0] expected, input ack);
        reg [7:0] actual;
        integer bit_index;
        begin
            for (bit_index = 7; bit_index >= 0; bit_index = bit_index - 1) begin
                @(posedge scl);
                #1 actual[bit_index] = sda;
                @(negedge scl);
            end
            if (actual !== expected)
                $fatal(1, "I2C target received 0x%02h, expected 0x%02h", actual, expected);
            target_sda_low = ack;
            @(posedge scl);
            #1;
            if (uio_oe[1] || sda !== !ack)
                $fatal(1, "I2C controller failed to release SDA for ACK/NACK");
            @(negedge scl);
            target_sda_low = 1'b0;
        end
    endtask

    task automatic target_send(input [7:0] data, input ack);
        integer bit_index;
        begin
            for (bit_index = 7; bit_index >= 0; bit_index = bit_index - 1) begin
                target_sda_low = !data[bit_index];
                @(posedge scl);
                @(negedge scl);
            end
            target_sda_low = 1'b0;
            @(posedge scl);
            #1;
            if (sda !== !ack)
                $fatal(1, "I2C target expected controller ACK=%b; SDA=%b", ack, sda);
            @(negedge scl);
        end
    endtask

    task automatic stretch_one_clock;
        begin
            target_scl_low = 1'b1;
            wait (uio_oe[0] === 1'b0);
            repeat (200) @(negedge clk);
            if (scl !== 1'b0 || uio_oe[0] !== 1'b0)
                $fatal(1, "I2C controller advanced while SCL was stretched");
            target_scl_low = 1'b0;
        end
    endtask

    initial begin
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        repeat (5) @(negedge clk);
        if (scl !== 1'b1 || sda !== 1'b1 || uo_out[0] !== 1'b1)
            $fatal(1, "Expected idle buses after reset");

        command(8'h3f, 0, STATUS_INVALID, 0);
        command(CMD_READ_NACK, 0, STATUS_INVALID, 0);
        fork
            uart_send(CMD_START, 1'b0);
            uart_expect(STATUS_FRAME);
        join
        if (scl !== 1'b1 || sda !== 1'b1)
            $fatal(1, "Invalid UART commands changed the I2C bus state");

        fork
            begin
                command(CMD_START, 0, STATUS_OK, 0);
                command(CMD_WRITE, 8'ha0, STATUS_OK, 0);
                command(CMD_WRITE, 8'h12, STATUS_OK, 0);
                command(CMD_START, 0, STATUS_OK, 0);
                command(CMD_WRITE, 8'ha1, STATUS_OK, 0);
                command(CMD_READ_ACK, 0, STATUS_OK, 8'h3c);
                command(CMD_READ_NACK, 0, STATUS_OK, 8'ha7);
                command(CMD_STOP, 0, STATUS_OK, 0);
            end
            begin
                expect_start();
                @(negedge scl);
                fork
                    stretch_one_clock();
                    target_receive(8'ha0, 1'b1);
                join
                target_receive(8'h12, 1'b1);
                expect_start();
                target_receive(8'ha1, 1'b1);
                target_send(8'h3c, 1'b1);
                target_send(8'ha7, 1'b0);
                expect_stop();
            end
        join

        fork
            begin
                command(CMD_START, 0, STATUS_OK, 0);
                command(CMD_WRITE, 8'hb4, STATUS_NACK, 0);
                command(CMD_STOP, 0, STATUS_OK, 0);
            end
            begin
                expect_start();
                target_receive(8'hb4, 1'b0);
                expect_stop();
            end
        join

        command(CMD_START, 0, STATUS_OK, 0);
        target_scl_low = 1'b1;
        command(CMD_WRITE, 8'h12, STATUS_BUS, 0);
        if (uio_oe[1:0] !== 2'b0)
            $fatal(1, "I2C controller did not release both lines after timeout");
        target_scl_low = 1'b0;
        repeat (5) @(negedge clk);
        fork
            begin
                command(CMD_START, 0, STATUS_OK, 0);
                command(CMD_STOP, 0, STATUS_OK, 0);
            end
            begin
                expect_start();
                expect_stop();
            end
        join

        if (uio_oe !== 8'b0 || scl !== 1'b1 || sda !== 1'b1)
            $fatal(1, "Expected released bus after STOP");
        $display("PASS UART-I2C bridge (read/write, repeated START, clock stretch, NACK, errors and recovery)");
        $finish;
    end

    initial begin
        #30000000;
        $fatal(1, "UART-I2C test timed out");
    end
endmodule

`default_nettype wire
