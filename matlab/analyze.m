%% analyze.m
% Analyzes the hardware output of the FPGA digital down-converter (DDC).
%
% Run AFTER:
%   1. design_fir.m and golden_model.m (MATLAB)
%   2. tb_ddc.sv in ModelSim (writes data/output.hex)
%
% What it does:
%   1. Reads data/output.hex (hardware) and data/expected.hex (golden model)
%      and counts mismatched samples -> should be 0 (bit-exact)
%   2. Drops the FIR start-up (nWarm samples) and analyzes 1024 output samples
%   3. Measures, from the HARDWARE output:
%        - tone frequency and level (dBFS = dB relative to full scale)
%        - SFDR  (spurious-free dynamic range): tone vs. largest other spur
%        - SNR   (signal-to-noise ratio): tone vs. noise, spurs and DC excluded
%        - SINAD (signal-to-noise-and-distortion): tone vs. noise + spurs
%        - DC offset
%   4. Saves three figures (PNG) and a results.txt file in docs/
%
% Uses only base MATLAB (no toolboxes).

clear; clc; close all;

%% ======================= Folders and data =======================
scriptDir = fileparts(mfilename('fullpath'));
if isempty(scriptDir), scriptDir = pwd; end
dataDir = fullfile(scriptDir, '..', 'data');
docsDir = fullfile(scriptDir, '..', 'docs');
if ~exist(docsDir, 'dir'), mkdir(docsDir); end

hwFile  = fullfile(dataDir, 'output.hex');
expFile = fullfile(dataDir, 'expected.hex');
assert(exist(hwFile, 'file') == 2, ...
    'output.hex not found. Run tb_ddc.sv in ModelSim first, then copy data/output.hex here.');

G = load(fullfile(dataDir, 'golden.mat'));    % parameters from golden_model.m
fsOut   = G.fsOut;       % output sampling frequency (12.5 MHz)
fOut    = G.fOut;        % expected output tone (97.65625 kHz)
nWarm   = G.nWarm;       % FIR start-up samples to drop
nOut    = G.nOut;        % samples analyzed (1024)
nOutAll = G.nOutAll;     % total output samples (1056)
fullScale = 2^(G.outBits - 1) - 1;            % 32767

hw  = readHexPairs(hwFile,  G.outBits);       % [I Q] from the hardware
ref = readHexPairs(expFile, G.outBits);       % [I Q] from the golden model

%% ======================= 1. Bit-exact check =======================
assert(size(hw, 1) == nOutAll, ...
    'output.hex has %d samples, expected %d. Did the simulation finish?', size(hw, 1), nOutAll);

badRows   = find(any(hw ~= ref, 2));
nMismatch = numel(badRows);
maxErr    = max(abs(hw(:) - ref(:)));

%% ======================= 2. Signal to analyze =======================
seg = (nWarm + 1 : nWarm + nOut).';           % skip the FIR start-up
z   = hw(seg, 1) + 1j * hw(seg, 2);           % complex baseband signal I + jQ
N   = numel(z);

% 4-term Blackman-Harris window: side lobes below -92 dB, so a strong tone
% does not hide weak spurs. Main lobe is +-4 bins wide.
w        = blackmanHarris(N);
cohGain  = sum(w);                            % amplitude correction
lobeBins = 4;

%% ======================= 3. Spectrum and metrics =======================
% --- Power-based metrics (SNR, SINAD) from the N-point FFT ---
X  = fft(z .* w);
p  = abs(X).^2;                               % power in each bin
k  = (0:N-1).';                               % bin index
fk = k * fsOut / N;  fk(fk >= fsOut/2) = fk(fk >= fsOut/2) - fsOut;   % bin frequency, -fs/2..fs/2

kTone = mod(round(fOut / fsOut * N), N);      % expected tone bin (8)
toneMask = binMask(kTone, lobeBins, N);
dcMask   = binMask(0,     lobeBins, N);

% Accurate peak heights for SFDR: zero-padded FFT (interpolated spectrum)
pad = 16;
Xz  = fft(z .* w, pad * N);
Az  = abs(Xz) / cohGain;                      % amplitude of a complex tone
kz  = (0:pad*N-1).';
fz  = kz * fsOut / (pad*N);  fz(fz >= fsOut/2) = fz(fz >= fsOut/2) - fsOut;

