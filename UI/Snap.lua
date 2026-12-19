--[[ DreamSuite: one snap grid for everything you can drag around (SimpleAlerts groups, the orb, the GCD dot).
     The grid size is a single setting for the whole suite (account wide). While you drag, faint lines show the grid
     and the thing you hold jumps from line to line; hold Alt to move it freely. WoW 3.3.5a / Lua 5.1 ]]
local DS = DreamSuite
local Snap = {}
DS.Snap = Snap

Snap.SIZES = { "0", "5", "10", "20", "40" }
Snap.LABELS = { ["0"] = "Off", ["5"] = "5 px", ["10"] = "10 px", ["20"] = "20 px", ["40"] = "40 px" }

function Snap.Size()
    local n = DreamSuiteDB and DreamSuiteDB.snapSize
    if n == nil then return 10 end
    return tonumber(n) or 10
end
function Snap.SetSize(n)
    if DreamSuiteDB then DreamSuiteDB.snapSize = tonumber(n) or 0 end
    Snap.Refresh()
end
function Snap.Round(v, size)
    if not size or size <= 0 then return v end
    return math.floor(v / size + 0.5) * size
end

-- an options entry any module can drop into its page
function Snap.Option()
    return { type = "choice", key = "snapSize", label = "Snap to grid",
        desc = "When you drag icons, groups or the orb, they jump to a grid. Faint lines show it while you drag; hold Alt to move freely. One setting for every DreamSuite module.",
        values = Snap.SIZES, valueLabels = Snap.LABELS,
        get = function() return tostring(Snap.Size()) end, set = function(v) Snap.SetSize(v) end }
end

-- ------------------------------------------------------------ the grid lines
local grid, lines = nil, {}
local MAX_LINES = 400

local function Lines(size)
    if not grid then
        grid = CreateFrame("Frame", "DreamSuiteSnapGrid", UIParent)
        grid:SetAllPoints(UIParent)
        grid:SetFrameStrata("BACKGROUND")
        grid:EnableMouse(false)
        grid:Hide()
    end
    for _, t in ipairs(lines) do t:Hide() end
    if not size or size <= 0 then return end
    local w, h = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
    local step = size
    while (w / step + h / step) > MAX_LINES do step = step * 2 end
    local n = 0
    local function Line(vertical, pos, strong)
        n = n + 1
        local t = lines[n]
        if not t then t = grid:CreateTexture(nil, "BACKGROUND"); lines[n] = t end
        t:ClearAllPoints()
        if vertical then t:SetWidth(1); t:SetHeight(h); t:SetPoint("BOTTOMLEFT", grid, "BOTTOMLEFT", pos, 0)
        else t:SetHeight(1); t:SetWidth(w); t:SetPoint("BOTTOMLEFT", grid, "BOTTOMLEFT", 0, pos) end
        if strong then t:SetTexture(1, 0.82, 0, 0.35) else t:SetTexture(1, 1, 1, 0.12) end
        t:Show()
    end
    local cx, cy = Snap.Round(w / 2, step), Snap.Round(h / 2, step)
    for x = 0, w, step do Line(true, x, x == cx) end
    for y = 0, h, step do Line(false, y, y == cy) end
end

function Snap.Refresh()
    if grid and grid:IsShown() then Lines(Snap.Size()) end
end

-- ------------------------------------------------------------ dragging
-- Begin(frame, anchor): anchor is the point of the frame that sits on the grid ("TOPLEFT" or "CENTER").
-- The frame is re-anchored to the screen's bottom-left corner while it is held.
local drag
local driver = CreateFrame("Frame")
driver:Hide()

local function AnchorPos(frame, anchor)
    local k = (frame:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
    if anchor == "CENTER" then
        local x, y = frame:GetCenter()
        if not x then return end
        return x * k, y * k
    end
    local l, t = frame:GetLeft(), frame:GetTop()
    if not l then return end
    return l * k, t * k
end

local function Cursor()
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale() or 1
    return x / s, y / s
end

driver:SetScript("OnUpdate", function()
    if not drag then driver:Hide() return end
    local cx, cy = Cursor()
    local x, y = drag.ax + (cx - drag.cx), drag.ay + (cy - drag.cy)
    if not IsAltKeyDown() then
        local size = Snap.Size()
        x, y = Snap.Round(x, size), Snap.Round(y, size)
    end
    local f = drag.frame
    local sc = f:GetScale() or 1
    f:ClearAllPoints()
    f:SetPoint(drag.anchor, UIParent, "BOTTOMLEFT", x / sc, y / sc)
end)

function Snap.Begin(frame, anchor)
    anchor = anchor or "TOPLEFT"
    local ax, ay = AnchorPos(frame, anchor)
    if not ax then return end
    local cx, cy = Cursor()
    drag = { frame = frame, anchor = anchor, ax = ax, ay = ay, cx = cx, cy = cy }
    Lines(Snap.Size())
    if grid then grid:Show() end
    driver:Show()
end

function Snap.End(frame)
    if drag and (not frame or drag.frame == frame) then drag = nil end
    driver:Hide()
    if grid and not Snap.pinned then grid:Hide() end
end

-- keep the grid on screen (e.g. while a layout dialog is open)
function Snap.Pin(on)
    Snap.pinned = on and true or false
    if on then Lines(Snap.Size()); if grid then grid:Show() end
    elseif not drag and grid then grid:Hide() end
end
