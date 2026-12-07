-- Minimal DEFLATE / gzip decoder (RFC 1951 / RFC 1952) in pure Lua.
-- It is only used to read the first bytes of a downloaded `.tar.gz`, so it
-- supports stopping early once `max` bytes have been produced.
local bit = require("bit")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift

local M = {}

local LBASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
local LEXT = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local DBASE = {
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
  1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
}
local DEXT = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
local CL_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

---@param lengths table<number, number> 0-indexed code lengths
---@param n number number of symbols
local function build(lengths, n)
  local count, offs, symbol = {}, {}, {}
  for len = 0, 15 do
    count[len] = 0
  end
  for s = 0, n - 1 do
    local l = lengths[s] or 0
    count[l] = count[l] + 1
  end
  offs[1] = 0
  for len = 1, 14 do
    offs[len + 1] = offs[len] + count[len]
  end
  for s = 0, n - 1 do
    local l = lengths[s] or 0
    if l ~= 0 then
      symbol[offs[l]] = s
      offs[l] = offs[l] + 1
    end
  end
  return { count = count, symbol = symbol }
end

local fixed_lit, fixed_dist
local function fixed()
  if not fixed_lit then
    local l = {}
    for s = 0, 143 do
      l[s] = 8
    end
    for s = 144, 255 do
      l[s] = 9
    end
    for s = 256, 279 do
      l[s] = 7
    end
    for s = 280, 287 do
      l[s] = 8
    end
    fixed_lit = build(l, 288)
    local d = {}
    for s = 0, 29 do
      d[s] = 5
    end
    fixed_dist = build(d, 30)
  end
  return fixed_lit, fixed_dist
end

--- Inflate a raw DEFLATE stream.
---@param data string
---@param pos? number 1-based start position of the stream in `data`
---@param max? number stop once this many bytes have been produced
---@return string
function M.inflate(data, pos, max)
  pos = pos or 1
  max = max or math.huge
  local bitbuf, bitcnt = 0, 0
  local out, outn = {}, 0

  local function bits(n)
    while bitcnt < n do
      local b = data:byte(pos)
      if not b then
        error("inflate: unexpected end of data")
      end
      pos = pos + 1
      bitbuf = bor(bitbuf, lshift(b, bitcnt))
      bitcnt = bitcnt + 8
    end
    local v = band(bitbuf, lshift(1, n) - 1)
    bitbuf = rshift(bitbuf, n)
    bitcnt = bitcnt - n
    return v
  end

  local function decode(h)
    local code, first, index = 0, 0, 0
    for len = 1, 15 do
      code = bor(code, bits(1))
      local c = h.count[len]
      if code - c < first then
        return h.symbol[index + (code - first)]
      end
      index = index + c
      first = (first + c) * 2
      code = code * 2
    end
    error("inflate: invalid huffman code")
  end

  local function codes(lit, dist)
    while true do
      local sym = decode(lit)
      if sym < 256 then
        outn = outn + 1
        out[outn] = sym
        if outn >= max then
          return true
        end
      elseif sym == 256 then
        return false
      else
        sym = sym - 257
        if sym >= 29 then
          error("inflate: invalid length symbol")
        end
        local len = LBASE[sym + 1] + bits(LEXT[sym + 1])
        local dsym = decode(dist)
        if dsym >= 30 then
          error("inflate: invalid distance symbol")
        end
        local d = DBASE[dsym + 1] + bits(DEXT[dsym + 1])
        if d > outn then
          error("inflate: distance too far back")
        end
        for _ = 1, len do
          outn = outn + 1
          out[outn] = out[outn - d]
          if outn >= max then
            return true
          end
        end
      end
    end
  end

  local function dynamic()
    local nlen = bits(5) + 257
    local ndist = bits(5) + 1
    local ncode = bits(4) + 4
    local lengths = {}
    for i = 1, 19 do
      lengths[CL_ORDER[i]] = i <= ncode and bits(3) or 0
    end
    local lencode = build(lengths, 19)
    lengths = {}
    local index = 0
    while index < nlen + ndist do
      local sym = decode(lencode)
      if sym < 16 then
        lengths[index] = sym
        index = index + 1
      else
        local len, rep = 0, 0
        if sym == 16 then
          if index == 0 then
            error("inflate: repeat with no previous length")
          end
          len = lengths[index - 1]
          rep = 3 + bits(2)
        elseif sym == 17 then
          rep = 3 + bits(3)
        else
          rep = 11 + bits(7)
        end
        for _ = 1, rep do
          lengths[index] = len
          index = index + 1
        end
      end
    end
    local dl = {}
    for i = 0, ndist - 1 do
      dl[i] = lengths[nlen + i]
    end
    return build(lengths, nlen), build(dl, ndist)
  end

  local done = false
  while not done do
    local last = bits(1)
    local btype = bits(2)
    local stop
    if btype == 0 then
      bitbuf, bitcnt = 0, 0
      local b1, b2, b3, b4 = data:byte(pos, pos + 3)
      if not b4 then
        error("inflate: unexpected end of data")
      end
      local len = b1 + b2 * 256
      if (b3 + b4 * 256) ~= 65535 - len then
        error("inflate: stored block length mismatch")
      end
      pos = pos + 4
      for i = 0, len - 1 do
        local b = data:byte(pos + i)
        if not b then
          error("inflate: unexpected end of data")
        end
        outn = outn + 1
        out[outn] = b
        if outn >= max then
          stop = true
          break
        end
      end
      pos = pos + len
    elseif btype == 1 then
      stop = codes(fixed())
    elseif btype == 2 then
      stop = codes(dynamic())
    else
      error("inflate: invalid block type")
    end
    done = stop or last == 1
  end

  local chunks = {}
  for i = 1, outn, 4096 do
    chunks[#chunks + 1] = string.char(unpack(out, i, math.min(i + 4095, outn)))
  end
  return table.concat(chunks)
end

--- Decompress (the start of) a gzip member.
---@param data string
---@param max? number
---@return string
function M.gunzip(data, max)
  local id1, id2, cm, flg = data:byte(1, 4)
  if id1 ~= 0x1f or id2 ~= 0x8b or cm ~= 8 then
    error("gunzip: not a gzip file")
  end
  local pos = 11
  if band(flg, 4) ~= 0 then -- FEXTRA
    local x1, x2 = data:byte(pos, pos + 1)
    pos = pos + 2 + x1 + x2 * 256
  end
  if band(flg, 8) ~= 0 then -- FNAME
    pos = assert(data:find("\0", pos, true), "gunzip: bad header") + 1
  end
  if band(flg, 16) ~= 0 then -- FCOMMENT
    pos = assert(data:find("\0", pos, true), "gunzip: bad header") + 1
  end
  if band(flg, 2) ~= 0 then -- FHCRC
    pos = pos + 2
  end
  return M.inflate(data, pos, max)
end

return M
