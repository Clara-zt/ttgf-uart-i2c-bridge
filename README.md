# UART → I²C Bridge

Tiny Tapeout GF180 (`gf180mcuD`) 的数字设计，目标 **1×1 tile**。用电脑或 MCU 的 UART 控制单主机 I²C 总线，支持读写、重复 START、ACK/NACK 和 clock stretching。

## 时钟和接线

设置 `clk` 为 **10 MHz**，用 `rst_n` 低电平复位。UART 为 **115200 baud、8N1**，每位 87 个系统时钟。I²C 采用 **Standard-mode**，字节内 SCL 约 **100 kHz**。串口命令间可能插入更长的低电平。

| Tiny Tapeout 引脚 | 接到 |
| --- | --- |
| `ui[0]` | USB-UART 的 TX |
| `uo[0]` | USB-UART 的 RX |
| `uio[0]` | I²C SCL |
| `uio[1]` | I²C SDA |
| GND | 串口适配器和 I²C 目标设备的共地 |

按表用跳线接线。SCL 和 SDA 都是开漏输出。两根线各接上拉，电压按 breakout 板和目标器件的 I/O 规格选定。UART 使用逻辑电平。使用 ETR 开发板时，项目配置可用 `mode = ASIC_MANUAL_INPUTS`、`uio_oe_pico = 0`、`clock_frequency = 10000000`。将接外部信号的输入 DIP 开关拨到关闭位置。[ETR 使用指南](https://tinytapeout.com/guides/get-started-demoboard-etr/) · [I²C 规范](https://www.nxp.com/docs/en/user-guide/UM10204.pdf)

## 读写寄存器

安装 `pyserial` 后，可在项目目录用下面的命令操作实际连接的目标设备。示例使用 `COM5` 和 7 位地址 `0x50`，按接线修改。

```powershell
python -m pip install pyserial
python tools/bridge.py COM5 0x50 write 0x10 0xA5
python tools/bridge.py COM5 0x50 read 2 --prefix 0x10
```

带 `--prefix` 的读命令先写寄存器指针，再发 repeated START，根据读出的字节数自动发送 ACK 和最后一个 NACK。完整的二进制 UART 命令、返回码和逐字节示例见 [docs/info.md](docs/info.md)。每次发一条命令并等待完整回复。一次事务结束时发 STOP。如果串口在事务中途断开，重置桥接模块后再开始下一笔事务。

## RTL 仿真和 GF180 构建

```sh
iverilog -g2012 -s tb_bridge -o bridge.vvp src/*.v test/tb_bridge.sv
vvp bridge.vvp
```

测试台通过真实的 UART 帧和模拟开漏 I²C 引脚验证事务，全部通过时打印 `PASS UART-I2C bridge`。GitHub Actions 可运行同一测试、构建 GDS、预检查和生成数据手册。

发布时以本目录作为 GitHub 仓库根目录，填写 `info.yaml` 的作者。GDS 工作流沿用 GF180 官方 Verilog 模板的 Action 版本 `ttgf26c`，以现场分配的批次指引确认最终提交配置。[GF180 官方模板](https://github.com/TinyTapeout/ttgf-verilog-template)
