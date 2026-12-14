--- Minimal PNG helpers. vim.ui.img only accepts PNG data, so every image and
--- formula is normalised to PNG before it reaches the native image API.
local M = {}

local SIGNATURE = "\137PNG\r\n\26\n"

local function be32(s, offset)
  local a, b, c, d = s:byte(offset, offset + 3)
  if not d then
    return nil
  end
  return ((a * 256 + b) * 256 + c) * 256 + d
end

---@param bytes string
---@return boolean
function M.is_png(bytes)
  return type(bytes) == "string" and #bytes >= 24 and bytes:sub(1, 8) == SIGNATURE
end

--- Read width and height from a PNG byte string (IHDR chunk).
---@param bytes string
---@return integer? width
---@return integer? height
function M.dimensions(bytes)
  if not M.is_png(bytes) then
    return nil, nil
  end
  if bytes:sub(13, 16) ~= "IHDR" then
    return nil, nil
  end
  local w = be32(bytes, 17)
  local h = be32(bytes, 21)
  if not w or not h or w == 0 or h == 0 then
    return nil, nil
  end
  return w, h
end

---@param path string
---@return string? bytes
function M.read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local data = f:read("*a")
  f:close()
  return data
end

---@param path string
---@return integer? width
---@return integer? height
function M.dimensions_from_path(path)
  local bytes = M.read(path)
  if not bytes then
    return nil, nil
  end
  return M.dimensions(bytes)
end

return M
