if not WeakAuras.IsLibsOK() then return end

---@type string
local AddonName = ...
---@class Private
local Private = select(2, ...)

--- @class CircularProgressTextureBase
Private.CircularProgressTextureBase = {}

--- @class CircularProgressTextureInstance
--- @field crop_x number
--- @field crop_y number
--- @field mirror boolean
--- @field mirror_h boolean
--- @field mirror_v boolean
--- @field texRotation number
--- @field visible boolean
--- @field textures Texture[]
--- @field angle1 number
--- @field angle2 number
--- @field offset number
--- @field width number
--- @field height number
--- @field scalex number
--- @field scaley number

--- @class CircularProgressTextureOptions
--- @field crop_x number
--- @field crop_y number
--- @field mirror boolean
--- @field texRotation number
--- @field texture number|string
--- @field desaturated boolean
--- @field blendMode BlendMode
--- @field auraRotation number Backport: degrees, added to texRotation for texture-coordinate rotation
--- @field width number
--- @field height number
--- @field offset number

-- Fixed quadrants in clockwise order, starting at twelve o'clock.
-- Each texture anchors its inner corner to the center. x/y are its lower-left UVs.
local quadrants = {
  { "BOTTOMLEFT", "TOPRIGHT", 0.5, 0.5 },
  { "TOPLEFT", "BOTTOMRIGHT", 0.5, 1 },
  { "TOPRIGHT", "BOTTOMLEFT", 0, 1 },
  { "BOTTOMRIGHT", "TOPLEFT", 0, 0.5 },
}

local function CreateClip(parent)
  local clip = CreateFrame("ScrollFrame", nil, parent)
  local canvas = CreateFrame("Frame", nil, clip)
  clip:SetScrollChild(canvas)
  canvas:SetAllPoints(clip)
  clip:Hide()
  return clip, canvas
end

-- A 3.3.5a ScrollFrame composites its child in a single render pass. Keep the
-- spinners together at the region's frame level, in background/foreground/overlay order.
--- @class CircularProgressTextureGroup
--- @field frame Frame
--- @field clip ScrollFrame
--- @field canvas Frame
--- @field visibleCount number
--- @type fun(frame: Frame): CircularProgressTextureGroup
function Private.CircularProgressTextureBase.createGroup(frame)
  local clip, canvas = CreateClip(frame)
  clip:SetFrameLevel(frame:GetFrameLevel())
  clip:SetAllPoints(frame)
  return { frame = frame, clip = clip, canvas = canvas, visibleCount = 0 }
end

local function SetClipShown(self, shown)
  if self.clipShown == shown then
    return
  end
  self.clipShown = shown
  local group = self.group
  if shown then
    if group then
      group.visibleCount = group.visibleCount + 1
      if group.visibleCount == 1 then group.clip:Show() end
    end
    self.clip:Show()
  else
    self.clip:Hide()
    self.canvas:SetScript("OnUpdate", nil)
    if group then
      group.visibleCount = group.visibleCount - 1
      if group.visibleCount == 0 then group.clip:Hide() end
    end
  end
end

-- Sample the original texture at the four final screen positions. Both rectangles
-- and wedges are parallelograms, specified by their lower-left point and two edges.
local function SetTexCoords(self, texture, x, y, rightX, rightY, upX, upY)
  local transform = Private.TextureCoords.TransformPoint
  local cropX, cropY = self.crop_x or 1, self.crop_y or 1
  local rotation = (self.texRotation or 0) + (self.auraRotation or 0)
  local mirrorH = self.mirror_h
  if self.mirror then mirrorH = not mirrorH end
  local mirrorV = self.mirror_v
  local ulx, uly = transform(x + upX, y + upY, cropX, cropY, rotation, mirrorH, mirrorV)
  local llx, lly = transform(x, y, cropX, cropY, rotation, mirrorH, mirrorV)
  local urx, ury = transform(x + rightX + upX, y + rightY + upY, cropX, cropY, rotation, mirrorH, mirrorV)
  local lrx, lry = transform(x + rightX, y + rightY, cropX, cropY, rotation, mirrorH, mirrorV)
  texture:SetTexCoord(ulx, uly, llx, lly, urx, ury, lrx, lry)
end

