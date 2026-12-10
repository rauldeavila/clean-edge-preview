local TITLE = "Clean Edge Preview"

-- The palette and its distance mode come from the game's own settings, so the preview follows
-- whatever the active mining profile uses.
local GAME_FOLDER = app.fs.joinPath(os.getenv("HOME") or "", "dev", "gamedev", "mountain-heart")
local GAME_PROFILE_ID = "mineracao"

-- Even scales only: they match the game's shader pixel by pixel. 6x is the game at 1920x1080.
local DEFAULT_SCALE = 6
local MIN_SCALE = 2
local MAX_SCALE = 24
local POLL_SECONDS = 1 / 30

local TILED_X = 1
local TILED_Y = 2

local prefs = nil
local cleanEdge = nil
local appListeners = {}

local dialog = nil
local timer = nil
local quantize = nil
local watchedSprite = nil
local spriteListeners = {}
local watchedFrame = 0
local centerX, centerY = 0, 0
local dragX, dragY = nil, nil
local merged = nil
local rendered = nil

local function clamp(value, low, high)
  return math.max(low, math.min(high, value))
end

local function toPixel(color)
  return app.pixelColor.rgba(color.red, color.green, color.blue, 255)
end

local function toColor(pixel)
  local pc = app.pixelColor
  return Color { r = pc.rgbaR(pixel), g = pc.rgbaG(pixel), b = pc.rgbaB(pixel) }
end

-- The art changed: flatten the sprite again on the next paint.
local function invalidateArt()
  merged = nil
  rendered = nil
  if dialog then
    dialog:repaint()
  end
end

-- Only the view or a filter option changed.
local function invalidateView()
  rendered = nil
  if dialog then
    dialog:repaint()
  end
end

local function loadGameQuantizer()
  local settingsPath = app.fs.joinPath(GAME_FOLDER, "Content", "levels", "editor-settings.json")
  local file = io.open(settingsPath, "r")
  if not file then
    return nil, "Could not read " .. settingsPath
  end
  local text = file:read("a")
  file:close()

  local ok, settings = pcall(json.decode, text)
  if not ok or not settings.PostProcessProfiles then
    return nil, "Could not parse " .. settingsPath
  end

  for _, profile in ipairs(settings.PostProcessProfiles) do
    if profile.Id == GAME_PROFILE_ID then
      local palettePath = app.fs.joinPath(GAME_FOLDER, profile.PalettePath)
      local image = app.fs.isFile(palettePath) and Image { fromFile = palettePath }
      local colors = image and cleanEdge.paletteFromImage(image) or {}
      if #colors == 0 then
        return nil, "Could not load the palette " .. palettePath
      end
      return cleanEdge.quantizer(colors, profile.PaletteDistanceMode == 1)
    end
  end
  return nil, "Profile '" .. GAME_PROFILE_ID .. "' not found in " .. settingsPath
end

local function updateQuantizer()
  quantize = nil
  if not prefs.gamePalette then
    return
  end

  local err
  quantize, err = loadGameQuantizer()
  if not quantize then
    prefs.gamePalette = false
    app.alert { title = TITLE, text = { "The game palette is unavailable.", err } }
  end
end

local function centerView()
  if watchedSprite then
    centerX, centerY = watchedSprite.width / 2, watchedSprite.height / 2
  end
end

local function unwatchSprite()
  for _, listener in ipairs(spriteListeners) do
    -- The sprite may already be closed.
    pcall(function() watchedSprite.events:off(listener) end)
  end
  spriteListeners = {}
  watchedSprite = nil
end

local function watchActiveSprite()
  local sprite = app.sprite
  local frame = app.frame and app.frame.frameNumber or 1
  if sprite ~= watchedSprite then
    unwatchSprite()
    watchedSprite = sprite
    watchedFrame = frame
    if sprite then
      spriteListeners = {
        sprite.events:on("change", invalidateArt),
        sprite.events:on("layervisibility", invalidateArt)
      }
      centerView()
    end
    invalidateArt()
  elseif frame ~= watchedFrame then
    watchedFrame = frame
    invalidateArt()
  end
end

-- Fills `region` (sprite coordinates) with the art over the background, repeating the sprite
-- along the axes of Aseprite's own Tiled Mode so tiles meet their neighbors like in the game.
local function flattenRegion(region, tiledMode, background)
  if not merged then
    merged = Image(watchedSprite.width, watchedSprite.height, ColorMode.RGB)
    merged:drawSprite(watchedSprite, watchedFrame)
  end

  local width, height = merged.width, merged.height
  local firstX, lastX, firstY, lastY = 0, 0, 0, 0
  if tiledMode & TILED_X ~= 0 then
    firstX, lastX = region.x // width, (region.x + region.width - 1) // width
  end
  if tiledMode & TILED_Y ~= 0 then
    firstY, lastY = region.y // height, (region.y + region.height - 1) // height
  end

  local image = Image(region.width, region.height, ColorMode.RGB)
  image:clear(background)
  for tileY = firstY, lastY do
    for tileX = firstX, lastX do
      image:drawImage(merged, Point(tileX * width - region.x, tileY * height - region.y))
    end
  end
  return image
end

