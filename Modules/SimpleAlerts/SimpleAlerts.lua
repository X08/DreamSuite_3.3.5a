--[[
    SimpleAlerts (DreamSuite module)
    Spells, talent procs, debuffs and cooldowns of your class as small alert icons.

    The settings have the icons of your class in a list on the left. Drag them (or click them) into a group on
    the right. A group is a row of icons on screen that can be moved, and has its own size, spacing and layout.
    Right click an icon in a group to say how it behaves:
      * when it is shown: always, only while it is active, only while it is missing (cooldowns: while it
        recharges / when it is ready), and from how many stacks on
      * what it shows: clock swipe, timer, stack count
      * a visual effect when it asks for attention: glow, pulse or flash
      * a sound when it starts asking for attention
    "Asking for attention" is: a buff or debuff that is up (with enough stacks), a missing buff when you chose to
    be warned about it, a cooldown that is ready.

    Groups and their icons are saved per class in the DreamSuite settings, so they are part of the profile.
    /sa unlock | lock | reset | audit | list
]]
local DS = DreamSuite
local SA = {}
DS.SimpleAlerts = SA

local M = DS.RegisterModule({
    id      = "SimpleAlerts",
    title   = "SimpleAlerts",
    desc    = "Alert icons for the spells, procs and cooldowns of your spec: grouped, with sounds and effects",
    slash   = { "/sa", "/simplealerts" },
})

local TREES = {
    WARRIOR = { "Arms", "Fury", "Protection" }, PALADIN = { "Holy", "Protection", "Retribution" },
    HUNTER = { "Beast Mastery", "Marksmanship", "Survival" }, ROGUE = { "Assassination", "Combat", "Subtlety" },
    PRIEST = { "Discipline", "Holy", "Shadow" }, DEATHKNIGHT = { "Blood", "Frost", "Unholy" },
    SHAMAN = { "Elemental", "Enhancement", "Restoration" }, MAGE = { "Arcane", "Fire", "Frost" },
    WARLOCK = { "Affliction", "Demonology", "Destruction" }, DRUID = { "Balance", "Feral Combat", "Restoration" },
}
local FALLBACK_NAME = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
    DEATHKNIGHT = "Death Knight", SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid" }
local KIND_COLOR = { buff = { 0.2, 0.9, 0.3 }, debuff = { 0.95, 0.25, 0.25 }, cd = { 0.3, 0.6, 1 } }
local KIND_TEXT = { buff = "Buff or proc on you", debuff = "Debuff you put on the target", cd = "Cooldown" }
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"

-- the built-in game sounds that can be chosen as a warning
SA.SOUNDS = {
    { "RaidWarning", "Raid warning" }, { "RaidBossEmoteWarning", "Boss emote" }, { "ReadyCheck", "Ready check" },
    { "AlarmClockWarning1", "Alarm 1" }, { "AlarmClockWarning2", "Alarm 2" }, { "AlarmClockWarning3", "Alarm 3" },
    { "MapPing", "Ping" }, { "TellMessage", "Whisper" }, { "LevelUp", "Level up" }, { "AuctionWindowOpen", "Bell" },
}
-- alpha of the stacks just below the full amount, for 2 or 3 steps of fade-in
SA.FADES = { [1] = { 0.4 }, [2] = { 0.2, 0.5 }, [3] = { 0.15, 0.3, 0.55 } }
SA.EFFECTS = { { "none", "None" }, { "glow", "Glow" }, { "pulse", "Pulse" }, { "flash", "Flash" } }

local defaults = {
    groups = {},            -- class -> list of groups { name, items = { item... }, size, spacing, perRow, vertical, combatOnly, point, relPoint, x, y }
    followSpec = true, tooltips = false, locked = true, border = "none",
}
local db
local function DB()
    if not db then
        -- the module was called SimpleActions for a few builds: take its settings along
        local data = DreamSuiteDB.data
        if data.SimpleActions and not data.SimpleAlerts then data.SimpleAlerts, data.SimpleActions = data.SimpleActions, nil end
        db = DS.GetDB("SimpleAlerts", defaults)
    end
    return db
end
SA.db = DB

------------------------------------------------------------ catalogue helpers
local function Entries(class)
    return (DS.SimpleAlertsSpells and DS.SimpleAlertsSpells[class]) or {}
end
SA.Entries = Entries

local function Key(e) return e.kind .. ":" .. e.id end
SA.Key = Key

local byKeyCache = {}
local function ByKey(class)
    if not byKeyCache[class] then
        local t = {}
        for _, e in ipairs(Entries(class)) do t[Key(e)] = e end
        byKeyCache[class] = t
    end
    return byKeyCache[class]
end
SA.ByKey = ByKey

local function PlayerClass()
    local _, class = UnitClass("player")
    return class
end

-- ranked names ("Deadly Poison IX") match every rank
local function Norm(name)
    if not name then return nil end
    return (name:gsub("%s+[IVX]+$", ""))
end

local function IconOf(e)
    local _, _, icon = GetSpellInfo(e.id)
    return icon or QUESTION
end

------------------------------------------------------------ groups and their icons (saved in the profile)
local function NewItem(e)
    local item = { key = Key(e), when = (e.mode == "missing") and "inactive" or "always",
        minStacks = 0, swipe = true, timer = true, stacks = true, effect = "glow", sound = "none" }
    return item
end
SA.NewItem = NewItem

local function Groups(class, create)
    local gs = DB().groups
    if not gs[class] and create then gs[class] = {} end
    return gs[class]
end
SA.Groups = Groups

-- groups hang from the top-left corner of their first icon, so they grow right and down
-- and never shift when icons come and go; positions are offsets from the screen's bottom-left
function SA.DefaultX() return math.floor((GetScreenWidth() or 1024) / 2 / (UIParent:GetScale() or 1)) - 60 end
function SA.DefaultY(n) return math.floor((GetScreenHeight() or 768) / 2 / (UIParent:GetScale() or 1)) - 140 - ((n or 1) - 1) * 56 end

function SA.NewGroup(class, name)
    local gs = Groups(class, true)
    local n = #gs + 1
    local g = { name = name or ("Group " .. n), items = {}, size = 40, spacing = 4, perRow = 8,
        vertical = false, combatOnly = false, point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = SA.DefaultX(), y = SA.DefaultY(n) }
    gs[n] = g
    SA.Changed()
    return g, n
end

function SA.DeleteGroup(class, gi)
    local gs = Groups(class)
    if gs and gs[gi] then table.remove(gs, gi) end
    SA.Changed()
end

-- where an item of this class sits now: group index, item index
local function Find(class, key)
    for gi, g in ipairs(Groups(class) or {}) do
        for ii, it in ipairs(g.items) do
            if it.key == key then return gi, ii end
        end
    end
end
SA.Find = Find

