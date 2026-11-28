# FPGA Digital Down-Converter (DDC)

A digital down-converter written in SystemVerilog for an Intel Cyclone IV E FPGA.
It shifts a 10 MHz band to baseband, filters it, and lowers the sample rate from
100 MS/s to 12.5 MS/s. Every output sample is verified **bit-exact** against a
MATLAB fixed-point golden model.

| | |
|---|---|
| **Verification** | 0 mismatches over 1,056 I/Q outputs (ModelSim, self-checking testbenches) |
| **Spectral performance** | 51.2 dB SFDR, 61.4 dB SNR, 50.8 dB SINAD |
| **Timing** | Fmax 126 MHz on EP4CE115F29C7 (target 100 MHz), up from 44 MHz in version 1 |
| **Tools** | SystemVerilog, MATLAB, ModelSim, Intel Quartus Prime Lite 20.1 |

---

## Block diagram

```mermaid
flowchart LR
    X["din<br/>12-bit, 100 MS/s"] --> DLY["2-clock<br/>delay"]
    DLY --> MI(("×"))
    DLY --> MQ(("×"))
    NCO["NCO<br/>32-bit phase<br/>1024 x 16 sine table"] -- "cos" --> MI
    NCO -- "−sin" --> MQ
    MI --> FI["31-tap FIR<br/>low-pass, 2 MHz"]
    MQ --> FQ["31-tap FIR<br/>low-pass, 2 MHz"]
    FI --> DEC["Decimate<br/>by 8"]
    FQ --> DEC
    DEC --> Y["I/Q out<br/>16-bit, 12.5 MS/s"]
```

| Block | What it does | Key parameters |
|---|---|---|
| NCO (numerically controlled oscillator) | Makes the cos and −sin local oscillator | 32-bit phase accumulator, FCW = 429,496,730 (10 MHz), 10-bit table address |
| Mixer | Multiplies the input by cos and −sin | 12 × 16-bit product, `>>> 11` to 16 bits |
| FIR (finite impulse response) filter | Removes the mixer image at −20.1 MHz | 31 taps, Hamming window, cutoff 2 MHz, Q1.15 coefficients |
| Decimator | Keeps 1 of every 8 samples | 100 → 12.5 MS/s |

---

## Results

### 1. Bit-exact verification

Test input: a 10.0977 MHz tone at 0.9 of full scale plus 2 LSB RMS noise, 8,448 samples.

| Testbench | Checks | Result |
|---|---|---|
| `tb_nco` | 8,448 cos / −sin samples vs. MATLAB | PASS |
| `tb_fir` | impulse, positive step, negative step (saturation) | PASS, 120 / 120 |
| `tb_ddc` | full chain, 1,056 I/Q outputs vs. MATLAB | PASS, 0 mismatches |

**NCO:** cos and −sin outputs, 90° apart, at 10 MHz

![NCO waveform](docs/wave_nco.png)

**FIR:** impulse response, then saturation on the positive and negative steps

![FIR waveform](docs/wave_fir.png)

**Full DDC:** 10.1 MHz input in, 97.7 kHz I/Q out (Q lags I by 90°)

![DDC waveform](docs/wave_ddc.png)

### 2. Spectral performance (measured on the hardware output by `analyze.m`)

| Metric | Value | Note |
|---|---|---|
| Output tone | 97.656 kHz, −6.94 dBFS | lands on FFT bin 8 of 1024 (coherent sampling) |
| SFDR (spurious-free dynamic range) | **51.2 dB** | largest spur at +4.90 MHz: the mixer image folded by decimation; matches the FIR's 51 dB stopband |
| SNR (signal-to-noise ratio) | **61.4 dB** | spurs and DC excluded |
| SINAD (signal-to-noise and distortion) | 50.8 dB | |
| Mirror image | −63.3 dBc at −97.66 kHz | caused by NCO phase truncation (see below) |
| DC offset | −81.5 dBc | from floor rounding |

![Output spectrum](docs/ddc_spectrum.png)

![Hardware vs. golden model](docs/ddc_hw_vs_golden.png)

![I/Q constellation](docs/ddc_constellation.png)

### 3. Synthesis: version 1 vs. version 2 (Quartus Prime Lite, EP4CE115F29C7)

