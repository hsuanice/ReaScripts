--[[
@description Spot Selected Items to Source Timecode (Audio BWF and Video MOV)
@version 26.1222.1522
@author hsuanice
@changelog
  - First public release: spot selected audio (BWF TimeReference) and video (MOV ProRes timecode track, via ffprobe) items to their source timecode; 24 / 23.976 / 25 / 29.97 DF tested
  - Full history: Changelogs/ in the repository (https://github.com/hsuanice/ReaScripts/tree/master/Changelogs)
@about
  Moves every selected item so it sits at the timecode of its source file,
  like REAPER's "Item: Move to source preferred position (used by BWF)",
  but for video files too.

  Where the timecode comes from:
    • Audio (WAV/BWF): BWF TimeReference (samples), read by REAPER.
    • Video (MOV ProRes, also MP4/MXF): the timecode track (QuickTime "tmcd")
      or timecode tag, read with ffprobe. Its frame rate comes from the
      timecode track itself; drop-frame (;) timecodes are handled.

  The item keeps its trim: position = source timecode + take start offset,
  minus the project time offset, so the ruler shows the source timecode.

  Warn, don't guess: items with no readable timecode, locked items and
  reversed sources are not moved and are listed at the end. A video whose
  timecode frame rate differs from the project frame rate is moved but
  listed as a warning.

  Requirements: ffprobe (part of FFmpeg) for video files, e.g. Homebrew
  "brew install ffmpeg". macOS / Linux.

  Built with AI (Claude Code); designed and tested by hsuanice.
--]]
-- hsuanice Library is a separate ReaPack package: tell the user if it is missing
do
  local lib_dir = reaper.GetResourcePath() .. '/Scripts/hsuanice Scripts/Library/'
  for _, name in ipairs({ 'hsuanice_Process Exec.lua', 'json.lua' }) do
    if not reaper.file_exists(lib_dir .. name) then
      reaper.MB('This script needs the "hsuanice Library" package.\n\n'
        .. 'Please install it with ReaPack (Extensions > ReaPack > Browse packages),\n'
        .. 'then run this script again.\n\nMissing file: ' .. name,
        'hsuanice Library not found', 0)
      if reaper.ReaPack_BrowsePackages then reaper.ReaPack_BrowsePackages('hsuanice Library') end
      return
    end
  end
end

local r = reaper
local LIB_DIR = r.GetResourcePath() .. '/Scripts/hsuanice Scripts/Library/'
local PX   = dofile(LIB_DIR .. 'hsuanice_Process Exec.lua')
local json = dofile(LIB_DIR .. 'json.lua')

local TITLE = 'Spot Selected Items to Source Timecode'

----------------------------------------------------------------------
-- ffprobe
----------------------------------------------------------------------
local ffprobe_path -- resolved once per run (false = not found)

local function find_ffprobe()
  if ffprobe_path ~= nil then return ffprobe_path end
  for _, p in ipairs({ '/opt/homebrew/bin/ffprobe', '/usr/local/bin/ffprobe', '/usr/bin/ffprobe' }) do
    if r.file_exists(p) then ffprobe_path = p; return p end
  end
  local out = PX.run_capture("/bin/sh -lc 'command -v ffprobe'", { retries = 0 })
  local p = out and out:match('(/[^\r\n]*ffprobe)')
  ffprobe_path = (p and r.file_exists(p)) and p or false
  return ffprobe_path
end

local function parse_rate(s)
  local n, d = tostring(s or ''):match('^(%d+)/(%d+)$')
  n, d = tonumber(n), tonumber(d)
  if n and d and n > 0 and d > 0 then return n, d end
end

-- Returns tc_string, rate_num, rate_den   or nil, reason
local function probe_video_tc(path)
  local ff = find_ffprobe()
  if not ff then return nil, 'ffprobe not found (install FFmpeg)' end
  local cmd = PX.shell_quote(ff) .. ' -v error'
    .. ' -show_entries stream=codec_type,codec_tag_string,r_frame_rate,avg_frame_rate:stream_tags=timecode:format_tags=timecode'
    .. ' -of json ' .. PX.shell_quote(path)
  local out = PX.run_capture(cmd)
  local js = out and out:match('(%b{})')
  local ok, data = pcall(json.decode, js or '')
  if not ok or type(data) ~= 'table' then return nil, 'ffprobe could not read the file' end

  local tmcd, video
  for _, st in ipairs(data.streams or {}) do
    if st.codec_tag_string == 'tmcd' and not tmcd then tmcd = st end
    if st.codec_type == 'video' and not video then video = st end
  end

  -- Timecode: tmcd track first, then the video stream, then the container
  local tc = (tmcd and tmcd.tags and tmcd.tags.timecode)
          or (video and video.tags and video.tags.timecode)
          or (data.format and data.format.tags and data.format.tags.timecode)
  if not tc then return nil, 'no timecode in the file' end

  -- Frame rate: the timecode track's own rate first, then the video rate
  local n, d
  if tmcd then n, d = parse_rate(tmcd.avg_frame_rate) end
  if not n and video then n, d = parse_rate(video.r_frame_rate) end
  if not n and video then n, d = parse_rate(video.avg_frame_rate) end
  if not n then return nil, 'timecode found (' .. tc .. ') but no frame rate' end
  return tc, n, d
end

-- Timecode string -> seconds at rate n/d. Drop-frame when the separator
-- before the frames is ';' or '.' (ffprobe writes ';').
local function tc_to_seconds(tc, n, d)
  local h, m, s, sep, f = tc:match('^(%d+):(%d+):(%d+)([:;%.])(%d+)$')
  if not h then return nil, 'unreadable timecode "' .. tc .. '"' end
  h, m, s, f = tonumber(h), tonumber(m), tonumber(s), tonumber(f)
  local nominal = math.floor(n / d + 0.5)
  if f >= nominal then return nil, 'timecode ' .. tc .. ' does not fit ' .. nominal .. ' fps' end
  local frames = ((h * 60 + m) * 60 + s) * nominal + f
  local drop = (sep ~= ':')
  if drop then
    if nominal % 30 ~= 0 then return nil, 'drop-frame timecode at ' .. nominal .. ' fps' end
    local per_min = 2 * (nominal // 30)
    local total_min = h * 60 + m
    frames = frames - per_min * (total_min - total_min // 10)
  end
  return frames * d / n, drop
end

----------------------------------------------------------------------
-- Per-item work
----------------------------------------------------------------------
local cache = {} -- file path -> { sec=, fps=, drop= } or { err= }

local function source_tc_seconds(src)
  local path = r.GetMediaSourceFileName(src, '')
  if not path or path == '' then return nil, 'no source file' end
  if cache[path] then return cache[path], path end

  local res
  -- 1) BWF TimeReference (audio)
  local ok, tr = r.GetMediaFileMetadata(src, 'BWF:TimeReference')
  local sr = r.GetMediaSourceSampleRate(src)
  if ok and tonumber(tr) and sr and sr > 0 then
    res = { sec = tonumber(tr) / sr, kind = 'BWF' }
  else
    -- 2) Video timecode via ffprobe
    local ext = (path:match('%.([^%.\\/]+)$') or ''):lower()
    if ext == 'wav' or ext == 'w64' or ext == 'aif' or ext == 'aiff' or ext == 'flac' or ext == 'mp3' then
      res = { err = 'no BWF timecode' }
    else
      local tc, n, d = probe_video_tc(path)
      if not tc then
        res = { err = n }
      else
        local sec, drop = tc_to_seconds(tc, n, d)
        if not sec then res = { err = drop }
        else res = { sec = sec, kind = 'video', tc = tc, fps = n / d, drop = drop } end
      end
    end
  end
  cache[path] = res
  return res, path
end

local function base_name(p) return (p:match('[^/\\]+$') or p) end

----------------------------------------------------------------------
-- Main
----------------------------------------------------------------------
local function main()
  local count = r.CountSelectedMediaItems(0)
  if count == 0 then return end

  local proj_offset = r.GetProjectTimeOffset(0, false)
  local proj_fps, proj_drop = r.TimeMap_curFrameRate(0)

  local moves, skipped, warned, warned_files = {}, {}, {}, {}

  for i = 0, count - 1 do
    local item = r.GetSelectedMediaItem(0, i)
    local take = r.GetActiveTake(item)
    local iname = take and select(2, r.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)) or ''
    local label = (iname ~= '' and iname) or ('Item ' .. (i + 1))

    if not take or r.TakeIsMIDI(take) then
      skipped[#skipped + 1] = label .. ': not an audio/video take'
    elseif (r.GetMediaItemInfo_Value(item, 'C_LOCK') & 1) == 1 then
      skipped[#skipped + 1] = label .. ': item is locked'
    else
      local src = r.GetMediaItemTake_Source(take)
      local sect_offs = 0
      local is_sect, offs, _, rev = r.PCM_Source_GetSectionInfo(src)
      if rev then
        skipped[#skipped + 1] = label .. ': reversed source'
        src = nil
      elseif is_sect then
        sect_offs = offs or 0
        local parent = r.GetMediaSourceParent(src)
        if parent then src = parent end
      end

      if src then
        local res, path = source_tc_seconds(src)
        if not res or res.err then
          skipped[#skipped + 1] = label .. ': ' .. ((res and res.err) or path)
        else
          local startoffs = r.GetMediaItemTakeInfo_Value(take, 'D_STARTOFFS')
          local pos = res.sec + sect_offs + startoffs - proj_offset
          moves[#moves + 1] = { item = item, pos = pos }

          if res.kind == 'video' and not warned_files[path] then
            local fps_differs = math.abs(res.fps - proj_fps) > 0.005
            local drop_differs = (res.drop and true or false) ~= (proj_drop and true or false)
            if fps_differs or drop_differs then
              warned_files[path] = true
              warned[#warned + 1] = string.format('%s: timecode %s at %.3f fps%s, project is %.3f fps%s',
                base_name(path), res.tc, res.fps, res.drop and ' DF' or '',
                proj_fps, proj_drop and ' DF' or '')
            end
          end
        end
      end
    end
  end

  -- Write only items that actually move
  local changed = 0
  for _, mv in ipairs(moves) do
    if math.abs(r.GetMediaItemInfo_Value(mv.item, 'D_POSITION') - mv.pos) > 1e-9 then
      changed = changed + 1
    end
  end

  if changed > 0 then
    r.Undo_BeginBlock()
    r.PreventUIRefresh(1)
    for _, mv in ipairs(moves) do
      if math.abs(r.GetMediaItemInfo_Value(mv.item, 'D_POSITION') - mv.pos) > 1e-9 then
        r.SetMediaItemInfo_Value(mv.item, 'D_POSITION', mv.pos)
      end
    end
    r.PreventUIRefresh(-1)
    r.UpdateArrange()
    r.Undo_EndBlock(TITLE, 4)
  end

  if #skipped > 0 or #warned > 0 then
    local lines = { string.format('Moved %d item(s).', changed) }
    if #skipped > 0 then
      lines[#lines + 1] = '\nNot moved (' .. #skipped .. '):'
      for k = 1, math.min(#skipped, 25) do lines[#lines + 1] = '  • ' .. skipped[k] end
      if #skipped > 25 then lines[#lines + 1] = '  … and ' .. (#skipped - 25) .. ' more' end
    end
    if #warned > 0 then
      lines[#lines + 1] = '\nMoved, but the frame rate differs from the project (please check):'
      for k = 1, math.min(#warned, 15) do lines[#lines + 1] = '  • ' .. warned[k] end
    end
    r.MB(table.concat(lines, '\n'), TITLE, 0)
  end
end

main()
