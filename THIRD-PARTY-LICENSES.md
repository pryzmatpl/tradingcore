# Third-party licences and tool boundary

TradingCore is GPL-3.0 as a whole; `fpga/` is Apache-2.0 (see `fpga/LICENSE`
and `fpga/NOTICE`).

No third-party EDA tool, foundry PDK, FPGA board bitstream database or model
weight file is redistributed in this tree. They are referenced or mounted at
build/run time and remain under their own upstream licences:

| Component                         | Role                                                                | Upstream / note                                                                                               |
| --------------------------------- | ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| OpenLane 2 / 3 Classic            | ASIC RTL-to-GDS flow                                                | https://github.com/The-OpenROAD-Project/OpenLane                                                              |
| OpenROAD / OpenSTA                | PnR, extraction, STA                                                | https://github.com/The-OpenROAD-Project/OpenROAD                                                              |
| IHP SG13G2 Open PDK               | open PDK used by the pre-silicon flows (not foundry sign-off)       | https://github.com/IHP-GmbH/IHP-Open-PDK                                                                      |
| Yosys                             | synthesis/formal front-end                                          | https://github.com/YosysHQ/yosys                                                                              |
| Icarus Verilog (`iverilog`/`vvp`) | RTL simulation evidence                                             | https://github.com/steveicarus/iverilog                                                                       |
| Verilator                         | RTL lint                                                            | https://github.com/verilator/verilator                                                                        |
| SymbiYosys + bitwuzla             | bounded formal proofs                                               | https://github.com/YosysHQ/sby , https://github.com/bitwuzla/bitwuzla                                         |
| Magic, KLayout, Netgen            | DRC/LVS/XOR checks                                                  | https://github.com/RTimothyEdwards/magic , https://www.klayout.de , https://github.com/RTimothyEdwards/netgen |
| nextpnr-xilinx / Project X-Ray    | FPGA place-and-route / bitstream database (build-time, not shipped) | https://github.com/YosysHQ/nextpnr , https://github.com/f4pga/prjxray                                         |
| openFPGALoader                    | JTAG programming for the AX7010 hardware run (not shipped)            | https://github.com/trabucayre/openFPGALoader                                                                  |
| openlane2 pinned Docker image     | pinned toolchain used by evidence scripts                           | `ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23`                                                              |

The pinned image is referenced by tag in `fpga/sim.sh` and `asic/sim.sh`;
no image or PDK is copied into this tree.
