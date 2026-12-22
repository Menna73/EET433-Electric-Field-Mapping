% EET433: Live 4x4 field map (Arduino UNO, plate gap = 8 cm, 5 V drive)
% Close the Arduino Serial Monitor before running! Close the figure to stop.
%
% PORT options:
%   'COM10' -> connect directly (fastest, no warnings from other ports)
%   'auto'  -> safely scan all COM ports until D,... or I,... arrives
%   ''      -> offline mode (re-plot last saved CSV_FILE)

clear; clc; close all

PORT     = 'COM10';
CSV_FILE = 'scan_last.csv';          % لو طلع Permission denied غيّره لـ 'D:\EET433\scan_last.csv'
Va       = 5.0;  Vb = 0.0;           % قيس جهد الـ HIGH والـ LOW على الألواح تحت الحمل واكتبهم هنا (V)
d        = 80;                       % plate separation (mm) = 8 cm
pitch    = 20;                       % probe spacing (mm) -> -30:20:30
y0       = 0;                        % grid centre minus tank midline (mm, + = top)
ROT_DEG  = 0;                        % 0 لو صف P0..P3 ناحية Plate A. غير كده: 90 | 180 | 270
fStep    = [10 20 50 100 200 500 1000 2000 5000];  % UNO max safe ~5 kHz
nAvg     = [1 3 10];                 % exponential smoothing lengths (scans)

kRot  = mod(round(ROT_DEG / 90), 4);
idRaw = reshape(0:15, 4, 4)';        % unrotated P0..P15 layout
p = (-1.5:1.5) * pitch;              % [-30 -10 10 30]
[x, y] = meshgrid(p, p + y0);        % row 1 = bottom (y = -30), row 4 = top (y = +30)
id = flipud(rot90(idRaw, kRot));
q = p(1):p(end);
[xq, yq] = meshgrid(q, q + y0);
k = unique(round(linspace(max(1, round(0.08*numel(q))), min(numel(q), round(0.92*numel(q))), 6)));
M = [ones(16, 1) x(:) y(:)];
labels = arrayfun(@(n) sprintf('P%d', n), id(:), 'UniformOutput', false);

ink    = [25 25 25]/255;
plateC = [130 130 130]/255;
purple = [128 70 180]/255;
orange = [244 114 48]/255;
seqMap = interp1([0 .5 1], [232 218 245; 170 128 212; 108 52 160]/255, linspace(0, 1, 64));
divMap = interp1([0 .5 1], [108 52 160; 239 239 239; 236 70 71]/255, linspace(0, 1, 64));

useNewIO = ~isempty(which('serialport'));  % true on R2019b+
sp = [];

% ---- open serial port ----
if ~isempty(PORT)
    if strcmpi(PORT, 'auto')
        if ~useNewIO
            error('Auto-detect needs MATLAB R2019b+ (serialport). Set PORT explicitly e.g. ''COM10''.');
        end
        cand = cellstr(serialportlist('all'));
        for idx = 1:numel(cand)
            t = [];
            try
                t = serialport(cand{idx}, 115200, 'Timeout', 4);
                configureTerminator(t, 'LF');
                pause(2.5);                  % Arduino UNO resets when port opens
                flush(t, 'input');
                ok = false;
                for n = 1:6
                    raw = readline(t);
                    if isempty(raw) || any(ismissing(raw)), continue, end
                    ln = strtrim(char(raw));
                    if strncmp(ln, 'D,', 2) || strncmp(ln, 'I,', 2)
                        ok = true; break
                    end
                end
                if ok
                    sp = t; PORT = cand{idx};
                    fprintf('Connected on %s\n', PORT);
                    break
                end
                clear t
            catch ME
                fprintf('%s: %s\n', cand{idx}, ME.message);
                clear t
            end
        end
        if isempty(sp)
            error('No Arduino data found. Tried: %s. Close Serial Monitor and check USB.', strjoin(cand, ', '));
        end
    else
        if useNewIO
            sp = serialport(PORT, 115200, 'Timeout', 5);
            configureTerminator(sp, 'LF');
            pause(2.5);                      % wait for UNO boot after reset
            flush(sp, 'input');
        else
            delete(instrfindall)
            sp = serial(PORT, 'BaudRate', 115200, 'Terminator', 'LF', 'Timeout', 5, ...
                        'InputBufferSize', 4096);
            fopen(sp);
            pause(2.5);
            flushinput(sp);
        end
        fprintf('Connected on %s\n', PORT);
    end

    if useNewIO
        getLine = @() readline(sp);
        flushIn = @() flush(sp, 'input');    % flush RX only so button commands stay intact
        sendCmd = @(s) writeline(sp, s);
    else
        getLine = @() fgetl(sp);
        flushIn = @() flushinput(sp);
        sendCmd = @(s) fprintf(sp, '%s\n', s);
    end