-- put an icon in a group (before `index`, or last). An icon is in one group at most: it moves
function SA.AddItem(class, gi, e, index)
    local g = Groups(class) and Groups(class)[gi]
    if not g then return nil end
    local oldG, oldI = Find(class, Key(e))
    local item
    if oldG then
        item = Groups(class)[oldG].items[oldI]
        table.remove(Groups(class)[oldG].items, oldI)
        if oldG == gi and index and index > oldI then index = index - 1 end
    else
        item = NewItem(e)
    end
    if index and index >= 1 and index <= #g.items then
        table.insert(g.items, index, item)
    else
        g.items[#g.items + 1] = item
    end
    SA.Changed()
    return item
end

function SA.RemoveItem(class, key)
    local gi, ii = Find(class, key)
    if gi then
        table.remove(Groups(class)[gi].items, ii)
        SA.Changed()
    end
end

function SA.ClearClass(class)
    DB().groups[class] = nil
    SA.Changed()
end

-- one icon set up the way you like it: give the others in its group the same look, effect and sound
function SA.CopyLook(class, item)
    local gi = Find(class, item.key)
    if not gi then return end
    for _, it in ipairs(Groups(class)[gi].items) do
        if it ~= item then
            it.swipe, it.timer, it.stacks, it.effect, it.sound = item.swipe, item.timer, item.stacks, item.effect, item.sound
        end
    end
    SA.Changed()
end

function SA.Set(item, field, value)
    item[field] = value
    SA.Changed()
end

-- old versions kept a flat list of picks per class: turn it into one group
local function Migrate()
    local d = DB()
    if type(d.sel) ~= "table" then return end
    for class, picks in pairs(d.sel) do
        if next(picks) and not (d.groups[class] and #d.groups[class] > 0) then
            local g = SA.NewGroup(class, "Group 1")
            for _, e in ipairs(Entries(class)) do
                local mode = picks[Key(e)]
                if mode then
                    local item = NewItem(e)
                    item.when = (mode == "missing") and "inactive" or (mode == "hide" and "active" or "always")
                    g.items[#g.items + 1] = item
                end
            end
        end
    end
    d.sel = nil
end

------------------------------------------------------------ the active talent tree
local tree = 0          -- 0 = unknown (no points spent): then nothing is filtered away

function SA.DetectTree()
    local best, bestPts = 0, 0
    local group = GetActiveTalentGroup and GetActiveTalentGroup() or nil
    for t = 1, 3 do
        local ok, _, _, pts = pcall(GetTalentTabInfo, t, false, false, group)
        pts = ok and tonumber(pts) or 0
        if pts > bestPts then best, bestPts = t, pts end
    end
    tree = best
    return tree
end
function SA.Tree() return tree end

------------------------------------------------------------ what one icon shows
local buffs, debuffs = {}, {}

local function Format(t)
    if t >= 3600 then return string.format("%dh", math.ceil(t / 3600)) end
    if t >= 60 then return string.format("%dm", math.ceil(t / 60)) end
    if t >= 10 then return string.format("%d", t) end
    return string.format("%.1f", t)
end

-- a spell you have learned is shown whatever tree it is filed under: Corruption or Immolate is
-- used by every warlock, not only the tree the catalogue lists it in. (Passive talent procs of
-- another tree are not in your spell book, so those still follow the tree.)
function SA.Known(e)
    if e.kind == "cd" then return false end             -- cooldowns already hide when not learned
    return GetSpellInfo(e.name) ~= nil
end

local function ScanAuras()
    for k in pairs(buffs) do buffs[k] = nil end
    for k in pairs(debuffs) do debuffs[k] = nil end
    for i = 1, 40 do
        local name, _, _, count, _, duration, expires = UnitBuff("player", i)
        if not name then break end
        buffs[Norm(name)] = { count = count or 0, duration = duration or 0, expires = expires or 0 }
    end
    if UnitExists("target") then
        for i = 1, 40 do
            local name, _, _, count, _, duration, expires, caster = UnitDebuff("target", i)
            if not name then break end
            if caster == "player" then
                debuffs[Norm(name)] = { count = count or 0, duration = duration or 0, expires = expires or 0 }
            end
        end
    end
end

-- visible?, lit (asking for attention)?, alpha, count, swipe start, swipe duration, timer text
local function Evaluate(e, o, preview)
    local present, count, start, dur, text = false, 0, 0, 0, nil
    local when, minS = o.when or "always", o.minStacks or 0
    if e.kind == "cd" then
        local s, d = GetSpellCooldown(e.name)
        if s == nil then
            if not preview then return false end             -- not learned
            s, d = 0, 0
        end
        present = s > 0 and d > 1.5                           -- "active" = recharging
        if present then start, dur = s, d; text = Format(math.max(0, s + d - GetTime())) end
    else
        local info = (e.kind == "buff" and buffs or debuffs)[Norm(e.name)]
        if info then
            present, count = true, info.count or 0
            if info.duration > 0 then
                start, dur = info.expires - info.duration, info.duration
                text = Format(math.max(0, info.expires - GetTime()))
            end
        end
    end
    local vis
    if when == "active" then vis = present
    elseif when == "inactive" then vis = not present
    else vis = true end
    local full = math.max(minS, e.stacks or 0, 1)
    local fade = (e.kind ~= "cd" and o.fade) or 0
    if fade >= full then fade = full - 1 end
    local need = (fade > 0) and (full - fade) or minS
    if vis and e.kind ~= "cd" and need > 1 and when ~= "inactive" then vis = present and count >= need end
    local lit
    if e.kind == "cd" then
        lit = (not present) and when ~= "active"
    elseif when == "inactive" then
        lit = not present
    else
        lit = present and count >= math.max(minS, e.stacks or 0, 1)
    end
    local alpha = 1
    if e.kind == "cd" then
        if present then alpha = 0.5 end
    elseif when ~= "inactive" and not present then
        alpha = 0.35
    elseif fade > 0 and present and count < full and count >= full - fade then
        local steps = SA.FADES[fade] or SA.FADES[2]
        alpha = steps[count - (full - fade) + 1] or 0.5
    end
    local ghost = preview and not vis      -- hidden by its own rules: shown as a blue ghost while setting up
    if preview then vis = true end
    return vis, lit and not ghost, alpha, (count > 1) and count or nil, start, dur, text, ghost
end

------------------------------------------------------------ the groups on screen
local gframes = {}
local litMap = setmetatable({}, { __mode = "k" })     -- item -> was asking for attention
local acc, pulse = 0, 0
local mutedUntil = 0
local previewAll = false
SA.gframes = gframes

SA.BORDERS = { "none", "line", "metal", "kind" }
local BORDER_BACKDROP = {
    line  = { edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 },
    kind  = { edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 },
    metal = { edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 8 },
}
local KIND_COLOR = { buff = { 0.75, 0.78, 0.85 }, debuff = { 0.85, 0.2, 0.2 }, cd = { 0.9, 0.75, 0.3 } }
local function StyleBorder(b, style, kind, ghost)
    if style ~= b.borderStyle then
        b.borderStyle = style
        if style == "none" or not BORDER_BACKDROP[style] then b.border:Hide()
        else b.border:SetBackdrop(BORDER_BACKDROP[style]); b.border:Show() end
    end
    if style == "none" or not BORDER_BACKDROP[style] then return end
    if ghost then b.border:SetBackdropBorderColor(0.4, 0.6, 1); return end
    if style == "line" then b.border:SetBackdropBorderColor(0.75, 0.78, 0.85)
    elseif style == "kind" then local c = KIND_COLOR[kind] or KIND_COLOR.buff; b.border:SetBackdropBorderColor(c[1], c[2], c[3])
    else b.border:SetBackdropBorderColor(1, 1, 1) end
end

local function NewIcon(gf, i)
    local b = CreateFrame("Frame", nil, gf)
    b:EnableMouse(false)
    b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetAllPoints(b); b.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.cd = CreateFrame("Cooldown", nil, b); b.cd:SetAllPoints(b)
    -- the edge around the icon: none, a thin line, metal or coloured by kind (Display tab)
    b.border = CreateFrame("Frame", nil, b)
    b.border:SetPoint("TOPLEFT", -2, 2); b.border:SetPoint("BOTTOMRIGHT", 2, -2)
    b.border:SetFrameLevel(b:GetFrameLevel() + 3)
    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border"); b.glow:SetBlendMode("ADD")
    b.glow:SetPoint("CENTER"); b.glow:Hide()
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -2, 2)
    b.timer = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    b.timer:SetPoint("CENTER", 0, 0)
    b:SetScript("OnEnter", function(self)
        if not (self.entry and DB().tooltips) then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink("spell:" .. self.entry.id)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    gf.icons[i] = b
    return b
end

local function BuildGroupFrame(gi)
    local gf = CreateFrame("Frame", "SimpleAlertsGroup" .. gi, UIParent)
    gf.icons = {}
    gf:SetWidth(140); gf:SetHeight(40)
    gf:SetFrameStrata("MEDIUM")
    gf:SetClampedToScreen(true)
    gf:RegisterForDrag("LeftButton")
    gf:SetScript("OnDragStart", function(self) if not DB().locked or SA.layoutOpen then DS.Snap.Begin(self, "TOPLEFT") end end)
    gf:SetScript("OnDragStop", function(self)
        DS.Snap.End(self)
        local g = self.group
        if not g then return end
        local left, top = self:GetLeft(), self:GetTop()
        if left and top then
            g.point, g.relPoint, g.x, g.y = "TOPLEFT", "BOTTOMLEFT", left, top
            self:ClearAllPoints(); self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        end
    end)
    gf.back = gf:CreateTexture(nil, "BACKGROUND")
    gf.back:SetTexture(0.2, 0.5, 1, 0.25); gf.back:SetPoint("TOPLEFT", -4, 4); gf.back:SetPoint("BOTTOMRIGHT", 4, -4)
    gf.label = gf:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    gf.label:SetPoint("BOTTOM", gf, "TOP", 0, 6)
    gframes[gi] = gf
    return gf
end

local function LayoutGroup(gf, list)
    local g = gf.group
    local size, gap, per = g.size or 40, g.spacing or 4, math.max(1, g.perRow or 8)
    local n = #list
    for i = 1, n do
        local b = gf.icons[i] or NewIcon(gf, i)
        b:SetWidth(size); b:SetHeight(size)
        b.glow:SetWidth(size * 1.75); b.glow:SetHeight(size * 1.75)
        b.timer:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", math.max(9, size * 0.32), "OUTLINE")
        local col, row
        if g.vertical then col, row = math.floor((i - 1) / per), (i - 1) % per
        else col, row = (i - 1) % per, math.floor((i - 1) / per) end
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", gf, "TOPLEFT", col * (size + gap), -row * (size + gap))
        b:Show()
    end
    for i = n + 1, #gf.icons do gf.icons[i]:Hide() end
    local cols, rows
    if g.vertical then rows = math.min(math.max(n, 1), per); cols = math.max(1, math.ceil(n / per))
    else cols = math.min(math.max(n, 1), per); rows = math.max(1, math.ceil(n / per)) end
    gf:SetWidth(cols * size + (cols - 1) * gap)
    gf:SetHeight(rows * size + (rows - 1) * gap)
end

local function PlayAlert(item)
    if item.sound and item.sound ~= "none" and GetTime() >= mutedUntil then
        PlaySound(item.sound)
    end
end

local function Update()
    local d = DB()
    local class = PlayerClass()
    local groups = Groups(class) or {}
    previewAll = (not d.locked) or SA.layoutOpen or false
    ScanAuras()
    local byKey = ByKey(class)
    for gi, g in ipairs(groups) do
        local gf = gframes[gi] or BuildGroupFrame(gi)
        gf.group = g
        local hidden = g.combatOnly and d.locked and not previewAll and not UnitAffectingCombat("player")
        local list, states = {}, {}
        if not hidden then
            for _, item in ipairs(g.items) do
                local e = byKey[item.key]
                local specOk = e and (not d.followSpec or e.spec == 0 or tree == 0 or e.spec == tree or SA.Known(e))
                if e and not specOk and previewAll then
                    -- another talent tree's icon: a ghost while setting up
                    list[#list + 1] = { e = e, item = item }
                    states[#list] = { alpha = 0.6, ghost = true }
                    litMap[item] = nil
                elseif specOk then
                    local vis, lit, alpha, count, start, dur, text, ghost = Evaluate(e, item, previewAll)
                    if vis then
                        list[#list + 1] = { e = e, item = item }
                        states[#list] = { alpha = alpha, lit = lit, count = count, start = start, dur = dur, text = text, ghost = ghost }
                    end
                    -- the sound: when an icon starts asking for attention
                    if lit and not litMap[item] then PlayAlert(item) end
                    litMap[item] = lit and true or nil
                end
            end
        end
        local key = #list .. ":" .. (g.size or 40) .. ":" .. (g.spacing or 4) .. ":" .. (g.perRow or 8) .. ":" .. tostring(g.vertical)
        for _, it in ipairs(list) do key = key .. "," .. it.item.key end
        if key ~= gf.layoutKey then gf.layoutKey = key; LayoutGroup(gf, list) end
        for i, it in ipairs(list) do
            local b, st, o = gf.icons[i], states[i], it.item
            if b.entry ~= it.e then
                b.entry = it.e; b.tex:SetTexture(IconOf(it.e))
            end
            if st.ghost then
                -- not visible right now by its own rules: a blue see-through copy marks where it will be
                b.tex:SetDesaturated(1); b.tex:SetVertexColor(0.3, 0.55, 1)
                st.alpha, st.count, st.dur, st.text = 0.6, nil, nil, nil
            else
                b.tex:SetDesaturated(nil); b.tex:SetVertexColor(1, 1, 1)
            end
            StyleBorder(b, d.border or "none", it.e.kind, st.ghost)
            b.item, b.lit, b.baseAlpha = o, st.lit, st.alpha
            b:SetAlpha(st.alpha)
            b.fx = (st.lit and o.effect ~= "none") and o.effect or nil
            if b.fx then b.glow:Show() else b.glow:Hide() end
            b.count:SetText((o.stacks ~= false and st.count) and tostring(st.count) or "")
            if o.swipe ~= false and st.dur and st.dur > 0 then
                if b.swStart ~= st.start or b.swDur ~= st.dur then b.cd:SetCooldown(st.start, st.dur); b.swStart, b.swDur = st.start, st.dur end
            elseif b.swDur then
                b.cd:SetCooldown(0, 0); b.swStart, b.swDur = nil, nil
            end
            b.timer:SetText((o.timer ~= false and st.text) or "")
            b:EnableMouse(d.tooltips and d.locked and not SA.layoutOpen and true or false)   -- unlocked: the group frame must get the drag
        end
        local show = #list > 0 or not d.locked
        if not d.locked or SA.layoutOpen then
            gf.back:Show(); gf.label:Show(); gf.label:SetText((g.name or "Group") .. " (drag to move)")
            gf:SetMovable(true); gf:EnableMouse(true)
            if #list == 0 then gf:SetWidth(140); gf:SetHeight(40) end
        else
            gf.back:Hide(); gf.label:Hide(); gf:SetMovable(false); gf:EnableMouse(false)
        end
        if not gf.placed or gf.placedFor ~= g then
            gf:ClearAllPoints()
            if g.point ~= "TOPLEFT" or g.relPoint ~= "BOTTOMLEFT" then
                -- saved with a centred anchor by an earlier build: place it once, then pin its top-left corner
                gf:SetPoint(g.point or "CENTER", UIParent, g.relPoint or "CENTER", g.x or 0, g.y or 0)
                local left, top = gf:GetLeft(), gf:GetTop()
                if left and top then
                    g.point, g.relPoint, g.x, g.y = "TOPLEFT", "BOTTOMLEFT", left, top
                    gf:ClearAllPoints()
                end
            end
            gf:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", g.x or 0, g.y or 0)
            gf.placed, gf.placedFor = true, g
        end
        if show then gf:Show() else gf:Hide() end
    end
    for gi = #groups + 1, #gframes do gframes[gi]:Hide(); gframes[gi].placed = nil end
    SA.shownCount = 0
    for gi = 1, #groups do
        if gframes[gi] and gframes[gi]:IsShown() then
            for _, b in ipairs(gframes[gi].icons) do if b:IsShown() then SA.shownCount = SA.shownCount + 1 end end
        end
    end
end
SA.Update = Update

-- effects that move every frame
local function Animate(dt)
    pulse = pulse + dt
    for gi = 1, #gframes do
        local gf = gframes[gi]
        if gf:IsShown() then
            for _, b in ipairs(gf.icons) do
                if b:IsShown() and b.fx then
                    if b.fx == "pulse" then
                        b.glow:SetAlpha(0.45 + 0.45 * math.sin(pulse * 6))
                    elseif b.fx == "flash" then
                        local on = math.floor(pulse * 3) % 2 == 0
                        b.glow:SetAlpha(on and 1 or 0.2); b:SetAlpha(on and 1 or 0.35)
                    else
                        b.glow:SetAlpha(0.85); b:SetAlpha(1)
                    end
                end
            end
        end
    end
end

function SA.ResetPositions()
    for _, g in ipairs(Groups(PlayerClass()) or {}) do
        g.point, g.relPoint, g.x = "TOPLEFT", "BOTTOMLEFT", SA.DefaultX()
    end
    for i, g in ipairs(Groups(PlayerClass()) or {}) do g.y = SA.DefaultY(i) end
    for _, gf in ipairs(gframes) do gf.placed = nil end
    Update()
end

local function ApplyLock()
    for _, gf in ipairs(gframes) do gf.layoutKey = nil end
    Update()
end

function SA.Changed()
    for _, gf in ipairs(gframes) do gf.layoutKey = nil end
    if M.active then Update() end
    for _, v in ipairs(SA.views or {}) do if v.Refresh then v:Refresh() end end
end

------------------------------------------------------------ the editor
local LIST_W, ROW_H = 236, 24
local ICON, PITCH = 30, 34

local function ClassName(c)
    return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[c]) or FALLBACK_NAME[c] or c
end

local function WhenText(e, w)
    if e.kind == "cd" then
        return w == "active" and "Only while recharging" or (w == "inactive" and "Only when ready" or "Always")
    end
    return w == "active" and "Only while active" or (w == "inactive" and "Only while missing" or "Always (dimmed when inactive)")
end

local function Describe(e, o)
    local lines = { "Shown: " .. WhenText(e, o.when or "always") }
    if e.kind ~= "cd" and (o.minStacks or 0) > 1 then lines[#lines + 1] = "From " .. o.minStacks .. " stacks on" end
    local show = {}
    if o.swipe ~= false then show[#show + 1] = "swipe" end
    if o.timer ~= false then show[#show + 1] = "timer" end
    if e.kind ~= "cd" and o.stacks ~= false then show[#show + 1] = "stacks" end
    lines[#lines + 1] = "Shows: " .. (#show > 0 and table.concat(show, ", ") or "icon only")
    local fx = o.effect or "none"
    lines[#lines + 1] = "Effect: " .. fx
    local snd = "none"
    for _, s in ipairs(SA.SOUNDS) do if s[1] == o.sound then snd = s[2] end end
    lines[#lines + 1] = "Sound: " .. snd
    return lines
end

------------- the right-click menu of an icon in a group
local menuFrame
local function MenuInit(level)
    local o = menuFrame and menuFrame.item
    local e = menuFrame and menuFrame.entry
    if not (o and e) then return end
    level = level or 1
    local function Add(info, lvl) UIDropDownMenu_AddButton(info, lvl or level) end
    if level == 1 then
        local info = UIDropDownMenu_CreateInfo()
        info.text = e.name; info.isTitle = true; info.notCheckable = true; Add(info)
        info = UIDropDownMenu_CreateInfo(); info.text = "When it is shown"; info.hasArrow = true; info.value = "when"; info.notCheckable = true; Add(info)
        if e.kind ~= "cd" then
            info = UIDropDownMenu_CreateInfo(); info.text = "Show from stacks"; info.hasArrow = true; info.value = "min"; info.notCheckable = true; Add(info)
            info = UIDropDownMenu_CreateInfo(); info.text = "Fade in before that"; info.hasArrow = true; info.value = "fade"; info.notCheckable = true; Add(info)
        end
        local function Toggle(text, field)
            local i = UIDropDownMenu_CreateInfo()
            i.text = text; i.checked = o[field] ~= false; i.keepShownOnClick = nil
            i.func = function() SA.Set(o, field, not (o[field] ~= false)) end
            Add(i)
        end
        Toggle("Clock swipe", "swipe"); Toggle("Timer text", "timer")
        if e.kind ~= "cd" then Toggle("Stack count", "stacks") end
        info = UIDropDownMenu_CreateInfo(); info.text = "Visual effect"; info.hasArrow = true; info.value = "fx"; info.notCheckable = true; Add(info)
        info = UIDropDownMenu_CreateInfo(); info.text = "Sound"; info.hasArrow = true; info.value = "snd"; info.notCheckable = true; Add(info)
        info = UIDropDownMenu_CreateInfo(); info.text = "Copy look and sound to the group"; info.notCheckable = true
        info.func = function() SA.CopyLook(PlayerClass(), o) end
        Add(info)
        info = UIDropDownMenu_CreateInfo(); info.text = "Remove from group"; info.notCheckable = true
        info.func = function() SA.RemoveItem(PlayerClass(), o.key) end
        Add(info)
    else
        local v = UIDROPDOWNMENU_MENU_VALUE
        if v == "when" then
            for _, w in ipairs({ "always", "active", "inactive" }) do
                local i = UIDropDownMenu_CreateInfo()
                i.text = WhenText(e, w); i.checked = (o.when or "always") == w
                i.func = function() SA.Set(o, "when", w) end
                Add(i, 2)
            end
        elseif v == "min" then
            for n = 0, 10 do
                if n ~= 1 then
                    local i = UIDropDownMenu_CreateInfo()
                    i.text = n == 0 and "Any amount" or ("At least " .. n); i.checked = (o.minStacks or 0) == n
                    i.func = function() SA.Set(o, "minStacks", n) end
                    Add(i, 2)
                end
            end
        elseif v == "fade" then
            local labels = { [0] = "Off", [1] = "1 stack below (40%)", [2] = "2 stacks below (20%, 50%)", [3] = "3 stacks below (15%, 30%, 55%)" }
            for n = 0, 3 do
                local i = UIDropDownMenu_CreateInfo()
                i.text = labels[n]; i.checked = (o.fade or 0) == n
                i.func = function() SA.Set(o, "fade", n) end
                Add(i, 2)
            end
        elseif v == "fx" then
            for _, f in ipairs(SA.EFFECTS) do
                local i = UIDropDownMenu_CreateInfo()
                i.text = f[2]; i.checked = (o.effect or "none") == f[1]
                i.func = function() SA.Set(o, "effect", f[1]) end
                Add(i, 2)
            end
        elseif v == "snd" then
            local i = UIDropDownMenu_CreateInfo()
            i.text = "None"; i.checked = (o.sound or "none") == "none"
            i.func = function() SA.Set(o, "sound", "none") end
            Add(i, 2)
            for _, s in ipairs(SA.SOUNDS) do
                i = UIDropDownMenu_CreateInfo()
                i.text = s[2]; i.checked = o.sound == s[1]
                i.func = function() SA.Set(o, "sound", s[1]); PlaySound(s[1]) end
                Add(i, 2)
            end
        end
    end
end

local function ShowItemMenu(item, e)
    if not menuFrame then
        menuFrame = CreateFrame("Frame", "SimpleAlertsMenu", UIParent, "UIDropDownMenuTemplate")
        UIDropDownMenu_Initialize(menuFrame, function(_, level) MenuInit(level) end, "MENU")
    end
    menuFrame.item, menuFrame.entry = item, e
    ToggleDropDownMenu(1, nil, menuFrame, "cursor", 0, 0)
end
SA.ShowItemMenu = ShowItemMenu
function SA.MenuFrame() return menuFrame end

------------- popups: rename and delete a group
StaticPopupDialogs["SIMPLEALERTS_RENAME"] = {
    text = "Name of this group:", button1 = ACCEPT or "Accept", button2 = CANCEL or "Cancel",
    hasEditBox = 1, maxLetters = 24, timeout = 0, whileDead = 1, hideOnEscape = 1,
    OnShow = function(self, data)
        local g = data and Groups(PlayerClass()) and Groups(PlayerClass())[data]
        self.editBox:SetText(g and g.name or ""); self.editBox:HighlightText()
    end,
    OnAccept = function(self, data)
        local g = data and Groups(PlayerClass()) and Groups(PlayerClass())[data]
        local txt = strtrim(self.editBox:GetText() or "")
        if g and txt ~= "" then g.name = txt; SA.Changed() end
    end,
    EditBoxOnEnterPressed = function(self)
        local parent = self:GetParent()
        local g = parent.data and Groups(PlayerClass()) and Groups(PlayerClass())[parent.data]
        local txt = strtrim(self:GetText() or "")
        if g and txt ~= "" then g.name = txt; SA.Changed() end
        parent:Hide()
    end,
    EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
}
StaticPopupDialogs["SIMPLEALERTS_DELGROUP"] = {
    text = "Delete the group \"%s\" and the icons in it?", button1 = YES or "Yes", button2 = NO or "No",
    timeout = 0, whileDead = 1, hideOnEscape = 1,
    OnAccept = function(self, data) SA.DeleteGroup(PlayerClass(), data) end,
}

------------- the settings of one group
local gdialog
local function GroupDialog(gi)
    local g = Groups(PlayerClass()) and Groups(PlayerClass())[gi]
    if not g then return end
    if not gdialog then
        local f = CreateFrame("Frame", "SimpleAlertsGroupDialog", UIParent)
        f:SetWidth(290); f:SetHeight(298); f:SetPoint("CENTER", 0, 80); f:SetFrameStrata("DIALOG")
        f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
        f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
        f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.title:SetPoint("TOP", 0, -16)
        local function Slider(name, label, y, lo, hi, field)
            local s = CreateFrame("Slider", "SimpleAlertsGD" .. name, f, "OptionsSliderTemplate")
            s:SetPoint("TOP", 0, -y); s:SetWidth(230); s:SetMinMaxValues(lo, hi); s:SetValueStep(1)
            _G[s:GetName() .. "Low"]:SetText(lo); _G[s:GetName() .. "High"]:SetText(hi)
            s:SetScript("OnValueChanged", function(self, v)
                v = math.floor(v + 0.5)
                _G[self:GetName() .. "Text"]:SetText(label .. ": " .. v)
                if f.group and f.group[field] ~= v and not f.loading then f.group[field] = v; SA.Changed() end
            end)
            f[name] = s
        end
        Slider("size", "Icon size", 56, 20, 80, "size")
        Slider("spacing", "Spacing", 98, 0, 20, "spacing")
        Slider("perRow", "Icons per row", 140, 1, 16, "perRow")
        local function Check(name, label, y, field)
            local c = CreateFrame("CheckButton", "SimpleAlertsGD" .. name, f, "UICheckButtonTemplate")
            c:SetPoint("TOPLEFT", 28, -y); c:SetWidth(24); c:SetHeight(24)
            _G[c:GetName() .. "Text"]:SetText(label)
            c:SetScript("OnClick", function(self)
                if f.group then f.group[field] = self:GetChecked() and true or false; SA.Changed() end
            end)
            f[name] = c
        end
        Check("vertical", "Fill downwards instead of sideways", 168, "vertical")
        Check("combat", "Only show in combat", 194, "combatOnly")
        local snapBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        snapBtn:SetWidth(200); snapBtn:SetHeight(22); snapBtn:SetPoint("TOP", 0, -226)
        local function SnapText() snapBtn:SetText("Snap grid: " .. (DS.Snap.LABELS[tostring(DS.Snap.Size())] or (DS.Snap.Size() .. " px"))) end
        snapBtn:SetScript("OnClick", function()
            local cur, idx = tostring(DS.Snap.Size()), 1
            for i, v in ipairs(DS.Snap.SIZES) do if v == cur then idx = i end end
            DS.Snap.SetSize(DS.Snap.SIZES[idx % #DS.Snap.SIZES + 1]); SnapText()
        end)
        f:SetScript("OnShow", SnapText)
        local done = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        done:SetWidth(100); done:SetHeight(22); done:SetPoint("BOTTOM", 0, 18); done:SetText("Done")
        done:SetScript("OnClick", function() DS.UI.Fade(f, f:GetAlpha(), 0, 0.18) end)
        -- the hub steps aside while this is open and returns on the alerts setup when it closes
        f:SetScript("OnHide", function(self)
            SA.layoutOpen = false; DS.Snap.Pin(false); Update()
            if self.hubWasOpen then self.hubWasOpen = false; DS.OpenSettings(M) end
        end)
        tinsert(UISpecialFrames, "SimpleAlertsGroupDialog")
        gdialog = f
    end
    local f = gdialog
    f.loading = true
    f.group = g
    f.title:SetText("Group: " .. (g.name or ""))
    f.size:SetValue(g.size or 40); f.spacing:SetValue(g.spacing or 4); f.perRow:SetValue(g.perRow or 8)
    f.vertical:SetChecked(g.vertical and true or false); f.combat:SetChecked(g.combatOnly and true or false)
    f.loading = false
    if DS.IsOpen and DS.IsOpen() then f.hubWasOpen = true; DS.Close() end
    SA.layoutOpen = true; DS.Snap.Pin(true); Update()
    DS.UI.Fade(f, 0, 1, 0.18)
end
SA.GroupDialog = GroupDialog

------------- dragging
local dragFrame, drag
local function EnsureDragFrame()
    if dragFrame then return end
    dragFrame = CreateFrame("Frame", "SimpleAlertsDrag", UIParent)
    dragFrame:SetWidth(ICON); dragFrame:SetHeight(ICON); dragFrame:SetFrameStrata("TOOLTIP")
    dragFrame.tex = dragFrame:CreateTexture(nil, "ARTWORK"); dragFrame.tex:SetAllPoints(dragFrame)
    dragFrame.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    dragFrame:SetScript("OnUpdate", function(self)
        local x, y = GetCursorPosition()
        local s = UIParent:GetEffectiveScale()
        self:ClearAllPoints(); self:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / s, y / s)
    end)
    dragFrame:Hide()
end

function SA.NewEditor(parent, width)
    local v = CreateFrame("Frame", nil, parent)
    v:SetWidth(width); v:SetHeight(385)
    local class = PlayerClass()
    local rightX = LIST_W + 30
    local rightW = width - rightX

    ---- left: the icons of the class
    v.listTitle = v:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    v.listTitle:SetPoint("TOPLEFT", 2, -2)
    v.search = CreateFrame("EditBox", "SimpleAlertsSearch", v, "InputBoxTemplate")
    v.search:SetWidth(LIST_W - 70); v.search:SetHeight(18); v.search:SetPoint("TOPLEFT", 74, 0)
    v.search:SetAutoFocus(false); v.search:SetMaxLetters(24)
    v.search:SetScript("OnTextChanged", function() v:Refresh() end)
    v.search:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
    v.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

    v.listScroll = CreateFrame("ScrollFrame", "SimpleAlertsListScroll", v, "UIPanelScrollFrameTemplate")
    v.listScroll:SetPoint("TOPLEFT", v, "TOPLEFT", 0, -26); v.listScroll:SetWidth(LIST_W - 8); v.listScroll:SetHeight(334)
    v.listContent = CreateFrame("Frame", nil, v.listScroll)
    v.listContent:SetWidth(LIST_W - 8); v.listContent:SetHeight(100)
    v.listScroll:SetScrollChild(v.listContent)
    v.listScroll:EnableMouseWheel(true)
    v.listScroll:SetScript("OnMouseWheel", function(self, delta)
        local cur, max = self:GetVerticalScroll(), self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(max, cur - delta * 48)))
    end)
    v.hint = v:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    v.hint:SetPoint("BOTTOMLEFT", 2, 0); v.hint:SetWidth(LIST_W)
    v.hint:SetJustifyH("LEFT")
    v.hint:SetText("Drag an icon to a group, or click it to add it to the first group.")

    v.rows, v.heads = {}, {}

    ---- right: the groups
    v.groupTitle = v:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    v.groupTitle:SetPoint("TOPLEFT", rightX, -2); v.groupTitle:SetText("Groups")
    v.newBtn = CreateFrame("Button", nil, v, "UIPanelButtonTemplate")
    v.newBtn:SetWidth(100); v.newBtn:SetHeight(20); v.newBtn:SetText("New group")
    v.newBtn:SetPoint("TOPRIGHT", v, "TOPRIGHT", -24, 0)
    v.newBtn:SetScript("OnClick", function() SA.NewGroup(PlayerClass()) end)
    v.unlockBtn = CreateFrame("Button", nil, v, "UIPanelButtonTemplate")
    v.unlockBtn:SetWidth(110); v.unlockBtn:SetHeight(20)
    v.unlockBtn:SetPoint("RIGHT", v.newBtn, "LEFT", -6, 0)
    v.unlockBtn:SetScript("OnClick", function() M.OnSlash(DB().locked and "unlock" or "lock") end)

    v.groupScroll = CreateFrame("ScrollFrame", "SimpleAlertsGroupScroll", v, "UIPanelScrollFrameTemplate")
    v.groupScroll:SetPoint("TOPLEFT", v, "TOPLEFT", rightX, -26); v.groupScroll:SetWidth(rightW - 28); v.groupScroll:SetHeight(334)
    v.groupContent = CreateFrame("Frame", nil, v.groupScroll)
    v.groupContent:SetWidth(rightW - 28); v.groupContent:SetHeight(100)
    v.groupScroll:SetScrollChild(v.groupContent)
    v.groupScroll:EnableMouseWheel(true)
    v.groupScroll:SetScript("OnMouseWheel", function(self, delta)
        local cur, max = self:GetVerticalScroll(), self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(max, cur - delta * 48)))
    end)
    v.empty = v.groupContent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    v.empty:SetPoint("TOPLEFT", 8, -10); v.empty:SetWidth(rightW - 50); v.empty:SetJustifyH("LEFT")
    v.empty:SetText("No groups yet. Click an icon in the list, or press New group, then drag icons into it. Right click an icon in a group for its settings.")
    v.boxes = {}

    local function EndDrag()
        if not drag then return end
        local d = drag
        drag = nil
        if dragFrame then dragFrame:Hide() end
        local target, index
        for gi, box in ipairs(v.boxes) do
            if box:IsShown() and gi <= #(Groups(class) or {}) and MouseIsOver(box) then
                target = gi
                for ii, b in ipairs(box.members) do
                    if b:IsShown() and MouseIsOver(b) then index = ii end
                end
                break
            end
        end
        if target then
            SA.AddItem(class, target, d.entry, index)
        elseif d.fromGroup then
            SA.RemoveItem(class, Key(d.entry))
        end
    end

    local function BeginDrag(entry, fromGroup)
        EnsureDragFrame()
        drag = { entry = entry, fromGroup = fromGroup }
        dragFrame.tex:SetTexture(IconOf(entry))
        dragFrame:Show()
    end
    SA.BeginDrag, SA.EndDrag = BeginDrag, function() EndDrag() end
    v.EndDrag = EndDrag

    local function ListTip(self)
        local e = self.entry
        if not e then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink("spell:" .. e.id)
        GameTooltip:AddLine(KIND_TEXT[e.kind] .. (e.note and (" (" .. e.note .. ")") or ""), unpack(KIND_COLOR[e.kind]))
        GameTooltip:AddLine("Drag to a group, or click to add it.", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end

    local function ListRow(i)
        local b = CreateFrame("Button", nil, v.listContent)
        b:SetWidth(LIST_W - 12); b:SetHeight(ROW_H - 2)
        b.bar = b:CreateTexture(nil, "ARTWORK"); b.bar:SetWidth(3); b.bar:SetPoint("TOPLEFT", 0, 0); b.bar:SetPoint("BOTTOMLEFT", 0, 0)
        b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetWidth(20); b.tex:SetHeight(20); b.tex:SetPoint("LEFT", 6, 0)
        b.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        b.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.name:SetPoint("LEFT", b.tex, "RIGHT", 6, 0); b.name:SetWidth(LIST_W - 60); b.name:SetJustifyH("LEFT")
        b.hl = b:CreateTexture(nil, "HIGHLIGHT"); b.hl:SetAllPoints(b); b.hl:SetTexture(1, 1, 1, 0.12)
        b:RegisterForDrag("LeftButton")
        b:SetScript("OnDragStart", function(self) if self.entry then BeginDrag(self.entry, false) end end)
        b:SetScript("OnDragStop", function() EndDrag() end)
        b:SetScript("OnClick", function(self)
            if not self.entry then return end
            local gs = Groups(class, true)
            local gi = v.targetGroup and gs[v.targetGroup] and v.targetGroup or 1
            if #gs == 0 then SA.NewGroup(class); gi = 1 end
            SA.AddItem(class, gi, self.entry)
        end)
        b:SetScript("OnEnter", ListTip)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        v.rows[i] = b
        return b
    end

    local function Head(i)
        local fs = v.listContent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        v.heads[i] = fs
        return fs
    end

    local function MemberButton(box, i)
        local b = CreateFrame("Button", nil, box)
        b:SetWidth(ICON); b:SetHeight(ICON)
        b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetAllPoints(b); b.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        b.bar = b:CreateTexture(nil, "OVERLAY"); b.bar:SetPoint("BOTTOMLEFT", 0, 0); b.bar:SetPoint("BOTTOMRIGHT", 0, 0); b.bar:SetHeight(3)
        b.tag = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"); b.tag:SetPoint("TOPRIGHT", -1, -1)
        b.hl = b:CreateTexture(nil, "HIGHLIGHT"); b.hl:SetAllPoints(b); b.hl:SetTexture(1, 1, 1, 0.2)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetScript("OnDragStart", function(self) if self.entry then BeginDrag(self.entry, true) end end)
        b:SetScript("OnDragStop", function() EndDrag() end)
        b:SetScript("OnClick", function(self, button)
            if button == "RightButton" and self.entry and self.item then ShowItemMenu(self.item, self.entry) end
        end)
        b:SetScript("OnEnter", function(self)
            local e, o = self.entry, self.item
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(e.name, 1, 0.82, 0)
            GameTooltip:AddLine(KIND_TEXT[e.kind] .. (e.note and (" (" .. e.note .. ")") or ""), unpack(KIND_COLOR[e.kind]))
            for _, l in ipairs(Describe(e, o)) do GameTooltip:AddLine(l, 0.9, 0.9, 0.9) end
            GameTooltip:AddLine("Right click: settings. Drag: move it, or drop it outside the groups to remove it.", 0.6, 0.6, 0.6, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        box.members[i] = b
        return b
    end

    local function Box(gi)
        local box = CreateFrame("Frame", nil, v.groupContent)
        box:SetWidth(rightW - 34)
        box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        box:SetBackdropColor(0, 0, 0, 0.45); box:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.8)
        box.members = {}
        box.name = CreateFrame("Button", nil, box)
        box.name:SetPoint("TOPLEFT", 8, -6); box.name:SetHeight(16); box.name:SetWidth(180)
        box.name.text = box.name:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        box.name.text:SetPoint("LEFT", 0, 0)
        box.name:SetScript("OnClick", function(self)
            v.targetGroup = box.index
            StaticPopup_Show("SIMPLEALERTS_RENAME", nil, nil, box.index)
        end)
        box.name:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine("Click to rename. Clicked icons from the list are added to the group last used.", 0.9, 0.9, 0.9, true); GameTooltip:Show()
        end)
        box.name:SetScript("OnLeave", function() GameTooltip:Hide() end)
        box.del = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
        box.del:SetWidth(22); box.del:SetHeight(18); box.del:SetText("x"); box.del:SetPoint("TOPRIGHT", -6, -4)
        box.del:SetScript("OnClick", function()
            local g = Groups(class) and Groups(class)[box.index]
            if g then StaticPopup_Show("SIMPLEALERTS_DELGROUP", g.name, nil, box.index) end
        end)
        box.gear = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
        box.gear:SetWidth(60); box.gear:SetHeight(18); box.gear:SetText("Layout"); box.gear:SetPoint("RIGHT", box.del, "LEFT", -4, 0)
        box.gear:SetScript("OnClick", function() v.targetGroup = box.index; GroupDialog(box.index) end)
        box.use = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
        box.use:SetWidth(60); box.use:SetHeight(18); box.use:SetText("Add to"); box.use:SetPoint("RIGHT", box.gear, "LEFT", -4, 0)
        box.use:SetScript("OnClick", function() v.targetGroup = box.index; v:Refresh() end)
        box.empty = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        box.empty:SetPoint("TOPLEFT", 10, -30); box.empty:SetText("Drag icons here.")
        v.boxes[gi] = box
        return box
    end

    function v:Refresh()
        class = PlayerClass()
        v.listTitle:SetText(ClassName(class))
        v.unlockBtn:SetText(DB().locked and "Unlock to move" or "Lock again")
        local filter = strlower(strtrim(v.search:GetText() or ""))
        local used = {}
        local groups = Groups(class) or {}
        for gi, g in ipairs(groups) do for _, it in ipairs(g.items) do used[it.key] = gi end end

        ---- the list
        local order = { 1, 2, 3, 0 }
        local y, ri, hi = 0, 0, 0
        for _, spec in ipairs(order) do
            local items = {}
            for _, e in ipairs(Entries(class)) do
                if e.spec == spec then
                    local hay = strlower(e.name .. " " .. (e.note or ""))
                    if filter == "" or strfind(hay, filter, 1, true) then items[#items + 1] = e end
                end
            end
            if #items > 0 then
                hi = hi + 1
                local head = v.heads[hi] or Head(hi)
                head:ClearAllPoints(); head:SetPoint("TOPLEFT", v.listContent, "TOPLEFT", 4, -y)
                head:SetText(spec == 0 and "Any spec" or ((TREES[class] or {})[spec] or ("Tree " .. spec)))
                head:Show(); y = y + 16
                for _, e in ipairs(items) do
                    ri = ri + 1
                    local b = v.rows[ri] or ListRow(ri)
                    b.entry = e
                    b:ClearAllPoints(); b:SetPoint("TOPLEFT", v.listContent, "TOPLEFT", 0, -y)
                    b.tex:SetTexture(IconOf(e)); b.name:SetText(e.name .. (e.note and (" |cff999999(" .. e.note .. ")|r") or ""))
                    local c = KIND_COLOR[e.kind]; b.bar:SetTexture(c[1], c[2], c[3], 1)
                    b:SetAlpha(used[Key(e)] and 0.4 or 1)
                    b:Show(); y = y + ROW_H
                end
                y = y + 4
            end
        end
        for i = hi + 1, #v.heads do v.heads[i]:Hide() end
        for i = ri + 1, #v.rows do v.rows[i]:Hide(); v.rows[i].entry = nil end
        v.listContent:SetHeight(math.max(y, 10))

        ---- the groups
        local byKey = ByKey(class)
        local gy = 0
        local perRow = math.max(1, math.floor((rightW - 34 - 12) / PITCH))
        for gi, g in ipairs(groups) do
            local box = v.boxes[gi] or Box(gi)
            box.index = gi
            box.name.text:SetText((v.targetGroup == gi and "|cff33ff66>|r " or "") .. (g.name or ("Group " .. gi)))
            local n = 0
            for _, it in ipairs(g.items) do
                local e = byKey[it.key]
                if e then
                    n = n + 1
                    local b = box.members[n] or MemberButton(box, n)
                    b.entry, b.item, b.index = e, it, n
                    local col, row = (n - 1) % perRow, math.floor((n - 1) / perRow)
                    b:ClearAllPoints(); b:SetPoint("TOPLEFT", box, "TOPLEFT", 8 + col * PITCH, -(28 + row * PITCH))
                    b.tex:SetTexture(IconOf(e))
                    local c = KIND_COLOR[e.kind]; b.bar:SetTexture(c[1], c[2], c[3], 1)
                    b.tag:SetText((it.minStacks or 0) > 1 and tostring(it.minStacks) or "")
                    b:SetAlpha((it.when == "inactive") and 0.8 or 1)
                    b:Show()
                end
            end
            for i = n + 1, #box.members do box.members[i]:Hide(); box.members[i].entry = nil end
            if n == 0 then box.empty:Show() else box.empty:Hide() end
            local rows = math.max(1, math.ceil(n / perRow))
            box:SetHeight(32 + rows * PITCH + 4)
            box:ClearAllPoints(); box:SetPoint("TOPLEFT", v.groupContent, "TOPLEFT", 0, -gy)
            box:Show()
            gy = gy + box:GetHeight() + 6
        end
        for gi = #groups + 1, #v.boxes do v.boxes[gi]:Hide() end
        if #groups == 0 then v.empty:Show() else v.empty:Hide() end
        v.groupContent:SetHeight(math.max(gy, 10))
    end

    SA.views = SA.views or {}
    tinsert(SA.views, v)
    v:Refresh()
    return v
end

------------------------------------------------------------ audit, slash
function SA.Audit()
    local bad, total = 0, 0
    for class, list in pairs(DS.SimpleAlertsSpells or {}) do
        for _, e in ipairs(list) do
            total = total + 1
            local name = GetSpellInfo(e.id)
            if Norm(name) ~= Norm(e.name) then
                bad = bad + 1
                DS.Print(string.format("SimpleAlerts: %s: %s (id %d) is %s in this client", class, e.name, e.id, name or "unknown"))
            end
        end
    end
    DS.Print(bad == 0 and string.format("SimpleAlerts: all %d entries match this client.", total)
        or string.format("SimpleAlerts: %d of %d entries do not match this client.", bad, total))
    return bad, total
end

function M.OnSlash(msg)
    msg = strlower(strtrim(msg or ""))
    local d = DB()
    if msg == "unlock" then
        d.locked = false; ApplyLock(); DS.Print("SimpleAlerts: unlocked. Drag the groups, then /sa lock.")
        for _, v in ipairs(SA.views or {}) do if v.Refresh then v:Refresh() end end
    elseif msg == "lock" then
        d.locked = true; ApplyLock(); DS.Print("SimpleAlerts: locked.")
        for _, v in ipairs(SA.views or {}) do if v.Refresh then v:Refresh() end end
    elseif msg == "reset" then
        SA.ResetPositions(); DS.Print("SimpleAlerts: positions reset.")
    elseif msg == "audit" then
        SA.Audit()
    elseif msg == "list" then
        local class = PlayerClass()
        local gs = Groups(class) or {}
        DS.Print(string.format("SimpleAlerts, %s: %d group(s).", ClassName(class), #gs))
        for _, g in ipairs(gs) do
            DS.Print("  " .. (g.name or "?") .. ": " .. #g.items .. " icon(s)")
            for _, it in ipairs(g.items) do
                local e = ByKey(class)[it.key]
                if e then DS.Print("    " .. e.name .. " (" .. KIND_TEXT[e.kind] .. ", " .. WhenText(e, it.when or "always") .. ")") end
            end
        end
    else
        DS.Print("SimpleAlerts: /sa unlock | lock | reset | audit | list. Set up the icons in the DreamSuite settings (/ds).")
    end
end

------------------------------------------------------------ module
-- the driver is a frame of its own: a group hides itself when there is nothing to show, and a hidden frame
-- gets no updates
local ef = CreateFrame("Frame")
ef:SetScript("OnEvent", function(_, event)
    SA.DetectTree()
    mutedUntil = GetTime() + 4
    for _, gf in ipairs(gframes) do gf.layoutKey = nil end
end)
ef:SetScript("OnUpdate", function(_, dt)
    if not M.active then return end
    Animate(dt)
    acc = acc + dt
    if acc >= 0.1 then acc = 0; Update() end
end)

function M.OnEnable()
    M.active = true
    Migrate()
    SA.DetectTree()
    mutedUntil = GetTime() + 4
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "SPELLS_CHANGED" }) do
        ef:RegisterEvent(e)
    end
    Update()
end

function M.OnDisable()
    M.active = false
    ef:UnregisterAllEvents()
    for _, gf in ipairs(gframes) do gf:Hide() end
end

M.options = function()
    return {
        { type = "tab", label = "Icons" },
        { type = "frame", wide = true, height = 385, build = function(parent) return SA.NewEditor(parent, 716) end },
        { type = "tab", label = "Display" },
        { type = "header", label = "Which icons" },
        { type = "bool", key = "followSpec", label = "Follow my talent tree",
          desc = "Show the icons of the tree you are playing (plus the ones for any spec). Off shows every icon of your groups at once.",
          get = function() return DB().followSpec end, set = function(v) DB().followSpec = v and true or false; SA.DetectTree(); SA.Changed() end },
        { type = "bool", key = "tooltips", label = "Tooltips on the icons",
          desc = "Makes the icons catch the mouse, so clicks on the world beneath them no longer get through.",
          get = function() return DB().tooltips end, set = function(v) DB().tooltips = v and true or false; SA.Changed() end },
        { type = "header", label = "Icon edge" },
        { type = "choice", key = "border", label = "Border around icons",
          desc = "None: just the picture. Thin line: a fine silver line. Metal: a thin metallic frame like the game's own. By kind: a fine line in a colour for buffs, debuffs and cooldowns.",
          values = SA.BORDERS,
          valueLabels = { none = "None", line = "Thin line", metal = "Metal", kind = "By kind" },
          get = function() return DB().border or "none" end, set = function(v) DB().border = v; SA.Changed() end },
        { type = "header", label = "Position" },
        { type = "bool", key = "locked", label = "Locked",
          desc = "Unlock to drag the groups where you want them (/sa unlock, /sa lock). Size, spacing and layout of a group are under its Layout button in the Icons tab.",
          get = function() return DB().locked end, set = function(v) DB().locked = v and true or false; ApplyLock() end },
        DS.Snap.Option(),
        { type = "action", key = "reset", label = "Reset positions", set = function() M.OnSlash("reset") end },
        { type = "action", key = "audit", label = "Check ids against this client", set = function() SA.Audit() end },
    }
end