lobeHz   = lobeBins * fsOut / N;
nearTone = abs(fz - fOut) <= lobeHz;
nearDC   = abs(fz) <= lobeHz;

[toneAmp, iT] = max(Az .* nearTone);
fToneMeas     = fz(iT);
[spurAmp, iS] = max(Az .* ~(nearTone | nearDC));
fSpur         = fz(iS);

kSpur     = mod(round(fSpur / fsOut * N), N);
spurMask  = binMask(kSpur, lobeBins, N);
noiseMask = ~(toneMask | dcMask | spurMask);

Ptone  = sum(p(toneMask));
Pspur  = sum(p(spurMask));
Pnoise = sum(p(noiseMask)) * N / nnz(noiseMask);   % add back the excluded bins

toneDbfs = 20*log10(toneAmp / fullScale);
SFDR     = 20*log10(toneAmp / spurAmp);
SNR      = 10*log10(Ptone / Pnoise);
SINAD    = 10*log10(Ptone / (Pnoise + Pspur));
dcI      = mean(hw(seg, 1));
dcQ      = mean(hw(seg, 2));
dcDbc    = 20*log10(abs(dcI + 1j*dcQ) / toneAmp);

% Mirror image at -fOut: shows how "pure" the complex I/Q signal is.
% Here it comes mainly from NCO phase truncation (10-bit table address).
[mirAmp, iM] = max(Az .* (abs(fz + fOut) <= lobeHz));
fMirror      = fz(iM);
mirrorDbc    = 20*log10(mirAmp / toneAmp);

%% ======================= 4. Report =======================
lines = {
    '=== DDC hardware results ==='
    sprintf('Bit-exact check   : %d of %d samples differ (largest error %d LSB)', ...
            nMismatch, nOutAll, maxErr)
    sprintf('Samples analyzed  : %d at %.1f MS/s (first %d dropped as FIR start-up)', ...
            N, fsOut/1e6, nWarm)
    sprintf('Tone              : %.3f kHz (expected %.3f kHz), %.2f dBFS', ...
            fToneMeas/1e3, fOut/1e3, toneDbfs)
    sprintf('SFDR              : %.1f dB (largest spur at %+.1f kHz, DC excluded)', ...
            SFDR, fSpur/1e3)
    sprintf('SNR               : %.1f dB (spur and DC excluded)', SNR)
    sprintf('SINAD             : %.1f dB (noise + spur)', SINAD)
    sprintf('Mirror image      : %.1f dBc at %+.3f kHz (mostly NCO phase truncation)', ...
            mirrorDbc, fMirror/1e3)
    sprintf('DC offset         : I = %.2f, Q = %.2f LSB (%.1f dBc)', dcI, dcQ, dcDbc)
    };
if nMismatch == 0
    lines{end+1} = 'RESULT: PASS - hardware output matches the golden model bit for bit';
else
    lines{end+1} = sprintf('RESULT: FAIL - first mismatch at output %d', badRows(1) - 1);
end

fprintf('%s\n', lines{:});
fid = fopen(fullfile(docsDir, 'results.txt'), 'w');
fprintf(fid, '%s\n', lines{:});
fclose(fid);

%% ======================= 5. Figures =======================
% --- Figure 1: spectrum of the hardware output ---
f1 = figure('Name', 'DDC output spectrum', 'Position', [80 80 900 500]);
[fzs, order] = sort(fz);
Pdb = 20*log10(Az(order) / fullScale + 1e-12);
plot(fzs/1e3, Pdb, 'LineWidth', 1); hold on; grid on;
plot(fToneMeas/1e3, toneDbfs, 'v', 'MarkerSize', 8, 'LineWidth', 1.5);
plot(fSpur/1e3, 20*log10(spurAmp/fullScale), 'v', 'MarkerSize', 8, 'LineWidth', 1.5);
plot(fMirror/1e3, 20*log10(mirAmp/fullScale), 'v', 'MarkerSize', 8, 'LineWidth', 1.5);
text(fToneMeas/1e3 + 150, toneDbfs, sprintf('Tone %.2f kHz, %.1f dBFS', fToneMeas/1e3, toneDbfs));
text(fSpur/1e3 - 2400, 20*log10(spurAmp/fullScale) + 6, ...
     sprintf('Largest spur %+.0f kHz (SFDR %.1f dB)', fSpur/1e3, SFDR));
