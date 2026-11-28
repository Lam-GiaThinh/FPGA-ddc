%% golden_model.m
% Bit-exact fixed-point reference ("golden model") for the FPGA digital
% down-converter (DDC). Every integer this script produces is exactly what
% the SystemVerilog design must produce, sample for sample.
%
% Run design_fir.m first (it creates data/coeffs.hex).
%
% Signal chain (one sample per clock at fs = 100 MHz):
%   x[n] (12-bit) --> mixer with NCO cos / -sin --> 31-tap FIR --> keep 1 of 8
%
% Outputs written to data/:
%   nco_lut.hex       1024 lines, 16-bit sine table (read by nco.sv)
%   stimulus.hex      input samples, 12-bit (read by tb_ddc.sv)
%   expected_nco.hex  NCO outputs "cos -sin" per input sample (for tb_nco.sv)
%   expected.hex      DDC outputs "I Q" after decimation (compared by analyze.m)
%   golden.mat        all parameters and intermediate signals
%
% Uses only base MATLAB (no toolboxes). Needs MATLAB R2016b or newer.

clear; clc; close all;

%% ======================= Parameters =======================
% --- Rates and frequencies ---
fs    = 100e6;          % input sampling frequency (Hz)
D     = 8;              % decimation factor
fsOut = fs / D;         % output sampling frequency = 12.5 MHz
fNCO  = 10e6;           % NCO (local oscillator) frequency (Hz)

% Output record: 1024 samples to analyze + 32 warm-up samples so the
% FIR start-up transient can be thrown away in analyze.m
nOut    = 1024;
nWarm   = 32;
nOutAll = nOut + nWarm;          % 1056 decimated outputs
nIn     = nOutAll * D;           % 8448 input samples

% Coherent test tone: the output tone lands exactly on FFT bin 8 of a
% 1024-point FFT at 12.5 MHz, so the spectrum has no leakage.
fOut = 8 * fsOut / nOut;         % 97.65625 kHz (close to 100 kHz)
fIn  = fNCO + fOut;              % 10.09765625 MHz (close to 10.1 MHz)

% --- Bit widths (the hardware must use the same numbers) ---
inBits      = 12;   % input sample width (signed)
phaseBits   = 32;   % NCO phase accumulator width
lutAddrBits = 10;   % NCO table address width -> 1024 entries
lutBits     = 16;   % NCO table value width (signed)
mixShift    = 11;   % mixer: 12 x 16 = 28-bit product, >>> 11 -> 16 bits
coefBits    = 16;   % FIR coefficient width (Q1.15)
firFrac     = 15;   % FIR: accumulator >>> 15 -> back to 16 bits
outBits     = 16;   % output width (signed, saturated)

% --- Test signal ---
amp      = 0.9;     % tone amplitude as a fraction of full scale
noiseRms = 2;       % added noise, in LSB (least significant bits)
rng(1);             % fixed seed -> same stimulus every run

%% ======================= Folders =======================
scriptDir = fileparts(mfilename('fullpath'));
if isempty(scriptDir), scriptDir = pwd; end
dataDir = fullfile(scriptDir, '..', 'data');
coeffFile = fullfile(dataDir, 'coeffs.hex');
assert(exist(coeffFile, 'file') == 2, 'Run design_fir.m first: %s not found', coeffFile);

%% ======================= 1. Input stimulus =======================
n = (0:nIn-1).';                              % sample index (column)
xMax  = 2^(inBits-1) - 1;                     % 2047
xReal = amp * xMax * sin(2*pi*fIn*n/fs) + noiseRms * randn(nIn, 1);
x     = round(xReal);
x     = min(max(x, -2^(inBits-1)), xMax);     % clip to 12-bit range

%% ======================= 2. NCO =======================
% Phase accumulator: phase[n] = n * FCW (mod 2^32).
% The sample at index n uses the phase BEFORE the accumulator adds FCW.
FCW     = round(fNCO * 2^phaseBits / fs);     % frequency control word
fNCOact = FCW * fs / 2^phaseBits;             % frequency actually produced

lutSize = 2^lutAddrBits;                      % 1024
lutAmp  = 2^(lutBits-1) - 1;                  % 32767 (never -32768, so -sin is safe)
k       = (0:lutSize-1).';
lut     = round(lutAmp * sin(2*pi*k/lutSize)); % sine table

