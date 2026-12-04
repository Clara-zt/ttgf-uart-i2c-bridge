## How it works

This project bridges a logic-level UART host to a single-controller I2C bus. The
system clock is 10 MHz. The UART runs nominally at 115200 baud, 8N1, with no
flow control. The I2C controller implements Standard-mode signaling with
open-drain SCL and SDA and waits for clock stretching for up to about 1.64 ms
each time it needs SCL high. A busy-bus or stretch-timeout response releases
both lines.

The host sends one binary command and waits for the full response before the
next command. Command identifiers are ASCII bytes. Write data, returned status,
and read data are raw bytes. No newline is sent.

| Command | Host sends | I2C operation |
| --- | --- | --- |
| `S` | `53` | START or repeated START |
| `P` | `50` | STOP, or success if the bus is idle |
| `W` | `57 xx` | Write the byte `xx` and check the target's ACK |
| `R` | `52` | Read one byte and send ACK |
| `N` | `4E` | Read the final byte and send NACK |

The first response byte is `00` on success, `01` for target NACK, `02` for a
busy bus or clock timeout, `03` for an invalid command or sequence, and `04`
for a UART framing error. Successful `R` and `N` responses include one extra
byte containing the read data. After a target NACK, issue `P` to close the
transaction. The controller holds SCL low between UART commands while a
transaction is open. Finish with STOP to release the bus. If the UART host
disconnects mid-transaction, reset the bridge before starting a new transfer.

## How to test

Set the project clock to 10 MHz, apply active-low reset, and connect a UART host
and an I2C target. To read two bytes starting at register `10` on a target with
7-bit address `50`, send the following transactions in hex. Wait for the reply
after each table row.

| Send | Expect |
| --- | --- |
| `53` | `00` |
| `57 A0` | `00` |
| `57 10` | `00` |
| `53` | `00` |
| `57 A1` | `00` |
| `52` | `00` and the first register byte |
| `4E` | `00` and the second register byte |
| `50` | `00` |

## External hardware

- A logic-level UART adapter with compatible voltage levels and common ground.
- An I2C target and one pull-up per SCL/SDA line to a voltage supported by both
  the breakout board and the target.
- With the ETR demo board, configure the onboard RP2350 pins attached to the
  externally driven signals as inputs or high impedance.