-- Renders only the part of the sprite that is visible in a canvas of the given size.
local function renderView(canvasWidth, canvasHeight)
  local scale = prefs.scale
  local originX = math.floor(canvasWidth / 2 - centerX * scale)
  local originY = math.floor(canvasHeight / 2 - centerY * scale)
  local tiledMode = app.preferences.document(watchedSprite).tiled.mode
  local background = prefs.background

  local left, right = (-originX) // scale, (canvasWidth - originX - 1) // scale + 1
  local top, bottom = (-originY) // scale, (canvasHeight - originY - 1) // scale + 1
  -- The filter also rounds the background pixels that touch the art, hence the extra pixel.
  if tiledMode & TILED_X == 0 then
    left, right = math.max(left, -1), math.min(right, watchedSprite.width + 1)
  end
  if tiledMode & TILED_Y == 0 then
    top, bottom = math.max(top, -1), math.min(bottom, watchedSprite.height + 1)
  end

  local view = {
    canvasWidth = canvasWidth,
    canvasHeight = canvasHeight,
    background = toColor(quantize and quantize(background) or background)
  }
  if right > left and bottom > top then
    local region = Rectangle(left - 1, top - 1, right - left + 2, bottom - top + 2)
    view.image = cleanEdge.render(
      flattenRegion(region, tiledMode, background), scale, quantize, prefs.cleanEdge)
    view.x, view.y = originX + left * scale, originY + top * scale
  end
  return view
end

local function paintCanvas(ev)
  local gc = ev.context
  if not watchedSprite then
    gc.color = app.theme.color.window_face
    gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
    return
  end

  if not rendered or rendered.canvasWidth ~= gc.width or rendered.canvasHeight ~= gc.height then
    rendered = renderView(gc.width, gc.height)
  end
  gc.antialias = false
  gc.color = rendered.background
  gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
  if rendered.image then
    gc:drawImage(rendered.image, rendered.x, rendered.y)
  end
end

local function setScale(scale)
  prefs.scale = clamp(scale, MIN_SCALE, MAX_SCALE)
  dialog:modify { id = "zoomIn", enabled = prefs.scale < MAX_SCALE }
  dialog:modify { id = "zoomOut", enabled = prefs.scale > MIN_SCALE }
  dialog:modify { id = "center", text = prefs.scale .. "x" }
  invalidateView()
end

local function onClose()
  prefs.width, prefs.height = dialog.bounds.width, dialog.bounds.height
  dialog = nil
  timer:stop()
  timer = nil
  unwatchSprite()
  merged, rendered, quantize = nil, nil, nil
end

local function openPreview()
  updateQuantizer()

  dialog = Dialog { title = TITLE, resizeable = true, onclose = onClose }
  dialog:canvas {
    id = "canvas",
    width = 320,
    height = 240,
    autoscaling = false,
    hexpand = true,
    vexpand = true,
    onpaint = paintCanvas,
    onmousedown = function(ev)
      dragX, dragY = ev.x, ev.y
    end,
    onmousemove = function(ev)
      if dragX then
        centerX = centerX - (ev.x - dragX) / prefs.scale
        centerY = centerY - (ev.y - dragY) / prefs.scale
        dragX, dragY = ev.x, ev.y
        invalidateView()
      end
    end,
    onmouseup = function()
      dragX, dragY = nil, nil
    end,
    onwheel = function(ev)
      if ev.deltaY ~= 0 then
        setScale(prefs.scale + (ev.deltaY < 0 and 2 or -2))
      end
    end
  }
  dialog:check {
    id = "cleanEdge",
    text = "Clean Edge",
    selected = prefs.cleanEdge,
    onclick = function()
      prefs.cleanEdge = dialog.data.cleanEdge
      invalidateView()
    end
  }
  dialog:check {
    id = "gamePalette",
    text = "Game Palette",
    selected = prefs.gamePalette,
    onclick = function()
      prefs.gamePalette = dialog.data.gamePalette
      updateQuantizer()
      dialog:modify { id = "gamePalette", selected = prefs.gamePalette }
      invalidateView()
    end
  }
  dialog:color {
    id = "background",
    color = toColor(prefs.background),
    onchange = function()
      prefs.background = toPixel(dialog.data.background)
      invalidateView()
    end
  }
  dialog:newrow()
  dialog:button { id = "zoomOut", text = "-", onclick = function() setScale(prefs.scale - 2) end }
  dialog:button {
    id = "center",
    text = prefs.scale .. "x",
    onclick = function()
      centerView()
      setScale(DEFAULT_SCALE)
    end
  }
  dialog:button { id = "zoomIn", text = "+", onclick = function() setScale(prefs.scale + 2) end }

  watchActiveSprite()
  -- Playback and timeline moves do not raise an event for every frame.
  timer = Timer { interval = POLL_SECONDS, ontick = watchActiveSprite }
  timer:start()

  dialog:show { wait = false }
  if prefs.width and prefs.height then
    local bounds = dialog.bounds
    dialog.bounds = Rectangle(bounds.x, bounds.y, prefs.width, prefs.height)
  end
end

function init(plugin)
  cleanEdge = dofile(app.fs.joinPath(plugin.path, "clean_edge.lua"))

  prefs = plugin.preferences
  if prefs.cleanEdge == nil then prefs.cleanEdge = true end
  if prefs.gamePalette == nil then prefs.gamePalette = true end
  prefs.scale = prefs.scale or DEFAULT_SCALE
  prefs.background = prefs.background or app.pixelColor.rgba(0x41, 0x5d, 0x66, 255)

  plugin:newCommand {
    id = "CleanEdgePreviewToggle",
    title = TITLE,
    group = "view_controls",
    onclick = function()
      if dialog then
        dialog:close()
      else
        openPreview()
      end
    end,
    onenabled = function()
      return app.isUIAvailable and (dialog ~= nil or app.sprite ~= nil)
    end,
    onchecked = function()
      return dialog ~= nil
    end
  }

  -- Covers commands that change the result without changing the sprite, such as Tiled Mode.
  appListeners = { app.events:on("aftercommand", function()
    if dialog then
      invalidateArt()
    end
  end) }
end

function exit()
  for _, listener in ipairs(appListeners) do
    app.events:off(listener)
  end
  appListeners = {}
  if dialog then
    dialog:close()
  end
end
