# ENGS 128 Final Project Submission

Processor-controlled real-time FPGA audio effects processor for the Zybo Z7-20.

The project extends the Lab 3 streaming audio DSP system with a Zynq PS control interface and a custom PL audio effects block. The processor runs a Vitis UART menu and writes AXI Lite registers. The programmable logic performs real-time AXI Stream audio processing with selectable FIR filters, distortion/gain, BRAM-backed echo, and tremolo.

## Folders

- `hw/`: Vivado design sources for the final audio effects system.
- `hw/bd/`: Final Vivado block design files.
- `hw/constraints/`: Zybo Z7-20 XDC constraints used for the final implementation.
- `hw/ip/`: Xilinx IP configuration and memory initialization files used by the FIR filters and DDS lookup table.
- `tb/`: VHDL simulation/testbench sources, including the self-checking final effects-wrapper testbench.
- `sdk/`: Vitis C application sources for codec setup, DDS control, and AXI Lite effect-register control.
- `report/`: Final report LaTeX source and report figures.
- `diagrams/`: Netlistsvg JSON/SVG/PNG sources for custom paper-design block diagrams.

## Key Hardware Files

- `hw/effect_control_axi.vhd`: AXI Lite register block controlled by the Zynq processor. It exports FIR enable/select, effect enable/select, gain, clip threshold, delay length, wet mix, and feedback/tremolo-rate fields.
- `hw/axis_audio_effects_wrapper.vhd`: Main custom final-project DSP block. It implements passthrough, distortion/gain, BRAM echo, and tremolo while preserving AXI Stream handshakes and `tlast`.
- `hw/axis_fir_wrapper.vhd`: Stereo selectable FIR wrapper with low-pass, high-pass, band-pass, and band-stop modes.
- `hw/axis_i2s_wrapper.vhd`: I2S/AXI wrapper with DDS versus live-audio source select.
- `hw/axi_dds.vhd`, `hw/axi_dds_S00_AXI.vhd`, `hw/dds_controller.vhd`: AXI-controlled DDS source for deterministic test tones.
- `hw/audio_passthrough_bd_wrapper.v`: Generated top-level wrapper for the final block design.
- `hw/bd/audio_passthrough_bd.bd`: Final Vivado block design.
- `hw/constraints/constraints.xdc`: Board constraints. In the final design, `SW3` selects DDS or live codec input.

## Key Software Files

- `sdk/main.c`: Vitis application entry point. It initializes the codec, exposes the UART menu, controls DDS phase increments, and writes the final-project AXI Lite effect registers.
- `sdk/audio/`, `sdk/iic/`, `sdk/intc/`: Codec, IIC, and interrupt support code reused from the lab infrastructure and adapted for the final project.

## Simulation

- `tb/tb_axis_audio_effects_wrapper.vhd`: Self-checking behavioral testbench for the custom effects wrapper.

The simulation checks passthrough, distortion clipping, BRAM echo delay behavior, tremolo modulation, AXI Stream handshaking, and `tlast` preservation.

## Report

- `report/main.tex`: Final report LaTeX source.
- `report/figures/`: Report figures, including paper-design diagrams, waveform annotation, Vivado screenshots, timing, and utilization.

## Hardware Summary

The final implemented design met timing and was tested on hardware. The Zynq PS controls effects through AXI Lite while PL processes the audio stream in real time. DDS and live codec input both work, FIR filters are processor-controlled, and the final BRAM-backed echo produces a clearly audible delay.