phase = mod(n * FCW, 2^phaseBits);            % exact in double (< 2^53)
addr  = floor(phase / 2^(phaseBits - lutAddrBits));   % top 10 bits
sinV  = lut(addr + 1);                                % sin(theta)
cosV  = lut(mod(addr + lutSize/4, lutSize) + 1);      % cos(theta) = sin(theta + 90 deg)
loI   = cosV;                                         % LO for I channel
loQ   = -sinV;                                        % LO for Q channel

%% ======================= 3. Mixer =======================
% 12-bit x 16-bit product, arithmetic shift right by 11 (floor), 16-bit result.
% floor(a / 2^k) on integers is exactly what ">>>" does in SystemVerilog.
mixI = floor(x .* loI / 2^mixShift);
mixQ = floor(x .* loQ / 2^mixShift);
assert(all(abs([mixI; mixQ]) < 2^(outBits-1)), 'Mixer output does not fit in 16 bits');

%% ======================= 4. FIR (31 taps) =======================
% y[n] = sum_k h[k] * mix[n-k], with mix[negative n] = 0 (registers reset to 0).
% Integer sums stay far below 2^53, so filter() is exact here.
h = readHexSigned(coeffFile, coefBits);
assert(numel(h) == 31, 'Expected 31 coefficients in coeffs.hex');

accI = filter(h, 1, mixI);
accQ = filter(h, 1, mixQ);
accBitsNeeded = ceil(log2(max(abs([accI; accQ])) + 1)) + 1;   % signed width actually used

firI = saturate(floor(accI / 2^firFrac), outBits);
firQ = saturate(floor(accQ / 2^firFrac), outBits);

%% ======================= 5. Decimate by 8 =======================
% Keep FIR outputs at n = 0, 8, 16, ... (n mod 8 == 0).
keep = (1:D:nIn).';
outI = firI(keep);
outQ = firQ(keep);
assert(numel(outI) == nOutAll);

%% ======================= 6. Write files =======================
writeHex(fullfile(dataDir, 'nco_lut.hex'),      lut,         lutBits);
writeHex(fullfile(dataDir, 'stimulus.hex'),     x,           inBits);
writeHex(fullfile(dataDir, 'expected_nco.hex'), [loI loQ],   lutBits);
writeHex(fullfile(dataDir, 'expected.hex'),     [outI outQ], outBits);

save(fullfile(dataDir, 'golden.mat'), ...
    'fs', 'D', 'fsOut', 'fNCO', 'fNCOact', 'FCW', 'fIn', 'fOut', ...
    'nIn', 'nOut', 'nWarm', 'nOutAll', ...
    'inBits', 'phaseBits', 'lutAddrBits', 'lutBits', 'mixShift', ...
    'coefBits', 'firFrac', 'outBits', ...
    'x', 'lut', 'loI', 'loQ', 'mixI', 'mixQ', 'h', 'firI', 'firQ', 'outI', 'outQ');

%% ======================= 7. Quick checks =======================
% Tone amplitude at the wanted frequency and at the mixer image, before and
% after the FIR (Hann-windowed DFT evaluated exactly at each frequency).
last    = (nIn-8191:nIn).';                    % last 8192 samples (skip start-up)
zMix    = mixI(last) + 1j*mixQ(last);
zFir    = firI(last) + 1j*firQ(last);
fImage  = -(2*fNCO + fOut);                    % image of the tone after mixing
rejMix  = 20*log10(toneAmp(zMix, fImage, fs) / toneAmp(zMix, fOut, fs));
rejFir  = 20*log10(toneAmp(zFir, fImage, fs) / toneAmp(zFir, fOut, fs));

