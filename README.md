# UART Transmitter in Verilog

A configurable UART serial transmitter built by **Laksh Ambani** as a solo RTL project. It combines a baud-rate generator, parity generator, parallel-in serial-out (PISO) register, and a finite-state machine to send an 8-bit byte over a single transmit line.

The project builds on my earlier single-cycle RISC-V processor work, with a focus on serial communication, modular RTL, clock enables, and self-checking verification as preparation for design verification work.

## Features

- Eight data bits, transmitted least significant bit first.
- Four selectable baud rates: 9,600, 19,200, 38,400, and 57,600 baud.
- Optional even or odd parity.
- One start bit and one stop bit; transmit line is high when idle.
- `busy` status and a one-clock `done` pulse after the complete stop interval.
- Data, baud selection, and parity configuration captured when a request is accepted.
- Active-high asynchronous reset, including transmission abort.
- A self-checking Icarus Verilog testbench with optional GTKWave output.

**Scope:** UART transmission only. A receiver, FIFO, and board-specific FPGA constraints are not included. Simulation has passed; physical FPGA operation has not been validated.

## Repository contents

| File | Purpose |
| --- | --- |
| [`main.v`](main.v) | `baudgen`, `parity_gen`, `piso`, and the `uart_tx` top-level FSM |
| [`tb_uart_tx.v`](tb_uart_tx.v) | Self-checking simulation and optional VCD generation |
| [`README.md`](README.md) | Architecture, interface, configuration, and simulation guide |

## Architecture

```mermaid
flowchart TD
    Inputs["Byte and configuration"] --> FSM["uart_tx FSM"]
    Inputs --> PISO["PISO register"]
    Inputs --> Parity["Parity generator"]
    Baud["Baud generator"] -->|clock enable| FSM
    FSM -->|load and shift| PISO
    PISO --> Select["Frame output selection"]
    Parity -->|captured parity| Select
    FSM -->|start, stop, and state| Select
    Select --> TX["tx"]
```

All sequential blocks run on `clk`. The baud generator supplies a clock-enable pulse; it does not create a separate clock domain. The FSM uses this pulse to advance after each bit interval.

### Modules

| Module | Responsibility |
| --- | --- |
| `baudgen` | Divides the system clock into bit intervals; restarts its counter when a frame is accepted |
| `parity_gen` | Combinational XOR-based even/odd parity calculation |
| `piso` | Captures the byte and shifts right once per data-bit interval |
| `uart_tx` | Captures configuration, controls the serializer, adds framing, and reports status |

The serializer handles only data bits. Framing and parity are controlled by the top-level FSM. Its `load` and `shift_en` interface replaces the earlier draft PISO interface.

## Top-level interface

Instantiate `uart_tx` from `main.v`. The integer parameter `CLK_FREQ` defaults to `50_000_000` Hz and must match the supplied clock.

| Signal | Direction | Width | Meaning |
| --- | --- | --- | --- |
| `clk` | Input | 1 | System clock; default configuration assumes 50 MHz |
| `reset` | Input | 1 | Active-high asynchronous reset; aborts an active frame |
| `send` | Input | 1 | Rising-edge request, sampled on `clk` |
| `data_in` | Input | 8 | Byte to transmit |
| `baud_sel` | Input | 2 | Baud-rate selection |
| `data_sel` | Input | 2 | Parity selection; data width remains eight bits |
| `tx` | Output | 1 | Serial transmit line, idle high |
| `busy` | Output | 1 | High throughout start, data, optional parity, and stop intervals |
| `done` | Output | 1 | One-clock pulse when the stop interval finishes |

Inputs must be synchronous to `clk`. An external button or asynchronous request needs synchronization before connecting to this interface. Apply reset before the first transmission.

### Baud selection

The divider uses integer truncation: `divisor = CLK_FREQ / requested_baud`. Each bit lasts exactly `divisor` system-clock cycles. The counter restarts at frame acceptance so the start bit receives a full interval.

| `baud_sel` | Requested baud | Clock cycles per bit at 50 MHz | Actual baud, approximately |
| --- | ---: | ---: | ---: |
| `00` | 9,600 | 5,208 | 9,600.61 |
| `01` | 19,200 | 2,604 | 19,201.23 |
| `10` | 38,400 | 1,302 | 38,402.46 |
| `11` | 57,600 | 868 | 57,603.69 |

For the default clock, divider error is approximately +0.0064%. The implementation clamps the divisor to a minimum of two cycles; choose a clock frequency that supports the required baud rates accurately.

### Parity selection

