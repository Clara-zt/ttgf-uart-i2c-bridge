# SPDX-License-Identifier: Apache-2.0
"""Send a write or a combined write/read transaction through the UART bridge."""

import argparse


class BridgeError(Exception):
    """A transaction failed at the UART or I2C interface."""


STATUS_ERRORS = {
    1: "I2C target returned NACK",
    2: "I2C bus busy or clock stretching timed out",
    3: "invalid bridge command or I2C sequence",
    4: "UART framing error",
}


def command(port, payload, read_byte=False):
    if port.write(payload) != len(payload):
        raise BridgeError("incomplete UART command write")
    reply = port.read(1)
    if not reply:
        raise BridgeError("timed out waiting for the bridge status")
    if reply[0]:
        detail = STATUS_ERRORS.get(reply[0], f"unknown status 0x{reply[0]:02X}")
        raise BridgeError(detail)
    if read_byte:
        data = port.read(1)
        if not data:
            raise BridgeError("timed out waiting for the I2C data byte")
        return data[0]


def transfer(port, address, write_data, read_count=0):
    result = bytearray()
    try:
        command(port, b"S")
        if write_data or not read_count:
            command(port, bytes((ord("W"), address << 1)))
            for byte in write_data:
                command(port, bytes((ord("W"), byte)))
        if read_count:
            if write_data:
                command(port, b"S")
            command(port, bytes((ord("W"), (address << 1) | 1)))
            for index in range(read_count):
                opcode = b"N" if index == read_count - 1 else b"R"
                result.append(command(port, opcode, read_byte=True))
    except (BridgeError, OSError, KeyboardInterrupt):
        # A target NACK leaves the bus active. Preserve the original error if STOP fails.
        try:
            command(port, b"P")
        except (BridgeError, OSError):
            pass
        raise
    command(port, b"P")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", help="serial port, for example COM5 or /dev/ttyUSB0")
    parser.add_argument("address", type=lambda value: int(value, 0), help="7-bit I2C address")
    subparsers = parser.add_subparsers(dest="mode", required=True)
    write = subparsers.add_parser("write", help="write one or more I2C data bytes")
    write.add_argument("data", type=lambda value: int(value, 0), nargs="+")
    read = subparsers.add_parser("read", help="read bytes, optionally after a register pointer write")
    read.add_argument("count", type=int)
    read.add_argument("--prefix", type=lambda value: int(value, 0), nargs="+", default=[])
    args = parser.parse_args()

    if not 0x08 <= args.address <= 0x77:
        parser.error("address must be a non-reserved 7-bit address from 0x08 to 0x77")
    values = args.data if args.mode == "write" else args.prefix
    if any(not 0 <= value <= 255 for value in values):
        parser.error("each data byte must be between 0 and 255")
    count = 0 if args.mode == "write" else args.count
    if args.mode == "read" and count < 1:
        parser.error("read count must be positive")

    try:
        import serial
    except ImportError:
        parser.exit(1, "Install pyserial with python -m pip install pyserial\n")

    try:
        with serial.Serial(args.port, 115200, timeout=0.5, write_timeout=0.5) as port:
            port.reset_input_buffer()
            result = transfer(port, args.address, bytes(values), count)
        print(result.hex(" ").upper() if count else "OK")
    except (BridgeError, OSError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
