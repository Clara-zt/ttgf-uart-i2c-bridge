// SPDX-License-Identifier: Apache-2.0
`default_nettype none

module tt_um_uart_i2c_bridge (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
    localparam [2:0] OP_START     = 3'd0;
    localparam [2:0] OP_STOP      = 3'd1;
    localparam [2:0] OP_WRITE     = 3'd2;
    localparam [2:0] OP_READ_ACK  = 3'd3;
    localparam [2:0] OP_READ_NACK = 3'd4;
    localparam [2:0] OP_INVALID   = 3'd7;

    localparam [2:0] WAIT_COMMAND    = 3'd0;
    localparam [2:0] WAIT_WRITE_DATA = 3'd1;
    localparam [2:0] WAIT_I2C        = 3'd2;
    localparam [2:0] SEND_STATUS     = 3'd3;
    localparam [2:0] SEND_READ_DATA  = 3'd4;
    localparam [2:0] WAIT_UART_TX    = 3'd5;

    wire run_reset_n = ena & rst_n;
    wire [7:0] rx_data;
    wire rx_valid, rx_error;
    wire tx, tx_busy;
    reg [7:0] tx_data;
    reg tx_start;

    wire i2c_done, scl_low, sda_low;
    wire [1:0] i2c_status;
    wire [7:0] i2c_read_data;
    reg i2c_request;
    reg [2:0] operation;
    reg [7:0] write_data;

    reg [2:0] state;
    reg [2:0] response_status;
    reg send_read_data;
    reg [2:0] decoded_operation;
    wire tx_ready = !tx_busy && !tx_start;

    assign uo_out = {7'b0, tx | !run_reset_n};
    // Drive zero or release the pin. The external pull-ups supply logic high.
    assign uio_out = 8'b0;
    assign uio_oe = {6'b0, sda_low & run_reset_n, scl_low & run_reset_n};

    bridge_uart uart (
        .clk(clk), .rst_n(run_reset_n), .rx(ui_in[0]),
        .tx_start(tx_start), .tx_data(tx_data), .tx(tx), .tx_busy(tx_busy),
        .rx_data(rx_data), .rx_valid(rx_valid), .rx_error(rx_error)
    );

    i2c_master i2c (
        .clk(clk), .rst_n(run_reset_n), .request(i2c_request),
        .operation(operation), .write_data(write_data),
        .scl_in(uio_in[0]), .sda_in(uio_in[1]), .done(i2c_done),
        .status(i2c_status), .read_data(i2c_read_data),
        .scl_low(scl_low), .sda_low(sda_low)
    );

    always @* begin
        case (rx_data)
            8'h53: decoded_operation = OP_START;     // S
            8'h50: decoded_operation = OP_STOP;      // P
            8'h57: decoded_operation = OP_WRITE;     // W
            8'h52: decoded_operation = OP_READ_ACK;  // R
            8'h4e: decoded_operation = OP_READ_NACK; // N
            default: decoded_operation = OP_INVALID;
        endcase
    end

    always @(posedge clk) begin
        if (!run_reset_n) begin
            state <= WAIT_COMMAND;
            tx_data <= 8'b0;
            tx_start <= 1'b0;
            i2c_request <= 1'b0;
            operation <= OP_START;
            write_data <= 8'b0;
            response_status <= 3'b0;
            send_read_data <= 1'b0;
        end else begin
            tx_start <= 1'b0;
            i2c_request <= 1'b0;
            case (state)
                WAIT_COMMAND, WAIT_WRITE_DATA: begin
                    send_read_data <= 1'b0;
                    if (rx_error) begin
                        response_status <= 3'h4;
                        state <= SEND_STATUS;
                    end else if (rx_valid) begin
                        if (state == WAIT_WRITE_DATA) begin
                            write_data <= rx_data;
                            i2c_request <= 1'b1;
                            state <= WAIT_I2C;
                        end else if (decoded_operation == OP_INVALID) begin
                            response_status <= 3'h3;
                            state <= SEND_STATUS;
                        end else begin
                            operation <= decoded_operation;
                            if (decoded_operation == OP_WRITE) begin
                                state <= WAIT_WRITE_DATA;
                            end else begin
                                i2c_request <= 1'b1;
                                state <= WAIT_I2C;
                            end
                        end
                    end
                end
                WAIT_I2C: begin
                    if (i2c_done) begin
                        response_status <= {1'b0, i2c_status};
                        send_read_data <= (i2c_status == 2'b0) &&
                            (operation == OP_READ_ACK || operation == OP_READ_NACK);
                        state <= SEND_STATUS;
                    end
                end
                SEND_STATUS: begin
                    if (tx_ready) begin
                        tx_data <= {5'b0, response_status};
                        tx_start <= 1'b1;
                        state <= send_read_data ? SEND_READ_DATA : WAIT_UART_TX;
                    end
                end
                SEND_READ_DATA: begin
                    if (tx_ready) begin
                        tx_data <= i2c_read_data;
                        tx_start <= 1'b1;
                        state <= WAIT_UART_TX;
                    end
                end
                WAIT_UART_TX: begin
                    if (tx_ready)
                        state <= WAIT_COMMAND;
                end
                default: state <= WAIT_COMMAND;
            endcase
        end
    end

    wire _unused = &{1'b0, ui_in[7:1], uio_in[7:2]};
endmodule

`default_nettype wire
