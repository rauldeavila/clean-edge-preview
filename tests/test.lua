-- Run from the extension folder:
--   /Applications/Aseprite.app/Contents/MacOS/aseprite --batch --script tests/test.lua
-- The *.gpu.png fixtures were rendered by the game's compiled CleanEdge.fx and PaletteQuantize.fx.

local here = app.fs.filePath(debug.getinfo(1, "S").source:gsub("^@", ""))
local root = app.fs.filePath(here)
local function fixture(name)
  return Image { fromFile = app.fs.joinPath(here, "fixtures", name) }
end

local cleanEdge = dofile(app.fs.joinPath(root, "clean_edge.lua"))
local quantize = cleanEdge.quantizer(cleanEdge.paletteFromImage(fixture("famicube-1x.png")), true)

-- The shader clamps at the texture border, so repeat the outer pixels.
local function withClampedBorder(image)
  local result = Image(image.width + 2, image.height + 2, ColorMode.RGB)
  for y = 0, result.height - 1 do
    for x = 0, result.width - 1 do
      result:putPixel(x, y, image:getPixel(
        math.max(0, math.min(image.width - 1, x - 1)),
        math.max(0, math.min(image.height - 1, y - 1))))
    end
  end
  return result
end

for _, name in ipairs { "noise3" } do
  local source = withClampedBorder(fixture(name .. ".png"))
  assert(cleanEdge.render(source, 6, nil, true):isEqual(fixture(name .. ".raw.6x.gpu.png")), name .. " raw")
  assert(cleanEdge.render(source, 6, quantize, true):isEqual(fixture(name .. ".pal.6x.gpu.png")), name .. " palette")
end
print("ok - matches the game's shaders")

-- Drive the extension with a fake window; sprites, events and images are real.
local window, timer, command = nil, nil, nil
Dialog = function(options)
  window = { options = options, widgets = {}, data = {}, repaints = 0, bounds = Rectangle(0, 0, 200, 200) }
  for _, kind in ipairs { "canvas", "check", "color", "button" } do
    window[kind] = function(self, widget) self.widgets[widget.id] = widget end
  end
  function window:newrow() end
  function window:modify(widget) end
  function window:show() end
  function window:repaint() self.repaints = self.repaints + 1 end
  function window:close() self.options.onclose() end
  return window
end
Timer = function(options)
  timer = options
  function timer:start() end
  function timer:stop() end
  return timer
end
app.alert = function(message) error(table.concat(message.text, " ")) end

local function paint(width, height)
  local result
  window.widgets.canvas.onpaint { context = {
    width = width,
    height = height,
    fillRect = function() end,
    drawImage = function(_, image, x, y) result = { image = image, x = x, y = y } end
  } }
  return result
end

local red, yellow = app.pixelColor.rgba(255, 0, 0, 255), app.pixelColor.rgba(255, 255, 0, 255)
local sprite = Sprite(8, 8)
app.command.BackgroundFromLayer()
sprite.cels[1].image:clear(red)

dofile(app.fs.joinPath(root, "main.lua"))
local plugin = { path = root, preferences = { gamePalette = false }, newCommand = function(_, c) command = c end }
init(plugin)
command.onclick()

-- 8x8 at 6x plus one background pixel on each side, centered in the canvas.
local drawn = paint(120, 120)
assert(drawn.image.width == 60 and drawn.x == 30 and drawn.y == 30)
assert(drawn.image:getPixel(30, 30) == red)

-- Edits arrive through the sprite's change event.
local repaints = window.repaints
app.useTool { tool = "pencil", color = Color(255, 255, 0), brush = Brush(1), points = { Point(0, 0) } }
assert(window.repaints > repaints)
-- The filter rounds the other corners of this lone pixel.
assert(paint(120, 120).image:getPixel(10, 7) == yellow)

-- Tiled Mode fills the canvas, and the opposite side of the tile is its neighbor.
app.preferences.document(sprite).tiled.mode = 3
window.widgets.zoomIn.onclick()
drawn = paint(120, 120)
assert(plugin.preferences.scale == 8)
assert(drawn.x <= 0 and drawn.x + drawn.image.width >= 120)
app.preferences.document(sprite).tiled.mode = 0

-- Dragging far away leaves only the background.
window.widgets.canvas.onmousedown { x = 0, y = 0 }
window.widgets.canvas.onmousemove { x = 5000, y = 0 }
window.widgets.canvas.onmouseup {}
assert(paint(120, 120) == nil)
window.widgets.center.onclick()
assert(paint(120, 120).x == 30)

-- Frame changes are polled.
sprite:newEmptyFrame(2)
app.frame = sprite.frames[2]
timer.ontick()
assert(paint(120, 120).image:getPixel(30, 30) ~= red)

-- Closing the sprite must not break the preview.
sprite:close()
timer.ontick()
paint(120, 120)
command.onclick()
print("ok - live window")

-- The real game settings, when the project is on this machine.
local gameFolder = app.fs.joinPath(os.getenv("HOME"), "dev", "gamedev", "mountain-heart")
if app.fs.isDirectory(gameFolder) then
  local violet = Sprite(2, 2)
  violet.cels[1].image:clear(app.pixelColor.rgba(250, 3, 2, 255))
  plugin.preferences.gamePalette = true
  command.onclick()
  local image = paint(120, 120).image
  assert(image:getPixel(12, 12) ~= app.pixelColor.rgba(250, 3, 2, 255))
  command.onclick()
  print("ok - game palette")
end
exit()
