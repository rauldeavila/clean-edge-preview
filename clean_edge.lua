-- CPU port of Mountain Heart's presentation filters:
--   Content/effects/PaletteQuantize.fx (nearest palette color, RGB or CIE Lab)
--   Content/effects/CleanEdge.fx       (pixel-art upscale, SimilarThreshold 0, LineWidth 1)
-- Clean Edge is based on torcado's shader (MIT):
-- https://gist.github.com/torcado194/e2794f5a4b22049ac0a41f972d14c329
--
-- Pixels are opaque 0xAABBGGRR integers, the layout of Aseprite RGB images. The game filters the
-- finished scene, which has no transparency, so callers flatten the art over a background first.

local M = {}

local OPAQUE = 0xff000000

local function srgbToLinear(value)
  if value <= 0.04045 then
    return value / 12.92
  end
  return ((value + 0.055) / 1.055) ^ 2.4
end

local function labPivot(value)
  if value > 0.008856 then
    return value ^ (1 / 3)
  end
  return 7.787 * value + 16 / 116
end

local function toRgb(pixel)
  return (pixel & 0xff) / 255, ((pixel >> 8) & 0xff) / 255, ((pixel >> 16) & 0xff) / 255
end

local function toLab(pixel)
  local r, g, b = toRgb(pixel)
  r, g, b = srgbToLinear(r), srgbToLinear(g), srgbToLinear(b)
  local fx = labPivot((r * 0.4124564 + g * 0.3575761 + b * 0.1804375) / 0.95047)
  local fy = labPivot(r * 0.2126729 + g * 0.7151522 + b * 0.0721750)
  local fz = labPivot((r * 0.0193339 + g * 0.1191920 + b * 0.9503041) / 1.08883)
  return 116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz)
end

-- Unique colors of a palette image, in order, like PaletteColorMath.ExtractUniqueOpaqueColors.
function M.paletteFromImage(image)
  local colors, seen = {}, {}
  for y = 0, image.height - 1 do
    for x = 0, image.width - 1 do
      local pixel = image:getPixel(x, y)
      if pixel & OPAQUE ~= 0 and #colors < 128 then
        pixel = pixel | OPAQUE
        if not seen[pixel] then
          seen[pixel] = true
          colors[#colors + 1] = pixel
        end
      end
    end
  end
  return colors
end

-- Returns a pixel -> nearest palette pixel function. Results are remembered per color.
function M.quantizer(colors, useLab)
  local convert = useLab and toLab or toRgb
  local targets, known = {}, {}
  for i, color in ipairs(colors) do
    targets[i] = { convert(color) }
    known[color] = color
  end

  return function(pixel)
    local result = known[pixel]
    if result then
      return result
    end

    local a, b, c = convert(pixel)
    local best = math.huge
    for i, target in ipairs(targets) do
      local da, db, dc = a - target[1], b - target[2], c - target[3]
      local distance = da * da + db * db + dc * dc
      if distance < best then
        best = distance
        result = colors[i]
      end
    end
    known[pixel] = result
    return result
  end
end

-- Output pixels painted inside one enlarged source pixel, as rectangles relative to its corner.
-- With LineWidth 1 the shader repaints the whole quadrant, or only its outer diagonal
-- (coverage above 1.35) when it protects a brighter diagonal line.
local shapeCache = {}

local function quadrantShapes(scale)
  if shapeCache[scale] then
    return shapeCache[scale]
  end

  local shapes = {}
  for _, qy in ipairs { -1, 1 } do
    for _, qx in ipairs { -1, 1 } do
      local full, diagonal = {}, {}
      for y = 0, scale - 1 do
        local localY = (y + 0.5) / scale
        local fullX, fullW, diagonalX, diagonalW = nil, 0, nil, 0
        if (localY >= 0.5) == (qy == 1) then
          for x = 0, scale - 1 do
            local localX = (x + 0.5) / scale
            if (localX >= 0.5) == (qx == 1) then
              fullX, fullW = fullX or x, fullW + 1
              local coverage = qx * (localX - 0.5) + qy * (localY - 0.5) + 1
              if coverage > 1.35 then
                diagonalX, diagonalW = diagonalX or x, diagonalW + 1
              end
            end
          end
        end
        if fullX then
          if full[1] then
            full[1].height = full[1].height + 1
          else
            full[1] = Rectangle(fullX, y, fullW, 1)
          end
        end
        if diagonalX then
          diagonal[#diagonal + 1] = Rectangle(diagonalX, y, diagonalW, 1)
        end
      end
      shapes[#shapes + 1] = { full = full, diagonal = diagonal }
    end
  end

  shapeCache[scale] = shapes
  return shapes
end

local function distanceToWhite(pixel)
  local r, g, b = 255 - (pixel & 0xff), 255 - ((pixel >> 8) & 0xff), 255 - ((pixel >> 16) & 0xff)
  return r * r + g * g + b * b
end

local function readRows(image)
  local rows = {}
  local bytes, stride = image.bytes, image.rowStride
  local format = "<" .. string.rep("I4", image.width)
  for y = 0, image.height - 1 do
    rows[y] = { string.unpack(format, bytes, y * stride + 1) }
  end
  return rows
end

-- `source` is an opaque RGB image with a one pixel border around the area to render. Returns that
-- area enlarged `scale` times. `quantize` is optional; `cleanEdge` false gives the raw pixels.
function M.render(source, scale, quantize, cleanEdge)
  local width, height = source.width - 2, source.height - 2
  local rows = readRows(source)

  local output = Image(width, height, ColorMode.RGB)
  if quantize then
    local packFormat = "<" .. string.rep("I4", width)
    local packed = {}
    for y = 0, height + 1 do
      local row = rows[y]
      for x = 1, width + 2 do
        row[x] = quantize(row[x])
      end
      if y >= 1 and y <= height then
        packed[y] = string.pack(packFormat, table.unpack(row, 2, width + 1))
      end
    end
    output.bytes = table.concat(packed)
  else
    output:drawImage(source, Point(-1, -1))
  end

  if scale > 1 then
    output:resize(width * scale, height * scale)
  end
  if not cleanEdge or scale < 2 then
    return output
  end

  local shapes = quadrantShapes(scale)
  local rect = Rectangle()
  local function paint(areas, x, y, color)
    for i = 1, #areas do
      local area = areas[i]
      rect.x, rect.y = x + area.x, y + area.y
      rect.width, rect.height = area.width, area.height
      output:clear(rect, color)
    end
  end

  for y = 1, height do
    local above, row, below = rows[y - 1], rows[y], rows[y + 1]
    for x = 2, width + 1 do
      local center = row[x]
      local left, right, up, down = row[x - 1], row[x + 1], above[x], below[x]
      -- An edge needs a horizontal and a vertical neighbor that match each other, differ from the
      -- center, and at least one opposite pair that differs.
      if (left ~= center or right ~= center) and (up ~= center or down ~= center)
        and (left ~= right or up ~= down) then
        local outX, outY = (x - 2) * scale, (y - 1) * scale
        for quadrant = 1, 4 do
          local isRight, isDown = quadrant % 2 == 0, quadrant > 2
          local side = isRight and right or left
          if side ~= center and side == (isDown and down or up) then
            local corner = (isDown and below or above)[isRight and x + 1 or x - 1]
            local keepLine = corner == center and distanceToWhite(center) < distanceToWhite(side)
            local shape = shapes[quadrant]
            paint(keepLine and shape.diagonal or shape.full, outX, outY, side)
          end
        end
      end
    end
  end

  return output
end

return M