local function CreateWedge(self)
  local texture = self.canvas:CreateTexture(nil, self.layer)
  Private.FixTextureDesaturation(texture)
  texture:SetPoint("BOTTOMLEFT", self.canvas, "CENTER")
  Private.SetTextureOrAtlas(texture, self.texturePath, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  texture:SetDesaturated(self.desaturated or false)
  if self.blendMode then texture:SetBlendMode(self.blendMode) end
  if self.red then texture:SetVertexColor(self.red, self.green, self.blue, self.alpha) end
  self.textures[#self.textures + 1] = texture

  -- Build 12340 applies simultaneous animations in creation order. A zero
  -- duration and a long end delay hold their final transforms on every tick.
  local group = texture:CreateAnimationGroup()
  group:SetLooping("REPEAT")
  local tilt = group:CreateAnimation("Rotation")
  local scale = group:CreateAnimation("Scale")
  local rotate = group:CreateAnimation("Rotation")
  for _, animation in ipairs({tilt, scale, rotate}) do
    animation:SetOrder(1)
    animation:SetOrigin("BOTTOMLEFT", 0, 0)
    animation:SetDuration(0)
    animation:SetEndDelay(1e9)
  end
  tilt:SetDegrees(45)
  return { texture = texture, group = group, scale = scale, rotate = rotate }
end

-- Half-extent of a ray in the normalized rectangle. The physical direction
-- changes with the aspect ratio, while the point on the source image stays fixed.
local function RayToEdge(angle)
  local x, y = Private.TextureCoords.AngleToCoord(angle)
  return x - 0.5, 0.5 - y
end

local sqrt2 = math.sqrt(2)

local function DrawWedge(self, index, angle1, angle2, width, height)
  local wedge = self.wedges[index]
  if not wedge then
    wedge = CreateWedge(self)
    self.wedges[index] = wedge
  end
  -- A timer usually moves only one boundary. Reuse a stationary partial quadrant.
  if wedge.angle1 == angle1 and wedge.angle2 == angle2 and wedge.width == width and wedge.height == height
    and wedge.group:IsPlaying() then
    return
  end
  local ax, ay = RayToEdge(angle1)
  local bx, by = RayToEdge(angle2)
  local x1, y1 = width * ax, height * ay
  local x2, y2 = width * bx, height * by
  local halfAngle = math.atan2(y1 * x2 - x1 * y2, x1 * x2 + y1 * y2) * 0.5

  -- Rotating a rectangle 45 degrees puts its two edges on opposite sides of
  -- vertical. Scale their separation to the opening angle, then turn its
  -- bisector onto the arc. Each edge reaches the viewport boundary on its ray.
  local scaleX = sqrt2 * math.sin(halfAngle)
  local scaleY = sqrt2 * math.cos(halfAngle)
  -- Scale animations clamp each factor to 0.001. Shrink the base rectangle
  -- by the same ratio for very narrow arcs so the transformed edges stay exact.
  local baseScale = math.min(1, scaleX / 0.001)
  if baseScale <= 0 then
    wedge.group:Stop()
    wedge.texture:Hide()
    return
  end
  wedge.texture:Show()
  wedge.texture:SetSize(math.sqrt(x2 * x2 + y2 * y2) * baseScale, math.sqrt(x1 * x1 + y1 * y1) * baseScale)
  -- SetSize queues layout. Resolve the base vertices before this frame's animations.
  wedge.texture:GetRect()
  wedge.scale:SetScale(scaleX / baseScale, scaleY / baseScale)
  wedge.rotate:SetRadians(-math.atan2(x1, y1) - halfAngle)
  SetTexCoords(self, wedge.texture, 0.5, 0.5, bx, -by, ax, -ay)
  wedge.angle1, wedge.angle2, wedge.width, wedge.height = angle1, angle2, width, height
  if not wedge.group:IsPlaying() then wedge.group:Play() end
end

local function HideWedges(self, first)
  for i = first, #self.wedges do
    local wedge = self.wedges[i]
    if wedge.group:IsPlaying() then wedge.group:Stop() end
    wedge.texture:Hide()
  end
end

-- Build 12340 runs the canvas OnUpdate immediately before it transforms its
-- textures. Commit both quadrants and wedges here so a draw between slider
-- updates cannot see new UVs on the previous pose or an unrotated rectangle.
local function DrawArc(canvas)
  canvas:SetScript("OnUpdate", nil)
  local self = canvas.spinner
  local startAngle, endAngle = self.drawStartAngle, self.drawEndAngle
  for i, quadrant in ipairs(quadrants) do
    local texture = self.textures[i]
    if self.quadrantUVsDirty then
      SetTexCoords(self, texture, quadrant[3], quadrant[4], 0.5, 0, 0, -0.5)
    end
    local edge = (i - 1) * 90
    if edge < startAngle then edge = edge + 360 end
    if edge + 90 <= endAngle then
      texture:Show()
    else
      texture:Hide()
    end
  end
  self.quadrantUVsDirty = false

  local used = 0
  if startAngle % 90 ~= 0 then
    used = 1
    local nextEdge = (math.floor(startAngle / 90) + 1) * 90
    DrawWedge(self, used, startAngle, math.min(nextEdge, endAngle), self.clipWidth, self.clipHeight)
  end
  local lastEdge = math.floor(endAngle / 90) * 90
  if lastEdge >= startAngle and lastEdge < endAngle then
    used = used + 1
    DrawWedge(self, used, lastEdge, endAngle, self.clipWidth, self.clipHeight)
  end
  HideWedges(self, used + 1)
end

local function InvalidateTexCoords(self)
  self.quadrantUVsDirty = true
  for _, wedge in ipairs(self.wedges) do
    wedge.angle1 = nil
  end
end

--- @class CircularProgressTextureInstance
local funcs = {
  --- @type fun(self: CircularProgressTextureInstance, auraRotation: number)
  SetAuraRotation = function(self, auraRotation)
    self.auraRotation = auraRotation or 0
    InvalidateTexCoords(self)
    self:UpdateTextures()
  end,
  --- @type fun(self: CircularProgressTextureInstance, texture: number|string)
  SetTextureOrAtlas = function(self, texture)
    self.texturePath = texture
    for _, part in ipairs(self.textures) do
      Private.SetTextureOrAtlas(part, texture, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    end
  end,
  --- @type fun(self: CircularProgressTextureInstance, desaturated: boolean)
  SetDesaturated = function(self, desaturated)
    self.desaturated = desaturated
    for _, part in ipairs(self.textures) do
      part:SetDesaturated(desaturated)
    end
  end,
  --- @type fun(self: CircularProgressTextureInstance, blendMode: BlendMode)
  SetBlendMode = function(self, blendMode)
    self.blendMode = blendMode
    for _, part in ipairs(self.textures) do
      part:SetBlendMode(blendMode)
    end
  end,
  --- @type fun(self: CircularProgressTextureInstance)
  Show = function(self)
    if self.visible then return end
    self.visible = true
    self:UpdateTextures()
  end,
  --- @type fun(self: CircularProgressTextureInstance)
  Hide = function(self)
    self.visible = false
    SetClipShown(self, false)
  end,
  --- @type fun(self: CircularProgressTextureInstance, r: number, g: number, b: number, a: number)
  SetColor = function(self, r, g, b, a)
    self.red, self.green, self.blue, self.alpha = r, g, b, a
    for _, part in ipairs(self.textures) do
      part:SetVertexColor(r, g, b, a)
    end
  end,
  --- @type fun(self: CircularProgressTextureInstance, crop_x: number)
  SetCropX = function(self, crop_x)
    self.crop_x = crop_x
    InvalidateTexCoords(self)
    self:UpdateTextures()
  end,
  --- @type fun(self: CircularProgressTextureInstance, crop_y: number)
  SetCropY = function(self, crop_y)
    self.crop_y = crop_y
    InvalidateTexCoords(self)
    self:UpdateTextures()
  end,
  --- @type fun(self: CircularProgressTextureInstance, texRotation: number)
  SetTexRotation = function(self, texRotation)
    self.texRotation = texRotation
    InvalidateTexCoords(self)
    self:UpdateTextures()
  end,
  --- @type fun(self: CircularProgressTextureInstance, mirror_h: boolean, mirror_v: boolean)
  SetMirrorHV = function(self, mirror_h, mirror_v)
    self.mirror_h = mirror_h
    self.mirror_v = mirror_v
    InvalidateTexCoords(self)
  end,
  --- @type fun(self: CircularProgressTextureInstance, mirror: boolean)
  SetMirror = function(self, mirror)
    self.mirror = mirror
    InvalidateTexCoords(self)
    self:UpdateTextures()
  end,
  --- @type fun(self: CircularProgressTextureInstance, width: number)
  SetWidth = function(self, width)
    self.width = width
  end,
  --- @type fun(self: CircularProgressTextureInstance, height: number)
  SetHeight = function(self, height)
    self.height = height
  end,
  --- @type fun(self: CircularProgressTextureInstance, scalex: number, scaley: number)
  SetScale = function(self, scalex, scaley)
    self.scalex, self.scaley = scalex, scaley
  end,
  --- @type fun(self: CircularProgressTextureInstance)
  UpdateTextures = function(self)
    if not self.visible then return end

    local width = (self.width or 0) * (self.scalex or 1) + 2 * self.offset
    local height = (self.height or 0) * (self.scaley or 1) + 2 * self.offset
    local sweep = self.angle1 and self.angle2 and self.angle2 - self.angle1 or 0
    -- A wrapped interval can end exactly one turn later, e.g. 360 -> 0.
    if sweep < 0 then sweep = 360 - (-sweep % 360) end
    if not (width > 0 and height > 0 and sweep > 0) then
      SetClipShown(self, false)
      if self.drawStartAngle then
        self.drawStartAngle = nil
        for i = 1, 4 do
          self.textures[i]:Hide()
        end
        HideWedges(self, 1)
      end
      return
    end

    if self.clipWidth ~= width or self.clipHeight ~= height then
      self.clip:SetSize(width, height)
      self.clipWidth, self.clipHeight = width, height
    end
    self.drawStartAngle = sweep >= 360 and 0 or self.angle1 % 360
    self.drawEndAngle = self.drawStartAngle + math.min(360, sweep)
    if not self.canvas:GetScript("OnUpdate") then
      self.canvas:SetScript("OnUpdate", DrawArc)
    end
    SetClipShown(self, true)
  end,
  --- @type fun(self: CircularProgressTextureInstance, angle1: number, angle2: number)
  SetProgress = function(self, angle1, angle2)
    self.angle1 = angle1
    self.angle2 = angle2
    self:UpdateTextures()
  end,
}

--- @type fun(frame: Frame, layer: DrawLayer, drawLayer: number, group: CircularProgressTextureGroup?): CircularProgressTextureInstance
function Private.CircularProgressTextureBase.create(frame, layer, drawLayer, group)
  local clip, canvas = CreateClip(group and group.canvas or frame)
  clip:SetPoint("CENTER", frame, "CENTER")
  if not group then clip:SetFrameLevel(frame:GetFrameLevel()) end
  local circularTexture = {
    clip = clip, canvas = canvas, group = group, layer = layer,
    visible = true, clipShown = false, quadrantUVsDirty = true,
    textures = {}, wedges = {}, offset = 0,
  }
  canvas.spinner = circularTexture
  for i, quadrant in ipairs(quadrants) do
    local texture = canvas:CreateTexture(nil, layer)
    Private.FixTextureDesaturation(texture)
    texture:SetPoint(quadrant[1], canvas, "CENTER")
    texture:SetPoint(quadrant[2], canvas, quadrant[2])
    texture:Hide()
    circularTexture.textures[i] = texture
  end
  for name, func in pairs(funcs) do
    circularTexture[name] = func
  end
  return circularTexture
end

--- @type fun(circularTexture: CircularProgressTextureInstance, options: CircularProgressTextureOptions)
function Private.CircularProgressTextureBase.modify(circularTexture, options)
  circularTexture:SetTextureOrAtlas(options.texture)
  circularTexture:SetDesaturated(options.desaturated)
  circularTexture:SetBlendMode(options.blendMode)
  circularTexture.auraRotation = options.auraRotation or 0
  circularTexture.crop_x = options.crop_x
  circularTexture.crop_y = options.crop_y
  circularTexture.mirror = options.mirror
  circularTexture.texRotation = options.texRotation
  circularTexture.width = options.width
  circularTexture.height = options.height
  circularTexture.offset = options.offset or 0
  circularTexture.scalex = 1
  circularTexture.scaley = 1
  circularTexture.mirror_h = false
  circularTexture.mirror_v = false
  InvalidateTexCoords(circularTexture)

  local group = circularTexture.group
  if group and circularTexture.layer == "BACKGROUND" then
    local padding = math.max(0, circularTexture.offset)
    group.clip:ClearAllPoints()
    group.clip:SetPoint("TOPLEFT", group.frame, "TOPLEFT", -padding, padding)
    group.clip:SetPoint("BOTTOMRIGHT", group.frame, "BOTTOMRIGHT", padding, -padding)
  end
  circularTexture:UpdateTextures()
end
