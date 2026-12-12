--[[
@description hsuanice Library - shared code used by hsuanice scripts (required)
@version 26.1212.1150
@author hsuanice
@metapackage
@provides
  [nomain] hsuanice_RGWH Core.lua
  [nomain] hsuanice_AudioSweet Core.lua
  [nomain] hsuanice_AS Preview Core.lua
  [nomain] hsuanice_Metadata Embed.lua
  [nomain] hsuanice_Metadata Read.lua
  [nomain] hsuanice_Hover.lua
  [nomain] hsuanice_Mouse.lua
  [nomain] hsuanice_Metadata Cache.lua
  [nomain] hsuanice_Metadata Rename Core.lua
  [nomain] hsuanice_List Table.lua
  [nomain] hsuanice_Time Format.lua
  [nomain] hsuanice_Metadata Generator.lua
  [nomain] hsuanice_CLB Compare Engine.lua
  [nomain] hsuanice_EDL Parser.lua
  [nomain] hsuanice_Session Fix Core.lua
  [nomain] hsuanice_OTIO Bridge.lua
  [nomain] hsuanice_Subtitle Bridge.lua
  [nomain] hsuanice_Process Exec.lua
  [nomain] hsuanice_Fade Tool Core.lua
  [nomain] hsuanice_Waveform Sync Core.lua
  [nomain] json.lua
@changelog
  - RGWH Core: Print Envelopes option; take envelopes no longer print early by the handle length (tested)
  - Hover: take envelopes stay on the audio when Trim or Extend Left Edge moves an item's left edge (tested)
@about
  # hsuanice Library

  Shared code used by hsuanice scripts (RGWH, AudioSweet, Hover Mode, Reorder, Rename / Item List / Embed tools, Conform List Browser, ...).
  Install this package together with any hsuanice script.
  It adds nothing to the Action List.
--]]
-- This file only describes the package for ReaPack; it is not installed.