text(fMirror/1e3 - 3300, 20*log10(mirAmp/fullScale), ...
     sprintf('Mirror %+.1f kHz (%.1f dBc)', fMirror/1e3, mirrorDbc));
xlim([-fsOut/2 fsOut/2] / 1e3); ylim([-150 5]);
xlabel('Frequency (kHz)'); ylabel('Amplitude (dBFS)');
title(sprintf('DDC hardware output spectrum (%d samples, Blackman-Harris window)', N));
legend('Spectrum', 'Tone', 'Largest spur', 'Mirror image', 'Location', 'southwest');

% --- Figure 2: hardware vs. golden model in time ---
f2 = figure('Name', 'Hardware vs golden model', 'Position', [100 100 900 600]);
t  = (0:nOutAll-1).' / fsOut * 1e6;           % microseconds
nShow = 200;
subplot(2,1,1);
plot(t(1:nShow), hw(1:nShow,1), '-', t(1:nShow), hw(1:nShow,2), '-', 'LineWidth', 1.2); hold on;
plot(t(1:4:nShow), ref(1:4:nShow,1), 'o', t(1:4:nShow), ref(1:4:nShow,2), 's');
grid on; xlim([0 t(nShow)]); xlabel('Time (\mus)'); ylabel('Integer value');
legend('I hardware', 'Q hardware', 'I golden', 'Q golden', 'Location', 'eastoutside');
title('First 200 outputs: hardware (lines) vs. golden model (markers), start-up included');
subplot(2,1,2);
plot(t, hw(:,1) - ref(:,1), t, hw(:,2) - ref(:,2), 'LineWidth', 1.2); grid on;
xlim([0 t(end)]); xlabel('Time (\mus)'); ylabel('Error (LSB)');
legend('I error', 'Q error', 'Location', 'eastoutside');
title(sprintf('Hardware minus golden model: %d mismatches in %d samples', nMismatch, nOutAll));

% --- Figure 3: I/Q constellation ---
f3 = figure('Name', 'I/Q constellation', 'Position', [120 120 520 520]);
plot(hw(seg,1), hw(seg,2), '.', 'MarkerSize', 6); hold on; grid on; axis equal;
th = linspace(0, 2*pi, 361);
plot(toneAmp*cos(th), toneAmp*sin(th), '--', 'LineWidth', 1);
lim = 1.15 * fullScale / 2;
xlim([-lim lim]); ylim([-lim lim]);
xlabel('I'); ylabel('Q');
title(sprintf('I/Q output: constant radius %.0f', toneAmp));

print(f1, fullfile(docsDir, 'ddc_spectrum.png'),        '-dpng', '-r150');
print(f2, fullfile(docsDir, 'ddc_hw_vs_golden.png'),    '-dpng', '-r150');
print(f3, fullfile(docsDir, 'ddc_constellation.png'),   '-dpng', '-r150');
fprintf('Saved results.txt and 3 figures in %s\n', docsDir);

%% ======================= Local functions =======================
function v = readHexPairs(fname, bits)
% Read "XXXX XXXX" lines (I Q) and convert two's complement to signed.
    tok = regexp(fileread(fname), '\S+', 'match');
    bad = ~cellfun(@(s) all(isstrprop(s, 'xdigit')), tok);
    if any(bad)
        error('%s contains non-hex values such as "%s" (X or Z in simulation?).', ...
              fname, tok{find(bad, 1)});
    end
    u = hex2dec(tok(:));
    u = u - (u >= 2^(bits-1)) * 2^bits;
    assert(mod(numel(u), 2) == 0, '%s: expected two values (I Q) per line', fname);
    v = reshape(u, 2, []).';
end

function w = blackmanHarris(N)
% 4-term Blackman-Harris window (written by hand: no toolbox needed).
    n = (0:N-1).';
    w = 0.35875 - 0.48829*cos(2*pi*n/N) + 0.14128*cos(4*pi*n/N) - 0.01168*cos(6*pi*n/N);
end

function m = binMask(kc, half, N)
% Logical mask of FFT bins kc-half .. kc+half (wrapping around), 0-based kc.
    m = false(N, 1);
    m(mod(kc + (-half:half), N) + 1) = true;
end