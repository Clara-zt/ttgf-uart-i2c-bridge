// SPDX-License-Identifier: Apache-2.0
`default_nettype none

module i2c_master (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       request,
    input  wire [2:0] operation,
    input  wire [7:0] write_data,
    input  wire       scl_in,
    input  wire       sda_in,
    output reg        done,
    output reg  [1:0] status,
    output reg  [7:0] read_data,
    output reg        scl_low,
    output reg        sda_low
);
    localparam [2:0] OP_START     = 3'd0,
                     OP_STOP      = 3'd1,
                     OP_WRITE     = 3'd2,
                     OP_READ_ACK  = 3'd3,
                     OP_READ_NACK = 3'd4;

    localparam [1:0] OK           = 2'd0,
                     NACK         = 2'd1,
                     BUS_ERROR    = 2'd2,
                     BAD_SEQUENCE = 2'd3;

    localparam [3:0] IDLE        = 4'd0,
                     START_LOW   = 4'd1,
                     START_WAIT  = 4'd2,
                     START_HIGH  = 4'd3,
                     START_HOLD  = 4'd4,
                     STOP_LOW    = 4'd5,
                     STOP_WAIT   = 4'd6,
                     STOP_HIGH   = 4'd7,
                     STOP_FREE   = 4'd8,
                     BIT_SETUP   = 4'd9,
                     BIT_LOW     = 4'd10,
                     BIT_WAIT    = 4'd11,
                     BIT_HIGH    = 4'd12,
                     BIT_HOLD    = 4'd13;

    // At 10 MHz, each complete data clock has at least 4.7 us low and
    // 5 us high. Count the high phase only once the pad reads high.
    localparam [13:0] HALF_PERIOD_END = 14'd49,
                      BIT_LOW_END     = 14'd46,
                      DATA_HOLD_END   = 14'd3;

    reg [3:0] state;
    reg [13:0] phase_count;
    reg active;
    reg reading;
    reg master_ack;
    reg [3:0] bit_index;
    (* async_reg = "true" *) reg scl_meta, scl_sync;
    (* async_reg = "true" *) reg sda_meta, sda_sync;

    always @(posedge clk) begin
        if (!rst_n) begin
            scl_meta <= 1'b1;
            scl_sync <= 1'b1;
            sda_meta <= 1'b1;
            sda_sync <= 1'b1;
        end else begin
            scl_meta <= scl_in;
            scl_sync <= scl_meta;
            sda_meta <= sda_in;
            sda_sync <= sda_meta;
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            state       <= IDLE;
            phase_count <= 14'd0;
            active      <= 1'b0;
            reading     <= 1'b0;
            master_ack  <= 1'b0;
            bit_index   <= 4'd0;
            scl_low     <= 1'b0;
            sda_low     <= 1'b0;
            done        <= 1'b0;
            status      <= OK;
            read_data   <= 8'd0;
        end else begin
            done <= 1'b0;
            phase_count <= phase_count + 1'b1;

            case (state)
                IDLE: begin
                    phase_count <= 14'd0;
                    if (request) begin
                        status <= OK;
                        case (operation)
                            OP_START: begin
                                sda_low <= 1'b0;
                                state <= active ? START_LOW : START_WAIT;
                            end
                            OP_STOP: begin
                                if (active) begin
                                    sda_low <= 1'b1;
                                    state <= STOP_LOW;
                                end else begin
                                    done <= 1'b1;
                                end
                            end
                            OP_WRITE, OP_READ_ACK, OP_READ_NACK: begin
                                if (active) begin
                                    bit_index <= 4'd0;
                                    reading <= (operation != OP_WRITE);
                                    master_ack <= (operation == OP_READ_ACK);
                                    read_data <= write_data;
                                    state <= BIT_SETUP;
                                end else begin
                                    status <= BAD_SEQUENCE;
                                    done <= 1'b1;
                                end
                            end
                            default: begin
                                status <= BAD_SEQUENCE;
                                done <= 1'b1;
                            end
                        endcase
                    end
                end

                START_LOW, STOP_LOW, BIT_LOW: begin
                    if (phase_count == (state == BIT_LOW ? BIT_LOW_END : HALF_PERIOD_END)) begin
                        scl_low <= 1'b0;
                        phase_count <= 14'd0;
                        case (state)
                            START_LOW: state <= START_WAIT;
                            STOP_LOW:  state <= STOP_WAIT;
                            default:   state <= BIT_WAIT;
                        endcase
                    end
                end

                START_WAIT, STOP_WAIT, BIT_WAIT: begin
                    if (scl_sync && ((state != START_WAIT) || sda_sync)) begin
                        phase_count <= 14'd0;
                        case (state)
                            START_WAIT: state <= START_HIGH;
                            STOP_WAIT:  state <= STOP_HIGH;
                            default:    state <= BIT_HIGH;
                        endcase
                    end else if (&phase_count) begin
                        // Release both lines after about 1.64 ms of waiting.
                        scl_low <= 1'b0;
                        sda_low <= 1'b0;
                        active <= 1'b0;
                        status <= BUS_ERROR;
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end

                START_HIGH: begin
                    if (phase_count == HALF_PERIOD_END) begin
                        sda_low <= 1'b1;
                        phase_count <= 14'd0;
                        state <= START_HOLD;
                    end
                end

                START_HOLD: begin
                    if (phase_count == HALF_PERIOD_END) begin
                        scl_low <= 1'b1;
                        active <= 1'b1;
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end

                STOP_HIGH: begin
                    if (phase_count == HALF_PERIOD_END) begin
                        sda_low <= 1'b0;
                        phase_count <= 14'd0;
                        state <= STOP_FREE;
                    end
                end

                STOP_FREE: begin
                    if (phase_count == HALF_PERIOD_END) begin
                        active <= 1'b0;
                        status <= (scl_sync && sda_sync) ? OK : BUS_ERROR;
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end

                BIT_SETUP: begin
                    sda_low <= (bit_index == 4'd8) ? master_ack : (!reading && !read_data[7]);
                    phase_count <= 14'd0;
                    state <= BIT_LOW;
                end

                BIT_HIGH: begin
                    if (phase_count == HALF_PERIOD_END) begin
                        if (bit_index != 4'd8) begin
                            // The same shift register stages transmit and receive data.
                            read_data <= {read_data[6:0], sda_sync};
                        end else if (!reading) begin
                            status <= sda_sync ? NACK : OK;
                        end
                        scl_low <= 1'b1;
                        phase_count <= 14'd0;
                        state <= BIT_HOLD;
                    end
                end

                BIT_HOLD: begin
                    if (phase_count == DATA_HOLD_END) begin
                        if (bit_index == 4'd8) begin
                            sda_low <= 1'b0;
                            done <= 1'b1;
                            state <= IDLE;
                        end else begin
                            bit_index <= bit_index + 1'b1;
                            state <= BIT_SETUP;
                        end
                    end
                end

                default: begin
                    scl_low <= 1'b0;
                    sda_low <= 1'b0;
                    active <= 1'b0;
                    status <= BUS_ERROR;
                    done <= 1'b1;
                    state <= IDLE;
                end
            endcase
        end
    end
endmodule

`default_nettype wire
