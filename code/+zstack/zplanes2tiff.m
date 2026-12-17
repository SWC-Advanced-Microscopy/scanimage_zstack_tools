function [out, channels, meta, slices] = zplanes2tiff(fname, chan, outDir, prefix, labels, stackOpts)
% Build a fully-registered z-stack and save one TIFF per channel.
%
% function [out, channels, meta, slices] = zstack.zplanes2tiff(fname, chan, outDir, prefix, labels, Name=Value)
%
% Purpose
% Runs zstack.zplanes2stack, then saves each channel of the result as a
% signed 16-bit TIFF with zstack.io.writeSignedTiff. The metadata returned
% by zplanes2stack, plus zplanes2stack.derived.channel giving the channel
% that file holds, is saved twice for each file: as "name = value" lines in
% the TIFF's Software tag, and as a JSON file with the same name as the
% TIFF. The per-slice table from zplanes2stack (z position, registration
% shifts and so on; see its help) is saved once for the stack.
%
% Output files are named as key-value pairs, following NeuroBlueprint
% (https://neuroblueprint.neuroinformatics.dev). All are saved in outDir,
% and each name is prefix followed by:
%   _data-zstack_channel-<label>.tiff    the stack, one file per channel
%   _data-zstack_channel-<label>.json    its metadata
%   _data-slices.csv                     the per-slice table
%   _software-zplanes2tiff_datetime-<yyyymmddTHHMMSS>.log    the run log
%
% The output names are checked before registration starts, so a mistake
% there doesn't waste a long run.
%
% Each run is logged: everything printed to the command window goes to the
% run log. It begins with the start time, machine and MATLAB version, this
% toolbox's git commit (flagging uncommitted changes) and the inputs. It
% ends with one line giving the result: SUCCESS (listing every file saved),
% FAILED (nothing saved; the reason is printed above it) or ERROR (followed
% by the error being raised as usual). A diary you already had running is paused
% for the run and resumed afterwards.
%
% Inputs
% fname - relative or absolute path to a ScanImage TIFF stack on disk.
% chan - the channel used to calculate the registration.
% outDir - folder to save every output in. Relative or absolute path; must
%          already exist.
% prefix - start of every output file's name. For NeuroBlueprint names, give
%          the subject and session, e.g. 'sub-001_ses-001'. Letters, digits,
%          hyphens and underscores only. The TIFFs, JSON files and slice
%          table must not already exist.
% labels - a label for each saved channel, e.g. {'red', 'green'}, as a cell
%          array or string array, in the order ScanImage saved them (its
%          channelSave setting). Letters and digits only.
%
% Optional name-value arguments
% freq_cutoff, refine, sigma, needsBidiCorrection - passed on to
%             zstack.zplanes2stack; see its help for what they do and their
%             defaults.
%
% Outputs
% out, channels, meta, slices - as returned by zstack.zplanes2stack.
%
% Examples
%
% - Register on channel 2 and save channels 1 and 2 as red and green, in
%   sub-001_ses-001_data-zstack_channel-red.tiff and so on
% >> zstack.zplanes2tiff('file_00001.tif', 2, 'path/to/anat', 'sub-001_ses-001', {'red', 'green'}, ...
%        'sigma', 2, 'refine', true);
arguments
    fname {mustBeFile}
    chan % validated by zplanes2stack
    outDir {mustBeTextScalar}
    prefix {mustBeTextScalar}
    labels {mustBeA(labels, ["cell", "string"]), mustBeText, mustBeNonempty}
    % zplanes2stack's options, passed on unchanged. No defaults here, so only
    % those given are passed on, and zplanes2stack's own defaults and checks
    % apply. A new zplanes2stack option must also be listed here.
    stackOpts.freq_cutoff
    stackOpts.refine
    stackOpts.sigma
    stackOpts.needsBidiCorrection
end

out = []; % in case of an error
channels = [];
meta = struct();
slices = table();
outDir = char(outDir);
prefix = char(prefix);
labels = reshape(cellstr(labels), 1, []); % a row of char vectors, however they were given

stackArgs = namedargs2cell(stackOpts); % e.g. {'sigma', 2}

% Warn about a missing folder before starting registration
if ~isfolder(outDir)
    fprintf('Output folder does not exist: "%s"\n', outDir)
    return
end

% Names are alphanumeric key-value pairs, e.g. sub-001_channel-red: "-" joins
% a key to its value and "_" separates pairs. The prefix holds whole pairs,
% so may contain both hyphens and underscores. A label is a single value for
% the `channel` key, so is strictly alphanumeric.
if isempty(regexp(prefix, '^[A-Za-z0-9_-]+$', 'once'))
    fprintf('The prefix may only contain letters, digits, hyphens and underscores: "%s"\n', prefix)
    return
end
badLabels = labels(cellfun(@isempty, regexp(labels, '^[A-Za-z0-9]+$', 'once')));
if ~isempty(badLabels)
    fprintf('Channel labels may only contain letters and digits: "%s"\n', badLabels{:})
    return
end
if length(unique(lower(labels))) < length(labels) % some file systems ignore case
    fprintf('Channel labels must all be different: %s\n', strjoin(labels, ', '))
    return
end

outFiles = fullfile(outDir, strcat(prefix, '_data-zstack_channel-', labels, '.tiff'));
jsonFiles = fullfile(outDir, strcat(prefix, '_data-zstack_channel-', labels, '.json'));
sliceFile = fullfile(outDir, [prefix '_data-slices.csv']);
logFile = fullfile(outDir, [prefix '_software-zplanes2tiff_datetime-' ...
    char(datetime('now', 'Format', 'yyyyMMdd''T''HHmmss')) '.log']);

% Log everything printed during the run. The diary is global, so pause any
% diary already running and resume it when this function exits, even after
% an error.
previousState = get(0, 'Diary');
previousFile = get(0, 'DiaryFile');
cleanupObj = onCleanup(@() resumeDiary(previousState, previousFile));
diary(logFile)

[~, host] = system('hostname');
fprintf('zplanes2tiff started %s on %s, MATLAB %s\n', char(datetime('now')), strtrim(host), version)

% Record which version of this toolbox did the work. git may not be
% installed (e.g. on a Windows rig), so fall back to 'unknown'.
% MATLAB's gitrepo would avoid needing the git program, but it is only
% available from R2023b.
toolboxRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
[status, commit] = system(sprintf('git -C "%s" rev-parse --short HEAD', toolboxRoot));
if status == 0
    commit = strtrim(commit);
    [~, changes] = system(sprintf('git -C "%s" status --porcelain --untracked-files=no', toolboxRoot));
    if ~isempty(strtrim(changes))
        commit = [commit ' (with uncommitted changes)'];
    end
else
    commit = 'unknown (git not available)';
end
fprintf('Toolbox commit: %s\n', commit)
fprintf('Input: %s, chan %d, outputs: %s, slice table: %s\n', fname, chan, strjoin(outFiles, ', '), sliceFile)
startTime = tic;
elapsed = @() char(duration(0, 0, toc(startTime), 'Format', 'hh:mm:ss'));

% Do the work, recording any error in the log before raising it as usual
try
    [out, channels, meta, slices] = registerAndSave(fname, chan, outFiles, jsonFiles, sliceFile, stackArgs{:});
catch ME
    % List the stack only down to this function: frames below it belong to
    % whatever called zplanes2tiff, and say nothing about why the run failed.
    fprintf('Error: %s\n', ME.message)
    for ii = 1:length(ME.stack)
        fprintf('  in %s (line %d)\n', ME.stack(ii).name, ME.stack(ii).line)
        if endsWith(ME.stack(ii).name, 'zplanes2tiff')
            break
        end
    end
    fprintf('Result: ERROR - %s (%s)\n', ME.message, elapsed())
    rethrow(ME)
end

if isempty(out)
    fprintf('Result: FAILED - nothing saved, see messages above (%s)\n', elapsed())
else
    fprintf('Result: SUCCESS - saved %s (%s)\n', strjoin([outFiles, jsonFiles, {sliceFile}], ', '), elapsed())
end

end % zplanes2tiff


function [out, channels, meta, slices] = registerAndSave(fname, chan, outFiles, jsonFiles, sliceFile, varargin)
% Check the outputs, register the stack, save one TIFF and JSON file per
% channel and the slice table. Returns empty outputs, after printing why, if
% nothing was saved.

out = [];
channels = [];
meta = struct();
slices = table();

% Check the output files before the long registration step
metadata = zstack.io.read_SI_TIFF_header(fname);
nChannels = length(metadata.channelSave);
if length(outFiles) ~= nChannels
    fprintf('%d channel labels given, but the stack has %d saved channels\n', ...
        length(outFiles), nChannels)
    return
end

existing = [outFiles(:); jsonFiles(:); {sliceFile}];
existing = existing(cellfun(@isfile, existing));
if ~isempty(existing)
    fprintf('Output file already exists: %s\n', existing{:})
    return
end

[out, channels, meta, slices] = zstack.zplanes2stack(fname, chan, varargin{:});
if isempty(out)
    return
end

% Save each channel with its metadata, adding the channel number, both in
% the TIFF's Software tag and as a JSON file
for k = 1:length(channels)
    metaK = meta;
    metaK.zplanes2stack.derived.channel = channels(k);

    fprintf('Saving channel %d to %s and %s\n', channels(k), outFiles{k}, jsonFiles{k})
    zstack.io.writeSignedTiff(out(:,:,:,k), outFiles{k}, meta2text(metaK, ''))

    fid = fopen(jsonFiles{k}, 'w');
    fprintf(fid, '%s\n', jsonencode(metaK, 'PrettyPrint', true)); % PrettyPrint needs R2021a
    fclose(fid);
end

% Save the slice table, once for the stack
fprintf('Saving slice table to %s\n', sliceFile)
writetable(slices, sliceFile)

end % registerAndSave


function txt = meta2text(s, prefix)
% Write a metadata struct as "name = value" lines, one per field. Nested
% structs give dotted names, e.g. SI.hStackManager.numSlices = 350
txt = '';
for f = fieldnames(s)'
    name = [prefix f{1}];
    value = s.(f{1});
    if isstruct(value)
        txt = [txt meta2text(value, [name '.'])]; %#ok<AGROW>
    else
        txt = [txt sprintf('%s = %s\n', name, mat2str(value))]; %#ok<AGROW>
    end
end

end % meta2text


function resumeDiary(previousState, previousFile)
% Stop this run's log and resume the diary that was running before, if any
diary('off')
set(0, 'DiaryFile', previousFile)
if strcmp(previousState, 'on')
    diary('on')
end

end % resumeDiary