| `data_sel` | Mode | Parity value | Frame length |
| --- | --- | --- | ---: |
| `00` | No parity | No parity interval | 10 bits |
| `01` | Even parity | XOR of the eight data bits | 11 bits |
| `10` | Odd parity | Inverted XOR of the eight data bits | 11 bits |
| `11` | Reserved; treated as no parity | No parity interval | 10 bits |

Parity makes the total number of ones in the data plus parity bit even or odd. It can detect an odd number of bit errors; it does not correct errors or detect every possible error pattern.

## Frame format and FSM

| Interval | Value on `tx` | Duration |
| --- | --- | --- |
| Idle | `1` | Until a request is accepted |
| Start | `0` | One bit interval |
| Data | `data_in[0]` through `data_in[7]` | Eight bit intervals |
| Optional parity | Captured even/odd parity | One bit interval when enabled |
| Stop | `1` | One full bit interval |

For `8'hA5`, the data bits on the wire are `1, 0, 1, 0, 0, 1, 0, 1`. This byte contains four ones, so even parity is `0` and odd parity is `1`.

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> START: Accepted send edge
    START --> DATA: One bit interval
    DATA --> DATA: Next data bit
    DATA --> PARITY: Eight bits sent, parity enabled
    DATA --> STOP: Eight bits sent, parity disabled
    PARITY --> STOP: One bit interval
    STOP --> IDLE: Full stop interval, done pulse
```

Reset returns the FSM to `IDLE`, clears `done`, and releases `busy` from any active state.

### Request behavior

1. While `busy` is low, set `data_in`, `baud_sel`, and `data_sel` before a rising clock edge.
2. Raise `send` for at least one sampled clock edge. The transmitter captures the inputs and starts the start bit on the acceptance edge.
3. Lower `send` so a future rising edge can be detected. Holding `send` high does not repeatedly transmit.
4. Wait for `done` or for `busy` to fall before requesting another byte. A new request can be accepted on the clock immediately after completion.

Requests sampled while busy are discarded. A request raised while busy and held into idle is also discarded; lower it and generate a new rising edge. There is no pending-request buffer. Changing the byte or configuration during a frame does not affect that frame.

The default configuration sends 8N1 with `data_sel = 00`; use `01` for 8E1 or `10` for 8O1. Frame duration is `10 / actual_baud` seconds without parity or `11 / actual_baud` seconds with parity.

## Run the simulation

Install Icarus Verilog (`iverilog` and `vvp`) and optionally GTKWave. From the repository directory:

```sh
git clone https://github.com/Lakshhjain/uart.git
cd uart
iverilog -g2012 -Wall -s tb_uart_tx -o uart_tx_sim main.v tb_uart_tx.v
vvp uart_tx_sim
```

The design uses Verilog RTL; `-g2012` also enables the testbench's diagnostic system tasks. A successful run prints:

```text
PASS: 69 checked frames, 1024 parity cases, all baud/parity modes, busy requests, held send, input latching, reset in every active state, and consecutive requests.
```

Any mismatch or timeout calls `$fatal`. To record a waveform:

```sh
vvp uart_tx_sim +dump
gtkwave uart_tx.vcd
```

Waveform generation is optional because checking every frame at the real 50 MHz clock creates a larger trace. Useful signals are `tx`, `busy`, `done`, `dut.state`, `dut.baud_tick`, `dut.bit_count`, and `dut.serializer.shift_reg`.

### Verification coverage

- All four baud selections combined with all four parity selectors.
- Payloads `00`, `FF`, `A5`, and `01` for every configuration.
- Every system-clock sample of each checked frame, including exact bit lengths, LSB-first order, parity, and the full stop interval.
- All 256 bytes across all four parity selectors: 1,024 combinational parity checks.
- Input/configuration changes during a frame, requests while busy, held requests, and one-cycle completion pulses.
- Asynchronous reset during start, data, parity, and stop, followed by successful transmission.
- A new request accepted on the clock immediately after the previous frame completes.

These are simulation results, not a claim of formal verification, synthesis timing closure, or hardware testing.

## Learning outcomes and future work

This project connects FSM design, counters, nonblocking sequential assignments, combinational logic, serial framing, and testbench checking in a complete transmitter. Completing the top level also resolves the earlier PISO draft's syntax and signal-name issues and separates serialization from frame control.

Possible extensions include a UART receiver with oversampling, a transmit FIFO, SystemVerilog assertions and functional coverage, automated regression runs, and FPGA loopback testing with a USB-to-UART adapter.

## Author

**Laksh Ambani** � [GitHub](https://github.com/Lakshhjain) � [work.lakshh@gmail.com](mailto:work.lakshh@gmail.com)
