#!/usr/bin/env lua
-- Map a macOS application name to a glyph from sketchybar-app-font.
--
-- The font is self-describing: every icon is a Private Use Area codepoint and
-- the app-name mapping lives in the font's `meta` table (APPM data map). Read
-- it at runtime instead of shipping a generated icon_map table, so the mapping
-- can never drift from the installed font.
--
-- Usage: lua app_icon.lua "Safari"   -- prints the icon, or ❧ when unmapped.

local FALLBACK = "❧"
local FONT = os.getenv("SKETCHYBAR_APP_FONT")
	or ((os.getenv("HOME") or "") .. "/Library/Fonts/sketchybar-app-font.ttf")

-- SketchyBar runs plugins from a launchd-style environment with no LUA_PATH,
-- so point package.path at Homebrew's pure-Lua module dirs explicitly
-- (Apple Silicon and Intel prefixes). dkjson is the only module needed.
package.path = table.concat({
	"/opt/homebrew/share/lua/5.4/?.lua",
	"/opt/homebrew/share/lua/5.4/?/?.lua",
	"/usr/local/share/lua/5.4/?.lua",
	"/usr/local/share/lua/5.4/?/?.lua",
}, ";") .. ";" .. package.path

local function debug(...)
	if os.getenv("APP_ICON_DEBUG") then
		io.stderr:write("app_icon: ", table.concat({ ... }, " "), "\n")
	end
end

-- Big-endian readers (pure Lua: works on 5.1+, no string.unpack needed).
local function u16(s, i)
	local a, b = s:byte(i, i + 1)
	return a and (a * 256 + b)
end

local function u32(s, i)
	local a, b, c, d = s:byte(i, i + 3)
	return a and ((((a * 256 + b) * 256 + c) * 256 + d))
end

local function read_file(path)
	local f, err = io.open(path, "rb")
	if not f then
		return nil, err
	end
	local data = f:read("*a")
	f:close()
	return data
end

-- Locate a table in the TTF/OTF table directory. Returns file offset, length.
local function find_table(font, wanted)
	local count = u16(font, 5) -- numTables: bytes 4-5 (0-based)
	if not count then
		return nil
	end
	for i = 0, count - 1 do
		local rec = 13 + i * 16 -- first record at byte 12 (0-based)
		if font:sub(rec, rec + 3) == wanted then
			return u32(font, rec + 8), u32(font, rec + 12)
		end
	end
end

-- Extract the APPM JSON payload from the `meta` table.
local function appm_payload(font)
	local offset = find_table(font, "meta")
	if not offset then
		return nil, "no meta table"
	end
	local meta = offset + 1 -- convert 0-based file offset to Lua index
	local count = u32(font, meta + 12) or 0
	for i = 0, count - 1 do
		local rec = meta + 16 + i * 12
		if font:sub(rec, rec + 3) == "APPM" then
			local data_offset = u32(font, rec + 4)
			local data_length = u32(font, rec + 8)
			return font:sub(meta + data_offset, meta + data_offset + data_length - 1)
		end
	end
	return nil, "no APPM data map"
end

local function load_map()
	local ok, dkjson = pcall(require, "dkjson")
	if not ok then
		return nil, "dkjson not available"
	end

	local font, err = read_file(FONT)
	if not font then
		return nil, err
	end

	local payload, payload_err = appm_payload(font)
	if not payload then
		return nil, payload_err
	end

	local data, _, decode_err = dkjson.decode(payload)
	if not data then
		return nil, decode_err
	end

	local exact, prefixes = {}, {}
	for _, entry in ipairs(data.icons or {}) do
		local codepoint, names = entry[2], entry[3]
		if type(codepoint) == "number" and names then
			for _, name in ipairs(names) do
				if name:sub(-1) == "*" then
					prefixes[#prefixes + 1] = { name = name:sub(1, -2), codepoint = codepoint }
				else
					exact[name] = codepoint
				end
			end
		end
	end

	return { exact = exact, prefixes = prefixes, release = data.release }
end

local function lookup(map, name)
	local codepoint = map.exact[name]
	if codepoint then
		return codepoint
	end
	-- Trailing `*` entries are prefix matches; prefer the longest match.
	local best_length = 0
	for _, prefix in ipairs(map.prefixes) do
		local length = #prefix.name
		if length > best_length and name:sub(1, length) == prefix.name then
			codepoint, best_length = prefix.codepoint, length
		end
	end
	return codepoint
end

local function resolve(name)
	local map, err = load_map()
	if not map then
		debug(err or "could not read font")
		return nil
	end
	return lookup(map, name)
end

local name = arg[1] or ""
local ok, codepoint = pcall(resolve, name)
if not ok then
	debug(codepoint)
	codepoint = nil
end
if not codepoint then
	debug("no icon for '" .. name .. "'")
end

io.write(codepoint and utf8.char(codepoint) or FALLBACK, "\n")