end

% ---- figure & subplots ----
fig = figure('Name', 'EET433 4x4 field map (Arduino UNO)', 'Position', [40 80 1500 520]);
ax = [subplot(1, 3, 1), subplot(1, 3, 2), subplot(1, 3, 3)];
for a = ax
    hold(a, 'on')
    set(a, 'Position', get(a, 'Position') + [0 .06 0 -.06])
end

yLo = min(Va, Vb) - 0.1;
yHi = max(Va, Vb) + 0.8;

colormap(ax(1), seqMap); colorbar(ax(1)); axis(ax(1), 'equal')
axis(ax(1), [q(1)-10, q(end)+10, -d/2-18, d/2+18])
xlabel(ax(1), 'x (mm)'); ylabel(ax(1), 'y (mm)')

grid(ax(2), 'on'); xlim(ax(2), [-d/2-10, d/2+10]); ylim(ax(2), [yLo, yHi])
ylabel(ax(2), 'V (volts)')

colormap(ax(3), divMap); colorbar(ax(3)); axis(ax(3), 'equal'); axis(ax(3), 'xy')
xlabel(ax(3), 'x (mm)'); ylabel(ax(3), 'y (mm)')

% ---- interactive controls ----
setappdata(fig, 'kRot', kRot);
setappdata(fig, 'doFlip', false);
setappdata(fig, 'rawV', []);
setappdata(fig, 'rawBase', []);

if ~isempty(PORT)
    setappdata(fig, 'hz', 2000)
    hz = @() getappdata(fig, 'hz');
    onOff = {'Plates OFF', 'Plates on'};

    uicontrol(fig, 'String', 'Plates off', 'Position', [15 12 80 28], 'Callback', @(~, ~) sendCmd('S'));
    uicontrol(fig, 'String', 'Plates on',  'Position', [100 12 80 28], 'Callback', @(~, ~) sendCmd('R'));
    uicontrol(fig, 'String', 'Freq -',     'Position', [190 12 60 28], 'Callback', ...
              @(~, ~) sendCmd(sprintf('F%d', fStep(max(1, sum(fStep < 0.99*hz()))))));
    uicontrol(fig, 'String', 'Freq +',     'Position', [255 12 60 28], 'Callback', ...
              @(~, ~) sendCmd(sprintf('F%d', fStep(min(numel(fStep), sum(fStep <= 1.01*hz()) + 1)))));
    hStat = uicontrol(fig, 'Style', 'text', 'Position', [325 14 225 22], ...
                      'HorizontalAlignment', 'left', 'String', ['Waiting for Arduino UNO on ' PORT]);
    uicontrol(fig, 'String', 'Set baseline',   'Position', [560 12 100 28], ...
              'Callback', @(~, ~) setappdata(fig, 'rawBase', getappdata(fig, 'rawV')));
    uicontrol(fig, 'String', 'Clear baseline', 'Position', [665 12 105 28], ...
              'Callback', @(~, ~) setappdata(fig, 'rawBase', []));
    hSmooth = uicontrol(fig, 'Style', 'popupmenu', 'Position', [780 12 140 28], ...
                        'String', {'Smoothing off', 'Smooth 3 scans', 'Smooth 10 scans'});
    uicontrol(fig, 'String', 'Save snapshot', 'Position', [930 12 110 28], ...
              'Callback', @(~, ~) setappdata(fig, 'saveNow', true));
    uicontrol(fig, 'String', 'Rotate 90°', 'Position', [1050 12 95 28], ...
              'Callback', @(~, ~) setappdata(fig, 'kRot', mod(getappdata(fig, 'kRot') + 1, 4)));
    uicontrol(fig, 'String', 'Flip L/R', 'Position', [1150 12 75 28], ...
              'Callback', @(~, ~) setappdata(fig, 'doFlip', ~getappdata(fig, 'doFlip')));
    hRot = uicontrol(fig, 'Style', 'text', 'Position', [1235 14 140 22], ...
                     'HorizontalAlignment', 'left', 'String', sprintf('Rot: %d°', kRot * 90));
    setappdata(fig, 'saveNow', false)
    set(findobj(fig, 'Type', 'uicontrol'), 'FontSize', 10)
