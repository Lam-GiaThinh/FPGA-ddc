%% design_fir.m
% Designs the 31-tap low-pass FIR filter for the FPGA digital down-converter (DDC)
% and writes its 16-bit fixed-point coefficients to data/coeffs.hex.
%
% Method: windowed-sinc (ideal low-pass impulse response x Hamming window).
% Uses only base MATLAB (no Signal Processing Toolbox), so it also runs in
% GNU Octave and MATLAB Online.
%
% Outputs:
%   data/coeffs.hex  - 31 lines, 4-digit two's-complement hex (Q1.15 format)
%   data/coeffs.mat  - floating-point and fixed-point coefficients for golden_model.m
%   A figure comparing the floating-point and quantized frequency responses

clear; clc; close all;

%% ---------------- Design parameters ----------------
fs        = 100e6;   % input sampling frequency (Hz)
fc        = 2e6;     % cutoff frequency (Hz): passes 100 kHz, rejects 20.1 MHz
N         = 31;      % number of taps (odd -> symmetric, linear phase)
coeffBits = 16;      % coefficient width in hardware (signed)
fracBits  = coeffBits - 1;   % Q1.15: 1 sign bit, 15 fractional bits

%% ---------------- Floating-point design ----------------
M  = (N - 1) / 2;            % center tap index (0-based)
n  = 0:N-1;                  % tap index
x  = 2 * fc / fs * (n - M);  % argument of the sinc

% Ideal low-pass impulse response: h_ideal(n) = (2*fc/fs) * sinc(2*fc/fs*(n-M))
% sinc(x) = sin(pi*x)/(pi*x), with sinc(0) = 1 (written by hand: no toolbox)
h_sinc = ones(1, N);
nz = (x ~= 0);
h_sinc(nz) = sin(pi * x(nz)) ./ (pi * x(nz));
h_ideal = (2 * fc / fs) * h_sinc;

% Hamming window: w(n) = 0.54 - 0.46*cos(2*pi*n/(N-1))
w = 0.54 - 0.46 * cos(2 * pi * n / (N - 1));

h_float = h_ideal .* w;
h_float = h_float / sum(h_float);   % normalize DC gain to exactly 1

%% ---------------- Fixed-point quantization ----------------
scale   = 2^fracBits;               % 32768 for Q1.15
h_int   = round(h_float * scale);   % integers the FPGA will use
maxInt  = 2^(coeffBits-1) - 1;
minInt  = -2^(coeffBits-1);
assert(all(h_int <= maxInt & h_int >= minInt), 'Coefficient overflow');
h_fixed = h_int / scale;            % quantized values back as real numbers

%% ---------------- Frequency response (no freqz needed) ----------------
nfft = 8192;
f    = (0:nfft/2-1) * fs / nfft;           % 0 .. fs/2
Hf   = fft(h_float, nfft);  Hf = Hf(1:nfft/2);
Hq   = fft(h_fixed, nfft);  Hq = Hq(1:nfft/2);
magF = 20 * log10(abs(Hf) + eps);
magQ = 20 * log10(abs(Hq) + eps);

% Gain at the two frequencies the DDC cares about
gainAt = @(h, f0) 20 * log10(abs(sum(h .* exp(-1j * 2 * pi * f0 * n / fs))));
g_pass = gainAt(h_fixed, 100e3);     % wanted baseband tone
g_stop = gainAt(h_fixed, 20.1e6);    % unwanted mixer image

%% ---------------- Summary ----------------
fprintf('FIR design: %d taps, fc = %.1f MHz, fs = %.0f MHz\n', N, fc/1e6, fs/1e6);
fprintf('Gain at 100 kHz  : %6.2f dB (should be ~0 dB)\n', g_pass);
fprintf('Gain at 20.1 MHz : %6.2f dB (rejection of the mixer image)\n', g_stop);
fprintf('Sum of integer coefficients: %d (DC gain = %.5f)\n', sum(h_int), sum(h_int)/scale);
fprintf('Largest coefficient: %d of max %d\n', max(abs(h_int)), maxInt);

%% ---------------- Write output files ----------------
scriptDir = fileparts(mfilename('fullpath'));
if isempty(scriptDir), scriptDir = pwd; end
dataDir = fullfile(scriptDir, '..', 'data');
if ~exist(dataDir, 'dir'), mkdir(dataDir); end

% coeffs.hex: one coefficient per line, 16-bit two's complement, read by $readmemh
fid = fopen(fullfile(dataDir, 'coeffs.hex'), 'w');
for k = 1:N
    v = h_int(k);
    if v < 0, v = v + 2^coeffBits; end   % two's complement
    fprintf(fid, '%04X\n', v);
end
fclose(fid);

save(fullfile(dataDir, 'coeffs.mat'), 'h_float', 'h_int', 'h_fixed', ...
     'fs', 'fc', 'N', 'coeffBits', 'fracBits');
fprintf('Wrote %s\n', fullfile(dataDir, 'coeffs.hex'));

%% ---------------- Plots ----------------
figure('Name', 'FIR design');
subplot(2,1,1);
stem(n, h_int, 'filled');
grid on; xlabel('Tap index n'); ylabel('Integer value (Q1.15)');
title(sprintf('%d-tap FIR coefficients', N));

subplot(2,1,2);
plot(f/1e6, magF, 'LineWidth', 1.2); hold on;
plot(f/1e6, magQ, '--', 'LineWidth', 1.2);
xline(fc/1e6, ':', 'Cutoff');
xline(20.1, ':', '20.1 MHz image');
grid on; ylim([-100 5]);
xlabel('Frequency (MHz)'); ylabel('Magnitude (dB)');
legend('Floating-point', '16-bit quantized', 'Location', 'southwest');
title('Frequency response');