| | Version 1 (direct-form FIR) | Version 2 (pipelined transposed FIR) |
|---|---|---|
| **Fmax** (slow 1200 mV 85 °C) | 44.16 MHz ❌ | **126.06 MHz** ✅ |
| Logic elements | 9,700 | **3,498** (−64%) |
| Registers | 1,095 | 3,334 |
| Memory bits | 0 | 32,768 |
| Embedded multipliers (9-bit) | 4 | 68 |
| Latency | 4 clocks | 7 clocks |

**What limited version 1:** the FIR added all 31 products in a single clock, so the
critical path ran through a 31-deep adder chain (about 22.6 ns, slack −12.6 ns).
Quartus also built the 62 constant multipliers and the 1024-entry sine table from
logic cells.

**What changed in version 2:**
1. **Transposed-form FIR with pipeline registers.** Each register now does one add per clock:
   `z[k] <= z[k+1] + h[k]*x`. Integer math is exact, so the output is unchanged bit for bit.
2. **`(* multstyle = "dsp" *)`** moves the multipliers into embedded multiplier blocks.
3. **No reset on the sine-table read register**, so Quartus places the table in M9K RAM.
   (A synchronous reset on that register blocked RAM inference.)

Both versions produce an identical `output.hex`. The version 1 files are kept in `rtl_v1/`.

---

## Spur analysis: NCO phase truncation

The NCO uses only the top 10 of its 32 phase bits to address the sine table. The
dropped bits create a periodic phase error, which shows up as a mirror spur at
−97.66 kHz. Re-running the golden model with a larger table confirms the cause:

| Table address bits | Table size | Mirror spur |
|---|---|---|
| 10 (this design) | 1,024 | −63.5 dBc |
| 12 | 4,096 | −74.1 dBc |
| 14 | 16,384 | −83.9 dBc |

About 10 dB of improvement per 2 extra address bits, at the cost of 4× the table memory.

---

## How to run

Requires MATLAB, ModelSim (Intel FPGA edition), and Quartus Prime Lite.

| Step | Where | Command | Output |
|---|---|---|---|
| 1. Design the FIR | MATLAB, in `matlab/` | `design_fir` | `data/coeffs.hex` |
| 2. Golden model + test data | MATLAB, in `matlab/` | `golden_model` | `data/*.hex`, `golden.mat` |
| 3. Simulate | ModelSim, in `sim/` | `do run_nco.do`, `do run_fir.do`, `do run_ddc.do` | PASS lines, `data/output.hex` |
| 4. Analyze | MATLAB, in `matlab/` | `analyze` | `docs/results.txt`, 3 figures |
| 5. Synthesize | Quartus, open `quartus/ddc.qpf` | Processing → Start Compilation | Fmax, resource report |

Before step 5, copy `data/nco_lut.hex` and `data/coeffs.hex` into `quartus/`
(Quartus reads `$readmemh` files from the project folder).

---

## Repository structure

```
├── matlab/        design_fir.m, golden_model.m, analyze.m
├── data/          coefficients, sine table, stimulus, expected and hardware outputs (.hex)
├── rtl/           nco.sv, mixer.sv, fir.sv, decimator.sv, ddc_top.sv   (version 2)
├── rtl_v1/        version 1 (direct-form FIR), kept for comparison
├── tb/            tb_nco.sv, tb_fir.sv, tb_ddc.sv
├── sim/           ModelSim scripts: run_nco.do, run_fir.do, run_ddc.do
├── quartus/       ddc.qpf, ddc_top.qsf, ddc_top.sdc
└── docs/          figures and results.txt
```

## Fixed-point formats

| Signal | Width | Format |
|---|---|---|
| Input `din` | 12-bit signed | integer, ±2047 |
| NCO table | 16-bit signed | Q1.15, ±32767 |
| Mixer output | 16-bit signed | `floor(din × lo / 2^11)` |
| FIR coefficients | 16-bit signed | Q1.15, sum = 32,770 (≈ 0 dB DC gain) |
| FIR accumulator | 40-bit signed | 30 bits actually used |
| Output `i_out`, `q_out` | 16-bit signed | `floor(acc / 2^15)`, saturated |

All rounding is `floor` (arithmetic shift `>>>`) in both RTL and MATLAB, which is what makes bit-exact comparison possible.

## Possible next steps

- Longer FIR or Blackman window to push SFDR above 51 dB
- 12- or 14-bit NCO table address (−74 / −84 dBc mirror spur)
- CIC (cascaded integrator-comb) filter for higher decimation ratios
- Run on a DE2-115 board with an ADC (analog-to-digital converter) input