end

V = [];
prevRot   = kRot;
prevFlip  = false;
csvWarned = false;

% ---- main acquisition & plotting loop ----
while ishandle(fig)
    didReadSerial = false;
    needPlot      = false;

    if isempty(PORT)
        if ~isfile(CSV_FILE)
            error('Offline mode: file not found: %s', CSV_FILE);
        end
        if useNewIO, V = flipud(readmatrix(CSV_FILE));
        else,        V = flipud(dlmread(CSV_FILE)); end
        if ~isequal(size(V), [4 4])
            error('CSV file must contain a 4x4 matrix. Got %dx%d.', size(V, 1), size(V, 2));
        end
        base = [];
        needPlot = true;
    else
        try
            raw = getLine();
        catch
            raw = [];
        end
        drawnow
        if ~ishandle(fig), break, end

        if (ischar(raw) || isstring(raw)) && ~isempty(raw) && ~any(ismissing(raw))
            txt = strtrim(char(raw));
            parts = strsplit(txt, ',');

            % Status line from Arduino: I,<running>,<Hz>
            if numel(parts) == 3 && strcmp(parts{1}, 'I')
                st = str2double(parts(2:3));
                if all(isfinite(st) & st >= 0)
                    setappdata(fig, 'hz', st(2))
                    set(hStat, 'String', sprintf('%s, %g Hz', onOff{1 + (st(1) > 0)}, st(2)))
                end

            % Data line from Arduino: D,v0,...,v15 (mV)
            elseif numel(parts) == 17 && strcmp(parts{1}, 'D')
                vals = str2double(parts(2:17)) / 1000;
                if ~any(isnan(vals))
                    rawMat = reshape(vals, 4, 4)';   % native unrotated frame
                    w = 2 / (nAvg(get(hSmooth, 'Value')) + 1);
                    rawV = getappdata(fig, 'rawV');
                    if isempty(rawV), rawV = rawMat; else, rawV = rawV + w*(rawMat - rawV); end
                    setappdata(fig, 'rawV', rawV);
                    needPlot = true;
                    didReadSerial = true;
                end
            end
        end

        % Check if Rotate 90° or Flip L/R was clicked -> re-render immediately
        kRot   = getappdata(fig, 'kRot');
        doFlip = getappdata(fig, 'doFlip');
        if kRot ~= prevRot || doFlip ~= prevFlip
            prevRot  = kRot;
            prevFlip = doFlip;
            if doFlip
                set(hRot, 'String', sprintf('Rot: %d° + Flip', kRot * 90))
            else
                set(hRot, 'String', sprintf('Rot: %d°', kRot * 90))
            end
            if ~isempty(getappdata(fig, 'rawV'))
                needPlot = true;
            end
        end

        if ~needPlot, continue, end

        % Apply orientation consistently to data, probe labels, and baseline
        rawV  = getappdata(fig, 'rawV');
        M_vis = rot90(rawV, kRot);
        idVis = rot90(idRaw, kRot);
        if doFlip
            M_vis = fliplr(M_vis);
            idVis = fliplr(idVis);
        end
        V  = flipud(M_vis);
        id = flipud(idVis);
        labels = arrayfun(@(n) sprintf('P%d', n), id(:), 'UniformOutput', false);

        rawBase = getappdata(fig, 'rawBase');
        if isempty(rawBase)
            base = [];
        else
            B_vis = rot90(rawBase, kRot);
            if doFlip, B_vis = fliplr(B_vis); end
            base = flipud(B_vis);
        end

        % Safe CSV auto-save (saved in current rotated screen orientation)
        try
            if useNewIO, writematrix(flipud(V), CSV_FILE);
            else,        dlmwrite(CSV_FILE, flipud(V), 'precision', '%.4f'); end
        catch ME
            if ~csvWarned
                warning('تعذر حفظ %s (%s). اقفل Excel أو غيّر مسار CSV_FILE.', CSV_FILE, ME.message);
                csvWarned = true;
            end
        end

        % Optional timestamped snapshot button
        if getappdata(fig, 'saveNow')
            setappdata(fig, 'saveNow', false);
            snapName = sprintf('scan_%s.csv', char(datetime('now', 'Format', 'yyyyMMdd_HHmmss')));
            snapDir = fileparts(CSV_FILE);
            if ~isempty(snapDir), snapName = fullfile(snapDir, snapName); end
            try
                if useNewIO, writematrix(flipud(V), snapName);
                else,        dlmwrite(snapName, flipud(V), 'precision', '%.4f'); end
                fprintf('Saved snapshot: %s\n', snapName);
            catch ME
                warning('Could not save snapshot (%s): %s', snapName, ME.message);
            end
        end
    end

    % ---- physics & error analysis ----
    c    = M \ V(:);                                   % least-squares plane V = c1 + c2*x + c3*y
    sA   = sign(c(3)) + (c(3) == 0);                   % +1: Plate A at +d/2 (top)
    Vth  = (Va + Vb)/2 + sA*(Va - Vb)*y/d;
    rmse = sqrt(mean((V(:) - Vth(:)).^2));
    R    = V - reshape(M*c, 4, 4);                     % deviation from uniform field

    Eth  = -1000 * [0; sA*(Va - Vb)/d];                % V/m
    Efit = -1000 * c(2:3);                             % V/m
    Vq   = interp2(x, y, V, xq, yq, 'spline');
    [Ex, Ey] = gradient(-Vq, 1e-3);                    % V/m (1 mm grid step)
    Emag = norm(Efit);
    if Emag > 1e-6 && norm(Eth) > 1e-6
        ang = acosd(max(-1, min(1, dot(Efit, Eth) / (Emag * norm(Eth)))));
    else
        ang = NaN;
    end

    % Laplace residual at the 4 inner probes (zero for ideal uniform/Laplace field)
    nb  = (V(1:2, 2:3) + V(3:4, 2:3) + V(2:3, 1:2) + V(2:3, 3:4)) / 4;
    lap = sqrt(mean((nb(:) - reshape(V(2:3, 2:3), [], 1)).^2));

    % ---- plot 1: equipotentials & E vectors ----
    cla(ax(1))
    contourf(ax(1), xq, yq, Vq, 14)
    caxis(ax(1), [min(Va, Vb), max(Va, Vb)])
    quiver(ax(1), xq(k, k), yq(k, k), Ex(k, k), Ey(k, k), 0.6, 'Color', ink)
    plot(ax(1), x(:), y(:), 'o', 'MarkerSize', 8, 'MarkerFaceColor', orange, 'MarkerEdgeColor', 'w')
    text(ax(1), x(:) + 2, y(:) + 5, labels, 'Color', ink, 'FontSize', 8)
    yP = [sA, -sA] * d/2;
    plot(ax(1), [q(1)-10; q(end)+10], [1; 1]*yP, 'Color', plateC, 'LineWidth', 6)
    text(ax(1), [0 0], yP + sign(yP)*9, {sprintf('Plate A (%.1f V)', Va), sprintf('Plate B (%.1f V)', Vb)}, ...
         'HorizontalAlignment', 'center', 'FontWeight', 'bold', 'Color', ink, 'FontSize', 9)
    title(ax(1), sprintf('Equipotentials (V) and E,  |E| = %.1f V/m', Emag))

    % ---- plot 2: theory vs linear fit vs probes ----
    cla(ax(2))
    yl = [-d/2, d/2];
    plot(ax(2), [1; 1]*yP, [yLo; max(Va, Vb) + 0.3], 'Color', plateC, 'LineWidth', 6)
    text(ax(2), yP, [max(Va, Vb) + 0.48, max(Va, Vb) + 0.48], {'A', 'B'}, ...
         'HorizontalAlignment', 'center', 'FontWeight', 'bold', 'Color', ink)
    h = [plot(ax(2), yl, (Va + Vb)/2 + sA*(Va - Vb)*yl/d, '--', 'Color', ink, 'LineWidth', 1), ...
         plot(ax(2), yl, c(1) + c(3)*yl, '-', 'Color', purple, 'LineWidth', 2), ...
         plot(ax(2), y(:), V(:), 'o', 'MarkerSize', 8, 'MarkerFaceColor', orange, 'MarkerEdgeColor', 'w')];
    legend(ax(2), h(1:3), sprintf('Theory, %.1f V/m', norm(Eth)), sprintf('Fit, %.1f V/m', Emag), ...
           'Probes', 'Location', 'best')
    xlabel(ax(2), sprintf('y (mm): Plate A at %+.1f, Plate B at %+.1f', sA*d/2, -sA*d/2))
    title(ax(2), sprintf('Theory vs experiment, RMS error %.0f mV', 1000*rmse))

    % ---- plot 3: deviation from uniform fit OR baseline ----
    if isempty(base)
        dV = R; ttl = sprintf('V - uniform fit (mV), Laplace residual %.1f mV', 1000*lap);
    else
        dV = V - base; ttl = sprintf('V - baseline (mV), largest change %.0f mV', 1000*max(abs(dV(:))));
    end
    cla(ax(3))
    dVq = 1000*interp2(x, y, dV, xq, yq, 'spline');    % smooth surface between probes (mV)
    lim = max(abs(dVq(:))) + 1;
    contourf(ax(3), xq, yq, dVq, linspace(-lim, lim, 65), 'LineStyle', 'none')
    axis(ax(3), [q(1), q(end), q(1) + y0, q(end) + y0])
    caxis(ax(3), [-lim lim])
    title(ax(3), ttl)
    drawnow

    if isempty(PORT), break, end
    if didReadSerial, flushIn(); end
end

% ---- final console summary ----
if ~isempty(V)
    T = [(1:4)', flipud([y(:, 1), mean(Vth, 2), mean(V, 2)])];
    fprintf('Row  y (mm)  theory (V)  measured (V)  error (mV)\n')
    fprintf('%3d %7.0f %10.2f %12.3f %10.0f\n', [T, 1000*(T(:, 4) - T(:, 3))]')
    fprintf(['|E| = %.2f V/m (theory %.2f V/m), %.0f deg from theory direction\n' ...
             'Fitted plates A %.2f V, B %.2f V, RMS error %.0f mV, Laplace residual %.1f mV\n'], ...
            Emag, norm(Eth), ang, c(1) + sA*c(3)*d/2, c(1) - sA*c(3)*d/2, 1000*rmse, 1000*lap)
end

if ~isempty(sp)
    if useNewIO, clear sp
    else,        fclose(sp); delete(sp); clear sp, end
end
