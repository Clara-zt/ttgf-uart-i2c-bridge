// SPDX-License-Identifier: Apache-2.0
`default_nettype none

module bridge_uart (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,
    input  wire       tx_start,
    input  wire [7:0] tx_data,
    output reg  [7:0] rx_data,
    output reg        rx_valid,
    output reg        rx_error,
    output wire       tx,
    output reg        tx_busy
);
    // At 10 MHz, 87 clocks per bit produce about 114,943 baud.
    localparam [6:0] BIT_COUNT_RELOAD = 7'd86;
    localparam [6:0] START_COUNT_RELOAD = 7'd42;

    localparam [2:0] RX_IDLE = 3'd0,
                     RX_START = 3'd1,
                     RX_DATA = 3'd2,
                     RX_STOP = 3'd3,
                     RX_WAIT_HIGH = 3'd4;

    (* async_reg = "true" *) reg rx_meta, rx_sync;
    reg [2:0] rx_state;
    reg [6:0] rx_count;
    reg [2:0] rx_bits_left;
    reg [7:0] rx_shift;

    reg [6:0] tx_count;
    reg [3:0] tx_bits_left;
    reg [8:0] tx_shift;

    assign tx = tx_busy ? tx_shift[0] : 1'b1;

    always @(posedge clk) begin
        if (!rst_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            rx_state <= RX_IDLE;
            rx_count <= 7'd0;
            rx_bits_left <= 3'd0;
            rx_shift <= 8'd0;
            rx_data <= 8'd0;
            rx_valid <= 1'b0;
            rx_error <= 1'b0;
        end else begin
            rx_valid <= 1'b0;
            rx_error <= 1'b0;

            if (rx_count != 0) begin
                rx_count <= rx_count - 1'b1;
            end else begin
                case (rx_state)
                    RX_IDLE: begin
                        if (!rx_sync) begin
                            rx_count <= START_COUNT_RELOAD;
                            rx_state <= RX_START;
                        end
                    end

                    RX_START: begin
                        if (!rx_sync) begin
                            rx_count <= BIT_COUNT_RELOAD;
                            rx_bits_left <= 3'd7;
                            rx_state <= RX_DATA;
                        end else begin
                            rx_state <= RX_IDLE;
                        end
                    end

                    RX_DATA: begin
                        rx_shift <= {rx_sync, rx_shift[7:1]};
                        rx_count <= BIT_COUNT_RELOAD;
                        rx_bits_left <= rx_bits_left - 1'b1;
                        if (rx_bits_left == 0) begin
                            rx_state <= RX_STOP;
                        end
                    end

                    RX_STOP: begin
                        if (rx_sync) begin
                            rx_data <= rx_shift;
                            rx_valid <= 1'b1;
                            rx_state <= RX_IDLE;
                        end else begin
                            rx_error <= 1'b1;
                            rx_state <= RX_WAIT_HIGH;
                        end
                    end

                    // Report a continuous break only once, until the line returns high.
                    RX_WAIT_HIGH: begin
                        if (rx_sync) begin
                            rx_state <= RX_IDLE;
                        end
                    end

                    default: rx_state <= RX_IDLE;
                endcase
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_busy <= 1'b0;
            tx_count <= 7'd0;
            tx_bits_left <= 4'd0;
            tx_shift <= 9'h1ff;
        end else if (!tx_busy) begin
            if (tx_start) begin
                tx_busy <= 1'b1;
                tx_count <= BIT_COUNT_RELOAD;
                tx_bits_left <= 4'd9;
                tx_shift <= {tx_data, 1'b0};
            end
        end else if (tx_count != 0) begin
            tx_count <= tx_count - 1'b1;
        end else if (tx_bits_left != 0) begin
            // Shift out the start bit and eight data bits, then let the 1 fill be the stop bit.
            tx_shift <= {1'b1, tx_shift[8:1]};
            tx_bits_left <= tx_bits_left - 1'b1;
            tx_count <= BIT_COUNT_RELOAD;
        end else begin
            tx_busy <= 1'b0;
        end
    end
endmodule

`default_nettype wire