fprintf('=== Golden model summary ===\n');
fprintf('NCO: FCW = %d, produces %.6f MHz\n', FCW, fNCOact/1e6);
fprintf('Input tone %.6f MHz -> output tone %.5f kHz\n', fIn/1e6, fOut/1e3);
fprintf('Samples: %d in, %d out (%d warm-up + %d analyzed)\n', nIn, nOutAll, nWarm, nOut);
fprintf('Largest mixer output: %d (limit %d)\n', max(abs([mixI; mixQ])), 2^(outBits-1)-1);
fprintf('FIR accumulator needs %d bits (signed); use at least that in fir.sv\n', accBitsNeeded);
fprintf('Largest DDC output: %d (limit %d)\n', max(abs([outI; outQ])), 2^(outBits-1)-1);
fprintf('Image vs. wanted tone: %.1f dB after mixer, %.1f dB after FIR\n', rejMix, rejFir);
fprintf('Wrote nco_lut.hex, stimulus.hex, expected_nco.hex, expected.hex, golden.mat\n');

%% ======================= 8. Plots =======================
figure('Name', 'Golden model spectra', 'Position', [100 100 900 700]);

subplot(2,2,1);
[f, P] = spectrumDb(x(last), fs);
plot(f/1e6, P); grid on; xlim([-50 50]); ylim([-120 5]);
title('1. Input x[n] (real)'); xlabel('Frequency (MHz)'); ylabel('dB rel. strongest tone');

subplot(2,2,2);
[f, P] = spectrumDb(zMix, fs);
plot(f/1e6, P); grid on; xlim([-50 50]); ylim([-120 5]);
title('2. After mixer (I + jQ)'); xlabel('Frequency (MHz)');

subplot(2,2,3);
[f, P] = spectrumDb(zFir, fs);
plot(f/1e6, P); grid on; xlim([-50 50]); ylim([-120 5]);
title('3. After FIR (I + jQ)'); xlabel('Frequency (MHz)'); ylabel('dB rel. strongest tone');

subplot(2,2,4);
zOut = outI(nWarm+1:end) + 1j*outQ(nWarm+1:end);
[f, P] = spectrumDb(zOut, fsOut);
plot(f/1e3, P); grid on; xlim([-fsOut/2 fsOut/2]/1e3); ylim([-120 5]);
title('4. DDC output, 12.5 MS/s (I + jQ)'); xlabel('Frequency (kHz)');

figure('Name', 'Golden model output (time)');
t = (0:nOut-1) / fsOut * 1e6;
plot(t, outI(nWarm+1:end), t, outQ(nWarm+1:end)); grid on;
xlabel('Time (\mus)'); ylabel('Integer value'); legend('I', 'Q');
title(sprintf('DDC output: %.2f kHz tone', fOut/1e3));

%% ======================= Local functions =======================
function v = readHexSigned(fname, bits)
% Read one hex value per line and convert from two's complement to signed.
    txt = strtrim(splitlines(fileread(fname)));
    txt = txt(~cellfun(@isempty, txt));
    u = hex2dec(txt);
    v = u - (u >= 2^(bits-1)) * 2^bits;
end

function writeHex(fname, cols, bits)
% Write each row of 'cols' as space-separated two's-complement hex values.
    nDigits = ceil(bits/4);
    u = mod(cols, 2^bits);                       % two's complement
    one = sprintf('%%0%dX', nDigits);            % e.g. '%04X'
    fmt = [strjoin(repmat({one}, 1, size(u, 2)), ' ') '\n'];
    fid = fopen(fname, 'w');
    fprintf(fid, fmt, u.');                      % row by row
    fclose(fid);
end

function y = saturate(v, bits)
% Clip to the signed range of 'bits' bits.
    y = min(max(v, -2^(bits-1)), 2^(bits-1) - 1);
end

function w = hannW(N)
% Hann window (written by hand: no toolbox needed).
    w = 0.5 - 0.5*cos(2*pi*(0:N-1).'/N);
end

function a = toneAmp(z, f0, fsLocal)
% Windowed DFT magnitude of z evaluated exactly at frequency f0.
    N = numel(z);
    a = abs(sum(z(:) .* hannW(N) .* exp(-1j*2*pi*f0*(0:N-1).'/fsLocal)));
end

function [f, P] = spectrumDb(z, fsLocal)
% Two-sided Hann-windowed spectrum in dB, relative to the strongest tone.
    N = numel(z);
    Z = fftshift(fft(z(:) .* hannW(N)));
    P = 20*log10(abs(Z) + eps);
    P = P - max(P);
    f = ((0:N-1).' - floor(N/2)) * fsLocal / N;
end